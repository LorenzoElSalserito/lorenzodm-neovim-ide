-- Funzioni di base di IntelliJ che Neovim non ha già pronte: elenco delle azioni, segnalibri, confronti,
-- file nuovi da un modello, schede riaperte, scelte della barra di stato, segni a margine.
local M = {}
local state = require("ide.state")
local A = require("ide.actions")

-- Tutte le voci dei menu in un elenco con ricerca, con il tasto accanto.
function M.find_action()
  local menu, items = require("ide.menu"), {}
  for _, name in ipairs(menu.order) do
    for _, entry in ipairs(menu.items(name)) do
      if entry then items[#items + 1] = { text = name .. " " .. entry[1], place = name, label = entry[1], key = entry[2], action = entry[3] } end
    end
  end
  for index, row in ipairs(require("ide.settings").rows) do
    if row.label then
      items[#items + 1] = { text = "Settings " .. row.label, place = "Settings", label = row.label, key = row.key or "", action = row.link or function() require("ide.settings").open(index) end }
    end
  end
  Snacks.picker({
    title = "Find Action", items = items, layout = { preset = "select" }, sort = { fields = { "score:desc", "idx" } },
    format = function(item)
      return {
        { item.label }, { "  " .. item.place, "IdeDim" },
        { col = 0, virt_text = { { item.key .. " ", "IdeAccent" } }, virt_text_pos = "right_align", hl_mode = "combine" },
      }
    end,
    confirm = function(picker, item)
      picker:close()
      if item then vim.schedule(function() require("ide.popup").perform(item.action, false) end) end
    end,
  })
end

-- Segnalibri: i segni A-Z di Neovim, assegnati in automatico. Restano anche dopo la chiusura.
function M.bookmark()
  local row, path, free = vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_buf_get_name(0), nil
  if path == "" then return end
  for code = 65, 90 do
    local name = string.char(code)
    local mark = vim.api.nvim_get_mark(name, {})
    if mark[1] == row and vim.fs.normalize(vim.fn.expand(mark[4])) == vim.fs.normalize(path) then
      vim.api.nvim_del_mark(name)
      vim.cmd("redraw!")
      return vim.notify("Bookmark " .. name .. " removed")
    end
    if mark[1] == 0 and not free then free = name end
  end
  if not free then return vim.notify("All 26 bookmarks are in use. Remove one first.", vim.log.levels.WARN) end
  vim.api.nvim_buf_set_mark(0, free, row, 0, {})
  vim.notify(("Bookmark %s added. Go back with ' then %s"):format(free, free))
end
function M.bookmarks() Snacks.picker.marks({ title = "Bookmarks", global = true, ["local"] = false }) end

-- Schede chiuse, dalla più recente.
local closed = {}
function M.reopen_tab()
  while #closed > 0 do
    local last = table.remove(closed)
    if vim.uv.fs_stat(last.path) and vim.fn.bufwinid(last.path) == -1 then
      A.edit(last.path)
      return pcall(vim.api.nvim_win_set_cursor, 0, { last.row, 0 })
    end
  end
  vim.notify("No recently closed tab")
end

-- Confronto affiancato del file attivo con un altro testo.
local function compare(lines, title)
  local win = A.source_win()
  if not win then return vim.notify("Open a file first") end
  require("ide.commit").close_diff()
  vim.api.nvim_set_current_win(win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype, vim.bo[buf].modifiable, vim.bo[buf].bufhidden = vim.bo.filetype, false, "wipe"
  vim.b[buf].ide_title = title
  local other = vim.api.nvim_open_win(buf, false, { split = "left", win = win })
  local function close()
    A.closers[buf] = nil
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_call(win, function() vim.cmd.diffoff() end) end
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
  end
  A.closers[buf] = close
  for _, side in ipairs({ other, win }) do vim.api.nvim_win_call(side, function() vim.cmd.diffthis() end) end
  vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = function() vim.schedule(function() if A.closers[buf] then close() end end) end })
end
function M.compare_clipboard() compare(vim.fn.getreg("+", 1, true), "Clipboard") end
function M.compare_file()
  A.choose("file", "Compare With", function(path) compare(vim.fn.readfile(path), vim.fs.basename(path)) end, function()
    Snacks.picker.files({ title = "Compare With", confirm = function(picker, item)
      picker:close()
      if item then vim.schedule(function() compare(vim.fn.readfile(Snacks.picker.util.path(item)), vim.fs.basename(item.file)) end) end
    end })
  end)
end

-- File nuovi da un modello. Quelli del progetto aperto, per esempio di Spring o Laravel, sono in lua/ide/scaffold.lua.
local function java(kind)
  return function(name, dir)
    local package = require("ide.scaffold").package_of(dir)
    local lines = package and { "package " .. package .. ";", "" } or {}
    vim.list_extend(lines, { ("public %s %s%s {"):format(kind, name, kind == "record" and "()" or ""), "    ", "}" })
    return lines, #lines - 1
  end
end
local plain = { { "File…", "" }, { "Folder…", "/" } }
local java_kinds = {
  { "Java Class…", ".java", java("class") },
  { "Java Interface…", ".java", java("interface") },
  { "Java Record…", ".java", java("record") },
  { "Java Enum…", ".java", java("enum") },
}
local kinds = {
  { "Python File…", ".py" },
  { "TypeScript File…", ".ts" },
  { "JavaScript File…", ".js" },
  { "HTML File…", ".html", function(name) return { "<!DOCTYPE html>", '<html lang="en">', "<head>", '  <meta charset="UTF-8">', '  <meta name="viewport" content="width=device-width, initial-scale=1.0">', "  <title>" .. name .. "</title>", "</head>", "<body>", "  ", "</body>", "</html>" }, 9 end },
  { "Stylesheet…", ".css" },
  { "Markdown File…", ".md", function(name) return { "# " .. name, "", "" }, 3 end },
  { "Shell Script…", ".sh", function() return { "#!/usr/bin/env bash", "set -euo pipefail", "", "" }, 4 end },
  { "SQL File…", ".sql" },
  { "HTTP Request…", ".http", function() return { "### Request", "GET https://example.com", "" }, 2 end },
}

-- Cartella scelta nel pannello Project, altrimenti quella del file attivo.
local function target_dir()
  local tool = require("ide.tools").window("project")
  if tool and vim.api.nvim_get_current_win() == tool or vim.bo.filetype:find("^snacks_picker") then
    local picker = Snacks.picker.get({ source = "explorer" })[1]
    local item = picker and picker:current()
    if item then return item.dir and item.file or vim.fs.dirname(item.file) end
  end
  local win = A.source_win()
  return win and vim.fs.dirname(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))) or vim.fn.getcwd()
