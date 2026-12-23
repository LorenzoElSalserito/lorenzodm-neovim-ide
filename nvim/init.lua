-- Nella versione in pacchetto questo file viene aperto da quello dell'utente e la sua cartella va aggiunta (lua/ide/bundle.lua).
if vim.env.NEOVIM_IDE_HOME then vim.opt.runtimepath:prepend(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, "S").source:sub(2)))) end
require("ide.bundle").start()
-- bootstrap lazy.nvim, LazyVim and your plugins
require("config.lazy")
