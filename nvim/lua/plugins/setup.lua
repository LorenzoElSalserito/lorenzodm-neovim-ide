-- Strumenti dei linguaggi: si scaricano solo quelli che possono funzionare su questo computer.
-- Senza Go, per esempio, gopls darebbe un errore a ogni avvio.
local servers = {
  gopls = "go", jdtls = "java", phpactor = "php", intelephense = "node", laravel_lsp = "php", symfony_lsp = "php", fsautocomplete = "dotnet",
}
return {
  -- Il CSS dentro le pagine HTML e nei file .css.
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "css" } } },
  -- Durante l'installazione parser e strumenti si scaricano da un solo punto, lua/ide/check.lua, con le versioni fissate.
  -- Se LazyVim scaricasse i parser nello stesso momento, sui computer lenti quelli più pesanti resterebbero a metà.
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      if vim.env.IDE_SETUP then opts.setup_parsers, opts.ensure_installed = opts.ensure_installed, {} end
    end,
  },
  {
    "jay-babu/mason-nvim-dap.nvim",
    opts = function(_, opts) opts.automatic_installation = opts.automatic_installation and not vim.env.IDE_SETUP end,
  },
  {
    "mason-org/mason.nvim",
    opts = function(_, opts)
      local check = require("ide.check")
      local found, pipes = pcall(require, "mason-core.async.uv")
      if found then check.tolerate_closed_pipe(pipes) end
      local tools = check.tools()
      opts.ensure_installed = vim.env.IDE_SETUP and {} or vim.tbl_filter(function(name)
        return check.runtime(tools[name] and tools[name].needs)
      end, opts.ensure_installed or {})
    end,
  },
  {
    "neovim/nvim-lspconfig",
    opts = function(_, opts)
      for name, needs in pairs(servers) do
        if opts.servers[name] and not require("ide.check").runtime(needs) then opts.servers[name].enabled = false end
      end
    end,
  },
}
