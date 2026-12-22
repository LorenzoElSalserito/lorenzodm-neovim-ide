-- Finestre degli strumenti: a sinistra Project e Commit, a destra Structure, Tests e Database,
-- in basso Run, Debug, Terminal, Problems e Git. In ogni zona ne resta aperta una sola, come in IntelliJ.
local M = {}

local function trouble(mode) return function(win) local info = vim.w[win].trouble return info and info.mode == mode end end
local function types(...)
  local wanted = {}
  for _, name in ipairs({ ... }) do wanted[name] = true end
  return function(win) return wanted[vim.bo[vim.api.nvim_win_get_buf(win)].filetype] == true end
end
local function panel(name)
  return function() require("ide.panel").show(name, true) end, function() require("ide.panel").hide() end
end
local open_run, close_panel = panel("run")

M.top = { "project", "commit", "structure", "tests", "database" }
M.bottom = { "run", "debug", "terminal", "problems", "git" }
M.list = {
  project = {
    label = "Project", icon = "\u{ea83}", key = "Space e", slot = "left", match = types("snacks_layout_box"),
    open = function() Snacks.explorer({ cwd = vim.fn.getcwd() }) end,
    close = function() for _, picker in ipairs(Snacks.picker.get({ source = "explorer" })) do picker:close() end end,
  },
  commit = {
    label = "Commit", icon = "\u{eafc}", key = "Space g c", slot = "left", match = types("ide_changes", "ide_message"),
    open = function() require("ide.commit").open() end, close = function() require("ide.commit").close() end,
  },
  structure = {
    label = "Structure", icon = "\u{eb86}", key = "Space c s", slot = "right", match = trouble("symbols"),
    open = function() vim.cmd("Trouble symbols open focus=true") end, close = function() vim.cmd("Trouble symbols close") end,
  },
  tests = {
    label = "Tests", icon = "\u{ea79}", key = "Space t s", slot = "right", match = types("neotest-summary"),
    open = function() require("neotest").summary.open() end, close = function() require("neotest").summary.close() end,
  },
  database = {
    label = "Database", icon = "\u{eace}", key = "Space D", slot = "right", match = types("dbui"),
    open = function() vim.cmd("DBUI") end, close = function() vim.cmd("DBUIClose") end,
  },
  run = { label = "Run", icon = "\u{eb2c}", key = "F6", slot = "bottom", match = types("ide_run"), open = open_run, close = close_panel },
  debug = {
    label = "Debug", icon = "\u{eb91}", key = "F5", slot = "bottom",
    match = types("dapui_scopes", "dapui_stacks", "dapui_watches", "dapui_console", "dapui_breakpoints", "dap-repl"),
    open = function() require("dapui").open() end, close = function() require("dapui").close() end,
  },
  terminal = { label = "Terminal", icon = "\u{ea85}", key = "Ctrl+/", slot = "bottom", match = types("ide_terminal"), open = panel("terminal"), close = close_panel },
  problems = {
    label = "Problems", icon = "\u{ea6c}", key = "Space x x", slot = "bottom", match = trouble("diagnostics"),
    open = function() vim.cmd("Trouble diagnostics open focus=true") end, close = function() vim.cmd("Trouble diagnostics close") end,
  },
  git = { label = "Git", icon = "\u{ea68}", key = "Space g l", slot = "bottom", match = types("ide_log"), open = panel("git"), close = close_panel },
}

local function windows()
  return vim.tbl_filter(function(win) return vim.api.nvim_win_get_config(win).relative == "" end, vim.api.nvim_tabpage_list_wins(0))
end

function M.window(name)
  for _, win in ipairs(windows()) do
    if M.list[name].match(win) then return win end
  end
end

-- Strumento a cui appartiene la finestra, se non è un editor.
function M.of(win)
  for name, tool in pairs(M.list) do
    if tool.match(win) then return name end
  end
end

function M.is_editor(win)
  local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
  return vim.api.nvim_win_get_config(win).relative == "" and ft ~= "ide_stripe" and ft ~= "ide_markdown" and ft ~= "help" and ft ~= "qf" and not M.of(win)
end

