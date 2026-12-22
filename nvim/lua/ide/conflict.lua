-- Conflitti di merge: sulla riga che apre il conflitto compaiono i pulsanti per tenere la propria versione,
-- quella in arrivo o tutte e due.
local M = {}
local ns = vim.api.nvim_create_namespace("ide_conflict")
local choices = {
  { id = "ours", label = " Accept Yours ", key = "Space g 1" },
  { id = "theirs", label = " Accept Theirs ", key = "Space g 2" },
  { id = "both", label = " Accept Both ", key = "Space g 3" },
}

-- Conflitti nel buffer, righe da 1: { first, base, middle, last }
function M.find(buf)
  local list, current = {}, nil
  for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local mark = line:sub(1, 7)
    if mark == "<<<<<<<" then current = { first = row }
    elseif current and mark == "|||||||" then current.base = row
    elseif current and line == "=======" then current.middle = row
    elseif current and current.middle and mark == ">>>>>>>" then
      current.last = row
      list[#list + 1], current = current, nil
    end
  end
  return list
end

local function start_of(win, line) return vim.fn.strdisplaywidth(line) + 2 end

function M.mark(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local list = M.find(buf)
  -- Con i segni del conflitto nel testo gli errori di sintassi non dicono nulla di utile.
  local before = vim.b[buf].ide_conflicts or 0
  if (#list > 0) ~= (before > 0) then vim.diagnostic.enable(#list == 0, { bufnr = buf }) end
  vim.b[buf].ide_conflicts = #list
  for _, item in ipairs(list) do
    local function paint(from, to, group)
      if to >= from then vim.api.nvim_buf_set_extmark(buf, ns, from - 1, 0, { end_row = to, hl_group = group, hl_eol = true, priority = 50 }) end
    end
    paint(item.first, (item.base or item.middle) - 1, "IdeConflictOurs")
    if item.base then paint(item.base, item.middle - 1, "IdeConflictBase") end
    paint(item.middle + 1, item.last, "IdeConflictTheirs")
    local text = {}
    for _, choice in ipairs(choices) do
      text[#text + 1] = { choice.label, choice.id == "ours" and "IdePrimary" or "IdeButton" }
      text[#text + 1] = { " " }
    end
    vim.api.nvim_buf_set_extmark(buf, ns, item.first - 1, 0, { virt_text = text, virt_text_win_col = start_of(nil, vim.api.nvim_buf_get_lines(buf, item.first - 1, item.first, false)[1]) })
  end
end

-- which: "ours", "theirs" o "both". row: una riga del conflitto, da 1.
function M.accept(which, row)
  local buf = vim.api.nvim_get_current_buf()
  row = row or vim.api.nvim_win_get_cursor(0)[1]
  for _, item in ipairs(M.find(buf)) do
    if row >= item.first and row <= item.last then
      local ours = vim.api.nvim_buf_get_lines(buf, item.first, (item.base or item.middle) - 1, false)
      local theirs = vim.api.nvim_buf_get_lines(buf, item.middle, item.last - 1, false)
      local text = which == "ours" and ours or which == "theirs" and theirs or vim.list_extend(ours, theirs)
      vim.api.nvim_buf_set_lines(buf, item.first - 1, item.last, false, text)
      M.mark(buf)
      local left = vim.b[buf].ide_conflicts
      if left == 0 then
        vim.cmd("silent update")
        return vim.notify("No conflicts left in this file. When all files are done, commit the merge.")
      end
      vim.notify(("%d conflict%s left in this file"):format(left, left == 1 and "" or "s"))
      return M.jump(1)
    end
  end
  vim.notify("The cursor is not inside a conflict. ] x goes to the next one.")
end

function M.jump(step)
  local row, list = vim.api.nvim_win_get_cursor(0)[1], M.find(0)
  if #list == 0 then return vim.notify("No conflicts in this file") end
  local target
  for _, item in ipairs(list) do
    if step > 0 and item.first > row and not target then target = item end
    if step < 0 and item.first < row then target = item end
  end
  target = target or (step > 0 and list[1] or list[#list])
  vim.api.nvim_win_set_cursor(0, { target.first, 0 })
  vim.cmd("normal! zz")
end

-- File in conflitto nel repository.
M.list = function()
  return require("ide.git").need_root(function()
    local git, items = require("ide.git"), {}
    for _, file in ipairs(git.info.files) do
      if file.status == "conflict" then items[#items + 1] = { file.path, "", function()
        require("ide.actions").edit(git.root() .. "/" .. file.path)
        vim.schedule(function() if vim.b.ide_conflicts and vim.b.ide_conflicts > 0 then M.jump(1) end end)
      end } end
    end
    if #items == 0 then return vim.notify("No merge conflicts in this project") end
    table.insert(items, 1, { header = "Files with Conflicts" })
    if vim.uv.fs_stat(git.root() .. "/.git/MERGE_HEAD") then vim.list_extend(items, { false, { "Cancel the Merge…", "", git.abort_merge } }) end
    require("ide.popup").open(items, { name = "conflicts", row = 2, col = require("ide.menu").columns.Git or 4 })
  end)()
end

-- Pulsante sotto il mouse.
function M.at(pos)
  if pos.winid == 0 or pos.line == 0 or not vim.api.nvim_win_is_valid(pos.winid) then return end
  local buf = vim.api.nvim_win_get_buf(pos.winid)
  if (vim.b[buf].ide_conflicts or 0) == 0 then return end
  local line = vim.api.nvim_buf_get_lines(buf, pos.line - 1, pos.line, false)[1] or ""
  if line:sub(1, 7) ~= "<<<<<<<" then return end
  local column = pos.wincol - vim.fn.getwininfo(pos.winid)[1].textoff - 1 - start_of(pos.winid, line)
  for _, choice in ipairs(choices) do
    if column >= 0 and column < #choice.label then
      return function()
        vim.api.nvim_set_current_win(pos.winid)
        M.accept(choice.id, pos.line)
      end
    end
    column = column - #choice.label - 1
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("ide_conflict", { clear = true })
  local timer = assert(vim.uv.new_timer())
  vim.api.nvim_create_autocmd({ "BufReadPost", "FileChangedShellPost", "BufWritePost" }, { group = group, callback = function(event) vim.schedule(function() M.mark(event.buf) end) end })
  vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, { group = group, callback = function(event)
    if vim.b[event.buf].ide_conflicts and vim.b[event.buf].ide_conflicts > 0 then timer:start(150, 0, vim.schedule_wrap(function() M.mark(event.buf) end)) end
  end })
  local function map(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { desc = desc, silent = true }) end
  for _, choice in ipairs(choices) do
    map("<leader>g" .. choice.key:sub(-1), function() M.accept(choice.id) end, vim.trim(choice.label))
  end
  map("]x", function() M.jump(1) end, "Next Conflict")
  map("[x", function() M.jump(-1) end, "Previous Conflict")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do if vim.api.nvim_buf_is_loaded(buf) then M.mark(buf) end end
end

return M
