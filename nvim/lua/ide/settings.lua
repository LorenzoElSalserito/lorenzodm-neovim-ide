-- Finestra delle impostazioni. Ogni scelta vale subito e resta salvata.
local M = {}
local float = require("ide.float")
local state = require("ide.state")
local ns = vim.api.nvim_create_namespace("ide_settings")
local current

local function each_editor(fn)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if require("ide.tools").is_editor(win) and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "" then fn(win) end
  end
end

local apply = {
  theme = function(value) if vim.o.background ~= value then vim.o.background = value end end,
  zoom = function(value) if vim.g.neovide then vim.g.neovide_scale_factor = value end vim.cmd("redrawstatus!") end,
  font_size = function(value) if vim.g.neovide then vim.o.guifont = "JetBrainsMono Nerd Font:h" .. value end end,
  menu = function() vim.cmd.redrawtabline() end,
  tool_names = function() require("ide.stripe").fix() end,
  hints = function() require("ide.empty").refresh() vim.cmd("redrawstatus!") end,
  animations = function(value)
    vim.g.snacks_animate = value
    vim.g.neovide_cursor_animation_length = value and 0.06 or 0
    vim.g.neovide_scroll_animation_length = value and 0.15 or 0
    vim.g.neovide_position_animation_length = 0
  end,
  relative_numbers = function(value)
    vim.go.relativenumber = value
    each_editor(function(win) vim.wo[win].relativenumber = value and vim.wo[win].number end)
  end,
  wrap = function(value)
    vim.go.wrap = value
    each_editor(function(win) vim.wo[win].wrap = value end)
  end,
  inlay_hints = function(value) vim.lsp.inlay_hint.enable(value) end,
  sticky = function(value) require("treesitter-context")[value and "enable" or "disable"]() end,
  margin = function() vim.cmd("redraw!") end,
  whitespace = function(value)
    vim.o.list = true
    vim.opt.listchars = value and { tab = "→ ", space = "·", trail = "·", nbsp = "+" } or { tab = "  ", trail = " ", nbsp = "+" }
  end,
  scrollbar = function(value) vim.cmd(value and "SatelliteEnable" or "SatelliteDisable") end,
  markdown = function() vim.schedule(function() require("ide.markdown").sync() end) end,
  format_on_save = function(value) vim.g.autoformat = value end,
}

function M.set(key, value)
  state.set(key, value)
  if apply[key] then apply[key](value) end
end

function M.zoom(delta)
  local value = delta == 0 and 1 or state.get("zoom") + delta
  M.set("zoom", math.floor(math.max(0.5, math.min(3, value)) * 100 + 0.5) / 100)
end

