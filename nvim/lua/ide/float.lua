-- Base comune di menu, finestre di dialogo e impostazioni.
local M = {}
local guicursor

-- Nei menu conta la riga evidenziata: il cursore a blocco sparisce finché sono aperti.
function M.hide_cursor()
  if guicursor then return end
  guicursor = vim.o.guicursor
  vim.o.guicursor = "a:block-IdeNoCursor"
  M.modal = true
  vim.o.mousemoveevent = true
end

function M.show_cursor()
  if not guicursor then return end
  vim.o.guicursor = guicursor
  M.modal = false
  vim.o.mousemoveevent = false
  guicursor = nil
end

-- opts: row, col, width, height, filetype, enter, focusable
function M.open(lines, opts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden, vim.bo[buf].filetype, vim.bo[buf].modifiable = "wipe", opts.filetype, false
  local win = vim.api.nvim_open_win(buf, opts.enter ~= false, {
    relative = "editor", row = opts.row, col = opts.col, width = opts.width, height = opts.height,
    style = "minimal", border = "none", zindex = opts.zindex or 250, noautocmd = true, focusable = opts.focusable ~= false,
  })
  vim.wo[win].winhighlight = "Normal:IdeMenu,NormalFloat:IdeMenu,CursorLine:IdeMenuSel,EndOfBuffer:IdeMenu"
  vim.wo[win].winblend, vim.wo[win].wrap, vim.wo[win].winbar = 0, false, ""
  return win, buf
end

function M.map(buf, keys, fn)
  for _, key in ipairs(type(keys) == "table" and keys or { keys }) do
    vim.keymap.set("n", key, fn, { buffer = buf, nowait = true, silent = true })
  end
end

-- Riga e colonna (da 1) sotto il mouse, se il mouse è sopra `win`.
function M.mouse(win)
  local pos = vim.fn.getmousepos()
  if pos.winid == win then return pos.line, pos.wincol, pos end
  return nil, nil, pos
end

-- Spezza il testo in righe lunghe al massimo `width`.
function M.wrap(text, width)
  local lines = {}
  for _, paragraph in ipairs(vim.split(text, "\n", { plain = true })) do
    local line = ""
    for word in paragraph:gmatch("%S+") do
      if line ~= "" and vim.api.nvim_strwidth(line .. " " .. word) > width then
        lines[#lines + 1], line = line, word
      else
        line = line == "" and word or line .. " " .. word
      end
    end
    lines[#lines + 1] = line
  end
  return lines
end

return M
