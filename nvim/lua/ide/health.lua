-- :checkhealth ide
local M = {}
function M.check()
  vim.health.start("Neovim IDE")
  for _, item in ipairs(require("ide.check").results()) do vim.health[item[1]](item[2], item[3]) end
end
return M
