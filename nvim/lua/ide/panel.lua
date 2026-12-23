-- Pannello in basso: uscita dei programmi, terminali e cronologia Git nella stessa finestra.
local M = { terminals = {} }
local state = require("ide.state")
local buffers = {} -- run e git
local win, current_terminal

local function valid(buf) return buf and vim.api.nvim_buf_is_valid(buf) end
function M.window()
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then return win end
end

local alive = {} -- buffer con un programma ancora in esecuzione
function M.running(buf) return buf ~= nil and alive[buf] == true end
function M.current_terminal() return current_terminal end

local function redraw() vim.cmd("redrawtabline | redrawstatus!") end

function M.hide()
  local open = M.window()
  if not open then return end
  state.set("panel_height", vim.api.nvim_win_get_height(open))
  if #vim.api.nvim_tabpage_list_wins(0) > 1 then vim.api.nvim_win_close(open, true) end
  win = nil
end

local function place(buf, focus)
  local open = M.window()
  if open then
    vim.api.nvim_win_set_buf(open, buf)
  else
    local height = math.max(5, math.min(state.get("panel_height"), math.floor(vim.o.lines * 0.6)))
    win = vim.api.nvim_open_win(buf, false, { split = "below", win = -1, height = height })
    open = win
  end
  for name, value in pairs({ winfixheight = true, number = false, relativenumber = false, signcolumn = "no", statuscolumn = "", foldcolumn = "0", list = false, spell = false, wrap = false, cursorline = false }) do
    vim.wo[open][0][name] = value
  end
  if vim.bo[buf].buftype == "terminal" then vim.api.nvim_win_set_cursor(open, { vim.api.nvim_buf_line_count(buf), 0 }) end
  if focus then
    vim.api.nvim_set_current_win(open)
    if vim.bo[buf].filetype == "ide_terminal" and M.running(buf) then vim.cmd.startinsert() end
  end
  redraw()
  return open
end

local function message(ft, lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable, vim.bo[buf].filetype, vim.bo[buf].bufhidden = false, ft, "hide"
  return buf
end

local function keys(buf, active)
  -- Un clic nel programma in esecuzione permette subito di scrivere.
  vim.keymap.set("n", "<LeftRelease>", function() if active() then vim.cmd.startinsert() end end, { buffer = buf })
  vim.keymap.set("t", "<Esc><Esc>", "<C-\\><C-n>", { buffer = buf, desc = "Leave typing mode" })
  for _, key in ipairs({ "h", "j", "k", "l" }) do
    vim.keymap.set("t", "<C-" .. key .. ">", "<C-\\><C-n><C-w>" .. key, { buffer = buf })
  end
end

-- Avvia un comando in un nuovo buffer del pannello. opts: ft, label, cwd, focus, on_exit
local function start(cmd, opts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  local open = place(buf, opts.focus)
  local job
  local ok, problem = pcall(vim.api.nvim_win_call, open, function()
    job = vim.fn.jobstart(cmd, {
      term = true, cwd = opts.cwd, env = opts.env,
      on_exit = vim.schedule_wrap(function(_, code)
        alive[buf] = nil
        if valid(buf) and vim.api.nvim_get_current_buf() == buf and vim.fn.mode() == "t" then vim.cmd.stopinsert() end
        if opts.on_exit then opts.on_exit(code, buf) end
        redraw()
      end),
    })
  end)
  if not ok or not job or job <= 0 then
    vim.notify("Could not start the program. Check that it is installed.\n" .. tostring(not ok and problem or ""), vim.log.levels.ERROR)
  end
  alive[buf] = ok and job and job > 0 or nil
  vim.b[buf].ide_label = opts.label
  vim.bo[buf].filetype = opts.ft
  vim.api.nvim_win_set_cursor(open, { vim.api.nvim_buf_line_count(buf), 0 })
  if opts.focus and ok then vim.cmd.startinsert() end
  keys(buf, function() return M.running(buf) end)
  return buf
end

-- Mostra l'uscita di un'attività nella scheda Run.
function M.task(task, focus)
  local buf = task:get_bufnr()
  if not buf then return end
  if vim.bo[buf].filetype ~= "ide_run" then
    vim.bo[buf].filetype = "ide_run"
    vim.b[buf].ide_label = task.name
    keys(buf, function() return task:is_running() end)
  end
  local old = buffers.run
  buffers.run = buf
  place(buf, focus)
  -- Il messaggio iniziale non serve più.
  if valid(old) and old ~= buf and vim.bo[old].buftype ~= "terminal" then vim.api.nvim_buf_delete(old, { force = true }) end
end

-- Numero dell'attività che la scheda Run mostra o ha mostrato per ultima.
function M.task_id() return valid(buffers.run) and vim.b[buffers.run].overseer_task or nil end

function M.terminal(cmd, opts)
  opts = opts or {}
  local buf
  buf = start(cmd or vim.o.shell, {
    ft = "ide_terminal", label = opts.label or "Local", cwd = opts.cwd or vim.fn.getcwd(), env = require("ide.bundle").terminal(opts.env), focus = true,
    on_exit = function(code)
      if opts.on_exit then opts.on_exit(code) end
      if code == 0 or not opts.label then M.close_terminal(buf) end
    end,
  })
  M.terminals[#M.terminals + 1] = buf
  current_terminal = buf
  redraw()
  return buf
end

function M.select_terminal(buf)
  current_terminal = buf
  place(buf, true)
end

function M.close_terminal(buf)
  local index = vim.fn.index(M.terminals, buf) + 1
  if index == 0 then return end
  table.remove(M.terminals, index)
  local shown = M.window() and vim.api.nvim_win_get_buf(M.window()) == buf
  current_terminal = M.terminals[math.min(index, #M.terminals)]
  if shown then
    if current_terminal then place(current_terminal, vim.api.nvim_get_current_win() == M.window()) else require("ide.tools").hide("terminal") end
  end
  if valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  redraw()
end

function M.show(name, focus)
  if name == "terminal" then
    if valid(current_terminal) then return place(current_terminal, focus) end
    return M.terminal()
  elseif name == "run" then
    if not valid(buffers.run) then
      buffers.run = message("ide_run", { "", "  Nothing has run yet.", "", "  Press \u{eb2c} in the toolbar or F6 to run the open file." })
    end
    return place(buffers.run, focus)
  end
  if not valid(buffers.git) then buffers.git = message("ide_log", { "" }) end
  vim.wo[place(buffers.git, focus)][0].cursorline = true
  require("ide.log").refresh(buffers.git)
end

return M
