-- Progetti: apertura, ripresa dell'ultimo, file aperti ricordati (tramite persistence.nvim).
local M = { current = nil }
local state = require("ide.state")

function M.gui() return vim.g.neovide ~= nil or vim.env.IDE_GUI == "1" end
function M.home() return vim.fs.normalize(vim.env.IDE_PROJECTS or "~/progetti") end
function M.name() return vim.fs.basename(vim.fn.getcwd()) end

local function clean(path) return (vim.fs.normalize(vim.fn.fnamemodify(path, ":p")):gsub("(.)/$", "%1")) end
local function alive(pid) return pid and pid ~= vim.fn.getpid() and vim.uv.kill(pid, 0) == 0 end

-- Progetto da riaprire all'avvio. Se è già aperto in un'altra finestra si parte dalla schermata iniziale.
function M.pending()
  if not M.gui() then return end
  if vim.env.IDE_PROJECT then return clean(vim.fn.getcwd()) end
  if vim.fn.argc(-1) > 0 or not state.get("reopen") then return end
  local last = state.recent_projects()[1]
  if last and not alive(last.pid) then return last.root end
end

local function remember()
  if not M.current then return end
  state.set("project_panel", require("ide.tools").was_open("project"))
  state.set_project(M.current, { opened = os.time(), pid = false })
end

local function close_all()
  require("ide.tools").hide_all()
  require("ide.stripe").hide()
  for _, buf in ipairs(vim.deepcopy(require("ide.panel").terminals)) do require("ide.panel").close_terminal(buf) end
  Snacks.bufdelete.all()
  -- Se restano file modificati l'utente ha annullato.
  return not vim.iter(vim.api.nvim_list_bufs()):any(function(buf) return vim.bo[buf].buflisted and vim.bo[buf].modified and vim.api.nvim_buf_get_name(buf) ~= "" end)
end

function M.open(path)
  path = clean(path)
  if vim.fn.isdirectory(path) == 0 then return vim.notify(path .. " does not exist", vim.log.levels.WARN) end
  local persistence = require("persistence")
  if M.current then
    remember()
    persistence.save()
  end
  if not close_all() then return end
  vim.cmd.cd(vim.fn.fnameescape(path))
  M.current = path
  state.set_project(path, { opened = os.time(), pid = vim.fn.getpid() })
  persistence.start()
  pcall(persistence.load)
  vim.schedule(function()
    if vim.bo.filetype == "snacks_dashboard" then vim.cmd.enew() end
    require("ide.stripe").fix()
    if state.get("project_panel") then
      local editor = vim.api.nvim_get_current_win()
      require("ide.tools").show("project")
      -- Il pannello si prende il cursore appena è pronto: lo riporta nell'editor.
      vim.defer_fn(function() if vim.api.nvim_win_is_valid(editor) then vim.api.nvim_set_current_win(editor) end end, 150)
    end
    require("ide.git").refresh()
    vim.cmd("redrawtabline | redrawstatus!")
  end)
end

function M.close()
  if M.current then
    remember()
    require("persistence").save()
  end
  if not close_all() then return end
  require("persistence").stop()
  M.current = nil
  Snacks.dashboard.open({ win = vim.api.nvim_get_current_win() })
end

function M.create()
  vim.fn.mkdir(M.home(), "p")
  vim.ui.input({ prompt = "New project: ", default = vim.fn.fnamemodify(M.home(), ":~") .. "/", completion = "dir" }, function(path)
    if not path or path:sub(-1) == "/" or path == "" then return end
    path = vim.fs.normalize(path)
    vim.fn.mkdir(path, "p")
    M.open(path)
  end)
end

-- Voci del menu del progetto nella barra in alto.
function M.menu()
  local items = {
    { "New Project…", "", M.create, check = false },
    { "Open…", "", function() require("ide.actions").open_project() end, check = false },
    { "Clone Repository…", "", function() require("ide.github").clone() end, check = false },
  }
  local recent = state.recent_projects()
  if #recent > 0 then vim.list_extend(items, { false, { header = "Recent Projects" } }) end
  for index = 1, math.min(#recent, 10) do
    local root = recent[index].root
    items[#items + 1] = { vim.fs.basename(root), vim.fn.fnamemodify(vim.fs.dirname(root), ":~"), function() if root ~= M.current then M.open(root) end end, check = root == M.current }
  end
  if M.current then vim.list_extend(items, { false, { "Close Project", "", M.close, check = false } }) end
  return items
end

function M.title()
  local name = vim.fs.basename(vim.api.nvim_buf_get_name(0))
  if not M.current then return "Neovim IDE" end
  return M.name() .. (vim.bo.buftype == "" and name ~= "" and " – " .. name or "")
end

function M.setup()
  local group = vim.api.nvim_create_augroup("ide_project", { clear = true })
  vim.o.title = true
  vim.o.titlestring = "%{v:lua.require'ide.project'.title()}"
  -- Nella sessione finiscono solo i file: striscia e pannelli si ricreano all'apertura.
  vim.api.nvim_create_autocmd("User", { group = group, pattern = "PersistenceSavePre", callback = function()
    require("ide.tools").hide_all()
    require("ide.stripe").hide()
  end })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = remember })
  if not M.gui() then return end
  local pending = M.pending()
  if pending then return M.open(pending) end
  if vim.fn.argc(-1) > 0 and vim.fn.isdirectory(vim.fn.argv(0)) == 0 then
    -- Aperto con un file dal gestore dei file: non tocca la sessione del progetto.
    require("persistence").stop()
    M.current = clean(vim.fn.getcwd())
    local editor = vim.api.nvim_get_current_win()
    vim.schedule(function()
      require("ide.tools").show("project")
      vim.defer_fn(function() if vim.api.nvim_win_is_valid(editor) then vim.api.nvim_set_current_win(editor) end end, 150)
    end)
  end
end

return M
