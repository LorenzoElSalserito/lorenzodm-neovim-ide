-- Anteprima dei file Markdown, come in IntelliJ: solo editor, editor e anteprima affiancati, solo anteprima.
-- I tre pulsanti stanno in alto a destra sopra il testo. L'impaginazione è in ide/markdown_render.lua.
--   split    l'anteprima è una finestra a destra e segue il cursore dell'editor
--   preview  l'anteprima copre l'editor, che resta aperto sotto con il suo file
local M = {}
local state = require("ide.state")
local ns = vim.api.nvim_create_namespace("ide_markdown")
local group = vim.api.nvim_create_augroup("ide_markdown", { clear = true })
local view -- { mode, host, source, win, buf, page }
local timer

M.modes = { "editor", "split", "preview" }

local function valid(win) return win and vim.api.nvim_win_is_valid(win) end
function M.is_markdown(buf)
  return vim.bo[buf].buftype == "" and (vim.bo[buf].filetype == "markdown" or vim.bo[buf].filetype == "markdown.mdx")
end
function M.mode() return state.get("markdown") end
-- Finestra dell'editor a cui appartiene l'anteprima `win`.
function M.host(win) return view and view.win == win and valid(view.host) and view.host or nil end
function M.is_open() return view ~= nil end

local function close_view()
  if not view then return end
  local old = view
  view = nil
  vim.api.nvim_clear_autocmds({ group = group })
  if valid(old.win) then
    local focused = vim.api.nvim_get_current_win() == old.win
    pcall(vim.api.nvim_win_close, old.win, true)
    if focused and valid(old.host) then vim.api.nvim_set_current_win(old.host) end
  end
end
M.close = close_view

-- Riga dell'anteprima che corrisponde alla riga `line` del sorgente, e viceversa.
local function to_page(line)
  local rows, low, high = view.page.rows, 1, #view.page.rows
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if rows[middle] <= line then low = middle else high = middle - 1 end
  end
  while low > 1 and rows[low - 1] == rows[low] do low = low - 1 end
  return low
