-- Suggerimenti al centro dell'editor quando nessun file è aperto. Rispondono al clic.
local M = {}
local ns = vim.api.nvim_create_namespace("ide_empty")
local entries = {
  { "Search Everywhere", "Space Space", "search" },
  { "Go to File", "Space f f", "find_file" },
  { "Recent Files", "Space f r", "recent_files" },
  { "Find in Files", "Space /", "find_text" },
  { "New File", "Space f n", "new_file" },
  { "All Shortcuts", "Space s k", "shortcuts" },
}

local function blank(win)
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.api.nvim_win_get_config(win).relative == "" and vim.bo[buf].buftype == "" and vim.bo[buf].filetype == ""
    and vim.api.nvim_buf_get_name(buf) == "" and not vim.bo[buf].modified
    and vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

local first = {} -- finestra -> riga dello schermo della prima voce
local bare = {} -- finestre a cui ho tolto i numeri di riga

function M.refresh()
  local wanted = require("ide.project").current ~= nil and vim.fn.mode() ~= "i"
  first = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if wanted and blank(win) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
      vim.wo[win].number, vim.wo[win].relativenumber, vim.wo[win].cursorline = false, false, false
      local width, height = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win)
      local top = math.max(1, math.floor((height - #entries * 2) / 2) - 1)
      -- In una finestra stretta la colonna dei tasti si avvicina, così non viene tagliata.
      local column = math.max(18, math.min(22, width - vim.fn.getwininfo(win)[1].textoff - 11))
      local lines = {}
      for _ = 1, top do lines[#lines + 1] = { { "" } } end
      first[win] = #lines + 1
      for _, entry in ipairs(entries) do
        local left = (" "):rep(math.max(0, math.floor((width - 36) / 2)))
        lines[#lines + 1] = { { left .. entry[1] .. (" "):rep(column - #entry[1]), "IdeDim" }, { entry[2], "IdeAccent" } }
        lines[#lines + 1] = { { "" } }
      end
      vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_lines = lines })
      bare[win] = true
    elseif bare[win] then
      bare[win] = nil
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
      if vim.bo[buf].buftype == "" then vim.wo[win].number, vim.wo[win].relativenumber, vim.wo[win].cursorline = true, vim.go.relativenumber, true end
    end
  end
end

-- Azione della voce sotto il mouse.
function M.at(pos)
  local start = first[pos.winid]
  if not start or not vim.api.nvim_win_is_valid(pos.winid) or not blank(pos.winid) then return end
  local offset = pos.winrow - 2 - start
  local entry = offset >= 0 and offset % 2 == 0 and entries[offset / 2 + 1]
  local left = math.floor((vim.api.nvim_win_get_width(pos.winid) - 36) / 2)
  if entry and pos.wincol > left and pos.wincol <= left + 36 then return require("ide.actions")[entry[3]] end
end

return M
