#!/bin/bash
# The commands of mural, without a display: cli.sh path/to/mural
set -euo pipefail

mural=$1
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
unset DISPLAY WAYLAND_DISPLAY QT_QPA_PLATFORM
fail() { echo "FAIL: $1" >&2; exit 1; }

cat >"$folder/colors.toml" <<TOML
background = "#1a1b26"
foreground = "#a9b1d6"
accent = "#7aa2f7"
red = "#f7768e"
TOML

"$mural" --help | grep -q 'mural render' || fail "--help"
"$mural" --version | grep -q '^mural [0-9]' || fail "--version"

said=$("$mural" render "$folder/a.png" --style waves --number 7 --size 320x180 --theme "$folder/colors.toml" --json)
grep -q '"height":180' <<<"$said" || fail "--json said $said"
[[ $(head -c 8 "$folder/a.png" | tail -c 7) == PNG* ]] || fail "not a PNG"
"$mural" render "$folder/b.png" --style waves --number 7 --size 320x180 --theme "$folder/colors.toml"
cmp "$folder/a.png" "$folder/b.png" || fail "the same number gave another picture"

# A place is a picture of the user's own.
export XDG_DATA_HOME=$folder/data
mkdir -p "$XDG_DATA_HOME/mural/places"
cp "$folder/a.png" "$XDG_DATA_HOME/mural/places/kyoto-night.png"
said=$("$mural" render "$folder/p.png" --place kyoto-night --size 160x90 --json)
grep -q '"place":"kyoto-night"' <<<"$said" || fail "--place said $said"
[[ -s $folder/p.png ]] || fail "--place left no picture"

for wrong in "--place atlantis" "--style mud" "--number 0" "--size 10" "--theme $folder/none.toml" "--what"; do
  # shellcheck disable=SC2086
  if "$mural" render "$folder/c.png" $wrong 2>"$folder/error"; then fail "$wrong was accepted"; fi
  grep -q '^mural: ' "$folder/error" || fail "$wrong has no error"
  [[ ! -e $folder/c.png ]] || fail "$wrong left a file"
done
if "$mural" render "$folder/none/c.png" 2>/dev/null; then fail "a missing folder was accepted"; fi
echo ok
