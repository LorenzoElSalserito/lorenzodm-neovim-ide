-- I tasti di IntelliJ per Windows e Linux, in aggiunta a quelli di Neovim. Le azioni sono quelle dei menu.
--
-- La regola quando un tasto ha due significati:
--   * mentre si scrive, e con una selezione fatta con Maiusc, vale IntelliJ;
--   * in Normal, e con una selezione fatta con `v`, i tasti segnati WRITE restano a Neovim.
-- Gli altri valgono sempre.
local M = {}
local WRITE = true
local VISUAL = "[vV\22sS\19]"

local function menu(name, label)
  return function()
    for _, item in ipairs(require("ide.menu").menus[name]) do
      if item and item[1] == label then return item[3] end
    end
    error("Missing menu entry: " .. name .. " > " .. label)
  end
end

-- Lascia la scrittura ed esegue un'azione come fa il menu, con la selezione se c'è.
local function go(find)
  return function()
    local visual, exclusive = vim.fn.mode():find(VISUAL) ~= nil, vim.o.selection == "exclusive"
    if visual then vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false) end
    if vim.fn.mode() ~= "n" then vim.cmd.stopinsert() end
    vim.schedule(function() require("ide.popup").perform(find(), visual, exclusive) end)
  end
end
local function call(fn) return go(function() return fn end) end

-- Righe della selezione, o quella del cursore. Una selezione che finisce a inizio riga non comprende la riga.
local function lines()
  local from, to = vim.fn.getpos("v"), vim.fn.getpos(".")
  if from[2] > to[2] or from[2] == to[2] and from[3] > to[3] then from, to = to, from end
  if vim.o.selection == "exclusive" and to[2] > from[2] and to[3] == 1 and vim.fn.mode():find("[vs]") then return from[2], to[2] - 1, from, to end
  return from[2], to[2], from, to
end
local function selecting() return vim.fn.mode():find(VISUAL) ~= nil end

-- Passa all'altro capo della selezione senza cambiarla.
local function swap() vim.cmd("normal! " .. (vim.fn.mode():find("[sS\19]") and "\7o\7" or "o")) end
local function select(from, to)
  vim.api.nvim_win_set_cursor(0, { from[1], from[2] })
  swap()
  vim.api.nvim_win_set_cursor(0, { to[1], to[2] })
end

