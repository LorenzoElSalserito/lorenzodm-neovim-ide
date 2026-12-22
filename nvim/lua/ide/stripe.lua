-- Striscia di icone a sinistra, come le barre degli strumenti di IntelliJ.
local M = {}
local state = require("ide.state")
local tools = require("ide.tools")
local ns = vim.api.nvim_create_namespace("ide_stripe")
local buf, win
local rows = {} -- riga della striscia -> strumento

M.enabled = false

local function width() return state.get("tool_names") and 14 or 4 end
local function valid() return win and vim.api.nvim_win_is_valid(win) end
function M.window() return valid() and win or nil end

local function badge(name)
  if name == "commit" then
    local count = #require("ide.git").info.files
    return count > 0 and (count > 99 and "99" or tostring(count)) or nil
  elseif name == "problems" then
    return #vim.diagnostic.get(nil, { severity = vim.diagnostic.severity.ERROR }) > 0 and "!" or nil
  end
end

function M.draw()
  if not valid() or vim.api.nvim_win_get_tabpage(win) ~= vim.api.nvim_get_current_tabpage() then return end
  local names, cols, height = state.get("tool_names"), width(), vim.api.nvim_win_get_height(win) - 1
  local gap = height >= (#tools.top + #tools.bottom) * 2 and 2 or 1
  local lines, marks = {}, {}
  rows = {}
  for index = 1, height do lines[index] = "" end
  local current, hover = tools.of(vim.api.nvim_get_current_win()), require("ide.hover").id("stripe")
  local function put(name, row)
    if row < 1 or row > height then return end
    local tool = tools.list[name]
    local text = " " .. tool.icon .. " " .. (names and " " .. tool.label or "")
    text = text .. (" "):rep(cols - vim.api.nvim_strwidth(text))
    lines[row], rows[row] = text, name
    local hl = tools.window(name) and (current == name and "IdeStripeFocus" or "IdeStripeOpen") or (hover == name and "IdeStripeHover") or "IdeStripe"
    marks[#marks + 1] = { row = row, len = #text, hl = hl, badge = badge(name) }
  end
  for index, name in ipairs(tools.top) do put(name, 1 + (index - 1) * gap) end
  for index, name in ipairs(tools.bottom) do put(name, height - (#tools.bottom - index) * gap - (gap - 1)) end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, mark in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(buf, ns, mark.row - 1, 0, { end_col = mark.len, hl_group = mark.hl })
    if mark.badge and gap == 2 and mark.row < height then
      vim.api.nvim_buf_set_extmark(buf, ns, mark.row, 0, {
        virt_text = { { mark.badge, mark.badge == "!" and "IdeBarStop" or "IdeAccent" } }, virt_text_win_col = names and 1 or (#mark.badge > 1 and 1 or 1),
      })
    end
  end
end

local function wanted()
  if not M.enabled or vim.api.nvim_get_current_tabpage() ~= vim.api.nvim_list_tabpages()[1] then return false end
  for _, other in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(other)].filetype == "snacks_dashboard" then return false end
  end
  return true
end

function M.hide()
  if valid() then vim.api.nvim_win_close(win, true) end
  win = nil
end

-- Crea la striscia se manca e la riporta al bordo sinistro, a tutta altezza.
function M.fix()
  if not wanted() then
    if valid() and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then M.hide() end
    return
  end
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype, vim.bo[buf].bufhidden, vim.bo[buf].modifiable = "ide_stripe", "hide", false
  end
  if not valid() then
    win = vim.api.nvim_open_win(buf, false, { split = "left", win = -1, width = width(), style = "minimal", noautocmd = true })
  end
  local full = vim.o.lines - vim.o.cmdheight - 2
  local position = vim.api.nvim_win_get_position(win)
  if position[2] ~= 0 or vim.api.nvim_win_get_height(win) < full - 1 then
    vim.api.nvim_win_set_config(win, { split = "left", win = -1, width = width() })
  end
  for name, value in pairs({ winfixwidth = true, winfixbuf = true, wrap = false, cursorline = false, statuscolumn = "", signcolumn = "no", winhighlight = "Normal:IdeStripe,NormalNC:IdeStripe,EndOfBuffer:IdeStripe,WinBar:IdeStripe,WinBarNC:IdeStripe" }) do
    if vim.wo[win][name] ~= value then vim.wo[win][name] = value end
  end
  if vim.api.nvim_win_get_width(win) ~= width() then vim.api.nvim_win_set_width(win, width()) end
  M.draw()
end

-- Strumento sotto il mouse.
-- Neovim assegna alla finestra anche i clic sulla barra in alto: quelli non contano.
function M.over(pos) return valid() and pos.winid == win and pos.screenrow > 1 and pos.screenrow <= vim.api.nvim_win_get_height(win) + 1 end
function M.at(pos)
  if M.over(pos) then return rows[pos.winrow - 1] end
end

function M.click()
  local name = M.at(vim.fn.getmousepos())
  if name then vim.schedule(function() tools.toggle(name) end) end
end

function M.setup()
  M.enabled = true
  require("ide.hover").zone("stripe", function(pos)
    local name = M.at(pos)
    if not name then return end
    return { id = name, tip = tools.list[name].label, key = tools.list[name].key, row = pos.screenrow - 1, col = width() + 1 }
  end, M.draw)
end

return M
