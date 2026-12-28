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
local current, explained = nil, {}
local function check(name, ok, detail)
  if ok then passed = passed + 1 else failed[#failed + 1] = group .. ": " .. name end
  local reason = not ok and detail ~= nil and "\n      " .. vim.inspect(detail):gsub("%s+", " "):sub(1, 500) or ""
  io.stdout:write(("  %s  %s%s\n"):format(ok and "OK" or "KO", name, reason))
  io.stdout:flush()
  -- The first two failures of each editor also print what the editor knows: the machine that ran the test is gone afterwards.
  if not ok and current and not current.dead and (explained[current] or 0) < 2 then
    explained[current] = (explained[current] or 0) + 1
    local done, problem = pcall(current.explain, current)
    if not done then io.stdout:write("      No details: " .. tostring(problem) .. "\n") end
  end
end
local function show(title, lines)
  io.stdout:write("      " .. title .. "\n")
  for _, line in ipairs(#lines > 0 and lines or { "nothing" }) do io.stdout:write("        " .. line:gsub("%s+", " "):sub(1, 1200) .. "\n") end
  io.stdout:flush()
end
local function last(lines, count) return vim.list_slice(lines, math.max(1, #lines - count + 1)) end

-- The editor under test.
local Editor = {}
Editor.__index = Editor
local serial = 0
-- An editor that does not answer for a minute is stuck: it is closed, its test fails, and the next one starts.
local LIMIT = 60000
-- Every program the editor starts or waits for is written to a file. It is shown only for a stuck editor: the last line tells where.
local TRACE = [[
  local file, began = assert(io.open(..., "a")), vim.uv.hrtime()
  local function note(name, value)
    local text = type(value) == "table" and table.concat(vim.tbl_map(tostring, value), " ") or tostring(value)
    file:write(("%d ms  %s  %s\n"):format((vim.uv.hrtime() - began) / 1e6, name, text:gsub("%s+", " "):sub(1, 200)))
    file:flush()
  end
  local system = vim.system
  vim.system = function(command, ...)
    note("start", command)
    local job = system(command, ...)
    local wait = job.wait
    job.wait = function(...)
      note("wait for", command)
      local result = wait(...)
      note("finished", command)
      return result
    end
    return job
  end
  for name, argument in pairs({ jobstart = 1, serverstart = 1, sockconnect = 2, rpcrequest = 2, system = 1, jobwait = 1 }) do
    local call = vim.fn[name]
    vim.fn[name] = function(...)
      note(name, (select(argument, ...)))
      local result = call(...)
      note(name .. " done", "")
      return result
    end
  end]]
-- From here on every call to Neovim is written too, with its end: "<" closes the line that has the same name.
-- A timer adds where Lua is waiting. If not even the timer writes, Neovim itself is stopped inside the last call.
local TRACE_ALL = [[
  local file, began, writing = assert(io.open(..., "a")), vim.uv.hrtime(), false
  local function note(text)
    file:write(("%d ms  %s\n"):format((vim.uv.hrtime() - began) / 1e6, text))
    file:flush()
  end
  local function wrap(name, call)
    return function(...)
      if writing then return call(...) end
      writing = true
      local first = ...
      local text = type(first) == "table" and table.concat(vim.tbl_map(tostring, first), " ") or type(first) == "function" and "" or tostring(first)
      note("> " .. name .. " " .. text:gsub("%s+", " "):sub(1, 120))
      writing = false
      local result = vim.F.pack_len(call(...))
      note("< " .. name)
      return unpack(result, 1, result.n)
    end
  end
  local fn = vim.fn
  vim.fn = setmetatable({}, { __newindex = fn, __index = function(_, name) return type(fn[name]) == "function" and wrap("fn." .. name, fn[name]) or fn[name] end })
  for name, call in pairs(vim.api) do if not name:find("^nvim__") and name ~= "nvim_get_mode" and name ~= "nvim_get_option_value" then vim.api[name] = wrap(name, call) end end
  for name, call in pairs(vim.uv) do if type(call) == "function" and (name:find("^fs_") or name:find("^os_") or name == "spawn" or name == "run") then vim.uv[name] = wrap("uv." .. name, call) end end
  vim.wait = wrap("vim.wait", vim.wait)
  require = wrap("require", require)
  assert(vim.uv.new_timer()):start(5000, 5000, function() note("still waiting: " .. debug.traceback():gsub("%s+", " "):sub(1, 1500)) end)]]
function Editor:trace_everything()
  self.detailed = true
  self:lua(TRACE_ALL, self.trace)
end
function Editor:request(...)
  local timer, stuck = assert(vim.uv.new_timer()), false
  timer:start(LIMIT, 0, function()
    stuck, self.dead = true, true
    vim.uv.kill(self.pid, "sigkill")
  end)
  local result = vim.F.pack_len(pcall(vim.rpcrequest, self.channel, ...))
  timer:stop()
  timer:close()
  if result[1] then return unpack(result, 2, result.n) end
  if not stuck then error(result[2], 0) end
  local lines = vim.fn.filereadable(self.trace) == 1 and vim.fn.readfile(self.trace) or {}
  local calls, open_calls, waiting = {}, {}, {}
  for _, line in ipairs(lines) do
    local mark, name = line:match("^%d+ ms  ([<>]) (%S+)")
    if mark == ">" then
      open_calls[#open_calls + 1] = { name, line }
    elseif mark == "<" then
      for index = #open_calls, 1, -1 do
        if open_calls[index][1] == name then table.remove(open_calls, index) break end
      end
    end
    if line:find("still waiting: ", 1, true) then waiting = { line } else calls[#calls + 1] = line end
  end
  if self.detailed then
    show("Stuck. Calls that never ended", vim.tbl_map(function(call) return call[2] end, open_calls))
    show("Where Lua is waiting", waiting)
  end
  show("Stuck. The last things it did", last(calls, self.detailed and 40 or 25))
  error(("The editor did not answer for %d seconds"):format(LIMIT / 1000), 0)
end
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
  -- With --embed the editor starts as it does inside Neovide. Without it, on Windows, the programs of the editor
  -- would write to this test and not to their terminal.
  local cmd = { vim.v.progpath, "--embed", "--headless", "--listen", address }
  if file then cmd[#cmd + 1] = file end
  self.job = vim.fn.jobstart(cmd, { cwd = path(folder), env = env })
  self.pid, self.trace, current = vim.fn.jobpid(self.job), path("trace-" .. serial), self
  vim.wait(20000, function()
    local ok, channel = pcall(vim.fn.sockconnect, "pipe", address, { rpc = true })
    self.channel = ok and channel or nil
    return ok and channel > 0
  end, 100)
  assert(self.channel, "Neovim did not start")
  self:request("nvim_exec_lua", TRACE, { self.trace })
  -- Without a real window the event that completes the start is sent by hand.
  self:lua([[vim.o.columns, vim.o.lines = 170, 45 vim.api.nvim_exec_autocmds("UIEnter", {})]])
  assert(self:wait([[return package.loaded["ide"] ~= nil and vim.o.tabline ~= ""]], 30000), "The window did not appear")
  sleep(900)
  return self
end
function Editor:lua(code, ...)
  if self:request("nvim_get_mode").blocking then
    self:request("nvim_input", "<Esc>")
    sleep(100)
  end
  return self:request("nvim_exec_lua", code, { ... })
end
function Editor:keys(keys, pause)
  self:request("nvim_input", keys)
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
    self:request("nvim_input_mouse", button or "left", action, "", 0, row, col)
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

-- What the editor knows when a check fails: file, messages, terminals, language servers and debugger.
function Editor:explain()
  local facts = self:lua([[
    local out = { file = { vim.api.nvim_buf_get_name(0), "folder " .. vim.fn.getcwd(), "shell " .. vim.o.shell .. ", shellslash " .. tostring(vim.o.shellslash) .. ", mode " .. vim.api.nvim_get_mode().mode } }
    out.messages = {}
    for _, item in ipairs(Snacks.notifier.get_history()) do table.insert(out.messages, item.level .. ": " .. item.msg:sub(1, 300)) end
    for line in vim.fn.execute("messages"):gmatch("[^\n]+") do table.insert(out.messages, line) end
    out.terminals = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].buftype == "terminal" then
        local job = vim.b[buf].terminal_job_id
        table.insert(out.terminals, ("buffer %d, %s, %s, job %s"):format(buf, vim.bo[buf].filetype, vim.api.nvim_buf_get_name(buf), job and vim.inspect(vim.fn.jobwait({ job }, 0)) or "none"))
        local lines = vim.tbl_filter(function(line) return vim.trim(line) ~= "" end, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
        for index = math.max(1, #lines - 8), #lines do table.insert(out.terminals, "| " .. lines[index]) end
      end
    end
    out.tasks = {}
    for _, task in ipairs(package.loaded["overseer"] and require("overseer").list_tasks({ include_ephemeral = true }) or {}) do
      table.insert(out.tasks, ("%s, exit %s, %s, folder %s"):format(task.status, tostring(task.exit_code), vim.inspect(task.cmd):gsub("%s+", " "), tostring(task.cwd)))
    end
    out.servers = {}
    for _, client in ipairs(vim.lsp.get_clients()) do table.insert(out.servers, ("%s, ready %s, %s"):format(client.name, tostring(client.initialized), tostring(client.config.root_dir))) end
    out.debugger = {}
    if package.loaded["dap"] then
      local session = require("dap").session()
      local frame = session and session.current_frame
      table.insert(out.debugger, session and ("session open, stopped thread %s, frame %s"):format(tostring(session.stopped_thread_id), frame and vim.inspect({ frame.line, frame.name, frame.source and frame.source.path }):gsub("%s+", " ") or "none") or "no session")
      for buf, points in pairs(require("dap.breakpoints").get()) do table.insert(out.debugger, ("breakpoint in %s, %s"):format(vim.api.nvim_buf_get_name(buf), vim.inspect(points):gsub("%s+", " "))) end
    end
    return out]])
  show("File", facts.file)
  show("Messages", last(facts.messages, 12))
  if #facts.terminals > 0 then show("Terminals", facts.terminals) end
  if #facts.tasks > 0 then show("Tasks", facts.tasks) end
  show("Language servers", facts.servers)
  if #facts.debugger > 0 then show("Debugger", facts.debugger) end
  for _, file in ipairs(vim.fs.find(function(name) return name:find("%.log$") ~= nil end, { path = self.state, type = "file", limit = 60 })) do
    local name = vim.fs.basename(file)
    local lines = (name:find("^lsp") or name:find("^dap") or name:find("^spring") or name:find("^neotest") or name:find("^overseer")) and vim.fn.readfile(file) or {}
    if name == "dap.log" then
      -- One entry takes many lines. Only breakpoints, stops, errors and the end of the program matter here.
      local entries = {}
      for _, line in ipairs(lines) do
        if line:find("^%[") or #entries == 0 then entries[#entries + 1] = line else entries[#entries] = entries[#entries] .. " " .. vim.trim(line) end
      end
      lines = vim.tbl_filter(function(entry) return entry:find("setBreakpoints") or entry:find('event = "breakpoint"', 1, true) or entry:find('event = "stopped"', 1, true) or entry:find("^%[ERROR") or entry:find("Process exit") end, entries)
    end
    if #lines > 0 then show("Log " .. name, last(lines, 10)) end
  end
end

-- Why a Java project was not loaded: errors, the log of the server, and what Maven answers when it is asked for the libraries.
-- Returns true if Maven can download them.
function Editor:explain_java(folder)
  show("Problems", self:lua([[
    local out = {}
    for _, item in ipairs(vim.diagnostic.get(nil, { severity = vim.diagnostic.severity.ERROR })) do
      if #out < 8 then out[#out + 1] = vim.fs.basename(vim.api.nvim_buf_get_name(item.bufnr)) .. ": " .. item.message end
    end
    return out]]))
  local messages = {}
  for _, file in ipairs(vim.fs.find(".log", { path = self.state, type = "file", limit = 20 })) do
    if vim.fs.normalize(file):find("%.metadata/%.log$") then
      for _, line in ipairs(vim.fn.readfile(file)) do
        if (line:find("^!MESSAGE") and not line:find("Static Commands")) or line:find("^Caused by") or line:find("^[%w%.]+Exception") then messages[#messages + 1] = line end
      end
    end
  end
  show("Log of the Java server", last(messages, 25))
  local began = vim.uv.hrtime()
  local maven = vim.system({ vim.fn.exepath("mvn"), "-B", "-ntp", "compile" }, { cwd = path(folder), text = true }):wait(120000)
  local lines = vim.tbl_filter(function(line) return line:find("ERROR") or line:find("FATAL") or line:find("BUILD") end, vim.split((maven.stdout or "") .. "\n" .. (maven.stderr or ""), "\n"))
  show(("Maven ended with %d after %d seconds"):format(maven.code, (vim.uv.hrtime() - began) / 1e9), vim.list_slice(lines, 1, 6))
  return maven.code == 0
end

write("app/hello.js", 'function greet(name) {\n  return "Hello " + name;\n}\n\nconsole.log(greet("world"));')
write("app/README.md", "# Title\n\nText with **bold** and a [link](#the-end).\n\n- [x] done\n\n| A | B |\n|---|---|\n| one | two |\n\n" .. ("line\n\n"):rep(60) .. "## The end\n\nLast line.")
write("app/src/main/java/org/example/Base.java", "package org.example;")
write("app/conflict.txt", "before\n<<<<<<< HEAD\nmine\n=======\ntheirs\n>>>>>>> other\nafter")
write("app/keys.txt", "one\ntwo\nthree")
write("projects/.keep", "")

local tests, order = {}, { "start", "home", "menu", "panels", "helpers", "keys", "settings", "markdown", "file", "conflict", "git", "run", "c", "debug", "language", "java", "dotnet", "spring", "php", "session" }

function tests.start()
  local editor = open("app", "hello.js")
  local bar = editor:row(0)
  check("bar with menus, project and buttons", bar:find("File", 1, true) and bar:find("Tools", 1, true) and bar:find("app", 1, true), bar)
  check("tab of the open file", editor:row(1):find("hello.js", 1, true) ~= nil, editor:row(1))
  check("Project panel", editor:shows("snacks_layout_box"), editor:windows())
  check("icon stripe", editor:shows("ide_stripe"), editor:windows())
  check("no news window after an update", editor:lua([[return LazyVim.config.news.lazyvim or LazyVim.config.news.neovim]]) == false)
  check("colours in the code", editor:wait([[return vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil]]))
  editor:close()
end

-- A file that arrives on the start screen, as the Finder does on macOS: its Git folder becomes the project.
function tests.home()
  write("finder/src/one.txt", "one")
  vim.fn.mkdir(path("finder", ".git"), "p")
  local editor = open("projects")
  check("starts without a project", editor:lua([[return require("ide.project").current == nil]]))
  editor:lua([[vim.cmd.edit(vim.fn.fnameescape(...))]], path("finder", "src", "one.txt"))
  check("the Git folder becomes the project", editor:wait([[return require("ide.project").current ~= nil and vim.fs.basename(vim.fn.getcwd()) == "finder"]]), editor:lua([[return vim.fn.getcwd()]]))
  check("Project panel", editor:shows("snacks_layout_box"), editor:windows())
  editor:lua([[vim.cmd.edit(vim.fn.fnameescape(...))]], path("app", "keys.txt"))
  sleep(500)
  check("another file does not change the project", editor:lua([[return vim.fs.basename(vim.fn.getcwd())]]) == "finder")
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
    if name == "tests" and windows then editor:trace_everything() end
    editor:lua([[require("ide.tools").show(...)]], name)
    check(name .. " opens", editor:shows(filetype), editor:windows())
    if name == "terminal" then
      check("the terminal shows the output of a command", editor:wait([[
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.bo[buf].filetype == "ide_terminal" then
            if not _G.asked then _G.asked = vim.fn.chansend(vim.b[buf].terminal_job_id, "echo one-two\r") end
            for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do if vim.trim(line) == "one-two" then return true end end
          end
        end]], 15000))
    end
    editor:lua([[require("ide.tools").hide(...)]], name)
    sleep(250)
    check(name .. " closes", not vim.tbl_contains(editor:windows(), filetype), editor:windows())
  end
  check("plugins can still run a program", editor:lua([[return (io.popen("echo hello"):read("*l"))]]) == "hello")
  editor:close()
end

-- A helper program that never answers must not freeze the editor. The silent program is Neovim itself: it is on every computer.
-- Runs only after a stuck Tests panel: the same panel in simpler situations shows what makes it stop.
local function narrow()
  write("plain/notes.txt", "notes")
  local limit = LIMIT
  LIMIT = 20000
  for _, case in ipairs({
    { "a folder with only a text file", "plain", "notes.txt" },
    { "a text file, after a terminal", "plain", "notes.txt", true },
    { "a JavaScript file, without a terminal", "app", "hello.js" },
  }) do
    local ok, problem = pcall(function()
      local editor = open(case[2], case[3])
      if case[4] then
        editor:lua([[require("ide.tools").show("terminal")]])
        sleep(3000)
        editor:lua([[require("ide.tools").hide("terminal")]])
        sleep(3000)
      end
      editor:trace_everything()
      local began = vim.uv.hrtime()
      editor:lua([[require("ide.tools").show("tests")]])
      local seconds = (vim.uv.hrtime() - began) / 1e9
      show(("Tests panel with %s: opens in %.1f seconds"):format(case[1], seconds), editor:windows())
      vim.fn.jobstop(editor.job)
    end)
    if not ok then show("Tests panel with " .. case[1] .. ": " .. tostring(problem), {}) end
  end
  LIMIT = limit
end
function tests.helpers()
  write("rust/Cargo.toml", '[package]\nname = "sample"\nversion = "0.1.0"\nedition = "2021"')
  write("rust/src/lib.rs", "pub fn one() -> i32 {\n    1\n}")
  write("rust/notes.txt", "notes")
  local replace = [[
    local kind = ...
    local silent = { vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-c", "sleep 40", "-c", "qall!" }
    _G.replaced = 0
    local start, system = vim.fn.jobstart, vim.system
    vim.fn.jobstart = function(command, options)
      local match = kind == "helper" and type(command) == "table" and vim.tbl_contains(command, "--embed")
      if match then replaced = replaced + 1 end
      return start(match and silent or command, options)
    end
    vim.system = function(command, options, done)
      local match = kind == "cargo" and command[1] == "cargo"
      if match then replaced = replaced + 1 end
      return system(match and silent or command, options, done)
    end]]
  for _, name in ipairs({ "helper", "cargo" }) do
    if name == "helper" or vim.fn.executable("cargo") == 1 then
      local editor = open("rust", "notes.txt")
      editor:lua(replace, name)
      local began = vim.uv.hrtime()
      editor:lua([[require("ide.tools").show("tests")]])
      local seconds = (vim.uv.hrtime() - began) / 1e9
      check(("the Tests panel opens with a silent %s program"):format(name), editor:shows("neotest-summary") and editor:lua([[return replaced]]) > 0 and seconds < 20, { seconds = seconds, replaced = editor:lua([[return replaced]]) })
      editor:close()
    end
  end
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
  if windows and #failed > 0 and failed[#failed]:find("^run:") then
    show("Pieces received from the console", editor:lua([[
      local out = {}
      local job = vim.fn.jobstart({ "node", "hello.js" }, { pty = true, on_stdout = function(_, data) out[#out + 1] = vim.inspect(table.concat(data, "\n")) end, on_exit = function(_, code) out[#out + 1] = "exit " .. code end })
      vim.fn.jobwait({ job }, 5000)
      return out]]))
  end
  editor:close()
end

-- One C file, without a project: the editor compiles it, runs it and stops it on a line.
function tests.c()
  write("c/main.c", '#include <stdio.h>\n\nint main(void) {\n  int total = 40 + 2;\n  printf("Total %d\\n", total);\n  return 0;\n}\n')
  local editor = open("c", "main.c")
  editor:lua([[require("ide.run").run_file()]])
  check("a C file is compiled and runs", editor:wait([[
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].buftype == "terminal" and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("Total 42", 1, true) then return true end
    end]], 30000), editor:windows())
  editor:lua([[vim.cmd("buffer main.c") vim.api.nvim_win_set_cursor(0, { 5, 0 }) require("dap").toggle_breakpoint() require("ide.run").debug()]])
  check("the debugger stops in a C file", editor:wait([[local session = require("dap").session() local frame = session and session.current_frame return frame ~= nil and frame.line == 5]], 40000), editor:windows())
  editor:lua([[require("dap").terminate()]])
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

local STOPPED = [[local session = require("dap").session() local frame = session and session.current_frame return frame ~= nil and frame.line == %d]]
-- True if a text is in one of the Debug windows.
local DEBUG_OUTPUT = [[for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.bo[buf].filetype:find("^dap") and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find(%q, 1, true) then return true end
end]]

function tests.dotnet()
  local ok, version = pcall(function() return vim.system({ "dotnet", "--version" }, { text = true, cwd = root }):wait(20000).stdout end)
  local major = ok and tonumber((version or ""):match("^(%d+)%."))
  if not major or major < 10 then return check("skipped: .NET 10 or later is not installed", true) end
  write("net/Shop/Shop.csproj", ('<Project Sdk="Microsoft.NET.Sdk">\n  <PropertyGroup>\n    <OutputType>Exe</OutputType>\n    <TargetFramework>net%d.0</TargetFramework>\n    <ImplicitUsings>enable</ImplicitUsings>\n  </PropertyGroup>\n</Project>'):format(major))
  write("net/Shop/Program.cs", 'int total = 0;\nfor (int i = 1; i <= 3; i++) total += i;\nConsole.WriteLine($"total {total}");')
  write("net/Shop.slnx", '<Solution>\n  <Project Path="Shop/Shop.csproj" />\n</Solution>')
  local editor = open("net", "Shop/Program.cs")
  check("C# server", editor:wait([[local c = vim.lsp.get_clients({ bufnr = 0, name = "roslyn" })[1] return c ~= nil and c.initialized]], 60000))
  editor:lua([[vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'int wrong = "text";' })]])
  check("reports a mistake", editor:wait([[return #vim.diagnostic.get(0, { severity = 1 }) > 0]], 90000))
  editor:lua([[vim.cmd("edit!")]])
  editor:lua([[vim.ui.input = function(_, done) done("Order") end require("ide.editor").new()]])
  sleep(600)
  editor:click("C# Class")
  local ready = editor:wait([[return vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "Order.cs"]])
  local lines = editor:text()
  check("C# class with its namespace", ready and lines[1] == "namespace Shop;", lines)
  editor:keys("<Esc>")
  editor:lua([[vim.cmd("silent write") vim.cmd.edit("Shop/Program.cs") vim.api.nvim_win_set_cursor(0, { 3, 0 }) require("dap").set_log_level("TRACE") require("dap").toggle_breakpoint() require("ide.run").debug()]])
  check("stops on the breakpoint", editor:wait(STOPPED:format(3), 90000))
  editor:keys("<F9>")
  check("F9 runs to the end", editor:wait(DEBUG_OUTPUT:format("total 6"), 20000))
  editor:close()
end

function tests.spring()
  if vim.fn.executable("java") == 0 or vim.fn.executable("mvn") == 0 then return check("skipped: Java or Maven is not installed", true) end
  write("spring/pom.xml", [[<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <parent>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-parent</artifactId>
    <version>4.2.1</version>
    <relativePath/>
  </parent>
  <groupId>org.example</groupId>
  <artifactId>shop</artifactId>
  <version>1</version>
  <properties>
    <java.version>17</java.version>
  </properties>
  <dependencies>
    <dependency>
      <groupId>org.springframework.boot</groupId>
      <artifactId>spring-boot-starter-web</artifactId>
    </dependency>
  </dependencies>
</project>]])
  write("spring/src/main/resources/application.properties", "server.port=0")
  write("spring/src/main/java/org/example/shop/ShopApplication.java", [[package org.example.shop;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@SpringBootApplication
@RestController
public class ShopApplication {
    @GetMapping("/orders")
    public String orders() {
        return "none";
    }

    public static void main(String[] args) {
        SpringApplication.run(ShopApplication.class, args);
    }
}]])
  local editor = open("spring", "src/main/java/org/example/shop/ShopApplication.java")
  check("Spring server", editor:wait([[local c = vim.lsp.get_clients({ name = "spring-boot" })[1] return c ~= nil and c.initialized]], 90000))
  -- The first time Maven downloads Spring.
  editor:lua([[
    _G.found = false
    local function ask()
      local client = vim.lsp.get_clients({ name = "spring-boot" })[1]
      if _G.found then return end
      if not client or not client.initialized then return vim.defer_fn(ask, 1000) end
      client:request("workspace/symbol", { query = "@/" }, function(_, list)
        for _, item in ipairs(list or {}) do _G.found = _G.found or item.name:find("/orders", 1, true) ~= nil end
        vim.defer_fn(ask, 1000)
      end)
    end
    ask()]])
  local found = editor:wait([[return _G.found]], 120000)
  if not found then
    -- Maven Central can refuse computers that share a busy address, such as the ones of GitHub.
    -- When Maven cannot download Spring either, there is nothing to test here.
    if not editor:explain_java("spring") then
      check("skipped: Maven cannot download Spring on this computer", true)
      return editor:close()
    end
    editor:lua([[require("ide.run").reload_java()]])
    found = editor:wait([[return _G.found]], 90000)
  end
  check("finds the address of the program", found)
  editor:lua([[vim.api.nvim_win_set_cursor(0, { 17, 0 }) require("dap").set_log_level("TRACE") require("dap").toggle_breakpoint() require("ide.run").debug()]])
  check("stops on the breakpoint", editor:wait(STOPPED:format(17), 120000))
  editor:keys("<F9>")
  check("Spring starts", editor:wait(DEBUG_OUTPUT:format("Started ShopApplication"), 40000))
  editor:lua([[require("ide.run").stop()]])
  check("stops", editor:wait([[return require("dap").session() == nil]], 15000))
  editor:close()
end

function tests.php()
  if vim.fn.executable("php") == 0 then return check("skipped: PHP is not installed", true) end
  write("php/composer.json", '{ "name": "example/shop", "autoload": { "psr-4": { "Shop\\\\": "src/" } } }')
  write("php/sum.php", '<?php\n\n$total = 0;\nforeach ([1, 2, 3] as $number) {\n    $total += $number;\n}\necho "total $total";')
  write("php/src/Old.php", "<?php\n\nnamespace Shop;\n\nclass Old\n{\n}")
  local editor = open("php", "sum.php")
  check("PHP server", editor:wait([[local c = vim.lsp.get_clients({ bufnr = 0, name = vim.g.lazyvim_php_lsp })[1] return c ~= nil and c.initialized]], 60000))
  editor:lua([[require("ide.run").run_file()]])
  check("the program runs", editor:wait([[
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].buftype == "terminal" and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("total 6", 1, true) then return true end
    end]], 20000))
  editor:lua([[vim.api.nvim_set_current_win(require("ide.tools").editor_win()) vim.cmd.edit("src/Old.php") vim.ui.input = function(_, done) done("Order") end require("ide.editor").new()]])
  sleep(600)
  editor:click("PHP Class")
  local ready = editor:wait([[return vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "Order.php"]])
  local lines = editor:text()
  check("PHP class with its namespace", ready and lines[3] == "namespace Shop;", lines)
  editor:keys("<Esc>")
  local loaded = vim.system({ "php", "-d", "display_errors=0", "-d", "display_startup_errors=0", "-d", "zend_extension=xdebug", "-m" }, { text = true }):wait(20000)
  if not (loaded.stdout or ""):lower():find("xdebug", 1, true) then
    check("skipped: Xdebug is not installed", true)
  else
    editor:lua([[vim.cmd("silent write") vim.cmd.edit("sum.php") vim.api.nvim_win_set_cursor(0, { 7, 0 }) require("dap").set_log_level("TRACE") require("dap").toggle_breakpoint() require("ide.run").debug()]])
    check("stops on the breakpoint", editor:wait(STOPPED:format(7), 30000))
    editor:keys("<F9>")
    check("F9 runs to the end", editor:wait([[return require("dap").session() == nil]], 15000))
  end
  editor:close()
end

function tests.debug()
  write("python/program.py", "def add(a, b):\n    total = a + b\n    return total\n\n\nvalue = add(1, 2)\nprint(value)")
  local editor = open("python", "program.py")
  editor:lua([[vim.api.nvim_win_set_cursor(0, { 2, 0 }) require("dap").set_log_level("TRACE") require("dap").toggle_breakpoint() require("ide.run").debug()]])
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
    if not ok then
      check("runs to the end", false, message)
      if current then vim.fn.jobstop(current.job) end
      if name == "panels" and current and current.dead then pcall(narrow) end
    end
  end
end
vim.fn.delete(root, "rf")
io.stdout:write(("\n%d end-to-end tests passed, %d failed\n"):format(passed, #failed))
for _, name in ipairs(failed) do io.stdout:write("  KO  " .. name .. "\n") end
os.exit(#failed == 0 and 0 or 1)
