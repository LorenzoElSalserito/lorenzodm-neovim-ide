-- Versione in pacchetto (deb, rpm, exe, dmg). Neovim, configurazione, plugin e parser stanno in una cartella in sola
-- lettura, indicata da NEOVIM_IDE_HOME. Quello che cambia da persona a persona sta nelle cartelle "neovim-ide-app" dell'utente.
-- Senza quella variabile l'editor è stato installato con lo script e qui non succede niente.
local M = {}
local norm, join = vim.fs.normalize, vim.fs.joinpath

local function find()
  local root = vim.env.NEOVIM_IDE_HOME
  if not root or root == "" then return end
  root = norm(root)
  return vim.uv.fs_stat(join(root, "config", "init.lua")) and root or nil
end
M.root = find()

-- La configurazione in uso: quella del pacchetto oppure quella dell'utente.
function M.config() return M.root and join(M.root, "config") or vim.fn.stdpath("config") end
function M.plugins() return join(M.root, "plugins") end

-- Dove Neovim cerca i file. Prima la configurazione del pacchetto, poi quella dell'utente.
-- I parser aggiunti dall'utente vengono prima di quelli del pacchetto.
function M.runtime()
  local user, lib = norm(vim.fn.stdpath("config")), join(vim.fs.dirname(vim.fs.dirname(norm(vim.v.progpath))), "lib")
  return {
    M.config(), user, join(norm(vim.fn.stdpath("data")), "site"), join(M.root, "site"), join(M.plugins(), "lazy.nvim"),
    norm(vim.env.VIMRUNTIME), join(vim.uv.fs_stat(lib .. "64") and lib .. "64" or lib, "nvim"), join(user, "after"),
  }
end

-- I plugin del pacchetto si usano come sono. Quelli che aggiunge l'utente si scaricano nella sua cartella.
function M.lazy(options)
  if not M.root then return options end
  options.dev = { path = M.plugins(), patterns = { "github.com" }, fallback = true }
  options.performance.rtp.reset = false
  local extra = join(vim.fn.stdpath("config"), "lua", "personal")
  if vim.uv.fs_stat(extra) then table.insert(options.spec, { import = "personal" }) end
  return options
end

local function read(path)
  local file = io.open(path, "r")
  if not file then return {} end
  local ok, value = pcall(vim.json.decode, file:read("*a"), { luanil = { object = true } })
  file:close()
  return ok and type(value) == "table" and value or {}
end

-- LazyVim legge l'elenco dei linguaggi dalla cartella dell'utente: ci devono essere tutti quelli del pacchetto, più i suoi.
function M.languages()
  local path = join(vim.fn.stdpath("config"), "lazyvim.json")
  local base, own = read(join(M.config(), "lazyvim.json")), read(path)
  local merged = vim.tbl_extend("force", base, own)
  merged.extras = vim.list_extend({}, base.extras or {})
  for _, name in ipairs(own.extras or {}) do
    if not vim.tbl_contains(merged.extras, name) then table.insert(merged.extras, name) end
  end
  table.sort(merged.extras)
  if vim.deep_equal(merged, own) then return end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = io.open(path, "w")
  if not file then return end
  file:write(vim.json.encode(merged))
  file:close()
end

function M.start()
  if not M.root then return end
  vim.opt.runtimepath = M.runtime()
  M.languages()
end

-- LazyVim conta solo i parser nella cartella dell'utente e scaricherebbe di nuovo tutti gli altri.
function M.count_parsers(treesitter)
  if not M.root then return end
  treesitter = treesitter or LazyVim.treesitter
  local count = treesitter.get_installed
  treesitter.get_installed = function(update)
    local list = count(update)
    if update then
      for name in vim.fs.dir(join(M.root, "site", "parser")) do list[vim.fn.fnamemodify(name, ":r")] = true end
    end
    return list
  end
end

-- Il completamento controlla la versione della sua libreria con Git, ma i plugin del pacchetto non hanno la cartella .git.
function M.keep_library(git)
  if not M.root then return end
  git.get_version = function() return require("blink.cmp.lib.async").task.identity({}) end
end

-- Nei terminali un "nvim" scritto a mano apre il Neovim dell'utente, con la configurazione dell'utente.
function M.terminal(env)
  if not M.root then return env end
  return vim.tbl_extend("keep", env or {}, { NVIM_APPNAME = "", NEOVIM_IDE_HOME = "" })
end

return M
