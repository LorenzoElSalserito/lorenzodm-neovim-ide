-- Pannello Commit: file con la spunta, messaggio, pulsanti Commit e Commit and Push.
local M = {}
local float = require("ide.float")
local git = require("ide.git")
local ns = vim.api.nvim_create_namespace("ide_commit")
local list, message, list_win, message_win
local checked, rows, amend = {}, {}, false
local diff = {}

local BOX = { on = "\u{f0132}", off = "\u{f0131}", some = "\u{f0375}" }
local colors = { modified = "IdeModified", renamed = "IdeModified", added = "IdeAdded", untracked = "IdeUntracked", deleted = "IdeDeleted", conflict = "IdeBreakpoint" }

local function open(win) return win and vim.api.nvim_win_is_valid(win) end
local function groups()
  local changes, new = {}, {}
  for _, file in ipairs(git.info.files) do table.insert(file.status == "untracked" and new or changes, file) end
  return { { title = "Changes", files = changes }, { title = "Unversioned Files", files = new } }
end
local function selection() return vim.tbl_filter(function(file) return checked[file.path] end, git.info.files) end

function M.draw()
  if not (list and vim.api.nvim_buf_is_valid(list)) then return end
  local seen = {}
  for _, file in ipairs(git.info.files) do
    seen[file.path] = true
    if checked[file.path] == nil then checked[file.path] = file.status ~= "untracked" end
  end
  for path in pairs(checked) do if not seen[path] then checked[path] = nil end end

  local lines, marks = {}, {}
  rows = {}
  local function add(line, row, ...)
    lines[#lines + 1], rows[#lines + 1] = line, row
    for _, mark in ipairs({ ... }) do marks[#marks + 1] = { #lines - 1, unpack(mark) } end
  end
  if not git.root() then
    add("", nil)
    add("  This project has no Git repository.", nil, { 0, 40, "IdeDim" })
    add("", nil)
    add("  Create Git Repository", { action = git.init }, { 2, 23, "IdeAccent" })
  elseif #git.info.files == 0 then
    add("", nil)
    add("  No changes since the last commit.", nil, { 0, 40, "IdeDim" })
  end
  for _, group in ipairs(groups()) do
    if #group.files > 0 then
      local count = #vim.tbl_filter(function(file) return checked[file.path] end, group.files)
      local box = count == 0 and BOX.off or count == #group.files and BOX.on or BOX.some
      local head = " " .. box .. " " .. group.title
      add(head .. "  " .. #group.files, { group = group }, { 0, #head, "IdeHeading" }, { #head, #head + 8, "IdeDim" })
      for _, file in ipairs(group.files) do
        local name, dir = vim.fs.basename(file.path), vim.fs.dirname(file.path)
        local lead = "   " .. (checked[file.path] and BOX.on or BOX.off) .. " "
        local icon, icon_hl = Snacks.util.icon(name, "file")
        local start = #lead + #icon + 1
        local tail = dir ~= "." and "  " .. dir or ""
        add(lead .. icon .. " " .. name .. tail, { file = file }, { #lead, #lead + #icon, icon_hl }, { start, start + #name, colors[file.status] }, { start + #name, start + #name + #tail, "IdeDim" })
      end
    end
  end
  vim.bo[list].modifiable = true
  vim.api.nvim_buf_set_lines(list, 0, -1, false, lines)
  vim.bo[list].modifiable = false
  vim.api.nvim_buf_clear_namespace(list, ns, 0, -1)
  for _, mark in ipairs(marks) do
    local len = #lines[mark[1] + 1]
    vim.api.nvim_buf_set_extmark(list, ns, mark[1], mark[2], { end_col = math.min(mark[3], len), hl_group = mark[4] })
  end
end

local function placeholder()
  vim.api.nvim_buf_clear_namespace(message, ns, 0, -1)
  if vim.api.nvim_buf_line_count(message) == 1 and vim.api.nvim_buf_get_lines(message, 0, 1, false)[1] == "" then
    local typing = vim.fn.mode() == "i" and vim.api.nvim_get_current_buf() == message
    local hint = not typing and require("ide.state").get("hints") and "  (press i to write)" or ""
    vim.api.nvim_buf_set_extmark(message, ns, 0, 0, { virt_text = { { "Commit Message" .. hint, "IdeDim" } }, virt_text_pos = "overlay" })
  end
end

local function toggle(row)
  if not row then return end
  if row.file then
    checked[row.file.path] = not checked[row.file.path]
  elseif row.group then
    local all = vim.iter(row.group.files):all(function(file) return checked[file.path] end)
    for _, file in ipairs(row.group.files) do checked[file.path] = not all end
  end
  M.draw()
end

-- Confronto affiancato con l'ultimo commit.
function M.close_diff()
  if not diff.buf then return end
  local state = diff
  diff = {}
  if open(state.win) then vim.api.nvim_win_call(state.win, function() vim.cmd.diffoff() end) end
  if vim.api.nvim_buf_is_valid(state.buf) then vim.api.nvim_buf_delete(state.buf, { force = true }) end
end

function M.show_diff(file)
  M.close_diff()
  local tools, root = require("ide.tools"), git.root()
  local win = tools.editor_win()
  if not win or not root then return end
  vim.api.nvim_set_current_win(win)
  if file.status == "deleted" then return vim.notify(file.path .. " was deleted") end
  vim.cmd.edit(vim.fn.fnameescape(root .. "/" .. file.path))
  if file.status == "untracked" or file.status == "added" then return end
  local target = vim.api.nvim_get_current_buf()
  git.git({ "show", "HEAD:" .. (file.from or file.path) }, function(ok, _, _, raw)
    if not ok or not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= target then return end
    local buf = vim.api.nvim_create_buf(false, true)
    local text = vim.split(raw, "\n", { plain = true })
    if text[#text] == "" then table.remove(text) end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
    vim.bo[buf].filetype, vim.bo[buf].modifiable, vim.bo[buf].bufhidden = vim.bo[target].filetype, false, "wipe"
    vim.b[buf].ide_title = "Last commit · " .. vim.fs.basename(file.path)
    local other = vim.api.nvim_open_win(buf, false, { split = "left", win = win })
    diff = { buf = buf, win = win, target = target }
    require("ide.actions").closers[buf] = M.close_diff
    for _, side in ipairs({ other, win }) do vim.api.nvim_win_call(side, function() vim.cmd.diffthis() end) end
    vim.api.nvim_win_call(win, function() vim.cmd("silent! normal! gg]c") end)
    vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = function() vim.schedule(M.close_diff) end })
  end)
end

function M.toggle_amend()
  amend = not amend
  local empty = vim.trim(table.concat(vim.api.nvim_buf_get_lines(message, 0, -1, false), "\n")) == ""
  if amend and empty then
    git.git({ "log", "-1", "--format=%B" }, function(ok, text)
      if not ok then return end
      vim.api.nvim_buf_set_lines(message, 0, -1, false, vim.split(text, "\n"))
      placeholder()
    end)
  end
  vim.cmd("redrawstatus!")
end
function M.amending() return amend end

function M.submit(push)
  if not git.root() then return vim.notify("Create the Git repository first", vim.log.levels.WARN) end
  local text = vim.trim(table.concat(vim.api.nvim_buf_get_lines(message, 0, -1, false), "\n"))
  local files = selection()
  if #files == 0 and not amend then return vim.notify("Select at least one file", vim.log.levels.WARN) end
  if text == "" then
    vim.notify("Write a commit message", vim.log.levels.WARN)
    if open(message_win) then vim.api.nvim_set_current_win(message_win) end
    return
  end
  if vim.fn.mode() == "i" then vim.cmd.stopinsert() end
  git.commit(files, text, { amend = amend }, function()
    amend = false
    vim.api.nvim_buf_set_lines(message, 0, -1, false, {})
    placeholder()
    M.close_diff()
    if push then git.push() end
  end)
end

function M.rollback()
  local row = open(list_win) and vim.api.nvim_get_current_win() == list_win and rows[vim.api.nvim_win_get_cursor(list_win)[1]]
  git.rollback(row and row.file and { row.file } or selection())
end

local function create()
  list = vim.api.nvim_create_buf(false, true)
  vim.bo[list].filetype, vim.bo[list].bufhidden, vim.bo[list].modifiable = "ide_changes", "hide", false
  message = vim.api.nvim_create_buf(false, true)
  vim.bo[message].filetype, vim.bo[message].bufhidden = "ide_message", "hide"
  vim.b[message].completion = false
  local function row() return rows[vim.api.nvim_win_get_cursor(list_win)[1]] end
  local function act()
    local at = row()
    if at and at.file then M.show_diff(at.file) elseif at and at.action then at.action() else toggle(at) end
  end
  float.map(list, "x", function() toggle(row()) end)
  float.map(list, { "<CR>", "o" }, act)
  float.map(list, "r", M.rollback)
  float.map(list, "<LeftRelease>", function()
    local line, column = float.mouse(list_win)
    local at = line and rows[line]
    if not at then return end
    if at.file and column > 6 then M.show_diff(at.file) elseif at.action then at.action() else toggle(at) end
  end)
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertEnter", "InsertLeave" }, { buffer = message, callback = function() vim.schedule(placeholder) end })
end

function M.open()
  if not (list and vim.api.nvim_buf_is_valid(list) and vim.api.nvim_buf_is_valid(message)) then create() end
  if open(list_win) and open(message_win) then return vim.api.nvim_set_current_win(message_win) end
  M.close()
  list_win = vim.api.nvim_open_win(list, false, { split = "left", win = -1, width = 46 })
  message_win = vim.api.nvim_open_win(message, true, { split = "below", win = list_win, height = 10 })
  for _, win in ipairs({ list_win, message_win }) do
    for name, value in pairs({ winfixwidth = true, winfixbuf = true, number = false, relativenumber = false, signcolumn = "no", statuscolumn = "", foldcolumn = "0", spell = false, list = false }) do
      vim.wo[win][0][name] = value
    end
  end
  vim.wo[list_win][0].wrap, vim.wo[list_win][0].cursorline = false, true
  vim.wo[message_win][0].wrap, vim.wo[message_win][0].linebreak, vim.wo[message_win][0].winfixheight = true, true, true
  vim.wo[message_win][0].cursorline, vim.wo[message_win][0].statuscolumn = false, " "
  -- La striscia torna al bordo prima di fissare la larghezza.
  require("ide.stripe").fix()
  vim.api.nvim_win_set_width(list_win, 46)
  M.draw()
  placeholder()
  git.refresh()
end

function M.close()
  M.close_diff()
  for _, win in ipairs({ list_win, message_win }) do
    if open(win) then pcall(vim.api.nvim_win_close, win, true) end
  end
  list_win, message_win = nil, nil
end

-- Chiudere una delle due finestre con :q chiude tutto il pannello.
function M.sync()
  if (list_win or message_win) and open(list_win) ~= open(message_win) then M.close() end
  if diff.buf and open(diff.win) and vim.api.nvim_win_get_buf(diff.win) ~= diff.target then M.close_diff() end
end

git.on_change(function() M.draw() end)

return M
