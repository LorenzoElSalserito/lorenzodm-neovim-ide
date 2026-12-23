-- PHP con Laravel e Symfony: modelli Blade e Twig, rotte, viste, controlli e formato del codice.
-- Il server principale è phpactor, su Windows Intelephense. Quelli di Laravel e Symfony si aggiungono solo nei loro progetti.
local function read(path)
  local handle = io.open(path, "r")
  if not handle then return "" end
  local text = handle:read("*a") or ""
  handle:close()
  return text
end
local function composer(from, text)
  local root = vim.fs.root(from, "composer.json")
  return root and read(vim.fs.joinpath(root, "composer.json")):find(text, 1, true) and root or nil
end
local function has(names) return { condition = function(ctx) return vim.fs.root(ctx.filename, names) ~= nil end } end
local phpstan = has({ "phpstan.neon", "phpstan.neon.dist", "phpstan.dist.neon" })

return {
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "blade", "twig", "phpdoc", "php_only" } } },
  { "mason-org/mason.nvim", opts = { ensure_installed = { "blade-formatter", "phpstan", "pint", "twig-cs-fixer" } } },
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        laravel_lsp = {},
        symfony_lsp = {
          root_dir = function(buf, done)
            local root = composer(vim.api.nvim_buf_get_name(buf), "symfony/framework-bundle")
            if root then done(root) end
          end,
        },
      },
    },
  },
  {
    "stevearc/conform.nvim",
    opts = {
      formatters_by_ft = {
        -- Pint nei progetti che lo usano, come quelli di Laravel. Negli altri PHP CS Fixer.
        php = function(buf) return composer(vim.api.nvim_buf_get_name(buf), "laravel/pint") and { "pint" } or { "php_cs_fixer" } end,
        blade = { "blade-formatter" },
        twig = { "twig-cs-fixer" },
      },
    },
  },
  {
    "mfussenegger/nvim-lint",
    opts = {
      linters_by_ft = { php = { "phpcs", "phpstan" } },
      linters = {
        -- Senza le regole scritte nel progetto phpcs segnala ogni riga, secondo uno stile che quasi nessuno usa.
        phpcs = has({ "phpcs.xml", "phpcs.xml.dist", ".phpcs.xml", ".phpcs.xml.dist" }),
        -- PHPStan legge il progetto intero: solo dove è configurato, e solo sul file salvato.
        phpstan = vim.tbl_extend("force", phpstan, { args = { "analyze", "--error-format=json", "--no-progress", "--memory-limit=1G", function() return vim.api.nvim_buf_get_name(0) end } }),
      },
    },
  },
}