end
local function to_source(row) return view.page.rows[math.max(1, math.min(row, #view.page.rows))] or 1 end

-- Tiene la riga del cursore alla stessa altezza nelle due finestre.
local function align()
  if not view or not valid(view.win) or not valid(view.host) or not view.page then return end
  local cursor = vim.api.nvim_win_get_cursor(view.host)[1]
  local height = vim.api.nvim_win_get_height(view.win)
  local offset = vim.api.nvim_win_call(view.host, vim.fn.winline)
  local row = to_page(cursor)
  local top = math.max(1, math.min(row - offset + 1, #view.page.lines - height + 2))
  vim.api.nvim_win_call(view.win, function() vim.fn.winrestview({ topline = top, lnum = math.max(top, math.min(row, top + height - 1)), col = #(view.page.lines[row] or ""):match("^ *"), leftcol = 0 }) end)
end

local function draw()
  if not view or not valid(view.win) or not vim.api.nvim_buf_is_valid(view.source) then return end
  local width = vim.api.nvim_win_get_width(view.win)
  local tick = vim.api.nvim_buf_get_changedtick(view.source)
  if view.tick == tick and view.width == width then return end
  view.tick, view.width = tick, width
  local lines = vim.api.nvim_buf_get_lines(view.source, 0, -1, false)
  local ok, page = pcall(require("ide.markdown_render").render, lines, width)
  if not ok then
    page = { lines = lines, marks = {}, links = {}, copy = {}, anchors = {}, rows = {} }
    for index = 1, #lines do page.rows[index] = index end
  end
  view.page = page
  local top = vim.api.nvim_win_call(view.win, vim.fn.winsaveview)
  vim.bo[view.buf].modifiable = true
  vim.api.nvim_buf_set_lines(view.buf, 0, -1, false, page.lines)
  vim.bo[view.buf].modifiable, vim.bo[view.buf].modified = false, false
  vim.api.nvim_buf_clear_namespace(view.buf, ns, 0, -1)
  for index, mark in ipairs(page.marks) do
    vim.api.nvim_buf_set_extmark(view.buf, ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4], priority = 1000 + math.floor(index / #page.marks * 1000), hl_mode = "combine" })
  end
  vim.api.nvim_win_call(view.win, function() vim.fn.winrestview(top) end)
end

local function redraw_soon()
  timer = timer or assert(vim.uv.new_timer())
  timer:start(80, 0, vim.schedule_wrap(function()
    draw()
    if view and view.mode == "split" then align() end
  end))
end

-- Elemento (link o pulsante Copy) nella posizione data, da 1.
local function item_at(list, row, column)
  for _, item in ipairs(list) do
    if item[1] == row - 1 and column > item[2] and column <= item[3] then return item end
  end
end

function M.follow(url)
  if url:find("^#") then
    local row = view and view.page.anchors[vim.fn.tolower(vim.uri_decode(url:sub(2)))]
    if not row then return vim.notify("This page has no section " .. url) end
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(view.win, { row, 0 })
    return vim.api.nvim_win_call(view.win, function() vim.cmd("normal! zt") end)
  end
  if url:find("^%a[%w+.-]+:") and not url:find("^%a:[/\\]") then return vim.ui.open(url) end
  local path, anchor = vim.uri_decode(url):match("^([^#?]*)[^#]*#?(.*)$")
  local root = path:sub(1, 1) == "/" and vim.fn.getcwd() or vim.fs.dirname(vim.api.nvim_buf_get_name(view.source))
  path = vim.fs.normalize(vim.fs.joinpath(root, path))
  local info = vim.uv.fs_stat(path)
  if not info then return vim.notify(vim.fn.fnamemodify(path, ":~:.") .. " does not exist", vim.log.levels.WARN) end
  if info.type == "directory" or path:lower():find("%.png$") or path:lower():find("%.jpe?g$") or path:lower():find("%.gif$") or path:lower():find("%.svg$") or path:lower():find("%.webp$") or path:lower():find("%.pdf$") then
    return vim.ui.open(path)
  end
  vim.api.nvim_set_current_win(view.host)
  vim.cmd("normal! m'")
  vim.cmd.edit(vim.fn.fnameescape(path))
  if anchor ~= "" then vim.defer_fn(function() if view and view.page.anchors[anchor] then M.follow("#" .. anchor) end end, 200) end
end

local function activate(row, column)
  local copy = item_at(view.page.copy[row - 1] and { { row - 1, view.page.copy[row - 1][1], view.page.copy[row - 1][2] } } or {}, row, column)
  if copy then
    vim.fn.setreg("+", view.page.copy[row - 1][3])
    vim.notify("Code copied")
    return true
  end
  local link = item_at(view.page.links, row, column)
  if link then
    M.follow(link[4])
    return true
  end
end

local function next_link(step)
  local cursor, links = vim.api.nvim_win_get_cursor(view.win), view.page.links
  local best
  for index = step > 0 and 1 or #links, step > 0 and #links or 1, step do
    local link = links[index]
    local delta = (link[1] + 1 - cursor[1]) * 1000 + link[2] - cursor[2]
    if delta * step > 0 then best = link break end
  end
  if best then vim.api.nvim_win_set_cursor(view.win, { best[1] + 1, best[2] }) end
end

-- Passa all'editor nello stesso punto della pagina.
local function edit(insert)
  local line = view.mode == "preview" and to_source(vim.api.nvim_win_get_cursor(view.win)[1])
  local host = view.host
  if view.mode == "preview" then M.set("editor") else vim.api.nvim_set_current_win(host) end
  if line and valid(host) then
    vim.api.nvim_win_set_cursor(host, { math.min(line, vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(host))), 0 })
    vim.api.nvim_win_call(host, function() vim.cmd("normal! zz") end)
  end
  if insert then vim.cmd.startinsert() end
end

local function maps(buf)
  local function map(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true, desc = desc }) end
  for _, key in ipairs({ "i", "a", "I", "A", "o", "O" }) do map(key, function() edit(true) end, "Edit") end
  map("q", function() if view.mode == "preview" then edit(false) else M.set("editor") end end, "Close Preview")
  for _, key in ipairs({ "<CR>", "gx", "gd" }) do
    map(key, function()
      local cursor = vim.api.nvim_win_get_cursor(0)
      activate(cursor[1], cursor[2] + 1)
    end, "Open Link")
  end
  map("<Tab>", function() next_link(1) end, "Next Link")
  map("<S-Tab>", function() next_link(-1) end, "Previous Link")
  map("<LeftRelease>", function()
    local pos = vim.fn.getmousepos()
    if view and pos.winid == view.win and pos.line > 0 and vim.fn.mode() == "n" then activate(pos.line, pos.column) end
  end, "Open Link")
  -- I comandi sulle schede valgono per il file, non per l'anteprima.
  for _, key in ipairs({ "H", "L", "[b", "]b", "<leader>bb", "<leader>`", "<leader>bd", "<leader>bo", "<leader>bD", "<C-o>", "<C-i>" }) do
    map(key, function()
      if not view or not valid(view.host) then return end
      if key:find("<C%-") and view.mode == "split" then return vim.cmd("normal! " .. vim.keycode(key)) end
      vim.api.nvim_set_current_win(view.host)
      vim.api.nvim_feedkeys(vim.keycode((key:gsub("<leader>", vim.g.mapleader))), "m", false)
    end, "which_key_ignore")
  end
end

-- Con l'anteprima a tutto spazio la barra di scorrimento del file che sta sotto non serve.
local function cover(on)
  local ok, config = pcall(require, "satellite.config")
  local list = ok and config.user_config.excluded_filetypes
  if not list or vim.tbl_contains(list, "markdown") == on then return end
  if on then list[#list + 1] = "markdown" else table.remove(list, vim.fn.index(list, "markdown") + 1) end
  pcall(vim.cmd, "SatelliteRefresh")
end

local function place()
  if view.mode ~= "preview" then return end
  local width, height = vim.api.nvim_win_get_width(view.host), vim.api.nvim_win_get_height(view.host)
  local bar = vim.fn.getwininfo(view.host)[1].winbar
  vim.api.nvim_win_set_config(view.win, { relative = "win", win = view.host, row = 0, col = 0, width = width, height = math.max(1, height - bar) })
end

local function open_view(host, mode)
  local source = vim.api.nvim_win_get_buf(host)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden, vim.bo[buf].swapfile, vim.bo[buf].undolevels = "wipe", false, -1
  vim.api.nvim_buf_set_name(buf, "ide-preview://" .. buf .. "/" .. vim.fs.basename(vim.api.nvim_buf_get_name(source)))
  vim.bo[buf].buftype = "acwrite" -- così :w dall'anteprima salva il file
  local focus = vim.api.nvim_get_current_win() == host
  local win
  if mode == "split" then
    win = vim.api.nvim_open_win(buf, false, { split = "right", win = host, width = math.floor(vim.api.nvim_win_get_width(host) / 2) })
  else
    win = vim.api.nvim_open_win(buf, focus, { relative = "win", win = host, row = 0, col = 0, width = vim.api.nvim_win_get_width(host), height = math.max(1, vim.api.nvim_win_get_height(host) - 1), zindex = 20, style = "minimal", border = "none" })
  end
  view = { mode = mode, host = host, source = source, win = win, buf = buf }
  for option, value in pairs({ number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", statuscolumn = "", cursorline = false, list = false, spell = false, wrap = false, foldenable = false, colorcolumn = "", scrolloff = 0, winfixbuf = true, winhighlight = "Normal:IdeIsland,NormalNC:IdeIsland,NormalFloat:IdeIsland" }) do
    vim.api.nvim_set_option_value(option, value, { win = win, scope = "local" })
  end
  vim.bo[buf].filetype = "ide_markdown"
  maps(buf)
  place()
  draw()
  align()

  local function on(events, callback, buffer) vim.api.nvim_create_autocmd(events, { group = group, buffer = buffer, callback = callback }) end
  on({ "TextChanged", "TextChangedI", "TextChangedP", "BufReadPost", "FileChangedShellPost" }, redraw_soon, source)
  on("BufWriteCmd", function()
    vim.api.nvim_buf_call(source, function() vim.cmd("silent update") end)
    vim.bo[buf].modified = false
  end, buf)
  if mode == "split" then
    on({ "CursorMoved", "CursorMovedI" }, align, source)
    on("WinScrolled", function() if view and vim.v.event[tostring(view.host)] then align() end end)
  end
  on("WinResized", function() vim.schedule(function() if view and valid(view.win) and valid(view.host) then place() draw() end end) end)
  -- Chiudere la finestra dell'anteprima equivale a scegliere "Editor".
  on("WinClosed", function(event)
    if view and tonumber(event.match) == view.win and not M.leaving then
      view = nil
      vim.api.nvim_clear_autocmds({ group = group })
      state.set("markdown", "editor")
      vim.schedule(function() vim.cmd("redrawstatus!") end)
    end
  end)
end

-- :q dall'anteprima a tutto spazio vale per il file che sta sotto.
function M.quit_host()
  local host = view.host
  M.leaving = true
  close_view()
  vim.schedule(function()
    if valid(host) then
      vim.api.nvim_set_current_win(host)
      pcall(vim.cmd, "confirm quit")
    end
    M.leaving = false
    M.sync()
  end)
end

-- Porta le finestre nello stato giusto. Gira dopo ogni cambio di finestra o di file.
function M.sync()
  if not require("ide.project").gui() or M.leaving then return end
  local tools, current = require("ide.tools"), vim.api.nvim_get_current_win()
  if view and not (valid(view.host) and valid(view.win)) then close_view() end
  local host
  local function wanted(win) return valid(win) and tools.is_editor(win) and M.is_markdown(vim.api.nvim_win_get_buf(win)) and not vim.wo[win].diff end
  if wanted(current) then host = current
  elseif view and wanted(view.host) then host = view.host
  elseif not tools.is_editor(current) then
    host = vim.iter(vim.api.nvim_tabpage_list_wins(0)):find(wanted)
  end
  local mode = M.mode()
  if not host or mode == "editor" then return close_view() end
  if view and (view.mode ~= mode or view.host ~= host or view.source ~= vim.api.nvim_win_get_buf(host)) then close_view() end
  if not view then open_view(host, mode) end
  cover(mode == "preview")
  if mode == "preview" and current == host and vim.fn.mode() == "n" then vim.api.nvim_set_current_win(view.win) end
end

function M.set(mode)
  state.set("markdown", mode)
  M.sync()
  vim.cmd("redrawstatus!")
end
function M.cycle() M.set(M.modes[(vim.fn.index(M.modes, M.mode()) + 1) % #M.modes + 1]) end

-- Pagina vera nel browser, con immagini e stile di GitHub. Si aggiorna mentre scrivi.
function M.browser()
  local win = require("ide.tools").editor_win()
  if not win or not M.is_markdown(vim.api.nvim_win_get_buf(win)) then return vim.notify("Open a Markdown file first") end
  vim.api.nvim_win_call(win, function() vim.cmd("MarkdownPreviewToggle") end)
end

-- Pulsanti in alto a destra. Larghezza totale: M.width.
local buttons = {
  { id = "editor", icon = "\u{ea73}", tip = "Editor", key = "Space m e" },
  { id = "split", icon = "\u{eb56}", tip = "Editor and Preview", key = "Space m s" },
  { id = "preview", icon = "\u{ea70}", tip = "Preview", key = "Space m p" },
  { id = "browser", icon = "\u{eb01}", tip = "Open in Browser", key = "Space c p" },
}
M.width = #buttons * 4 + 1
function M.press(index)
  local button = buttons[index]
  if button.id == "browser" then return M.browser() end
  M.set(button.id)
end
function _G.IdeMarkdown(index, _, mouse)
  if mouse == "l" then vim.schedule(function() M.press(index) end) end
end
-- I pulsanti stanno sulla finestra più a destra: l'editor, oppure l'anteprima affiancata.
function M.bar(win)
  local split = view and view.mode == "split"
  if split and win ~= view.win or not split and not M.is_markdown(vim.api.nvim_win_get_buf(win)) then return "" end
  local hover, line = require("ide.hover").id("markdown"), ""
  for index, button in ipairs(buttons) do
    local group_name = button.id == M.mode() and "IdeTitleTabOn" or hover == button.id and "IdeStripeOpen" or "IdeTitleDim"
    line = line .. ("%%#%s#%%%d@v:lua.IdeMarkdown@ %s  %%X"):format(group_name, index, button.icon)
  end
  return line .. "%#IdeTitle# "
end

function M.hover(pos)
  if pos.winid == 0 or not valid(pos.winid) then return end
  if pos.winrow == 1 and M.bar(pos.winid) ~= "" then
    local from = vim.api.nvim_win_get_width(pos.winid) - M.width
    local button = buttons[math.floor((pos.wincol - from - 1) / 4) + 1]
    if pos.wincol > from and button then
      return { id = button.id, tip = button.tip, key = button.key, row = pos.screenrow, col = pos.screencol - 2 }
    end
  end
  if view and pos.winid == view.win and pos.line > 0 and view.page then
    local link = item_at(view.page.links, pos.line, pos.column)
    if link then return { id = "link" .. link[1] .. ":" .. link[2], tip = link[4]:sub(1, 90), row = pos.screenrow, col = pos.screencol } end
  end
end

function M.setup()
  if not require("ide.project").gui() then return end
  require("ide.hover").zone("markdown", M.hover, function() vim.cmd("redrawstatus!") end)
  local own = vim.api.nvim_create_augroup("ide_markdown_setup", { clear = true })
  local function prepare(buf)
    if not M.is_markdown(buf) then return end
    local function map(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, desc = desc }) end
    map("<leader>cp", M.browser, "Markdown in Browser")
    -- Nell'editor si vede il testo com'è: la resa la fa l'anteprima. Spazio u m riattiva quella di LazyVim.
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(buf) then return end
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        for option, value in pairs({ conceallevel = 0, spell = false, wrap = true, linebreak = true, breakindent = true }) do
          vim.api.nvim_set_option_value(option, value, { win = win, scope = "local" })
        end
      end
    end)
  end
  vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, { group = own, callback = function(event) prepare(event.buf) end })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do if vim.api.nvim_buf_is_loaded(buf) then prepare(buf) end end
  vim.keymap.set("n", "<leader>me", function() M.set("editor") end, { desc = "Editor" })
  vim.keymap.set("n", "<leader>ms", function() M.set("split") end, { desc = "Editor and Preview" })
  vim.keymap.set("n", "<leader>mp", function() M.set("preview") end, { desc = "Preview" })
  vim.keymap.set("n", "<leader>mm", M.cycle, { desc = "Next View" })
  pcall(function() require("which-key").add({ { "<leader>m", group = "markdown" } }) end)
  -- Le finestre dell'anteprima non finiscono nella sessione salvata e non bloccano l'uscita.
  vim.api.nvim_create_autocmd("User", { group = own, pattern = "PersistenceSavePre", callback = close_view })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = own, callback = function() M.leaving = true end })
end

return M
