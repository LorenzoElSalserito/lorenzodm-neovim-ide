-- Menu a tendina e menu del tasto destro. Ogni voce: { etichetta, tasto, azione }.
-- `false` è un separatore. L'azione è una funzione oppure i tasti da premere.
-- I tasti mostrati sono quelli di Neovim e LazyVim: il menu serve anche a impararli.
local M = {}
local A = require("ide.actions")
local src = A.in_source
local function cmd(text) return function() vim.cmd(text) end end
local function lsp(name) return src(function() vim.lsp.buf[name]() end) end
local function pick(name) return src(function() Snacks.picker[name]() end) end
local function dap(name, ...) local args = { ... } return src(function() require("dap")[name](unpack(args)) end) end
local function git(name) return function() require("ide.git")[name]() end end
local function in_repo(fn) return function(...) return require("ide.git").need_root(fn)(...) end end
local function with_history(fn) return function(...) return require("ide.git").need_commits(fn)(...) end end
local function own(name) return function() require("ide.editor")[name]() end end
local function keys(text) return { n = text } end
-- Come `keys`, ma se il comando non ha niente da fare lo dice a parole.
local function try(text, otherwise)
  return src(function() if not pcall(vim.cmd.normal, { text, bang = true }) then vim.notify(otherwise) end end)
end
-- Comando di un plugin, presente solo nei progetti che lo usano.
local function available(name) return function() return vim.fn.exists(":" .. name) == 2 end end
local function selected(label, text) return { n = function() require("ide.editor").needs_selection(label)() end, v = text } end
local function hub(name) return function() require("ide.github")[name]() end end
local function run(name) return src(function() require("ide.run")[name]() end) end
local clipboard = {
  { "Cut", "Ctrl+X", { n = '"+dd', v = '"+x' } },
  { "Copy", "Ctrl+C", { n = '"+yy', v = '"+y' } },
  { "Paste", "Ctrl+V", { n = '"+p', v = '"+P' } },
}

