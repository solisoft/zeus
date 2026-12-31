-- `:checkhealth zeus` says what is missing, since the plugin stays silent then.
local M = {}

function M.check()
  local health = vim.health
  health.start("zeus")

  if vim.fn.has("nvim-0.11") == 0 then
    health.error("Neovim 0.11 or later is needed for the language server")
  end

  if vim.fn.executable("zeus") == 1 then
    health.ok(vim.trim(vim.fn.system({ "zeus", "--version" })) .. ", at " .. vim.fn.exepath("zeus"))
  else
    health.error("`zeus` is not on the PATH of Neovim", {
      "Install it: https://zeus.solisoft.net/docs/getting-started",
      "Colors work without it, and errors, types and completion do not",
    })
  end

  if vim.fn.executable("clang") == 1 then
    health.ok("clang is there, for `zeus run` and `zeus build`")
  else
    health.warn("`clang` is not on the PATH: errors still show here, but `zeus run` and `zeus build` need it")
  end

  local kind = vim.filetype.match({ filename = "a.zs" })
  if kind == "zeus" then
    health.ok("`.zs` files are Zeus")
  else
    health.error("`.zs` files open as " .. tostring(kind) .. ": another plugin says so after this one")
  end
end

return M
