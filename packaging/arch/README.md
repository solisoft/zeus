# The Arch and Omarchy package

`zeus-lang-bin` installs the compiler of a release, `clang`, and the plugin for
Neovim. To try it from this folder:

```bash
makepkg -si
```

For a new version, change `pkgver`, then:

```bash
updpkgsums
makepkg --printsrcinfo > .SRCINFO
makepkg -f
```

The AUR wants `PKGBUILD` and `.SRCINFO` at the top of a repository of its own,
`ssh://aur@aur.archlinux.org/zeus-lang-bin.git`.
