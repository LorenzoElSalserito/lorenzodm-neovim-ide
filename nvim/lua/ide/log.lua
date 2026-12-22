-- Cronologia dei commit nel pannello Git. Invio o clic mostra il commit nell'editor.
local M = {}
local float = require("ide.float")
local ns = vim.api.nvim_create_namespace("ide_log")
local hashes = {}

local function show(hash)
  local git, win = require("ide.git"), require("ide.tools").editor_win()
  if not hash or not win then return end
  git.git({ "show", "--stat", "--patch", "--format=commit %H%nAuthor: %an%nDate:   %ad%n%n%w(0,4,4)%B", hash }, function(ok, _, _, raw)
    if not ok or not vim.api.nvim_win_is_valid(win) then return end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(raw, "\n", { plain = true }))
    vim.bo[buf].modifiable, vim.bo[buf].bufhidden, vim.bo[buf].filetype = false, "wipe", "git"
    vim.b[buf].ide_title = "Commit " .. hash
    local back = vim.api.nvim_win_get_buf(win)
    if vim.b[back].ide_title then back = vim.b[back].ide_back or back end
    vim.b[buf].ide_back = back
    require("ide.actions").closers[buf] = function()
      if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_set_buf(win, vim.api.nvim_buf_is_valid(back) and back or vim.api.nvim_create_buf(true, false)) end
    end
    vim.api.nvim_win_set_buf(win, buf)
    vim.api.nvim_set_current_win(win)
  end)
end

function M.refresh(buf)
  local git = require("ide.git")
  local function write(lines, marks)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, mark in ipairs(marks or {}) do vim.api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] }) end
  end
  float.map(buf, { "<CR>", "o" }, function() show(hashes[vim.fn.line(".")]) end)
  float.map(buf, "<LeftRelease>", function() show(hashes[vim.fn.getmousepos().line]) end)
  if not git.root() then return write({ "", "  This project has no Git repository." }) end
  git.git({ "log", "--max-count=300", "--format=%h%x1f%s%x1f%an%x1f%ar%x1f%D" }, function(ok, out)
    hashes = {}
    if not ok or out == "" then return write({ "", "  No commits yet." }) end
    local lines, marks = {}, {}
    for line in out:gmatch("[^\n]+") do
      local hash, subject, author, date, refs = unpack(vim.split(line, "\31", { plain = true }))
      local row, text = #lines, "  ● "
      marks[#marks + 1] = { row, 2, #text, "IdeAccent" }
      refs = (refs or ""):gsub("HEAD %-> ", ""):gsub("tag: ", "")
      if refs ~= "" then
        marks[#marks + 1] = { row, #text, #text + #refs, "IdeAdded" }
        text = text .. refs .. "  "
      end
      text = text .. subject
      local from = #text
      text = text .. "   " .. author .. ", " .. date .. "  " .. hash
      marks[#marks + 1] = { row, from, #text, "IdeDim" }
      lines[#lines + 1], hashes[#lines + 1] = text, hash
    end
    write(lines, marks)
  end)
end

return M
