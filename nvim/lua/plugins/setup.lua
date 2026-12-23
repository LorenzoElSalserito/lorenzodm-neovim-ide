-- Strumenti dei linguaggi: si scaricano solo quelli che possono funzionare su questo computer.
-- Senza Go, per esempio, gopls darebbe un errore a ogni avvio.
local servers = {
  gopls = "go", jdtls = "java", phpactor = "php", intelephense = "node", laravel_lsp = "php", symfony_lsp = "php", fsautocomplete = "dotnet",
}
local bundle = require("ide.bundle")
-- Durante l'installazione, e sempre nella versione in pacchetto, gli strumenti si scaricano solo da lua/ide/check.lua.
local central = vim.env.IDE_SETUP ~= nil or bundle.root ~= nil
return {
  -- Il CSS dentro le pagine HTML e nei file .css.
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "css" } } },
  -- Durante l'installazione parser e strumenti si scaricano da un solo punto, lua/ide/check.lua, con le versioni fissate.
  -- Se LazyVim scaricasse i parser nello stesso momento, sui computer lenti quelli più pesanti resterebbero a metà.
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      bundle.count_parsers()
      if vim.env.IDE_SETUP then opts.setup_parsers, opts.ensure_installed = opts.ensure_installed, {} end
    end,
  },
  {
    "jay-babu/mason-nvim-dap.nvim",
    opts = function(_, opts) opts.automatic_installation = opts.automatic_installation and not central end,
  },
  {
    "saghen/blink.cmp",
    opts = function()
      local found, git = pcall(require, "blink.cmp.fuzzy.download.git")
      if found then bundle.keep_library(git) end
    end,
  },
  {
    "mason-org/mason.nvim",
    opts = function(_, opts)
      local check = require("ide.check")
      local found, pipes = pcall(require, "mason-core.async.uv")
      if found then check.tolerate_closed_pipe(pipes) end
      local tools = check.tools()
      opts.ensure_installed = central and {} or vim.tbl_filter(function(name)
        return check.runtime(tools[name] and tools[name].needs)
      end, opts.ensure_installed or {})
    end,
  },
  {
    "neovim/nvim-lspconfig",
    opts = function(_, opts)
      -- I server dei linguaggi si scaricano con gli altri strumenti, nelle versioni provate.
      local found, bridge = pcall(require, "mason-lspconfig")
      if bundle.root and found then
        local setup = bridge.setup
        bridge.setup = function(options) return setup(vim.tbl_extend("force", options or {}, { ensure_installed = {} })) end
      end
      for name, needs in pairs(servers) do
        if opts.servers[name] and not require("ide.check").runtime(needs) then opts.servers[name].enabled = false end
      end
    end,
  },
}
