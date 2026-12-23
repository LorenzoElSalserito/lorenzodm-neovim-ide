-- Options are automatically loaded before lazy.nvim startup
-- Default options that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/options.lua
-- Add any additional options here

vim.opt.termguicolors = true
vim.opt.mouse = "a"
vim.opt.number = true
vim.opt.relativenumber = false
vim.opt.signcolumn = "yes"
vim.opt.cursorline = true
vim.opt.scrolloff = 6
vim.opt.laststatus = 3
vim.opt.splitright = true
vim.opt.splitbelow = true
vim.opt.wrap = false
vim.opt.confirm = true
-- Su Windows tree-sitter cerca il compilatore di Visual Studio: se non c'è, usa gcc.
if vim.fn.has("win32") == 1 and not vim.env.CC and vim.fn.executable("cl") == 0 and vim.fn.executable("gcc") == 1 then vim.env.CC = "gcc" end
if vim.fn.has("win32") == 1 then io.popen = require("ide.windows").popen(io.popen) end
require("ide.dotnet").environment()
vim.api.nvim_create_autocmd("FileType", {
  callback = function(event) vim.schedule(function() require("ide.editor").indent(event.buf) end) end,
})
-- phpactor gira solo su Linux e macOS.
vim.g.lazyvim_php_lsp = vim.fn.has("win32") == 1 and "intelephense" or "phpactor"
vim.g.lazyvim_python_lsp = "pyright"

-- Le scelte della finestra Settings (lua/ide/settings.lua) valgono dal primo istante.
local state = require("ide.state")
vim.o.background = state.get("theme")
vim.g.autoformat = state.get("format_on_save")

if vim.g.neovide then
  vim.o.guifont = "JetBrainsMono Nerd Font:h" .. state.get("font_size")
  vim.opt.linespace = 2
  vim.g.neovide_scale_factor = state.get("zoom")
  vim.g.neovide_floating_blur_amount_x, vim.g.neovide_floating_blur_amount_y = 0, 0
  -- Un po' di aria sopra i menu e sotto la barra di stato. Il margine ha il colore della cornice.
  vim.g.neovide_padding_top = 6
  vim.g.neovide_padding_bottom = 6
  vim.g.neovide_padding_left = 0
  vim.g.neovide_padding_right = 0
  vim.g.neovide_floating_corner_radius = 0.35
  vim.g.neovide_floating_shadow = false
  vim.g.neovide_position_animation_length = 0
  vim.g.neovide_cursor_vfx_mode = ""
  if state.get("maximized") then require("ide.window").maximize() end
end

-- Database (vim-dadbod): ogni connessione compare solo se esiste. Le altre si aggiungono dal pannello Database con A.
local dbfile = vim.fn.expand("~/progetti/dati/laboratorio.db"):gsub("\\", "/")
local conns = {}
if vim.uv.fs_stat(dbfile) then conns.Libri = "sqlite:" .. dbfile end
if vim.env.STUDIO_PG_URL then conns.Postgres = vim.env.STUDIO_PG_URL end
if vim.env.STUDIO_MY_URL then conns.Maria = vim.env.STUDIO_MY_URL end
vim.g.dbs = conns
vim.g.db_ui_auto_execute_table_helpers = 0
