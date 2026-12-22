-- Azioni usate da menu, barra strumenti, schede e pannelli.
local M = {}
local tools = require("ide.tools")

-- Finestre temporanee che si chiudono a modo loro: buffer -> funzione.
M.closers = {}

-- Finestra con un file: quella attiva, altrimenti l'ultima usata.
function M.source_win()
  local win = tools.editor_win()
  if not win then return end
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= "" and win or nil
end

-- Esegue `fn` dall'editor anche se il cursore è in un pannello.
function M.in_source(fn)
  return function(...)
    local win = tools.editor_win()
    if win then vim.api.nvim_set_current_win(win) end
    return fn(...)
  end
end

function M.close_win(win)
  if not vim.api.nvim_win_is_valid(win) then return end
  local closer = M.closers[vim.api.nvim_win_get_buf(win)]
  if closer then return closer() end
  local tool = tools.of(win)
  if tool then return tools.hide(tool) end
  if #vim.api.nvim_tabpage_list_wins(0) > 1 then vim.api.nvim_win_close(win, false) end
end

-- Finestra di sistema per scegliere un file o una cartella; `fallback` se non è disponibile.
-- Ne resta aperta una sola: un secondo clic riporta davanti quella che c'è già.
local chooser, chooser_title
function M.choose(kind, title, done, fallback)
  if chooser then return require("ide.window").bring_forward(chooser.pid, chooser_title) end
  local start = vim.fn.getcwd()
  local cmd
  if vim.fn.has("linux") == 1 and vim.fn.executable("zenity") == 1 then
    cmd = { "zenity", "--file-selection", "--title=" .. title, "--filename=" .. start .. "/" }
    if kind == "folder" then table.insert(cmd, "--directory") end
  elseif vim.fn.has("mac") == 1 then
    cmd = { "osascript", "-e", "activate", "-e", ('POSIX path of (choose %s with prompt "%s")'):format(kind, title) }
  elseif vim.fn.has("win32") == 1 then
    local class = kind == "folder" and "FolderBrowserDialog" or "OpenFileDialog"
    local field = kind == "folder" and "SelectedPath" or "FileName"
    cmd = { "powershell.exe", "-NoProfile", "-STA", "-Command",
      ("Add-Type -AssemblyName System.Windows.Forms; $d = New-Object System.Windows.Forms.%s; $front = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }; if ($d.ShowDialog($front) -eq 'OK') { [Console]::OutputEncoding = [Text.Encoding]::UTF8; $d.%s }"):format(class, field) }
  end
  if not cmd then return fallback() end
  -- Senza questa variabile zenity affida la finestra al portale del desktop, che la stacca dall'IDE.
  chooser_title = title
  chooser = vim.system(cmd, { text = true, env = { GDK_DEBUG = "no-portals" } }, vim.schedule_wrap(function(result)
    chooser = nil
    local path = vim.trim(result.stdout or "")
    if result.code == 0 and path ~= "" then done(vim.fs.normalize(path)) end
  end))
  require("ide.window").bring_forward(chooser.pid, title)
end
-- Senza l'IDE la finestra non serve più.
vim.api.nvim_create_autocmd("VimLeavePre", { callback = function() if chooser then chooser:kill("sigterm") end end })

M.edit = M.in_source(function(path) vim.cmd.edit(vim.fn.fnameescape(path)) end)
function M.open_file() M.choose("file", "Open File", M.edit, function() Snacks.picker.files() end) end
function M.open_project() M.choose("folder", "Open Project", function(path) require("ide.project").open(path) end, function() Snacks.picker.projects() end) end

function M.new_file() require("ide.editor").new() end

function M.goto_line()
  vim.ui.input({ prompt = "Go to line: " }, function(line)
    if tonumber(line) then vim.cmd(tostring(math.max(1, math.min(tonumber(line), vim.fn.line("$"))))) end
  end)
end

function M.conditional_breakpoint()
  vim.ui.input({ prompt = "Condition: " }, function(condition)
    if condition and condition ~= "" then require("dap").set_breakpoint(condition) end
  end)
end

-- Mostra nel pannello Project il file aperto.
function M.locate()
  local win = M.source_win()
  if not win then return end
  local file = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
  if not tools.window("project") then tools.show("project") end
  Snacks.explorer.reveal({ file = file })
end
function M.collapse()
  local picker = Snacks.picker.get({ source = "explorer" })[1]
  if picker then picker:action("explorer_close_all") end
end

M.theme = function() require("ide.settings").set("theme", vim.o.background == "dark" and "light" or "dark") end
M.settings = function() require("ide.settings").open() end
M.search = M.in_source(function() Snacks.picker.smart() end)
M.find_file = M.in_source(function() Snacks.picker.files() end)
M.recent_files = M.in_source(function() Snacks.picker.recent() end)
M.find_text = M.in_source(function() Snacks.picker.grep() end)
M.shortcuts = function() Snacks.picker.keymaps() end
M.run = M.in_source(function() require("ide.run").run() end)
M.debug = M.in_source(function() require("ide.run").debug() end)
M.stop = function() require("ide.run").stop() end
M.rerun = function() require("ide.run").rerun() end
M.lazygit = function()
  if vim.fn.executable("lazygit") == 0 then return vim.notify("lazygit is not installed", vim.log.levels.WARN) end
  Snacks.lazygit()
end
for _, name in ipairs({ "project", "commit", "structure", "tests", "database", "terminal", "problems", "git" }) do
  M[name] = function() tools.toggle(name) end
end

return M
