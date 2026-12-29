-- Zeus for Neovim 0.11 and later: `.zs` files, and the language server when
-- `zeus` is installed.
vim.filetype.add({ extension = { zs = "zeus" } })

if vim.lsp.enable and vim.fn.executable("zeus") == 1 then
  vim.lsp.enable("zeus")
end
