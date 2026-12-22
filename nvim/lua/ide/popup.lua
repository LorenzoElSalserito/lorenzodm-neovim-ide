-- Menu a tendina: mouse (con evidenziazione al passaggio) e tastiera (frecce, Invio, Esc).
-- Voci: { etichetta, tasto, azione, check = bool }, { header = "Titolo" } oppure false per una riga.
local M = {}
local float = require("ide.float")
local ns = vim.api.nvim_create_namespace("ide_popup")
local open -- { win, items, origin, visual, name }

function M.close()
  if not open then return end
  local state = open
  open = nil
  float.show_cursor()
  if vim.api.nvim_win_is_valid(state.win) then vim.api.nvim_win_close(state.win, true) end
  if vim.api.nvim_win_is_valid(state.origin) then vim.api.nvim_set_current_win(state.origin) end
  vim.cmd.redrawtabline()
end

function M.current() return open and (open.name or "") or nil end

local function usable(item) return item and not item.header end

-- L'azione è una funzione, oppure { n = tasti o funzione, v = tasti con una selezione }.
function M.perform(action, visual, exclusive)
  if type(action) == "function" then return vim.schedule(action) end
  local keys = visual and action.v or action.n
  if type(keys) == "function" then return vim.schedule(keys) end
  if visual and action.v then
    keys = "gv" .. keys
    -- La selezione fatta con Maiusc o scrivendo non comprende il carattere sotto il cursore.
    if exclusive then vim.o.selection = "exclusive" end
  end
  if keys then vim.api.nvim_input((keys:gsub("<leader>", "<Space>"))) end
end

local function run(index)
  local item = open and open.items[index]
  if not usable(item) then return end
  local visual, exclusive = open.visual, open.exclusive
  M.close()
  M.perform(item[3], visual, exclusive)
end

local function step(delta)
  local row = vim.api.nvim_win_get_cursor(open.win)[1]
  repeat row = (row - 1 + delta) % #open.items + 1 until usable(open.items[row])
  vim.api.nvim_win_set_cursor(open.win, { row, 0 })
end

-- opts: name, row e col (posizione sullo schermo, da 0), right (allinea al bordo destro),
-- on_side(delta) per passare al menu accanto
function M.open(items, opts)
  local width_of = vim.api.nvim_strwidth
  local visual, exclusive = vim.fn.mode():find("[vV\22sS\19]") ~= nil, vim.o.selection == "exclusive"
  if open then
    visual, exclusive = open.visual, open.exclusive
    M.close()
  elseif visual then
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
    if vim.fn.mode() ~= "n" then vim.cmd.stopinsert() end
  elseif vim.fn.mode() ~= "n" then
    vim.cmd.stopinsert()
  end

  local checks = vim.iter(items):any(function(item) return item and item.check ~= nil end)
  local function label(item) return (checks and (item.check and "✓ " or "  ") or "") .. item[1] end
  local label_width, key_width = 0, 0
  for _, item in ipairs(items) do
    if item and item.header then
      label_width = math.max(label_width, width_of(item.header))
    elseif item then
      label_width = math.max(label_width, width_of(label(item)))
      key_width = math.max(key_width, width_of(item[2] or ""))
    end
  end
  local width = label_width + key_width + (key_width > 0 and 8 or 4)
  local lines = {}
  for index, item in ipairs(items) do
    if item and item.header then
      lines[index] = "  " .. item.header
    elseif item then
      local text, key = label(item), item[2] or ""
      lines[index] = "  " .. text .. (" "):rep(width - 4 - width_of(text) - width_of(key)) .. key .. "  "
    else
      lines[index] = ("─"):rep(width)
    end
  end

  local height = math.min(#items, vim.o.lines - 2)
  local row = opts.row + height > vim.o.lines - 1 and math.max(0, vim.o.lines - 1 - height) or opts.row
  local col = opts.right and opts.col - width or opts.col
  local origin = vim.api.nvim_get_current_win()
  local win, buf = float.open(lines, {
    row = row, col = math.max(0, math.min(col, vim.o.columns - width)), width = width, height = height, filetype = "ide_menu",
  })
  for index, item in ipairs(items) do
    local from = usable(item) and #lines[index] - #(item[2] or "") - 2 or 0
    vim.api.nvim_buf_set_extmark(buf, ns, index - 1, from, { end_col = #lines[index], hl_group = item and "IdeMenuKey" or "IdeMenuLine" })
  end
  vim.wo[win].cursorline = true
  open = { win = win, items = items, origin = origin, visual = visual, exclusive = exclusive, name = opts.name }
  if not usable(items[1]) then step(1) end
  float.hide_cursor()
  vim.cmd.redrawtabline()

  float.map(buf, { "<Esc>", "q", "<C-c>" }, M.close)
  float.map(buf, { "<Down>", "j", "<ScrollWheelDown>" }, function() step(1) end)
  float.map(buf, { "<Up>", "k", "<ScrollWheelUp>" }, function() step(-1) end)
  float.map(buf, { "<CR>", "<Space>" }, function() run(vim.api.nvim_win_get_cursor(win)[1]) end)
  if opts.on_side then
    float.map(buf, { "<Right>", "l" }, function() opts.on_side(1) end)
    float.map(buf, { "<Left>", "h" }, function() opts.on_side(-1) end)
  end
  float.map(buf, "<MouseMove>", function()
    local line, _, pos = float.mouse(win)
    if line and usable(items[line]) then
      vim.api.nvim_win_set_cursor(win, { line, 0 })
    elseif not line and opts.on_hover then
      opts.on_hover(pos)
    end
  end)
  float.map(buf, { "<LeftMouse>", "<RightMouse>", "<LeftDrag>", "<2-LeftMouse>" }, function()
    local line, _, pos = float.mouse(win)
    if line then return end
    -- Clic sul titolo dello stesso menu: chiude soltanto. Altrove: chiude e passa il clic.
    local same = opts.on_title and opts.on_title(pos)
    M.close()
    if not same then vim.api.nvim_input_mouse("left", "press", "", 0, pos.screenrow - 1, pos.screencol - 1) end
  end)
  float.map(buf, "<LeftRelease>", function()
    local line = float.mouse(win)
    if line then run(line) end
  end)
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = function()
    vim.schedule(function() if open and open.win == win then M.close() end end)
  end })
end

return M