end

local function create(kind, dir)
  local shown = vim.fs.relpath(vim.fn.getcwd(), dir) or vim.fn.fnamemodify(dir, ":~")
  vim.ui.input({ prompt = ("New %s in %s: "):format(kind[1]:gsub("…", ""), shown == "." and vim.fs.basename(dir) or shown) }, function(name)
    name = vim.trim(name or "")
    if name == "" then return end
    if kind.run then return kind.run(name) end
    local dir = kind.folder and kind.folder(dir) or dir
    if kind[2] == "/" then return vim.fn.mkdir(vim.fs.joinpath(dir, name), "p") end
    -- Per Java si può scrivere anche il package: org.example.Main
    if kind[2] == ".java" then name = name:gsub("%.java$", ""):gsub("%.", "/") end
    if kind[2] ~= "" and name:sub(-#kind[2]) == kind[2] then name = name:sub(1, -#kind[2] - 1) end
    -- OrderController si può scrivere anche solo Order.
    if kind.suffix and name:sub(-#kind.suffix) ~= kind.suffix then name = name .. kind.suffix end
    if kind[2] ~= "" then name = name .. kind[2] end
    local path = vim.fs.joinpath(dir, name)
    local exists = vim.uv.fs_stat(path) ~= nil
    local row
    if not exists then
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local lines = {}
      if kind[3] then lines, row = kind[3](vim.fs.basename(path):gsub("%..*$", ""), vim.fs.dirname(path)) end
      vim.fn.writefile(lines, path)
      if kind.after then kind.after(path) end
    end
    A.edit(path)
    if exists then return vim.notify(vim.fs.basename(path) .. " already exists") end
    if row then
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      vim.cmd("startinsert!")
    end
  end)
end

function M.new()
  local dir, items = target_dir(), {}
  local own, java = require("ide.scaffold").kinds(dir)
  for _, group in ipairs({ plain, own, java and java_kinds or {}, kinds }) do
    if #items > 0 and #group > 0 then items[#items + 1] = false end
    for _, kind in ipairs(group) do items[#items + 1] = kind and { kind[1], "", function() create(kind, dir) end } or false end
  end
  require("ide.popup").open(items, { name = "new", row = 2, col = require("ide.menu").columns.File or 1 })
end

-- Barra di stato: fine riga, codifica e rientro del file.
local function choose(items)
  local pos = vim.fn.getmousepos()
  require("ide.popup").open(items, { name = "status", row = vim.o.lines - 1, col = math.max(0, pos.screencol - 8) })
end
function M.line_endings()
  local function item(label, format) return { label, "", A.in_source(function() vim.bo.fileformat = format end), check = vim.bo.fileformat == format } end
  choose({ { header = "Line Endings" }, item("LF, Linux and macOS", "unix"), item("CRLF, Windows", "dos") })
end
function M.encoding()
  local now = vim.bo.fileencoding == "" and vim.o.encoding or vim.bo.fileencoding
  local function item(label, encoding, bom)
    return { label, "", A.in_source(function() vim.bo.fileencoding, vim.bo.bomb = encoding, bom end), check = now == encoding and vim.bo.bomb == bom }
  end
  choose({ { header = "Save the File As" }, item("UTF-8", "utf-8", false), item("UTF-8 with BOM", "utf-8", true), item("UTF-16 LE", "utf-16le", true), item("ISO-8859-1", "latin1", false) })
end
-- Rientri di un file appena aperto: gli stessi che usa già, oppure quelli abituali del suo linguaggio.
-- Se il progetto li decide in .editorconfig, valgono quelli.
local FOUR = { cs = true, fsharp = true, vb = true, razor = true, php = true, blade = true, twig = true, java = true, kotlin = true, groovy = true }
function M.indent(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then return end
  local own = vim.b[buf].editorconfig or {}
  if own.indent_style or own.indent_size then return end
  local least
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 400, false)) do
    -- Le righe che cominciano con * sono il seguito di un commento.
    local space = line:match("^(%s+)[^%s*]")
    if space and space:find("\t") then
      vim.bo[buf].expandtab, vim.bo[buf].shiftwidth, vim.bo[buf].tabstop, vim.bo[buf].softtabstop = false, 4, 4, 4
      return
    elseif space then least = math.min(least or 80, #space) end
  end
  local size = (least == 2 or least == 4) and least or FOUR[vim.bo[buf].filetype] and 4
  if size then vim.bo[buf].expandtab, vim.bo[buf].shiftwidth, vim.bo[buf].tabstop, vim.bo[buf].softtabstop = true, size, size, size end
end

function M.indentation()
  local items = { { header = "Indent With" } }
  for _, size in ipairs({ 2, 4, 8 }) do
    items[#items + 1] = { size .. " spaces", "", A.in_source(function() vim.bo.expandtab, vim.bo.shiftwidth, vim.bo.tabstop, vim.bo.softtabstop = true, size, size, size end), check = vim.bo.expandtab and vim.fn.shiftwidth() == size }
  end
  items[#items + 1] = { "Tabs", "", A.in_source(function() vim.bo.expandtab, vim.bo.shiftwidth, vim.bo.tabstop, vim.bo.softtabstop = false, 4, 4, 4 end), check = not vim.bo.expandtab }
  vim.list_extend(items, { false, { "Reformat File", "Space c f", A.in_source(function() LazyVim.format({ force = true }) end), check = false } })
  choose(items)
end

-- Schermo intero, solo in Neovide.
function M.full_screen()
  if not vim.g.neovide then return vim.notify("Full screen is available in the desktop app") end
  vim.g.neovide_fullscreen = not vim.g.neovide_fullscreen
end

-- Punti di interruzione.
function M.log_point()
  vim.ui.input({ prompt = "Message to log, use {name} for values: " }, function(message)
    if message and message ~= "" then require("dap").set_breakpoint(nil, nil, message) end
  end)
end
function M.breakpoints()
  local items = {}
  for buf, points in pairs(require("dap.breakpoints").get()) do
    local file = vim.api.nvim_buf_get_name(buf)
    for _, point in ipairs(points) do
      local text = vim.api.nvim_buf_get_lines(buf, point.line - 1, point.line, false)[1] or ""
      items[#items + 1] = { file = file, pos = { point.line, 0 }, line = vim.trim(text), text = file .. " " .. text }
    end
  end
  if #items == 0 then return vim.notify("No breakpoints. Click in the left margin or press F9 to add one.") end
  Snacks.picker({ title = "Breakpoints", items = items, format = "file" })
end

-- Estrai: serve una selezione. Senza, spiega come farla.
function M.needs_selection(what)
  return function() vim.notify("Select the code first: v, then move. After that choose " .. what .. ".") end
end

-- Riquadro in alto a destra con gli errori e gli avvisi del file. Il clic apre Problems.
function _G.IdeInspections(_, _, mouse)
  if mouse == "l" then vim.schedule(function() require("ide.actions").problems() end) end
end
function M.inspections(buf)
  local count = vim.diagnostic.count(buf)
  local errors, warnings = count[vim.diagnostic.severity.ERROR] or 0, count[vim.diagnostic.severity.WARN] or 0
  local text, width = "", 1
  local function add(group, value)
    text, width = text .. "%#" .. group .. "#" .. value, width + vim.api.nvim_strwidth(value)
  end
  if errors > 0 then add("IdeTitleStop", " \u{ea87} " .. errors .. " ") end
  if warnings > 0 then add("IdeTitleWarn", " \u{ea6c} " .. warnings .. " ") end
  if errors + warnings == 0 then
    if #vim.lsp.get_clients({ bufnr = buf }) == 0 then return "", 0 end
    add("IdeTitleRun", " \u{eab2} ")
  end
  return "%@v:lua.IdeInspections@" .. text .. "%X%#IdeTitle# ", width
end

-- Lampadina a margine quando la riga ha un problema con una correzione pronta.
local bulb = vim.api.nvim_create_namespace("ide_bulb")
local asked = 0
local function show_bulb()
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_clear_namespace(buf, bulb, 0, -1)
  asked = asked + 1
  local row, ticket = vim.api.nvim_win_get_cursor(0)[1] - 1, asked
  if vim.bo[buf].buftype ~= "" or vim.fn.mode() ~= "n" then return end
  local found = vim.diagnostic.get(buf, { lnum = row })
  if #found == 0 or #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/codeAction" }) == 0 then return end
  local problems = vim.iter(found):map(function(item) return item.user_data and item.user_data.lsp end):totable()
  vim.lsp.buf_request_all(buf, "textDocument/codeAction", function(client)
    local params = vim.lsp.util.make_range_params(0, client.offset_encoding)
    params.context = { diagnostics = problems, triggerKind = 2, only = { "quickfix" } }
    return params
  end, function(results)
    if ticket ~= asked or not vim.api.nvim_buf_is_valid(buf) then return end
    for _, result in pairs(results) do
      if result.result and #result.result > 0 then
        return pcall(vim.api.nvim_buf_set_extmark, buf, bulb, row, 0, { sign_text = "\u{ea61}", sign_hl_group = "IdeBulb", priority = 200 })
      end
    end
  end)
end

-- Clic a margine su lampadina o modifica. Restituisce true se l'ha gestito.
function M.gutter(pos, buf)
  local gutter = vim.fn.getwininfo(pos.winid)[1].textoff
  if pos.wincol <= 2 and #vim.api.nvim_buf_get_extmarks(buf, bulb, { pos.line - 1, 0 }, { pos.line - 1, -1 }, {}) > 0 then
    vim.schedule(vim.lsp.buf.code_action)
    return true
  end
  if pos.wincol < gutter - 1 or not package.loaded["gitsigns"] then return end
  local signs = require("gitsigns")
  for _, hunk in ipairs(signs.get_hunks(buf) or {}) do
    local first = math.max(1, hunk.added.start)
    if pos.line >= first and pos.line <= first + math.max(0, hunk.added.count - 1) then
      vim.schedule(function()
        require("ide.popup").open({
          { "Show Change", "Space g h p", signs.preview_hunk_inline },
          { "Revert Change", "Space g h r", signs.reset_hunk },
          false,
          { "Next Change", "] h", function() signs.nav_hunk("next") end },
          { "Previous Change", "[ h", function() signs.nav_hunk("prev") end },
          { "Annotate Line", "Space g h b", function() signs.blame_line({ full = true }) end },
        }, { name = "gutter", row = pos.screenrow, col = pos.screencol })
      end)
      return true
    end
  end
end

-- Immagini e PDF si aprono nel programma di sistema: la scheda mostra solo le informazioni.
local function open_media(event)
  local buf, path = event.buf, vim.api.nvim_buf_get_name(event.buf)
  local info = vim.uv.fs_stat(path)
  local size = info and (info.size > 1048576 and ("%.1f MB"):format(info.size / 1048576) or ("%d KB"):format(math.ceil(info.size / 1024))) or "missing file"
  local handle = io.open(path, "rb")
  local head = handle and handle:read(24) or ""
  if handle then handle:close() end
  if head:sub(2, 4) == "PNG" and #head == 24 then
    local function number(at) local a, b, c, d = head:byte(at, at + 3) return ((a * 256 + b) * 256 + c) * 256 + d end
    size = ("%d × %d px, %s"):format(number(17), number(21), size)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "", "  " .. vim.fs.basename(path), "  " .. size, "", "  Enter opens it in the system viewer." })
  vim.bo[buf].modified, vim.bo[buf].modifiable, vim.bo[buf].readonly = false, false, true
  local function show() vim.ui.open(path) end
  for _, key in ipairs({ "<CR>", "<2-LeftMouse>" }) do vim.keymap.set("n", key, show, { buffer = buf, desc = "Open in System Viewer" }) end
  if info and not vim.g.SessionLoad and vim.v.vim_did_enter == 1 then show() end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("ide_editor", { clear = true })
  local function on(events, callback, pattern) vim.api.nvim_create_autocmd(events, { group = group, pattern = pattern, callback = callback }) end
  local function map(lhs, rhs, desc) vim.keymap.set("n", lhs, rhs, { desc = desc, silent = true }) end
  map("<leader>fa", M.find_action, "Find Action")
  map("<leader>fn", M.new, "New File")
  map("<leader>bm", M.bookmark, "Toggle Bookmark")
  map("<leader>bu", M.reopen_tab, "Reopen Closed Tab")
  map("<leader>dL", M.log_point, "Log Point")
  map("<leader>dv", M.breakpoints, "View Breakpoints")
  map("<leader>gm", function() require("ide.conflict").list() end, "Merge Conflicts")
  map("<leader>gz", function() require("ide.git").stash() end, "Stash Changes")
  map("<leader>gZ", function() Snacks.picker.git_stash() end, "Unstash")

  on("BufDelete", function(event)
    local path = vim.api.nvim_buf_get_name(event.buf)
    if vim.bo[event.buf].buftype == "" and vim.bo[event.buf].buflisted and vim.uv.fs_stat(path) then
      closed[#closed + 1] = { path = path, row = math.max(1, vim.api.nvim_buf_get_mark(event.buf, '"')[1]) }
      if #closed > 50 then table.remove(closed, 1) end
    end
  end)
  on("CursorHold", show_bulb)
  on({ "CursorMoved", "InsertEnter", "BufLeave" }, function(event)
    asked = asked + 1
    vim.api.nvim_buf_clear_namespace(event.buf, bulb, 0, -1)
  end)
  on({ "DiagnosticChanged", "LspAttach", "LspDetach" }, function() vim.schedule(function() vim.cmd("redrawstatus!") end) end)
  if require("ide.project").gui() then
    on("BufReadCmd", open_media, { "*.png", "*.jpg", "*.jpeg", "*.gif", "*.webp", "*.bmp", "*.ico", "*.pdf" })
  end

  -- Linea sottile a 120 colonne, come il margine di IntelliJ.
  vim.api.nvim_set_decoration_provider(vim.api.nvim_create_namespace("ide_margin"), {
    on_win = function(_, win, buf)
      return state.get("margin") and vim.bo[buf].buftype == "" and vim.bo[buf].filetype ~= "markdown" and vim.bo[buf].filetype ~= ""
        and vim.api.nvim_win_get_config(win).relative == ""
    end,
    on_line = function(_, win, buf, row)
      local column = 120 - (vim.api.nvim_win_call(win, vim.fn.winsaveview).leftcol or 0)
      if column < 1 or vim.fn.strdisplaywidth(vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "") > 120 then return end
      vim.api.nvim_buf_set_extmark(buf, vim.api.nvim_create_namespace("ide_margin"), row, 0, { ephemeral = true, virt_text = { { "│", "IdeMargin" } }, virt_text_win_col = column, hl_mode = "combine" })
    end,
  })
end

return M
