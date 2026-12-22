-- End-to-end tests: they open the whole editor, press keys and click like a person, and look at the screen.
-- They work the same way on Linux, macOS and Windows. Run them after the installer: they use its plugins and tools.
--   nvim -l tests/e2e.lua               the configuration in this folder
--   nvim -l tests/e2e.lua --installed   the configuration installed on this computer
--   nvim -l tests/e2e.lua menu git      only these groups
-- The editor is hidden and uses temporary settings and projects: yours are not touched.
local here = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(vim.uv.fs_realpath(arg[0]))))
local windows = vim.fn.has("win32") == 1
local installed, only = false, {}
for _, value in ipairs(arg) do
  if value == "--installed" then installed = true else only[value] = true end
end

local root = vim.fs.normalize(vim.fn.tempname())
vim.fn.mkdir(root, "p")
root = vim.fs.normalize(vim.uv.fs_realpath(root))
local function path(...) return vim.fs.joinpath(root, ...) end
local function write(name, text)
  vim.fn.mkdir(vim.fs.dirname(path(name)), "p")
  vim.fn.writefile(vim.split(text, "\n"), path(name))
end
local function sleep(ms) vim.wait(ms, function() return false end) end

local passed, failed, group = 0, {}, ""
local function check(name, ok, detail)
  if ok then passed = passed + 1 else failed[#failed + 1] = group .. ": " .. name end
  local reason = not ok and detail ~= nil and "\n      " .. vim.inspect(detail):gsub("%s+", " "):sub(1, 500) or ""
  io.stdout:write(("  %s  %s%s\n"):format(ok and "OK" or "KO", name, reason))
  io.stdout:flush()
end

-- The editor under test.
local Editor = {}
Editor.__index = Editor
local serial = 0
local function open(folder, file, state)
  serial = serial + 1
  local self = setmetatable({ state = state or path("state-" .. serial) }, Editor)
  vim.fn.mkdir(vim.fs.joinpath(self.state, windows and "nvim-data" or "nvim"), "p")
  local address = windows and ([[\\.\pipe\neovim-ide-test-%d-%d]]):format(vim.fn.getpid(), serial) or path("socket-" .. serial)
  local env = {
    XDG_STATE_HOME = self.state, XDG_CACHE_HOME = vim.fs.joinpath(self.state, "cache"), IDE_GUI = "1", IDE_PROJECTS = path("projects"), GH_CONFIG_DIR = path("gh"),
    GIT_CONFIG_GLOBAL = path("gitconfig"), GIT_CONFIG_NOSYSTEM = "1", NVIM = "", NVIM_APPNAME = "",
  }
  if not installed then env.XDG_CONFIG_HOME = here end
  local cmd = { vim.v.progpath, "--headless", "--listen", address }
  if file then cmd[#cmd + 1] = file end
  self.job = vim.fn.jobstart(cmd, { cwd = path(folder), env = env })
  vim.wait(20000, function()
    local ok, channel = pcall(vim.fn.sockconnect, "pipe", address, { rpc = true })
    self.channel = ok and channel or nil
    return ok and channel > 0
  end, 100)
  assert(self.channel, "Neovim did not start")
  -- Without a real window the event that completes the start is sent by hand.
  self:lua([[vim.o.columns, vim.o.lines = 170, 45 vim.api.nvim_exec_autocmds("UIEnter", {})]])
  assert(self:wait([[return package.loaded["ide"] ~= nil and vim.o.tabline ~= ""]], 30000), "The window did not appear")
  sleep(900)
  return self
end
function Editor:lua(code, ...)
  if vim.rpcrequest(self.channel, "nvim_get_mode").blocking then
    vim.rpcrequest(self.channel, "nvim_input", "<Esc>")
    sleep(100)
  end
  return vim.rpcrequest(self.channel, "nvim_exec_lua", code, { ... })
end
function Editor:keys(keys, pause)
  vim.rpcrequest(self.channel, "nvim_input", keys)
  sleep(pause or 350)
end
function Editor:wait(code, timeout)
  return (vim.wait(timeout or 8000, function()
    local ok, value = pcall(self.lua, self, code)
    return ok and value and value ~= vim.NIL
  end, 150))
end
function Editor:screen()
  return self:lua([[
    vim.cmd.redraw()
    local out = {}
    for row = 1, vim.o.lines do
      local line = {}
      for col = 1, vim.o.columns do line[col] = vim.fn.screenstring(row, col) end
      out[row] = line
    end
    return out]])
end
function Editor:row(row) return table.concat(self:screen()[row + 1]) end
-- Row and column of a text on the screen, from 0.
function Editor:find(text, from_row)
  for row, cells in ipairs(self:screen()) do
    local at = row > (from_row or 0) and table.concat(cells):find(text, 1, true)
    if at then
      local bytes = 1
      for col, cell in ipairs(cells) do
        if bytes >= at then return row - 1, col - 1 end
        bytes = bytes + #cell
      end
    end
  end
end
function Editor:mouse(row, col, button)
  for _, action in ipairs({ "press", "release" }) do
    vim.rpcrequest(self.channel, "nvim_input_mouse", button or "left", action, "", 0, row, col)
    sleep(80)
  end
  sleep(400)
end
function Editor:click(text, from_row)
  local row, col = self:find(text, from_row)
  if row then self:mouse(row, col + 1) end
  return row ~= nil
end
function Editor:windows()
  return self:lua([[
    local out = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do out[#out + 1] = vim.bo[vim.api.nvim_win_get_buf(win)].filetype end
    return out]])
end
function Editor:shows(filetype, timeout)
  return (vim.wait(timeout or 8000, function() return vim.tbl_contains(self:windows(), filetype) end, 150))
end
function Editor:popup() return self:lua([[return require("ide.popup").current()]]) end
function Editor:text() return self:lua([[return vim.api.nvim_buf_get_lines(0, 0, -1, false)]]) end
function Editor:close()
  local errors = self:lua([[
    local out = {}
    for _, item in ipairs(Snacks.notifier.get_history()) do if item.level == "error" then out[#out + 1] = item.msg:sub(1, 300) end end
    for line in vim.fn.execute("messages"):gmatch("[^\n]+") do if line:find("^E%d+:") or line:find("stack traceback") then out[#out + 1] = line end end
    return out]])
  check("no errors", #errors == 0, errors)
  pcall(vim.rpcnotify, self.channel, "nvim_command", "qall!")
  if vim.fn.jobwait({ self.job }, 5000)[1] == -1 then vim.fn.jobstop(self.job) end
end

write("app/hello.js", 'function greet(name) {\n  return "Hello " + name;\n}\n\nconsole.log(greet("world"));')
write("app/README.md", "# Title\n\nText with **bold** and a [link](#the-end).\n\n- [x] done\n\n| A | B |\n|---|---|\n| one | two |\n\n" .. ("line\n\n"):rep(60) .. "## The end\n\nLast line.")
write("app/src/main/java/org/example/Base.java", "package org.example;")
write("app/conflict.txt", "before\n<<<<<<< HEAD\nmine\n=======\ntheirs\n>>>>>>> other\nafter")
write("app/keys.txt", "one\ntwo\nthree")
write("projects/.keep", "")

local tests, order = {}, { "start", "menu", "panels", "keys", "settings", "markdown", "file", "conflict", "git", "run", "debug", "language", "java", "session" }

function tests.start()
  local editor = open("app", "hello.js")
  local bar = editor:row(0)
  check("bar with menus, project and buttons", bar:find("File", 1, true) and bar:find("Tools", 1, true) and bar:find("app", 1, true), bar)
  check("tab of the open file", editor:row(1):find("hello.js", 1, true) ~= nil, editor:row(1))
  check("Project panel", editor:shows("snacks_layout_box"), editor:windows())
  check("icon stripe", editor:shows("ide_stripe"), editor:windows())
  check("colours in the code", editor:wait([[return vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil]]))
  editor:close()
end

function tests.menu()
  local editor = open("app", "hello.js")
  for _, name in ipairs(editor:lua([[return require("ide.menu").order]])) do
    editor:click(" " .. name .. " ")
    check(name .. " opens", editor:popup() == name, editor:popup())
    editor:keys("<Esc>", 150)
  end
  editor:keys("<Space>fa", 900)
  editor:keys("zen mode", 700)
  check("Find Action finds a command", editor:find("Zen Mode", 2) ~= nil)
  editor:keys("<Esc><Esc>")
  local row, col = editor:find("greet", 2)
  editor:mouse(row, col, "right")
  check("right click menu", editor:popup() == "PopUp", editor:popup())
  editor:keys("<Esc>")
  editor:close()
end

function tests.panels()
  local editor = open("app", "hello.js")
  local expected = { commit = "ide_changes", structure = "trouble", tests = "neotest-summary", database = "dbui", terminal = "ide_terminal", problems = "trouble", git = "ide_log" }
  for name, filetype in vim.spairs(expected) do
    editor:lua([[require("ide.tools").show(...)]], name)
    check(name .. " opens", editor:shows(filetype), editor:windows())
    editor:lua([[require("ide.tools").hide(...)]], name)
    sleep(250)
    check(name .. " closes", not vim.tbl_contains(editor:windows(), filetype), editor:windows())
  end
  editor:close()
end

function tests.keys()
  local editor = open("app", "keys.txt")
  local function starts(keys, expected, name)
    editor:lua([[vim.cmd("stopinsert") vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two", "three" }) vim.api.nvim_win_set_cursor(0, { 1, 0 })]])
    editor:keys(keys)
    editor:keys("<C-\\><C-n>", 150)
    check(name, vim.deep_equal(editor:text(), expected), editor:text())
  end
  starts("i<C-d>", { "one", "one", "two", "three" }, "Ctrl+D duplicates the line")
  starts("i<C-y>", { "two", "three" }, "Ctrl+Y deletes the line")
  starts("i<M-S-Down>", { "two", "one", "three" }, "Alt+Shift+Down moves the line")
  starts("i<C-S-j>", { "one two", "three" }, "Ctrl+Shift+J joins the lines")
  starts("ix<C-z>", { "one", "two", "three" }, "Ctrl+Z undoes")
  starts("i<C-a><Del>", { "" }, "Ctrl+A selects everything")
  starts("i<S-End>X", { "X", "two", "three" }, "Shift+End selects, typing replaces")
  starts("dd", { "two", "three" }, "Neovim keys still work")
  editor:lua([[vim.cmd("edit!")]])
  editor:close()
end

function tests.settings()
  local editor = open("app", "hello.js")
  editor:lua([[require("ide.settings").open()]])
  check("the window opens", editor:shows("ide_settings"), editor:windows())
  editor:click("‹ Dark ›", 2)
  check("light theme", editor:lua([[return vim.o.background]]) == "light")
  editor:keys("<Esc>")
  local file = editor:lua([[return vim.fs.joinpath(vim.fn.stdpath("state"), "ide.json")]])
  check("the test settings are temporary", vim.startswith(vim.fs.normalize(file), root), file)
  check("the choice is saved", vim.json.decode(table.concat(vim.fn.readfile(file), "")).theme == "light")
  editor:keys("<C-=>")
  check("zoom", editor:lua([[return require("ide.state").get("zoom")]]) > 1)
  editor:close()
end

function tests.markdown()
  local editor = open("app", "README.md")
  local text = [[
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.bo[buf].filetype == "ide_markdown" then return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end
    end
    return ""]]
  check("editor and preview side by side", editor:shows("ide_markdown") and editor:lua([[return vim.bo.filetype]]) == "markdown", editor:windows())
  local page = editor:lua(text)
  check("formatted text", page:find("Text with bold and a link", 1, true) and page:find("┌", 1, true) and not page:find("**", 1, true), page:sub(1, 300))
  editor:keys("ggONew words<Esc>", 700)
  check("the preview follows the writing", editor:lua(text):find("New words", 1, true) ~= nil)
  editor:lua([[require("ide.markdown").set("preview")]])
  sleep(500)
  check("preview only", editor:lua([[return vim.bo.filetype]]) == "ide_markdown", editor:windows())
  editor:click("link", 2)
  check("internal link", editor:lua([[return vim.api.nvim_get_current_line()]]):find("The end", 1, true) ~= nil)
  editor:lua([[require("ide.markdown").set("editor")]])
  sleep(500)
  check("editor only", not vim.tbl_contains(editor:windows(), "ide_markdown"), editor:windows())
  editor:close()
end

function tests.file()
  local editor = open("app", "src/main/java/org/example/Base.java")
  editor:lua([[vim.ui.input = function(_, done) done("Account") end]])
  editor:keys("<Space>fn", 600)
  check("list of file types", editor:popup() == "new", editor:popup())
  editor:click("Java Class")
  local ready = editor:wait([[return vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "Account.java"]])
  local lines = editor:text()
  check("Java class with its package", ready and lines[1] == "package org.example;" and vim.tbl_contains(lines, "public class Account {"), lines)
  editor:keys("<Esc>")
  editor:keys("<Space>bd", 700)
  editor:keys("<Space>bu", 700)
  check("opens a closed tab again", editor:lua([[return vim.fs.basename(vim.api.nvim_buf_get_name(0))]]) == "Account.java")
  editor:close()
end

function tests.conflict()
  local editor = open("app", "conflict.txt")
  check("buttons on the conflict", editor:find("Accept Yours") ~= nil)
  editor:click("Accept Theirs")
  local saved = vim.fn.readfile(path("app/conflict.txt"))
  check("keeps the chosen version", vim.deep_equal(saved, { "before", "theirs", "after" }), saved)
  editor:close()
end

-- No commits here: the test only looks at how the panel reads the repository.
function tests.git()
  write("repository/one.txt", "one")
  vim.system({ "git", "init", "-q", "-b", "trunk" }, { cwd = path("repository") }):wait()
  local editor = open("repository", "one.txt")
  check("branch in the bar", editor:wait([[return require("ide.git").info.branch == "trunk"]]) and editor:row(0):find("trunk", 1, true) ~= nil, editor:row(0))
  editor:keys("<Space>gc", 900)
  check("the Commit panel lists the file", editor:shows("ide_changes") and editor:find("one.txt", 2) ~= nil)
  editor:close()
end

function tests.run()
  local editor = open("app", "hello.js")
  editor:lua([[require("ide.run").run_file()]])
  check("the program runs and its output appears", editor:wait([[
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].buftype == "terminal" and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("Hello world", 1, true) then return true end
    end]], 20000), editor:windows())
  editor:close()
end

function tests.language()
  local editor = open("app", "hello.js")
  local attached = editor:wait([[local c = vim.lsp.get_clients({ bufnr = 0, name = "vtsls" })[1] return c ~= nil and c.initialized]], 40000)
  check("JavaScript server", attached)
  if attached then
    editor:lua([[vim.api.nvim_buf_set_lines(0, -1, -1, false, { "greet(;" })]])
    check("reports a mistake", editor:wait([[return #vim.diagnostic.get(0, { severity = 1 }) > 0]], 30000))
    editor:lua([[vim.cmd("edit!")]])
  end
  editor:close()
end

function tests.java()
  if vim.fn.executable("java") == 0 then return check("skipped: Java is not installed", true) end
  write("java/Main.java", 'public class Main {\n    public static void main(String[] args) {\n        int number = "text";\n    }\n}')
  local editor = open("java", "Main.java")
  check("Java server", editor:wait([[local c = vim.lsp.get_clients({ bufnr = 0, name = "jdtls" })[1] return c ~= nil and c.initialized]], 90000))
  check("reports a mistake", editor:wait([[return #vim.diagnostic.get(0, { severity = 1 }) > 0]], 90000))
  editor:close()
end

function tests.debug()
  write("python/program.py", "def add(a, b):\n    total = a + b\n    return total\n\n\nvalue = add(1, 2)\nprint(value)")
  local editor = open("python", "program.py")
  editor:lua([[vim.api.nvim_win_set_cursor(0, { 2, 0 }) require("dap").toggle_breakpoint() require("ide.run").debug()]])
  local line = [[local session = require("dap").session() local frame = session and session.current_frame return frame and frame.line == %d]]
  check("stops on the breakpoint", editor:wait(line:format(2), 40000))
  editor:keys("<F8>")
  check("F8 goes to the next line", editor:wait(line:format(3), 10000))
  editor:keys("<F9>")
  check("F9 runs to the end", editor:wait([[return require("dap").session() == nil]], 15000))
  editor:close()
end

function tests.session()
  local editor = open("projects")
  editor:lua([[require("ide.project").open(...)]], path("app"))
  sleep(900)
  editor:lua([[vim.o.columns = 72]])
  sleep(500)
  check("the hints fit in a small window", editor:find("Space Space", 2) ~= nil, editor:screen() and vim.tbl_map(table.concat, vim.list_slice(editor:screen(), 8, 16)))
  editor:lua([[vim.o.columns = 170]])
  sleep(300)
  editor:lua([[vim.cmd.edit("hello.js")]])
  sleep(500)
  pcall(vim.rpcnotify, editor.channel, "nvim_input", "<Esc>:qa<CR>")
  local code = vim.fn.jobwait({ editor.job }, 10000)[1]
  check("closes", code == 0, code)
  -- Same memory, new start: the last project comes back with its file.
  local again = open("projects", nil, editor.state)
  check("opens the last project and its file", again:wait([[
    return vim.fs.basename(vim.fn.getcwd()) == "app" and vim.iter(vim.api.nvim_list_bufs()):any(function(buf) return vim.fs.basename(vim.api.nvim_buf_get_name(buf)) == "hello.js" end)]], 10000),
    again:lua([[return vim.fn.getcwd()]]))
  again:close()
end

for _, name in ipairs(order) do
  if not next(only) or only[name] then
    group = name
    io.stdout:write(name .. "\n")
    local ok, message = pcall(tests[name])
    if not ok then check("runs to the end", false, message) end
  end
end
vim.fn.delete(root, "rf")
io.stdout:write(("\n%d end-to-end tests passed, %d failed\n"):format(passed, #failed))
for _, name in ipairs(failed) do io.stdout:write("  KO  " .. name .. "\n") end
os.exit(#failed == 0 and 0 or 1)
