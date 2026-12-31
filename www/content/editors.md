# Editors

`zeus lsp` is a language server: an editor starts it, and the compiler answers while you write. It reads your files and never runs your programs.

First run `zeus --version` in the editor terminal. If the editor shows no diagnostics, run `zeus check hello.zs` on a saved file and compare the result with the editor. Check that the editor can start the same executable on its PATH.

- The errors of the open files and of what they import, with a link to [their page](/docs/errors) and the correction when the compiler knows one. A file with several mistakes shows them all, each at its place.
- What a name is: the type of a variable, the parameters of a function and the comment above it, the fields of a struct, the forms of an enum.
- Where it is declared, also in another file, and everywhere it is used.
- What can come next: the fields and the methods of a value, the forms of an enum, the types, the names of this place. Inside a call, the parameters and the one you are at.
- Another name for a variable, a function, a field or a type, in every file of the folder that uses it. The new program is checked before anything changes: if it would mean something else, the name is refused, and the message says why.
- The layout of [`zeus fmt`](/docs/command-line#format).
- The outline of a file, and colors that know a type from a variable.

It works while a file is not finished: a missing `end`, a quote that is still open or half a word do not stop it.

## Neovim

`editors/nvim` of the [repository](https://github.com/solisoft/zeus) is a plugin for Neovim 0.11 and later.

With LazyVim, which is the Neovim of Omarchy, or with lazy.nvim alone, put this in `~/.config/nvim/lua/plugins/zeus.lua` and start Neovim again:

```text
return {
  {
    "solisoft/zeus",
    lazy = false,
    config = function(plugin)
      local dir = plugin.dir .. "/editors/nvim"
      vim.opt.rtp:append(dir)
      require("lazy.core.loader").packadd(dir)
    end,
  },
}
```

Without a plugin manager, give the folder in `init.lua`. This line does nothing with lazy.nvim, which has loaded the plugins before:

```text
vim.opt.runtimepath:append("~/zeus/editors/nvim")
```

It starts the server when `zeus` is on the `PATH`. When nothing happens, `:checkhealth zeus` says what is missing: Neovim alone takes `.zs` files for another language. The keys are those of Neovim: `K` says what a name is, `grn` gives it another one, `grr` finds its uses, `gra` corrects.

## VS Code

The extension is in `editors/vscode`, and it is not in the Marketplace yet. To build and install it:

```bash
cd zeus/editors/vscode
npm install
npm run package
code --install-extension zeus-language-*.vsix
```

It looks for `zeus` on the `PATH`, then in `~/.local/bin` and `~/.cargo/bin`. The setting `zeus.path` names another one.

## Another editor

Any editor that has the Language Server Protocol can start `zeus lsp`, which talks on its standard input and output. The language is `zeus`, and the files end with `.zs`.

## How fast it is

Each change is checked again from the start, and nothing is kept that could be out of date. This is the time between a change and the answer, on a library of 10,000 lines written for this test, with a Ryzen 7 255:

| Question | Time |
|---|---:|
| Errors | 23 ms |
| What is this name | 23 ms |
| What can come next | 48 ms |
| Everywhere it is used | 44 ms |
| Another name | 69 ms |

`python3 bench/library.py` repeats it.

On a file of 250 lines, these answers take 1 to 3 ms.
