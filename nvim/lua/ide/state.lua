-- Impostazioni dell'IDE e memoria dei progetti, in un file JSON fuori dalla configurazione.
local M = {}
local file = vim.fs.joinpath(vim.fn.stdpath("state"), "ide.json")
local data

local defaults = {
  theme = "dark",
  zoom = 1,
  font_size = 14,
  menu = "toolbar", -- oppure "button": i menu stanno sotto il pulsante ≡
  tool_names = false,
  animations = true,
  maximized = true,
  relative_numbers = false,
  wrap = false,
  inlay_hints = true,
  format_on_save = true,
  autosave = true,
  sticky = true, -- la riga che apre il blocco resta in vista
  margin = true, -- linea a 120 colonne
  whitespace = false,
  scrollbar = true,
  single_click = false,
  reopen = true,
  hints = true,
  markdown = "split", -- "editor", "split" o "preview"
  project_panel = true,
  panel_height = 13,
  projects = {},
}

local function read()
  local handle = io.open(file, "r")
  if not handle then return {} end
  local ok, value = pcall(vim.json.decode, handle:read("*a"), { luanil = { object = true } })
  handle:close()
  return ok and type(value) == "table" and value or {}
end

function M.get(key)
  data = data or read()
  if data[key] == nil then return vim.deepcopy(defaults[key]) end
  return data[key]
end

-- Rilegge il file prima di scrivere: un'altra finestra dell'IDE può averlo cambiato.
function M.set(key, value)
  data = read()
  data[key] = value
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local temporary = file .. "." .. vim.fn.getpid()
  local handle = io.open(temporary, "w")
  if not handle then return end
  handle:write(vim.json.encode(data))
  handle:close()
  vim.uv.fs_rename(temporary, file)
end

function M.project(root) return M.get("projects")[root] or {} end

function M.set_project(root, values)
  data = read()
  local projects = data.projects or {}
  projects[root] = vim.tbl_extend("force", projects[root] or {}, values)
  M.set("projects", projects)
end

-- Progetti che esistono ancora, dal più recente.
function M.recent_projects()
  local list = {}
  for root, info in pairs(M.get("projects")) do
    if info.opened and vim.fn.isdirectory(root) == 1 then list[#list + 1] = { root = root, opened = info.opened, pid = info.pid } end
  end
  table.sort(list, function(a, b) return a.opened > b.opened end)
  return list
end

return M
