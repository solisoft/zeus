# Zeus for Neovim

Errors while you write, completion, types, definitions, renaming and layout for
`.zs` files. All of it comes from `zeus lsp`, the compiler itself, so
[install Zeus](https://zeus.solisoft.net/docs/getting-started) first. Neovim 0.11
or later.

## LazyVim, and Omarchy

Put this in `~/.config/nvim/lua/plugins/zeus.lua` and start Neovim again:

```lua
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

The plugin is a folder of the repository of Zeus, and lazy.nvim looks at the top
of a repository, so the two lines of `config` say where it is. A line
`vim.opt.runtimepath:append(…)` in `init.lua` does nothing there: lazy.nvim has
already loaded the plugins when Neovim reads it.

With the package `zeus-lang-bin`, or a copy of the repository, name the folder
instead:

```lua
return { { dir = "/usr/share/zeus/nvim", name = "zeus", lazy = false } }
```

## Without a plugin manager

In `init.lua`:

```lua
vim.opt.runtimepath:append("~/zeus/editors/nvim")
```

## When nothing happens

`:checkhealth zeus` says whether Neovim finds `zeus` and `clang`, and whether it
takes `.zs` files for Zeus. Neovim alone takes them for another language, zserio.