function M.zoom_menu()
  local items = {}
  for _, percent in ipairs({ 200, 175, 150, 125, 110, 100, 90, 75 }) do
    items[#items + 1] = { percent .. "%", "", function() M.set("zoom", percent / 100) end, check = math.abs(state.get("zoom") * 100 - percent) < 1 }
  end
  vim.list_extend(items, { false, { "Zoom In", "Ctrl+=", function() M.zoom(0.1) end, check = false }, { "Zoom Out", "Ctrl+-", function() M.zoom(-0.1) end, check = false } })
  return items
end

local function link(label, key, action) return { label = label, key = key, link = action } end
local rows = {
  { section = "Appearance" },
  { label = "Theme", id = "theme", key = "Space u b", values = { "dark", "light" }, names = { dark = "Dark", light = "Light" } },
  { label = "Zoom", id = "zoom", key = "Ctrl+=  Ctrl+-", step = function(delta) M.zoom(delta * 0.1) end, show = function(value) return ("%d%%"):format(value * 100 + 0.5) end },
  { label = "Font size", id = "font_size", step = function(delta) M.set("font_size", math.max(8, math.min(32, state.get("font_size") + delta))) end, show = tostring },
  { label = "Main menu", id = "menu", values = { "toolbar", "button" }, names = { toolbar = "In the toolbar", button = "Behind the ≡ button" } },
  { label = "Tool window names", id = "tool_names" },
  { label = "Animations", id = "animations" },
  { label = "Open maximized", id = "maximized" },
  { section = "Editor" },
  { label = "Relative line numbers", id = "relative_numbers", key = "Space u L" },
  { label = "Keep the start of the block in view", id = "sticky", key = "Space u t" },
  { label = "Line at 120 columns", id = "margin" },
  { label = "Show spaces and tabs", id = "whitespace" },
  { label = "Scroll bar with errors and changes", id = "scrollbar" },
  { label = "Wrap long lines", id = "wrap", key = "Space u w" },
  { label = "Type hints in the code", id = "inlay_hints", key = "Space u h" },
  { label = "Reformat when saving", id = "format_on_save", key = "Space u f" },
  { label = "Save automatically when leaving a file", id = "autosave" },
  { label = "Open files with a single click", id = "single_click" },
  { label = "Markdown files", id = "markdown", key = "Space m m", values = { "editor", "split", "preview" }, names = { editor = "Editor", split = "Editor and preview", preview = "Preview" } },
  { section = "System" },
  { label = "Reopen the last project at startup", id = "reopen" },
  { label = "Show keyboard hints", id = "hints" },
  link("GitHub account…", "", function() require("ide.github").manage() end),
  link("Language packs…", ":LazyExtras", function() vim.cmd("LazyExtras") end),
  link("Configuration files…", "Space f c", function() Snacks.picker.files({ cwd = vim.fn.stdpath("config"), title = "Configuration" }) end),
}

function M.close()
  if not current then return end
  local state_ = current
  current = nil
  float.show_cursor()
  if vim.api.nvim_win_is_valid(state_.win) then vim.api.nvim_win_close(state_.win, true) end
  if vim.api.nvim_win_is_valid(state_.origin) then vim.api.nvim_set_current_win(state_.origin) end
end

M.rows = rows

-- start: riga da selezionare
function M.open(start)
  require("ide.popup").close()
  M.close()
  local width = math.min(78, vim.o.columns - 2)
  local origin = vim.api.nvim_get_current_win()
  local height = math.min(#rows + 4, vim.o.lines - 3)
  local win, buf = float.open({ "" }, {
    row = math.max(1, math.floor((vim.o.lines - height) / 2) - 1), col = math.floor((vim.o.columns - width) / 2), width = width, height = height, filetype = "ide_settings",
  })
  current = { win = win, origin = origin }
  vim.wo[win].cursorline = true
  local first, last = 4, #rows + 3
  local close_from = width - 5

  local function value_of(row)
    local value = state.get(row.id)
    if row.values then return "‹ " .. row.names[value] .. " ›" end
    if row.step then return "‹ " .. row.show(value) .. " ›" end
    return value and "\u{f0521} On " or "\u{f0522} Off"
  end
  local function draw()
    local lines, marks = { "", "   Settings" .. (" "):rep(width - 16) .. "\u{ea76}  ", "" }, { { 1, 0, 11, "IdeHeading" } }
    for _, row in ipairs(rows) do
      local line
      if row.section then
        line = "   " .. row.section
        marks[#marks + 1] = { #lines, 0, #line, "IdeAccent" }
      else
        local value = row.link and "\u{eab6}" or value_of(row)
        local key = row.key and row.key ~= "" and state.get("hints") and row.key .. "   " or ""
        line = "     " .. row.label
        local pad = width - 3 - vim.api.nvim_strwidth(line .. key .. value)
        local from = #line + pad
        line = line .. (" "):rep(pad) .. key .. value
        marks[#marks + 1] = { #lines, from, from + #key, "IdeDim" }
        marks[#marks + 1] = { #lines, from + #key, #line, (row.link or (not row.values and not row.step and not state.get(row.id))) and "IdeDim" or "IdeAccent" }
      end
      lines[#lines + 1] = line
    end
    lines[#lines + 1] = ""
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, mark in ipairs(marks) do vim.api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] }) end
  end
  local function row_at(line) return line and rows[line - 3] end
  local function step(delta)
    local line = vim.api.nvim_win_get_cursor(win)[1]
    repeat
      line = line + delta
      if line > last then line = first elseif line < first then line = last end
    until not row_at(line).section
    vim.api.nvim_win_set_cursor(win, { line, 0 })
  end
  local function change(delta)
    local row = row_at(vim.api.nvim_win_get_cursor(win)[1])
    if not row or row.section then return end
    if row.link then M.close() return vim.schedule(row.link) end
    if row.step then
      row.step(delta)
    elseif row.values then
      M.set(row.id, row.values[(vim.fn.index(row.values, state.get(row.id)) + delta) % #row.values + 1])
    else
      M.set(row.id, not state.get(row.id))
    end
    if current and vim.api.nvim_buf_is_valid(buf) then draw() end
  end
  draw()
  vim.api.nvim_win_set_cursor(win, { start and start + 3 or first + 1, 0 })
  float.hide_cursor()
  float.map(buf, { "<Esc>", "q", "<C-c>" }, M.close)
  float.map(buf, { "<Down>", "j", "<Tab>" }, function() step(1) end)
  float.map(buf, { "<Up>", "k", "<S-Tab>" }, function() step(-1) end)
  float.map(buf, { "<CR>", "<Space>", "<Right>", "l" }, function() change(1) end)
  float.map(buf, { "<Left>", "h" }, function() change(-1) end)
  float.map(buf, "<MouseMove>", function()
    local line = float.mouse(win)
    local row = row_at(line)
    if row and not row.section then vim.api.nvim_win_set_cursor(win, { line, 0 }) end
  end)
  float.map(buf, { "<LeftMouse>", "<LeftDrag>", "<2-LeftMouse>" }, function() if not float.mouse(win) then M.close() end end)
  float.map(buf, "<LeftRelease>", function()
    local line, column = float.mouse(win)
    if line == 2 and column >= close_from then return M.close() end
    local row = row_at(line)
    if not row or row.section then return end
    vim.api.nvim_win_set_cursor(win, { line, 0 })
    -- Sulla freccia ‹ torna al valore precedente.
    local value = not row.link and value_of(row) or ""
    local from = width - 3 - vim.api.nvim_strwidth(value)
    change((row.step or row.values) and column > from - 1 and column <= from + 3 and -1 or 1)
  end)
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = function()
    vim.schedule(function() if current and current.win == win then M.close() end end)
  end })
end

-- Applica all'avvio le scelte salvate.
function M.setup()
  for _, key in ipairs({ "zoom", "font_size", "animations", "relative_numbers", "wrap", "inlay_hints", "format_on_save", "sticky", "whitespace", "scrollbar" }) do pcall(apply[key], state.get(key)) end
  local group = vim.api.nvim_create_augroup("ide_settings", { clear = true })
  vim.api.nvim_create_autocmd("OptionSet", { group = group, pattern = "background", callback = function()
    if state.get("theme") ~= vim.o.background then state.set("theme", vim.o.background) end
  end })
  vim.api.nvim_create_autocmd({ "BufLeave", "FocusLost" }, { group = group, callback = function(ev)
    if state.get("autosave") and vim.bo[ev.buf].modified and vim.bo[ev.buf].buftype == "" and vim.api.nvim_buf_get_name(ev.buf) ~= "" then
      -- Il salvataggio automatico non riordina il codice: quello avviene solo salvando a mano.
      local before = vim.b[ev.buf].autoformat
      vim.b[ev.buf].autoformat = false
      vim.api.nvim_buf_call(ev.buf, function() vim.cmd("silent! update") end)
      vim.b[ev.buf].autoformat = before
    end
  end })
  for lhs, delta in pairs({ ["<C-=>"] = 0.1, ["<C-+>"] = 0.1, ["<C-->"] = -0.1, ["<C-0>"] = 0, ["<C-ScrollWheelUp>"] = 0.1, ["<C-ScrollWheelDown>"] = -0.1 }) do
    vim.keymap.set({ "n", "i", "x", "t" }, lhs, function() M.zoom(delta) end, { desc = "Zoom" })
  end
end

return M