function M.duplicate()
  if not selecting() then
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    vim.api.nvim_buf_set_lines(0, row, row, false, { vim.api.nvim_get_current_line() })
    return vim.api.nvim_win_set_cursor(0, { row + 1, col })
  end
  local first, last, from, to = lines()
  if vim.fn.mode():find("[VS]") then return vim.api.nvim_buf_set_lines(0, last, last, false, vim.api.nvim_buf_get_lines(0, first - 1, last, false)) end
  local past = vim.o.selection == "exclusive" and 1 or 0
  local text = vim.api.nvim_buf_get_text(0, from[2] - 1, from[3] - 1, to[2] - 1, math.min(to[3] - past, #vim.fn.getline(to[2])), {})
  local col = math.min(to[3] - past, #vim.fn.getline(to[2]))
  vim.api.nvim_buf_set_text(0, to[2] - 1, col, to[2] - 1, col, text)
end

function M.delete_line()
  local first, last = lines()
  if selecting() then vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false) end
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, {})
end

function M.move(delta)
  local first, last = lines()
  local other = delta > 0 and last + 1 or first - 1
  if other < 1 or other > vim.api.nvim_buf_line_count(0) then return end
  local at, anchor = vim.api.nvim_win_get_cursor(0), vim.fn.getpos("v")
  local text = vim.api.nvim_buf_get_lines(0, other - 1, other, false)
  local block = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  local start = math.min(first, other)
  vim.api.nvim_buf_set_lines(0, start - 1, start + #block, false, delta > 0 and vim.list_extend(text, block) or vim.list_extend(block, text))
  -- La riga dopo l'ultima può non esistere: la selezione si ferma alla fine del testo.
  local function place(row, col)
    local count = vim.api.nvim_buf_line_count(0)
    if row > count then return { count, #vim.fn.getline(count) } end
    return { row, col }
  end
  if selecting() then return select(place(anchor[2] + delta, anchor[3] - 1), place(at[1] + delta, at[2])) end
  vim.api.nvim_win_set_cursor(0, { at[1] + delta, at[2] })
end

function M.comment()
  local first, last = lines()
  require("vim._comment").toggle_lines(first, last, { first, 0 })
end

-- Allarga la selezione: parola, poi ogni blocco di codice che la contiene, poi tutto il file.
local grown = {}
local function bigger(from, to)
  local function wider(a, b)
    local starts = a[1] < from[1] or a[1] == from[1] and a[2] <= from[2]
    local ends = b[1] > to[1] or b[1] == to[1] and b[2] >= to[2]
    return starts and ends and not (vim.deep_equal(a, from) and vim.deep_equal(b, to))
  end
  local line = vim.fn.getline(from[1])
  if from[1] == to[1] then
    local left = #line:sub(1, from[2]):match("[%w_\128-\255]*$")
    local right = #line:sub(to[2] + 1):match("^[%w_\128-\255]*")
    local a, b = { from[1], from[2] - left }, { to[1], to[2] + right }
    if line:sub(a[2] + 1, b[2]):match("^[%w_\128-\255]+$") and wider(a, b) then return a, b end
  end
  local ok, parser = pcall(vim.treesitter.get_parser, 0)
  local count = vim.api.nvim_buf_line_count(0)
  if ok and parser then
    parser:parse({ from[1] - 1, to[1] })
    local node = parser:named_node_for_range({ from[1] - 1, from[2], to[1] - 1, to[2] }, { ignore_injections = false })
    while node do
      local r1, c1, r2, c2 = node:range()
      if r2 >= count then r2, c2 = count - 1, #vim.fn.getline(count) end
      local a, b = { r1 + 1, c1 }, { r2 + 1, c2 }
      if wider(a, b) then return a, b end
      node = node:parent()
    end
  end
  local a, b = { from[1], 0 }, { to[1], #vim.fn.getline(to[1]) }
  if wider(a, b) then return a, b end
  a, b = { 1, 0 }, { count, #vim.fn.getline(count) }
  if wider(a, b) then return a, b end
end

local function region()
  local _, _, from, to = lines()
  return { from[2], from[3] - 1 }, { to[2], to[3] - 1 }
end

function M.extend()
  local from, to = region()
  local last = grown[#grown]
  if not last or not vim.deep_equal(last.now, { from, to }) then grown = {} end
  local a, b = bigger(from, to)
  if not a then return end
  grown[#grown + 1] = { before = { from, to }, now = { a, b } }
  select(a, b)
end

function M.shrink()
  local from, to = region()
  local last = table.remove(grown)
  if last and vim.deep_equal(last.now, { from, to }) then select(unpack(last.before)) else grown = {} end
end

local function paused()
  local dap = package.loaded.dap
  local session = dap and dap.session()
  return session ~= nil and session.stopped_thread_id ~= nil
end
M.paused = paused

local function rollback()
  local git = require("ide.git")
  local root, name = git.root(), vim.api.nvim_buf_get_name(0)
  for _, file in ipairs(root and git.info.files or {}) do
    if vim.fs.normalize(root .. "/" .. file.path) == vim.fs.normalize(name) then return git.rollback({ file }) end
  end
  vim.notify("No changes to discard in this file")
end

local function copy_path(with_line)
  return function()
    local path = vim.api.nvim_buf_get_name(0)
    if path == "" then return end
    if with_line then path = vim.fn.fnamemodify(path, ":.") .. ":" .. vim.fn.line(".") end
    vim.fn.setreg("+", path)
    vim.notify("Copied " .. path)
  end
end

local function toggle(name) return call(function() require("ide.tools").toggle(name) end) end
local function dap(name) return call(function() require("dap")[name]() end) end
local function cursors(name, ...) local args = { ... } return call(function() require("multicursor-nvim")[name](unpack(args)) end) end
local function here(fn) return function() vim.schedule(fn) end end

-- Parametri e documentazione. Se il riquadro è già aperto noice ci porta dentro il cursore: va bene in Normal,
-- mentre si scrive invece il cursore deve restare nel codice.
local patched
local function info(name)
  return here(function()
    local ok, message = pcall(require, "noice.message")
    if ok and not patched then
      patched = true
      local focus = message.focus
      message.focus = function(self)
        if vim.fn.mode():find("[isS\19]") and self:win() then return true end
        return focus(self)
      end
    end
    vim.lsp.buf[name]()
  end)
end

-- Azioni che si aprono da un pannello o dall'editor: { tasti, azione, nome, WRITE }.
local ACTIONS = {
  -- Cercare
  { "<C-S-a>", go(menu("Navigate", "Find Action")), "Find Action" },
  { "<C-S-n>", go(menu("Navigate", "File")), "Go to File" },
  { "<C-n>", go(menu("Navigate", "Symbol in Project")), "Go to Class", WRITE },
  { "<C-M-S-n>", go(menu("Navigate", "Symbol in Project")), "Go to Symbol" },
  { "<C-e>", go(menu("File", "Recent Files")), "Recent Files" },
  { "<C-S-e>", go(menu("Navigate", "Recent Locations")), "Recent Locations" },
  { "<C-S-f>", go(menu("Edit", "Find in Files")), "Find in Files" },
  { "<C-S-r>", go(menu("Edit", "Replace in Files")), "Replace in Files" },
  { "<C-r>", go(menu("Edit", "Replace in File")), "Replace in File", WRITE },
  { "<C-S-v>", go(menu("Edit", "Paste from History…")), "Paste from History" },
  -- Andare
  { "<C-g>", go(menu("Navigate", "Line…")), "Go to Line" },
  { "<C-M-b>", go(menu("Navigate", "Implementation")), "Go to Implementation" },
  { "<C-S-b>", go(menu("Navigate", "Type Declaration")), "Go to Type Declaration" },
  { { "<M-F7>", "<C-F7>", "<C-M-F7>" }, go(menu("Navigate", "Usages")), "Find Usages" },
  { "<C-M-h>", go(menu("Navigate", "Callers")), "Call Hierarchy" },
  { "<C-F12>", go(menu("Navigate", "Symbol in File")), "File Structure" },
  { "<C-S-BS>", go(menu("Navigate", "Last Edit Location")), "Last Edit Location" },
  { { "<C-M-Left>", "<M-S-Left>" }, go(menu("Navigate", "Back")), "Back" },
  { { "<C-M-Right>", "<M-S-Right>" }, go(menu("Navigate", "Forward")), "Forward" },
  { "<M-Down>", go(menu("Navigate", "Next Function")), "Next Method" },
  { "<M-Up>", go(menu("Navigate", "Previous Function")), "Previous Method" },
  { "<F2>", go(menu("Navigate", "Next Problem")), "Next Problem" },
  { "<S-F2>", go(menu("Navigate", "Previous Problem")), "Previous Problem" },
  { "<C-F3>", go(function() return { n = "*" } end), "Find Word at Caret" },
  { "<M-F1>", go(menu("Navigate", "Open File in Project Panel")), "Select in Project" },
  { "<S-F11>", go(menu("Navigate", "Bookmarks")), "Bookmarks" },
  -- Codice
  { "<M-CR>", go(menu("Code", "Show Quick Fixes")), "Quick Fixes" },
  { "<M-Insert>", go(menu("Code", "Generate…")), "Generate" },
  { "<C-M-t>", go(menu("Code", "Surround With…")), "Surround With" },
  { "<S-F6>", go(menu("Refactor", "Rename…")), "Rename" },
  { { "<C-F6>", "<C-M-S-t>", "<C-M-f>", "<C-M-c>", "<C-M-p>" }, go(menu("Refactor", "Refactor This…")), "Refactor This" },
  { "<C-M-v>", go(menu("Refactor", "Extract Variable")), "Extract Variable" },
  { "<C-M-m>", go(menu("Refactor", "Extract Function")), "Extract Method" },
  { "<C-M-n>", go(menu("Refactor", "Inline Variable")), "Inline" },
  { "<M-j>", cursors("matchAddCursor", 1), "Add Next Occurrence", WRITE },
  { "<M-S-j>", cursors("deleteCursor"), "Remove Occurrence" },
  { "<C-M-S-j>", cursors("matchAllAddCursors"), "Select All Occurrences" },
  { "<C-kPlus>", go(function() return { n = "zo" } end), "Expand" },
  { "<C-kMinus>", go(function() return { n = "zc" } end), "Collapse" },
  { "<C-S-kPlus>", go(menu("Code", "Unfold All")), "Expand All" },
  { "<C-S-kMinus>", go(menu("Code", "Fold All")), "Collapse All" },
  -- Eseguire
  { "<S-F10>", go(menu("Run", "Run")), "Run" },
  { "<C-F5>", go(menu("Run", "Run")), "Rerun" },
  { "<C-S-F10>", go(menu("PopUp", "Run This File")), "Run This File" },
  { { "<M-S-F10>", "<C-F9>" }, go(menu("Run", "Run Task…")), "Choose and Run" },
  { "<S-F9>", go(menu("Run", "Debug / Resume")), "Debug" },
  { "<M-S-F9>", go(menu("Run", "Debug With…")), "Choose and Debug" },
  { "<C-F2>", go(menu("Run", "Stop")), "Stop" },
  { "<C-F8>", go(menu("Run", "Toggle Breakpoint")), "Toggle Breakpoint" },
  { "<C-S-F8>", go(menu("Run", "View Breakpoints")), "View Breakpoints" },
  { "<S-F7>", go(menu("Run", "Step Into")), "Step Into" },
  { "<S-F8>", go(menu("Run", "Step Out")), "Step Out" },
  { "<M-F9>", go(menu("Run", "Run to Cursor")), "Run to Cursor" },
  { "<M-F8>", go(menu("Run", "Evaluate")), "Evaluate" },
  -- Git
  { "<C-k>", go(menu("Git", "Commit…")), "Commit", WRITE },
  { "<C-S-k>", go(menu("Git", "Push…")), "Push" },
  { "<C-t>", go(menu("Git", "Update Project…")), "Update Project" },
  { "<C-M-z>", call(rollback), "Discard Changes in File" },
  { "<M-`>", call(function() require("ide.menu").open("Git") end), "Git Menu" },
  -- Finestre e progetto
  { "<C-S-F12>", go(menu("View", "Hide All Panels")), "Hide All Panels" },
  { "<C-M-s>", go(menu("File", "Settings…")), "Settings" },
  { "<C-M-y>", call(function() vim.cmd("checktime") end), "Reload from Disk" },
  { "<C-`>", go(menu("View", "Switch Light / Dark Theme")), "Switch Theme" },
  { "<F1>", go(menu("Help", "Search Help")), "Help" },
}

-- Questi restano dove sei: chi scrive continua a scrivere.
local IN_PLACE = {
  { "<C-M-S-c>", here(copy_path(true)), "Copy Reference" },
  { "<C-d>", M.duplicate, "Duplicate", WRITE },
  { "<C-y>", M.delete_line, "Delete Line" },
  { { "<M-S-Up>", "<C-S-Up>" }, function() M.move(-1) end, "Move Up" },
  { { "<M-S-Down>", "<C-S-Down>" }, function() M.move(1) end, "Move Down" },
  { "<C-/>", M.comment, "Comment", WRITE },
  { "<C-_>", M.comment, "Comment", WRITE },
  { "<C-kDivide>", M.comment, "Comment" },
  { "<C-p>", info("signature_help"), "Parameter Info" },
  { "<C-q>", info("hover"), "Quick Documentation", WRITE },
  { "<C-F1>", here(function() vim.diagnostic.open_float() end), "Problem Details" },
  { "<C-M-l>", here(function() LazyVim.format({ force = true }) end), "Reformat" },
  { "<C-M-o>", here(function() vim.lsp.buf.code_action({ apply = true, context = { only = { "source.organizeImports" }, diagnostics = {} } }) end), "Optimize Imports" },
}

-- I pannelli si aprono e si chiudono anche dal terminale.
local PANELS = { ["<M-1>"] = "project", ["<M-0>"] = "commit", ["<M-4>"] = "run", ["<M-5>"] = "debug", ["<M-6>"] = "problems", ["<M-7>"] = "structure", ["<M-8>"] = "database", ["<M-9>"] = "git", ["<M-F12>"] = "terminal" }

local function set(modes, key, rhs, name, opts)
  vim.keymap.set(modes, key, rhs, vim.tbl_extend("force", { silent = true, desc = "IntelliJ: " .. name }, opts or {}))
end

local function each(list, fn)
  for _, item in ipairs(list) do
    for _, key in ipairs(type(item[1]) == "table" and item[1] or { item[1] }) do fn(key, item[2], item[3], item[4]) end
  end
end

-- Una selezione fatta con `v` tiene il tasto di Neovim, o quello che un altro plugin ci ha messo.
local function shared(key, fn, name)
  local old = vim.fn.maparg(key, "x", false, true)
  set("x", key, function()
    if vim.o.keymodel ~= "" then vim.schedule(fn) return "" end
    if old.callback then vim.schedule(old.callback) return "" end
    return old.rhs or key
  end, name, { expr = true })
end

function M.setup()
  local function bind(key, fn, name, write)
    set({ "i", "s" }, key, fn, name)
    if write then shared(key, fn, name) else set({ "n", "x" }, key, fn, name) end
  end
  each(ACTIONS, bind)
  each(IN_PLACE, bind)
  for key, name in pairs(PANELS) do set({ "n", "i", "x", "s", "t" }, key, toggle(name), require("ide.tools").list[name].label) end
  set({ "n", "i", "t" }, "<S-Esc>", call(function()
    local tools = require("ide.tools")
    local name = tools.of(vim.api.nvim_get_current_win())
    if name then tools.hide(name) end
  end), "Hide Panel")

  -- Ctrl+Maiusc+C copia la selezione, oppure il percorso del file.
  set({ "n", "i" }, "<C-S-c>", here(copy_path(false)), "Copy Path")

  -- Allargare la selezione. In Normal Ctrl+W resta il prefisso delle finestre.
  set("i", "<C-w>", "<C-o>gh<Cmd>lua require('ide.intellij').extend()<CR>", "Extend Selection")
  set("s", "<C-w>", M.extend, "Extend Selection")
  shared("<C-w>", M.extend, "Extend Selection")
  set({ "x", "s" }, "<C-S-w>", M.shrink, "Shrink Selection")

  -- Righe
  set("i", "<S-CR>", "<C-o>o", "New Line Below")
  set("i", "<C-S-CR>", "<C-o>o", "New Line Below")
  set("i", "<C-M-CR>", "<C-o>O", "New Line Above")
  set("n", "<S-CR>", "o", "New Line Below")
  set("n", "<C-M-CR>", "O", "New Line Above")
  set("i", "<C-CR>", "<C-g>u<CR><C-o>k<End>", "Split Line")
  set({ "n", "x" }, "<C-S-j>", "J", "Join Lines")
  set("i", "<C-S-j>", "<C-o>J", "Join Lines")
  set("s", "<C-S-j>", "<Esc>gvJ", "Join Lines")
  set("n", "<C-S-u>", "g~iw", "Toggle Case")
  set("i", "<C-S-u>", "<C-o>g~iw", "Toggle Case")
  set("x", "<C-S-u>", "~", "Toggle Case")
  set("s", "<C-S-u>", "<C-g>~", "Toggle Case")
  set("n", "<C-M-i>", "==", "Auto-Indent")
  set("i", "<C-M-i>", "<C-o>==", "Auto-Indent")
  set("x", "<C-M-i>", "=", "Auto-Indent")
  set("n", "<M-S-Insert>", "<C-v>", "Column Selection")
  set("i", "<M-S-Insert>", "<C-o><C-v>", "Column Selection")
  set("i", "<C-Up>", "<C-x><C-y>", "Scroll Up")
  set("i", "<C-Down>", "<C-x><C-e>", "Scroll Down")

  -- Suggerimenti e modelli
  set("i", "<C-S-Space>", here(function() require("blink.cmp").show() end), "Suggestions")
  set("i", "<C-j>", here(function() require("blink.cmp").show({ providers = { "snippets" } }) end), "Live Templates")
  -- In un terminale Ctrl+H è Backspace: solo nella finestra grafica.
  if vim.g.neovide then set("i", "<C-h>", call(function() vim.lsp.buf.typehierarchy("subtypes") end), "Type Hierarchy") end
end

-- Durante una pausa del debugger F7, F8 e F9 fanno quello che fanno in IntelliJ. Altrimenti `otherwise`.
function M.debug_key(step, otherwise)
  return go(function() return function() if paused() then require("dap")[step]() else otherwise() end end end)
end
M.go, M.call = go, call

-- Ctrl+B: se c'è una finestra di documentazione la scorre, altrimenti va alla dichiarazione.
M.declaration = go(menu("Navigate", "Declaration"))

return M
