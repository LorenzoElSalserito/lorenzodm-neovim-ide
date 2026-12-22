-- Finestra di dialogo con pulsanti: mouse, Tab o frecce, Invio, Esc.
local M = {}
local float = require("ide.float")
local ns = vim.api.nvim_create_namespace("ide_dialog")
local current

function M.close()
  if not current then return end
  local state = current
  current = nil
  float.show_cursor()
  if vim.api.nvim_win_is_valid(state.win) then vim.api.nvim_win_close(state.win, true) end
  if vim.api.nvim_win_is_valid(state.origin) then vim.api.nvim_set_current_win(state.origin) end
end

function M.is_open() return current ~= nil end

-- opts: title, text (stringa o elenco di righe), buttons = { { etichetta, azione } }; il primo è quello principale.
function M.open(opts)
  require("ide.popup").close()
  M.close()
  if vim.fn.mode() ~= "n" then vim.cmd.stopinsert() end
  local width = math.min(opts.width or 64, vim.o.columns - 4)
  local body = {}
  for _, text in ipairs(type(opts.text) == "table" and opts.text or { opts.text }) do
    vim.list_extend(body, float.wrap(text, width - 6))
  end
  local lines = { "", "   " .. opts.title, "" }
  for _, text in ipairs(body) do lines[#lines + 1] = "   " .. text end
  lines[#lines + 1] = ""

  local buttons, total = opts.buttons or { { "OK" } }, 0
  for _, button in ipairs(buttons) do total = total + vim.api.nvim_strwidth(button[1]) + 6 end
  local row, col = #lines, math.max(3, width - total - 1)
  local line, spans = (" "):rep(col), {}
  for index, button in ipairs(buttons) do
    local text = "  " .. button[1] .. "  "
    spans[index] = { from = #line, to = #line + #text, left = vim.api.nvim_strwidth(line), right = vim.api.nvim_strwidth(line .. text) }
    line = line .. text .. "  "
  end
  lines[#lines + 1] = line
  lines[#lines + 1] = ""

  local origin = vim.api.nvim_get_current_win()
  local win, buf = float.open(lines, {
    row = math.max(1, math.floor((vim.o.lines - #lines) / 3)), col = math.floor((vim.o.columns - width) / 2),
    width = width, height = math.min(#lines, vim.o.lines - 2), filetype = "ide_dialog",
  })
  current = { win = win, origin = origin }
  float.hide_cursor()

  local selected = 1
  local function draw()
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.api.nvim_buf_set_extmark(buf, ns, 1, 0, { end_col = #lines[2], hl_group = "IdeHeading" })
    for index, span in ipairs(spans) do
      vim.api.nvim_buf_set_extmark(buf, ns, row, span.from, { end_col = span.to, hl_group = index == selected and "IdePrimary" or "IdeButton" })
    end
  end
  local function press(index)
    local action = buttons[index][2]
    M.close()
    if action then vim.schedule(action) end
  end
  local function under_mouse()
    local at, column = float.mouse(win)
    if at ~= row + 1 then return end
    for index, span in ipairs(spans) do
      if column > span.left and column <= span.right then return index end
    end
  end
  local function move(delta) return function() selected = (selected - 1 + delta) % #buttons + 1 draw() end end
  draw()
  float.map(buf, { "<Esc>", "q", "<C-c>" }, M.close)
  float.map(buf, { "<Tab>", "<Right>", "l" }, move(1))
  float.map(buf, { "<S-Tab>", "<Left>", "h" }, move(-1))
  float.map(buf, { "<CR>", "<Space>" }, function() press(selected) end)
  float.map(buf, "<MouseMove>", function()
    local index = under_mouse()
    if index and index ~= selected then selected = index draw() end
  end)
  float.map(buf, { "<LeftMouse>", "<LeftDrag>", "<2-LeftMouse>" }, function() end)
  float.map(buf, "<LeftRelease>", function()
    local index = under_mouse()
    if index then press(index) end
  end)
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = function()
    vim.schedule(function() if current and current.win == win then M.close() end end)
  end })
end

return M