M.order = { "File", "Edit", "View", "Navigate", "Code", "Refactor", "Run", "Git", "Tools", "Help" }
M.menus = {
  File = {
    { "New…", "Space f n", A.new_file },
    { "Open File…", "", A.open_file },
    { "Recent Files", "Space f r", A.recent_files },
    false,
    { "New Project…", "", function() require("ide.project").create() end },
    { "Open Project…", "", A.open_project },
    { "Clone Repository…", "", hub("clone") },
    { "Recent Projects", "Space f p", pick("projects") },
    { "Close Project", "", function() require("ide.project").close() end },
    false,
    { "Save", ":w", src(cmd("update")) },
    { "Save All", ":wa", cmd("wall") },
    false,
    { "Settings…", "", A.settings },
    false,
    { "Close Tab", "Space b d", src(function() Snacks.bufdelete() end) },
    { "Reopen Closed Tab", "Space b u", own("reopen_tab") },
    { "Exit", "Space q q", cmd("confirm qall") },
  },
  Edit = {
    { "Undo", "u", src(cmd("undo")) },
    { "Redo", "Ctrl+R", src(cmd("redo")) },
    { "Local History", "Space s u", pick("undo") },
    false, clipboard[1], clipboard[2], clipboard[3],
    { "Paste from History…", "Space s \"", pick("registers") },
    { "Select All", "g g V G", { n = "ggVG", v = "<Esc>ggVG" } },
    false,
    { "Find in File", "/", pick("lines") },
    { "Replace in File", "", src(function() require("grug-far").open({ prefills = { paths = vim.fn.expand("%") } }) end) },
    { "Find in Files", "Space /", A.find_text },
    { "Replace in Files", "Space s r", cmd("GrugFar") },
    false,
    { "Extend Selection", "Ctrl+Space", keys("<C-Space>") },
    { "Add Cursor at Next Match", "Ctrl+N", keys("<C-n>") },
    { "Cursors at All Matches", "Space c n", keys("<leader>cn") },
  },
  View = {
    { "Project", "Space e", A.project },
    { "Commit", "Space g c", A.commit },
    { "Structure", "Space c s", A.structure },
    { "Tests", "Space t s", A.tests },
    { "Database", "Space D", A.database },
    false,
    { "Terminal", "Ctrl+/", A.terminal },
    { "Problems", "Space x x", A.problems },
    { "Git History", "Space g l", A.git },
    { "Debugger", "Space d u", function() require("ide.tools").toggle("debug") end },
    false,
    { "Split Right", "Space |", src(cmd("vsplit")) },
    { "Split Down", "Space -", src(cmd("split")) },
    { "Markdown: Editor, Both, Preview", "Space m m", src(function() require("ide.markdown").cycle() end) },
    { "Markdown in Browser", "Space c p", function() require("ide.markdown").browser() end },
    { "Hide All Panels", "", function() require("ide.tools").hide_all() end },
    { "Wrap Long Lines", "Space u w", function() require("ide.settings").set("wrap", not require("ide.state").get("wrap")) end },
    { "Zen Mode", "Space u z", src(function() Snacks.zen() end) },
    { "Maximize Editor", "Space u Z", src(function() Snacks.zen.zoom() end) },
    { "Full Screen", "", own("full_screen") },
    false,
    { "Zoom In", "Ctrl+=", function() require("ide.settings").zoom(0.1) end },
    { "Zoom Out", "Ctrl+-", function() require("ide.settings").zoom(-0.1) end },
    { "Reset Zoom", "Ctrl+0", function() require("ide.settings").zoom(0) end },
    { "Switch Light / Dark Theme", "Space u b", A.theme },
  },
  Navigate = {
    { "Search Everywhere", "Space Space", A.search },
    { "Find Action", "Space f a", own("find_action") },
    { "File", "Space f f", A.find_file },
    { "Open Tabs", "Space ,", pick("buffers") },
    { "Symbol in File", "Space s s", pick("lsp_symbols") },
    { "Symbol in Project", "Space s S", pick("lsp_workspace_symbols") },
    { "Line…", ":42", src(A.goto_line) },
    false,
    { "Declaration", "g d", pick("lsp_definitions") },
    { "Implementation", "g I", pick("lsp_implementations") },
    { "Usages", "g r", pick("lsp_references") },
    { "Type Declaration", "g y", pick("lsp_type_definitions") },
    { "Callers", "g a i", pick("lsp_incoming_calls") },
    { "Called Functions", "g a o", pick("lsp_outgoing_calls") },
    false,
    { "Toggle Bookmark", "Space b m", src(own("bookmark")) },
    { "Bookmarks", "Space s m", own("bookmarks") },
    { "Recent Locations", "Space s j", pick("jumps") },
    { "Last Edit Location", "g ;", try("g;", "Nothing edited in this file yet") },
    false,
    { "Back", "Ctrl+O", { n = "<C-o>" } },
    { "Forward", "Ctrl+I", { n = "<C-i>" } },
    { "Next Function", "] f", keys("]f") },
    { "Previous Function", "[ f", keys("[f") },
    { "Next Problem", "] d", src(function() vim.diagnostic.jump({ count = 1, float = true }) end) },
    { "Previous Problem", "[ d", src(function() vim.diagnostic.jump({ count = -1, float = true }) end) },
    { "Open File in Project Panel", "", A.locate },
  },
  Code = {
    { "Show Quick Fixes", "Space c a", lsp("code_action") },
    { "Generate…", "Space c A", src(function() vim.lsp.buf.code_action({ context = { only = { "source" }, diagnostics = {} } }) end) },
    { "Optimize Imports", "Space c o", src(function() vim.lsp.buf.code_action({ apply = true, context = { only = { "source.organizeImports" }, diagnostics = {} } }) end) },
    { "Reformat File", "Space c f", src(function() LazyVim.format({ force = true }) end) },
    false,
    { "Comment Line", "g c c", { n = "gcc", v = "gc" } },
    { "Surround With…", "g s a", { n = "gsaiw", v = "gsa" } },
    { "Duplicate Line", "y y p", { n = "yyp", v = "y'>p" } },
    { "Delete Line", "d d", { n = "dd", v = "d" } },
    { "Join Lines", "J", { n = "J", v = "J" } },
    { "Move Line Down", "Alt+J", { n = "<A-j>", v = "<A-j>" } },
    { "Move Line Up", "Alt+K", { n = "<A-k>", v = "<A-k>" } },
    false,
    { "Fold or Unfold", "z a", try("za", "There is no block to fold here") },
    { "Fold All", "z M", keys("zM") },
    { "Unfold All", "z R", keys("zR") },
    false,
    { "Parameter Info", "g K", lsp("signature_help") },
    { "Quick Documentation", "K", lsp("hover") },
    { "Problem Details", "Space c d", src(function() vim.diagnostic.open_float() end) },
  },
  Refactor = {
    { "Refactor This…", "", src(function() vim.lsp.buf.code_action({ context = { only = { "refactor" }, diagnostics = {} } }) end) },
    false,
    { "Rename…", "Space c r", lsp("rename") },
    { "Rename File…", "Space c R", src(function() Snacks.rename.rename_file() end) },
    false,
    { "Extract Variable", "Space r x", selected("Extract Variable", "<leader>rx") },
    { "Extract Function", "Space r f", selected("Extract Function", "<leader>rf") },
    { "Inline Variable", "Space r i", keys("<leader>ri") },
  },
  Run = {
    { "Run", "F6", A.run },
    { "Debug / Resume", "F5", A.debug },
    { "Debug With…", "Space d c", run("debug_with") },
    { "Stop", "F8", A.stop },
    { "Run Task…", "Space o o", function() require("ide.run").choose() end },
    { "Task List", "Space o w", cmd("OverseerToggle! right") },
    { "Run Command…", "F7", run("command") },
    { "Add Configuration…", "", run("add") },
    false,
    { "Toggle Breakpoint", "F9", dap("toggle_breakpoint") },
    { "Conditional Breakpoint…", "Space d B", src(A.conditional_breakpoint) },
    { "Log Point…", "Space d L", src(own("log_point")) },
    { "View Breakpoints", "Space d v", own("breakpoints") },
    { "Remove All Breakpoints", "", dap("clear_breakpoints") },
    false,
    { "Run to Cursor", "Space d C", dap("run_to_cursor") },
    { "Step Over", "F10", dap("step_over") },
    { "Step Into", "F11", dap("step_into") },
    { "Step Out", "F12", dap("step_out") },
    { "Evaluate", "Space d e", src(function() require("dapui").eval() end) },
    { "Watches", "", src(function() require("dapui").float_element("watches", { enter = true }) end) },
    false,
    { "Run Tests in File", "Space t t", src(function() require("neotest").run.run(vim.fn.expand("%")) end) },
    { "Run Nearest Test", "Space t r", src(function() require("neotest").run.run() end) },
  },
  Git = {
    { "Commit…", "Space g c", function() require("ide.tools").show("commit") end },
    { "Push…", "Space g U", git("push") },
    { "Update Project…", "Space g u", git("update") },
    { "Fetch", "", git("fetch") },
    false,
    { "New Branch…", "", git("new_branch") },
    { "Branches", "", in_repo(pick("git_branches")) },
    { "Merge Branch…", "", git("merge") },
    { "Merge Conflicts", "Space g m", function() require("ide.conflict").list() end },
    { "Stash Changes…", "Space g z", git("stash") },
    { "Unstash…", "Space g Z", in_repo(pick("git_stash")) },
    false,
    { "History", "Space g l", function() require("ide.tools").show("git") end },
    { "File History", "Space g f", with_history(pick("git_log_file")) },
    { "Annotate File", "Space g h B", with_history(src(function() require("gitsigns").blame() end)) },
    { "History of Line", "Space g b", with_history(pick("git_log_line")) },
    { "Show Changes in Files", "Space g d", in_repo(pick("git_diff")) },
    false,
    { "Share Project on GitHub…", "", hub("share") },
    { "Pull Requests", "Space g p", hub("pull_requests") },
    { "GitHub Account…", "", hub("manage") },
    false,
    { "LazyGit", "Space g g", A.lazygit },
  },
  Tools = {
    { "To Do Comments", "Space s t", src(function() Snacks.picker.todo_comments() end) },
    { "Compare with Clipboard", "", own("compare_clipboard") },
    { "Compare with File…", "", own("compare_file") },
    false,
    { "New Scratch File", "Space .", function() Snacks.scratch() end },
    { "Scratch Files", "Space S", function() Snacks.scratch.select() end },
    { "Send HTTP Request", "Space R s", src(function()
      if vim.bo.filetype ~= "http" and vim.bo.filetype ~= "rest" then return vim.notify("Open a .http file first, or create one with File, New…") end
      require("kulala").run()
    end) },
    { "Containers and Recipes…", "Space o m", keys("<leader>om") },
    false,
    { "Add Package…", "", function() require("ide.scaffold").add_package() end },
    { "Spring Beans and Endpoints…", "", src(function() vim.cmd("SpringBoot") end), when = available("SpringBoot") },
    { "Reload Java Project", "", src(function() require("ide.run").reload_java() end), when = function() return #vim.lsp.get_clients({ name = "jdtls" }) > 0 end },
    { "Choose .NET Solution…", "", src(function() vim.cmd("Roslyn target") end), when = available("Roslyn") },
    false,
    { "Set Up Languages…", "", function() require("ide.languages").ask() end, when = function() return require("ide.bundle").root ~= nil end },
    { "Language Tools", "Space c m", cmd("Mason") },
    { "Language Packs", ":LazyExtras", cmd("LazyExtras") },
    { "Plugins", "Space l", cmd("Lazy") },
  },
  Help = {
    { "Find Action", "Space f a", own("find_action") },
    { "Learn Neovim (Tutorial)", ":Tutor", src(cmd("Tutor")) },
    { "Keyboard Shortcuts", "Space s k", A.shortcuts },
    { "Search Help", "Space s h", pick("help") },
    { "Messages", "Space n", function() Snacks.notifier.show_history() end },
    { "Check Installation", "", cmd("checkhealth ide") },
  },
}

M.menus.PopUp = {
  { "Show Quick Fixes", "Space c a", lsp("code_action") },
  { "Go to Declaration", "g d", pick("lsp_definitions") },
  { "Find Usages", "g r", pick("lsp_references") },
  { "Rename…", "Space c r", lsp("rename") },
  { "Extract Variable", "Space r x", selected("Extract Variable", "<leader>rx") },
  { "Extract Function", "Space r f", selected("Extract Function", "<leader>rf") },
  { "Reformat File", "Space c f", src(function() LazyVim.format({ force = true }) end) },
  false, clipboard[1], clipboard[2], clipboard[3],
  false,
  { "Run This File", "", run("run_file") },
  { "Debug", "F5", A.debug },
  { "Toggle Breakpoint", "F9", dap("toggle_breakpoint") },
  { "Open in Project Panel", "", A.locate },
  { "Local History", "Space s u", pick("undo") },
}

-- Tasto destro nel pannello Project: preme i tasti dell'albero sulla riga cliccata.
M.menus.IdeProject = {
  { "Open", "Enter", { n = "<CR>" } },
  { "New…", "", own("new") },
  { "New File or Folder…", "a", { n = "a" } },
  { "Rename…", "r", { n = "r" } },
  { "Copy…", "c", { n = "c" } },
  { "Move…", "m", { n = "m" } },
  { "Delete", "d", { n = "d" } },
  false,
  { "Find in Folder", "Space /", { n = "<leader>/" } },
  { "Show Hidden Files", "H", { n = "H" } },
  { "Collapse All", "Z", { n = "Z" } },
  { "Open in System App", "o", { n = "o" } },
}

M.tab_buf = 0
local function others(keep) return function() Snacks.bufdelete({ filter = function(buf) return not keep(buf) and vim.bo[buf].buftype == "" end }) end end
M.menus.IdeTabs = {
  { "Close", "", function() Snacks.bufdelete(M.tab_buf) end },
  { "Close Others", "", others(function(buf) return buf == M.tab_buf end) },
  { "Close All", "", others(function() return false end) },
  { "Reopen Closed Tab", "Space b u", own("reopen_tab") },
  false,
  { "Copy Path", "", function() vim.fn.setreg("+", vim.api.nvim_buf_get_name(M.tab_buf)) end },
}

M.menus.IdeMain = vim.tbl_map(function(name)
  return { name, "\u{eab6}", function() M.open(name) end }
end, M.order)

-- Colonna di partenza di ogni titolo nella barra dei menu. La scrive ide.bars.
M.columns = {}

local function title_at(pos)
  if pos.screenrow ~= 1 then return end
  for name, col in pairs(M.columns) do
    if pos.screencol > col and pos.screencol <= col + #name + 2 then return name end
  end
end

-- Voci di un menu, senza quelle che nel progetto aperto non servono.
function M.items(name)
  return vim.tbl_filter(function(item) return not item or not item.when or item.when() end, M.menus[name])
end

-- Apre il menu sotto il suo titolo, oppure nel punto del mouse.
function M.open(name)
  local popup = require("ide.popup")
  local items = M.items(name)
  if not M.columns[name] then
    local pos = vim.fn.getmousepos()
    return popup.open(items, { name = name, row = math.max(1, pos.screenrow), col = pos.screencol - 1 })
  end
  popup.open(items, {
    name = name, row = 1, col = M.columns[name],
    on_side = function(delta)
      local index = vim.fn.index(M.order, name)
      M.open(M.order[(index + delta) % #M.order + 1])
    end,
    on_hover = function(pos)
      local other = title_at(pos)
      if other and other ~= name then M.open(other) end
    end,
    on_title = function(pos) return title_at(pos) == name end,
  })
end

-- Tasto destro nell'editor. Sulle barre lascia agire i clic delle schede.
function M.context()
  local pos = vim.fn.getmousepos()
  local on_text = pos.winid ~= 0 and pos.line > 0 and vim.bo[vim.api.nvim_win_get_buf(pos.winid)].buftype == ""
  if not on_text then return vim.api.nvim_feedkeys(vim.keycode("<RightMouse>"), "n", false) end
  local visual = vim.fn.mode():find("[vV\22sS\19]") ~= nil
  if not visual then
    vim.api.nvim_set_current_win(pos.winid)
    vim.api.nvim_win_set_cursor(pos.winid, { pos.line, math.max(0, pos.column - 1) })
  end
  M.open("PopUp")
end

return M