function M.editor_win()
  local current = vim.api.nvim_get_current_win()
  if M.is_editor(current) then return current end
  local host = require("ide.markdown").host(current)
  if host then return host end
  local previous = vim.fn.win_getid(vim.fn.winnr("#"))
  if previous ~= 0 and M.is_editor(previous) then return previous end
  for _, win in ipairs(windows()) do
    if M.is_editor(win) then return win end
  end
end

function M.hide(name)
  if vim.fn.mode() ~= "n" then vim.cmd.stopinsert() end
  local back = M.editor_win()
  M.list[name].close()
  if back and vim.api.nvim_win_is_valid(back) then vim.api.nvim_set_current_win(back) end
end

local wanted = {} -- zona -> ultimo strumento richiesto e quando
function M.show(name)
  wanted[M.list[name].slot] = { name = name, at = vim.uv.now() }
  for other, tool in pairs(M.list) do
    if other ~= name and tool.slot == M.list[name].slot and M.window(other) then tool.close() end
  end
  -- I pannelli si aprono a partire dall'editor, mai da un altro pannello.
  local editor = M.editor_win()
  if editor then vim.api.nvim_set_current_win(editor) end
  M.list[name].open()
end

function M.toggle(name)
  if M.window(name) then M.hide(name) else M.show(name) end
end

function M.hide_all()
  for name, tool in pairs(M.list) do
    if M.window(name) then pcall(tool.close) end
  end
end

-- Dopo ogni cambio di finestre: se una zona ha due strumenti, resta quello appena aperto.
local before = {}
function M.was_open(name) return before[name] == true end
-- Aprendo il debugger la striscia toglie spazio alla prima colonna: qui le colonne tornano in proporzione.
local function fit_debug()
  local columns, total = {}, 0
  for _, part in ipairs({ { "dapui_stacks", 0.24 }, { "dapui_scopes", 0.36 }, { "dapui_console", 0.2 }, { "dap-repl", 0.2 } }) do
    local win = vim.iter(windows()):find(function(win) return vim.bo[vim.api.nvim_win_get_buf(win)].filetype == part[1] end)
    if not win then return end
    columns[#columns + 1], total = { win, part[2] }, total + vim.api.nvim_win_get_width(win)
    -- Qui non si sceglie una riga: la fascia sulla riga corrente sarebbe solo rumore.
    if part[1] == "dapui_console" or part[1] == "dap-repl" then vim.wo[win][0].cursorline = false end
  end
  for index = 1, 3 do vim.api.nvim_win_set_width(columns[index][1], math.floor(total * columns[index][2])) end
end

function M.sync()
  local now = {}
  for name in pairs(M.list) do now[name] = M.window(name) ~= nil or nil end
  for name in pairs(now) do
    if not before[name] then
      for other in pairs(now) do
        if other ~= name and M.list[other].slot == M.list[name].slot then
          -- Un pannello lento può comparire quando è già stato chiesto un altro: vince la richiesta.
          local request = wanted[M.list[name].slot]
          local late = request and request.name == other and vim.uv.now() - request.at < 3000
          local loser = late and name or other
          M.list[loser].close()
          now[loser] = nil
          break
        end
      end
    end
  end
  if now.debug and not before.debug then vim.defer_fn(fit_debug, 80) end
  before = now
end

-- Larghezza dei pannelli laterali. Quando la finestra cambia misura Neovim li stringe e non li riallarga:
-- qui tornano alla larghezza scelta trascinando il bordo, oppure a quella di partenza.
local widths = { project = 38, commit = 46, structure = 42, tests = 42, database = 40 }
local applied, steady = {}, true
local timer = assert(vim.uv.new_timer())
local function restore_widths()
  steady = true
  for name, width in pairs(widths) do
    local win = M.window(name)
    applied[name] = math.min(width, math.floor(vim.o.columns * 0.45))
    if win and vim.api.nvim_win_get_width(win) ~= applied[name] then vim.api.nvim_win_set_width(win, applied[name]) end
  end
end
function M.resized()
  steady = false
  timer:start(120, 0, vim.schedule_wrap(restore_widths))
end
function M.remember_widths()
  if not steady or vim.o.columns < 90 then return end
  for _, win in ipairs(vim.v.event.windows or {}) do
    local name = vim.api.nvim_win_is_valid(win) and M.of(win)
    local width = name and widths[name] and vim.api.nvim_win_get_width(win)
    if width and width ~= applied[name] and width >= 15 then widths[name], applied[name] = width, width end
  end
end

return M
