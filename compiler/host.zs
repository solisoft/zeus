# This machine: the folder of a build, clang, and what clang made, kept for the
# next build. `~/.cache/zeus` has each file under a name that stands for all it
# depends on. So nothing in it is ever out of date, and it can be deleted at any
# time.
import "./sources.zs"
import "./hash.zs"

struct Host
  # A folder that goes away with the build.
  folder: String
  # `uname` gives them: `Linux` or `Darwin`, and `x86_64`, `aarch64` or `arm64`.
  system: String
  machine: String
  # Where clang is, its size and its date, or "" when it is not installed.
  clang: String
  # The folder of what is kept, or "" without one.
  cache: String
  # All that every file depends on.
  base: Hashed
  # The kept files that this build uses.
  used: String[]
end

# What the system says of itself and of clang. `ls` follows the links.
const _ASK = "uname -s; uname -m; clang=$(command -v clang) && ls -lLd \"$clang\""

# Each line of the file has the words for one clang.
const _CLANGS = "xargs -P \"$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)\" -L 1 clang < \"$1/clangs\""

# A file that no build has used for 7 days goes away, and the oldest ones too when
# there is more than 2 GB.
const _CLEAN = "cd \"$1\" || exit
find . -type f -mtime +7 -exec rm -f {} +
ls -lt | awk '$1 ~ /^-/ { size += $5; if (size > 2147483648) print $NF }' | xargs rm -f"

def any_name -> String
  n = (Math.random * 4294967296.0).to_i * 1048576 + (Math.random * 1048576.0).to_i
  n.to_s(16)
end

# Runs some lines of `sh`, whose first argument is the folder of the build. What
# they write is in its file `said`.
def run_lines(folder: String, lines: String, words: String[]) -> Int
  command = ["sh", "-c", "{ #{lines}\n} > \"$1/said\" 2>&1", "sh", folder]
  System.status(command + words)
end

# `sources` has the C of the runtime, that everything depends on.
def new_host(sources: String[]) -> Host
  folder = "#{getenv("TMPDIR") ?? "/tmp"}/zeus-#{any_name()}"
  mkdir_p(folder)
  run_lines(folder, _ASK, [])
  said = File.lines(folder + "/said")
  clang = ""
  clang = said[2] if said.length > 2
  base = new_hash()
  # What changes the work of clang on a Mac.
  around = [getenv("SDKROOT") ?? "", getenv("MACOSX_DEPLOYMENT_TARGET") ?? ""]
  for text in [said[1], clang] + around + sources
    hash_text(base, text)
  end
  cache = getenv("XDG_CACHE_HOME") ?? ""
  unless cache.starts_with?("/")
    home = getenv("HOME") ?? ""
    cache = ""
    cache = home + "/.cache" if home.starts_with?("/")
  end
  cache += "/zeus" unless cache.empty?
  Host.new(folder, said[0], said[1], clang, cache, base, [])
end

# Whether the output 1 or the error output 2 is read in colors: by a person, who did
# not ask for none (https://no-color.org).
def in_colors?(output: Int) -> Bool
  return false if (getenv("NO_COLOR") ?? "") != "" or getenv("TERM") == "dumb"

  System.status(["test", "-t", output.to_s]) == 0
end

# Removes the folder of the build. What the build has used is kept for some time
# more.
def end_host(h: Host)
  # A build that did nothing new uses one file.
  System.status(
    ["sh", "-c", "rm -rf \"$1\"; shift; [ $# = 0 ] || touch -c \"$@\" 2>/dev/null", "sh", h.folder] + h.used
  )
end

# Is it a 64-bit ARM processor?
def arm?(h: Host) -> Bool
  h.machine == "aarch64" or h.machine == "arm64"
end

def mac?(h: Host) -> Bool
  h.system == "Darwin"
end

# ---- what is kept -----------------------------------------------------------

# The path of what is made from these texts, or "" when nothing is kept.
def kept_path(h: Host, from: String[]) -> String
  return "" if h.cache.empty?

  hash = copy_hash(h.base)
  from.each { |text| hash_text(hash, text) }
  "#{h.cache}/z#{hash_name(hash)}"
end

def kept_file?(h: Host, path: String) -> Bool
  return false if path.empty? or not File.is_file(path)

  h.used.push_copy(path)
  true
end

# Only saves time, so a failure is not one of the build. The file appears in one
# move: another compiler never reads half of it.
def keep_file(h: Host, made: String, path: String)
  return if path.empty?

  part = "#{path}.#{any_name()}.tmp"
  try
    mkdir_p(h.cache)
    File.copy(made, part)
    File.rename(part, path)
  catch _
    forget_file(part)
  end
end

# Deletes a file that may not be there.
def forget_file(path: String)
  try
    File.delete(path)
  catch _
  end
end

# Once a day, removes what is not used any more.
def clean_cache(h: Host)
  return if h.cache.empty?

  today = (clock() / 86400.0).to_i.to_s
  mark = h.cache + "/day"
  try
    return if File.is_file(mark) and File.read(mark) == today

    File.write(mark, today)
  catch _
    return
  end
  System.status(["sh", "-c", _CLEAN, "sh", h.cache])
end

# ---- clang ------------------------------------------------------------------

# The command that installs clang, by what the system says of itself in
# `/etc/os-release`: its name, then those of the systems it is made from.
def gets_clang(system: String) -> String?
  for key in ["ID=", "ID_LIKE="]
    for line in system.lines
      next unless line.starts_with?(key)

      for name in line.delete_prefix(key).replace("\"", "").replace("'", "").split(" ")
        case name
        when "arch" then return "sudo pacman -S clang"
        when "debian" then return "sudo apt install clang"
        when "ubuntu" then return "sudo apt install clang"
        when "fedora" then return "sudo dnf install clang"
        when "alpine" then return "sudo apk add clang"
        end
      end
      break
    end
  end
  nil
end

def _no_clang(h: Host) -> String
  let how: String? = "xcode-select --install"
  unless mac?(h)
    text = ""
    text = File.read("/etc/os-release") if File.is_file("/etc/os-release")
    how = gets_clang(text)
  end
  out = "clang is not installed, and Zeus needs it to produce machine code"
  return out if how == nil

  "#{out}\nTo install it: #{how}"
end

# Runs clang once for each of these lists of words, on all the processors.
def clangs(h: Host, all: String[][])
  clang_lines(h, all.map { |words| clang_line(words) })
end

# These words on a line, as `xargs` reads them, and clang in a file.
def clang_line(words: String[]) -> String
  words.map { |w| xargs_word(w) }.join(" ") + "\n"
end

def clang_lines(h: Host, lines: String[])
  return if lines.empty?
  throw _no_clang(h) if h.clang.empty?

  File.write(h.folder + "/clangs", lines.join(""))
  return if run_lines(h.folder, _CLANGS, []) == 0

  said = File.read(h.folder + "/said")
  if said.includes?("No available targets are compatible with triple \"wasm32")
    where = "on macOS, `brew install llvm` has it, to put first in the PATH"
    throw "this clang cannot make WebAssembly, and LLVM's own can: #{where}"
  end
  throw "clang refused what Zeus generated. This is a bug in Zeus.\n#{said}"
end

# A word as `xargs` reads it.
def xargs_word(text: String) -> String
  out = ""
  from = 0
  for i in 0...text.bytesize
    b = text.byte(i)
    if b == 32 or b == 9 or b == 34 or b == 39 or b == 92
      out += text.byteslice(from, i - from) + "\\"
      from = i
    end
  end
  out + text.byteslice(from, text.bytesize - from)
end
