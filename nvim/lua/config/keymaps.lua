-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

-- I tasti che ogni computer ha (lua/ide/keys.lua) e quelli di IntelliJ (lua/ide/intellij.lua)
require("ide.keys").setup()

-- Avvio e debug: il codice è in lua/ide/run.lua
local function run(name) return function() require("ide.run")[name]() end end

for name, action in pairs({ StudioRun = "run", StudioTask = "command", StudioDebug = "debug", StudioStop = "stop" }) do
  vim.api.nvim_create_user_command(name, run(action), { force = true })
end

local intellij = require("ide.intellij")
local function bind(key, fn, text) vim.keymap.set({ "n", "i", "x", "s" }, key, intellij.call(fn), { desc = text, silent = true }) end
local function toggle_breakpoint() require("dap").toggle_breakpoint() end
bind("<F5>", run("debug"), "Debug / Resume")
bind("<F6>", run("run"), "Run")
bind("<F7>", intellij.debug_key("step_into", run("command")), "Run Command / Step into")
bind("<F8>", intellij.debug_key("step_over", run("stop")), "Stop / Step over")
bind("<F9>", intellij.debug_key("continue", toggle_breakpoint), "Breakpoint / Resume")
bind("<F10>", function() require("dap").step_over() end, "Step over")
bind("<F11>", function()
  if require("dap").session() then require("dap").step_into() else require("ide.editor").bookmark() end
end, "Step into / Bookmark")
bind("<F12>", function() require("dap").step_out() end, "Step out")

vim.keymap.set("n", "<leader>om", function()
  local tools = {
    ["Git"] = {"lazygit"},
    ["Docker Containers"] = {"lazydocker"},
    ["Podman Containers"] = {"podman", "ps"},
    ["Kubernetes"] = {"k9s", "--readonly"},
    ["Project Recipes"] = {"just", "--list"},
  }
  local labels = vim.tbl_keys(tools)
  table.sort(labels)
  vim.ui.select(labels, {prompt = "Project Tools"}, function(label)
    if not label then return end
    local args = tools[label]
    if vim.fn.executable(args[1]) == 0 then
      return vim.notify(args[1] .. " is not installed")
    end
    vim.cmd("tabnew")
    vim.bo.bufhidden = "wipe"
    vim.fn.jobstart(args, {term = true})
    vim.cmd("startinsert")
  end)
end, {desc = "Project Tools"})
