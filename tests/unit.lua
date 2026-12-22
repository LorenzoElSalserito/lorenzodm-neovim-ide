-- Unit tests: the functions that read projects, conflicts, Markdown and settings. No window and no plugins needed.
--   nvim -l tests/unit.lua
local here = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(vim.uv.fs_realpath(arg[0]))))
local windows = vim.fn.has("win32") == 1
-- Test this folder, not the configuration installed on the computer.
vim.opt.runtimepath:remove(vim.fn.stdpath("config"))
vim.opt.runtimepath:prepend(here .. "/nvim")

local root = vim.fs.normalize(vim.fn.tempname())
vim.fn.mkdir(root, "p")
root = vim.fs.normalize(vim.uv.fs_realpath(root))
vim.env.XDG_STATE_HOME = root .. "/state"
vim.env.XDG_CONFIG_HOME = here
vim.env.VIRTUAL_ENV = nil
-- No external program: the results are the same on every computer.
vim.env.PATH = root .. "/bin"
vim.fn.mkdir(root .. "/state/" .. (windows and "nvim-data" or "nvim"), "p")
vim.notify = function() end

local passed, failed, group = 0, {}, ""
local function check(name, actual, expected)
  if expected == nil then expected = true end
  if vim.deep_equal(actual, expected) then
    passed = passed + 1
    return
  end
  failed[#failed + 1] = group .. ": " .. name
  print(("  KO  %s: %s\n      expected %s\n      got      %s"):format(group, name, vim.inspect(expected):gsub("%s+", " "), vim.inspect(actual):gsub("%s+", " ")))
end
local function write(name, text)
  local path = root .. "/" .. name
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(vim.split(text, "\n"), path)
  return path
end

-- A mistake in a group stops only that group.
local function suite(name, run)
  group = name
  local ok, message = xpcall(run, debug.traceback)
  if not ok then check("runs to the end", message) end
end

-- Every file of the configuration must compile.
suite("syntax", function()
  for _, file in ipairs(vim.fn.glob(here .. "/nvim/**/*.lua", true, true)) do
    local chunk, message = loadfile(file)
    check(vim.fs.relpath(here, vim.fs.normalize(file)), chunk ~= nil or message)
  end
end)

suite("locked versions", function()
  local loaded = vim.fs.normalize(vim.api.nvim_get_runtime_file("lua/ide/check.lua", false)[1])
  check("the files under test are the ones in this folder", vim.startswith(loaded, here .. "/nvim/") or loaded)
  local check_module = require("ide.check")
  local tools, plugins = check_module.tools(), vim.json.decode(table.concat(vim.fn.readfile(here .. "/nvim/lazy-lock.json"), "\n"))
  check("language tools are listed", vim.tbl_count(tools) >= 40)
  for name, tool in pairs(tools) do
    check(name .. " has a version", type(tool.version) == "string" and tool.version ~= "")
    check(name .. " needs a known program", tool.needs == nil or vim.tbl_contains({ "node", "python", "go", "java", "php" }, tool.needs))
  end
  for name, plugin in pairs(plugins) do check(name .. " has a commit", (plugin.commit or ""):match("^%x+$") ~= nil and #plugin.commit == 40) end
  -- With no programs in PATH only the tools that need nothing are left.
  local names = check_module.usable()
  check("tools without their program are skipped", vim.tbl_contains(names, "gopls") or vim.tbl_contains(names, "pyright") or vim.tbl_contains(names, "jdtls"), false)
  check("independent tools stay", vim.tbl_contains(names, "lua-language-server"))
end)

suite("tasks", function()
  local tasks = require("ide.tasks")
  local function find(name)
    local list = {}
    for _, task in ipairs(tasks.find(root .. "/" .. name)) do list[task.name] = task end
    return list
  end
  write("web/package.json", vim.json.encode({
    name = "web", workspaces = { "packages/*" }, devDependencies = { vite = "1" },
    scripts = {
      dev = "vite", build = "vite build", test = "vitest run", ["test:watch"] = "vitest", e2e = "playwright test", lint = "eslint .",
      dist = "npm run version:bump && electron-builder", ["dist:check"] = "electron-builder --check", postinstall = "echo", prebuild = "echo", unit = "vitest\n",
    },
  }))
  write("web/packages/core/package.json", vim.json.encode({ name = "core", scripts = { build = "tsc" } }))
  local web = find("web")
  local kinds = {}
  for name, task in pairs(web) do if task.script then kinds[task.script] = task.kind end end
  check("npm scripts and their kind", kinds, { dev = "dev", build = "build", test = "test", ["test:watch"] = "dev", e2e = "e2e", lint = "check", dist = "package", ["dist:check"] = "check", unit = "dev" })
  check("npm install", web["npm install"] ~= nil)
  check("npm ci only with a lock file", web["npm ci"] == nil)
  check("a script that raises the version is marked", web["npm run dist"].bump, true)
  check("the other scripts are not marked", web["npm run build"].bump, false)
  check("dev comes first", tasks.find(root .. "/web")[1].name, "npm run dev")
  check("packages are missing", tasks.missing_packages(web["npm run dev"]), true)
  vim.fn.mkdir(root .. "/web/node_modules", "p")
  check("packages are there", tasks.missing_packages(web["npm run dev"]), false)
  write("yarn/package.json", '{ "scripts": { "start": "node ." } }')
  write("yarn/yarn.lock", "")
  check("yarn", find("yarn")["yarn run start"] ~= nil)
  write("pnpm/package.json", '{ "scripts": { "start": "node ." } }')
  write("pnpm/pnpm-lock.yaml", "")
  check("pnpm", find("pnpm")["pnpm run start"] ~= nil)
  write("broken/package.json", "{ not json")
  check("a broken package.json gives no tasks", tasks.find(root .. "/broken"), {})

  write("py/main.py", 'if __name__ == "__main__":\n    pass')
  write("py/helper.py", "x = 1")
  write("py/app/__init__.py", "")
  write("py/app/__main__.py", "")
  write("py/tests/test_main.py", "")
  local py = find("py")
  check("python main.py", py["python main.py"] ~= nil)
  check("a module is not a program", py["python helper.py"] == nil)
  check("python -m app", py["python -m app"] ~= nil)
  check("unittest without pytest", py["python -m unittest"].kind, "test")
  write("django/manage.py", "")
  check("Django", find("django")["Django server"].cmd[3], "runserver")
  local command, environment, broken = tasks.python(root .. "/py")
  check("system Python", { command, environment, broken }, { windows and "python" or "python3" })
  vim.fn.mkdir(root .. "/venv-broken/.venv", "p")
  check("broken virtual environment", select(3, tasks.python(root .. "/venv-broken")), root .. "/venv-broken/.venv")

  write("spring/pom.xml", "<project>spring-boot</project>")
  check("Spring Boot with Maven", find("spring")["Spring Boot"].cmd[2], "spring-boot:run")
  write("war/pom.xml", "<packaging>war</packaging> jakarta.servlet")
  check("WAR with Jetty", find("war")["Web Server (Jetty)"] ~= nil)
  write("gradle/build.gradle.kts", 'id("org.springframework.boot")')
  check("Spring Boot with Gradle", find("gradle")["Spring Boot"].cmd[2], "bootRun")
  write("rust/Cargo.toml", "[package]")
  check("Cargo", find("rust")["cargo test"].kind, "test")
  write("go/go.mod", "module x")
  write("go/cmd/server/main.go", "package main")
  check("Go commands", find("go")["go run server"].cmd, { "go", "run", "./cmd/server" })
  write("php/artisan", "")
  check("Laravel", find("php")["Laravel server"] ~= nil)
  write("make/Makefile", ".PHONY: all run test\nall: x\nrun:\n\t./x\ntest:\n\t./t\nx: x.c\n\tcc x.c\nNAME := value")
  local make = find("make")
  check("make targets", { make["make all"] ~= nil, make["make run"] ~= nil, make["make test"].kind, make["make x"] ~= nil, make["make NAME"] ~= nil }, { true, true, "test", false, false })
  write("just/justfile", "name := 'x'\nbuild:\n  echo\ntest arg:\n  echo")
  local just = find("just")
  check("just recipes", { just["just build"].kind, just["just test"].kind, just["just name"] }, { "build", "test" })
  write("cmake/CMakeLists.txt", "add_executable(tool main.c)")
  check("CMake", find("cmake")["CMake build"].before ~= nil)
  write("docker/compose.yaml", "services:")
  check("Docker Compose", find("docker")["docker compose up"] ~= nil)

  write("both/build.gradle", "org.springframework.boot")
  write("both/frontend/package.json", '{ "scripts": { "dev": "vite" } }')
  write("both/node_modules/x/package.json", '{ "scripts": { "dev": "no" } }')
  local both = find("both")
  check("backend and frontend together", #both["Backend and frontend"].steps, 2)
  check("node_modules is skipped", both["npm run dev (node_modules)"] == nil)

  if not windows then
    write("shell/scripts/build.sh", "")
    check("shell scripts", find("shell")["scripts/build.sh"].cmd, { "bash", "scripts/build.sh" })
    local argv = tasks.command({ cmd = { "./tool", "a b" }, before = { "cmake", "--build", "." }, cwd = root, root = root, name = "x", kind = "other" })
    check("a step before the command", argv, { "sh", "-c", "'cmake' '--build' '.' && exec './tool' 'a b'" })
  end
  local _, _, env = tasks.command({ cmd = { "npm", "run", "e2e" }, cwd = root, root = root, name = "e2e", kind = "e2e" })
  check("one Playwright worker", env, { PLAYWRIGHT_WORKERS = "1" })
  check("a command without helpers does not change", tasks.fix("npm install x", root), "npm install x")
  if vim.fn.has("linux") == 1 then
    -- Programs chosen by the user in helpers.json, next to the configuration folder.
    write("config/neovim-ide/helpers.json", '{ "queue": "my-queue", "npm": "not-installed" }')
    vim.uv.fs_chmod(write("bin/my-queue", "#!/bin/sh"), 493)
    vim.env.XDG_CONFIG_HOME = root .. "/config"
    package.loaded["ide.tasks"] = nil
    local queued = require("ide.tasks")
    check("a heavy job goes through the queue", queued.command({ cmd = { "make" }, cwd = root .. "/app", root = root .. "/app", name = "make", kind = "build" }), { "my-queue", "run", "app-make", "--", "make" })
    check("a light job does not", queued.command({ cmd = { "ls" }, cwd = root, root = root, name = "ls", kind = "other" }), { "ls" })
    vim.env.XDG_CONFIG_HOME = here
    package.loaded["ide.tasks"] = nil
  end
end)

suite("conflicts", function()
  local conflict = require("ide.conflict")
  local text = { "a", "<<<<<<< HEAD", "mine", "||||||| base", "old", "=======", "theirs", ">>>>>>> other", "b", "<<<<<<< HEAD", "1", "=======", "2", ">>>>>>> other" }
  local function buffer(lines)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    return vim.api.nvim_get_current_buf()
  end
  local function lines() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end
  check("finds them all", conflict.find(buffer(text)), { { first = 2, base = 4, middle = 6, last = 8 }, { first = 10, middle = 12, last = 14 } })
  check("ignores incomplete marks", conflict.find(buffer({ "=======", "<<<<<<< a", "x", ">>>>>>> b" })), {})
  buffer(text)
  conflict.accept("ours", 3)
  check("keeps yours", vim.list_slice(lines(), 1, 4), { "a", "mine", "b", "<<<<<<< HEAD" })
  check("goes to the next one", vim.api.nvim_win_get_cursor(0)[1], 4)
  buffer(text)
  conflict.accept("theirs", 3)
  check("keeps theirs", vim.list_slice(lines(), 1, 3), { "a", "theirs", "b" })
  buffer(text)
  conflict.accept("both", 10)
  check("keeps both", vim.list_slice(lines(), 9, 11), { "b", "1", "2" })
  buffer(text)
  conflict.accept("ours", 1)
  check("outside a conflict nothing changes", lines(), text)
  vim.api.nvim_win_set_cursor(0, { 10, 0 })
  conflict.jump(1)
  check("after the last one it starts again", vim.api.nvim_win_get_cursor(0)[1], 2)
end)

-- During the installation only lua/ide/check.lua downloads: a second download at the same time leaves parsers unfinished.
suite("installation", function()
  local function options(name, setup)
    vim.env.IDE_SETUP = setup
    local opts = { ensure_installed = { "one", "two" }, automatic_installation = true }
    for _, spec in ipairs(dofile(here .. "/nvim/lua/plugins/setup.lua")) do
      if spec[1] == name and type(spec.opts) == "function" then spec.opts(nil, opts) end
    end
    vim.env.IDE_SETUP = nil
    return opts
  end
  local parsers, tools, debuggers = "nvim-treesitter/nvim-treesitter", "mason-org/mason.nvim", "jay-babu/mason-nvim-dap.nvim"
  check("no other parser download", options(parsers, "1").ensure_installed, {})
  check("the parsers to install are kept", options(parsers, "1").setup_parsers, { "one", "two" })
  check("no other tool download", options(tools, "1").ensure_installed, {})
  check("no other debugger download", options(debuggers, "1").automatic_installation, false)
  check("parsers in everyday use", options(parsers).ensure_installed, { "one", "two" })
  check("tools in everyday use", options(tools).ensure_installed, { "one", "two" })
  check("debuggers in everyday use", options(debuggers).automatic_installation, true)
end)

suite("markdown", function()
  local render = require("ide.markdown_render").render
  local source = { "# Title", "", "Text with **bold** and a [link](https://example.org).", "", "- [x] done", "- [ ] to do", "", "| A | B |", "|---|---|", "| one | two |", "", "```lua", "local x = 1", "```", "", "> quote", "", "## Second part" }
  local page = render(source, 80)
  local text = table.concat(page.lines, "\n")
  check("no Markdown signs", text:find("**", 1, true) == nil and text:find("](", 1, true) == nil)
  check("the text stays", text:find("Text with bold and a link", 1, true) ~= nil)
  check("table with borders", text:find("┌") ~= nil and text:find("two") ~= nil)
  check("code", text:find("local x = 1", 1, true) ~= nil)
  check("link target", vim.iter(page.links):any(function(link) return link[4] == "https://example.org" end))
  check("one source row for each line", #page.rows, #page.lines)
  check("rows never go back", vim.iter(ipairs(page.rows)):all(function(i, row) return i == 1 or row >= page.rows[i - 1] end))
  check("titles can be reached", page.anchors["second-part"] ~= nil)
  for _, width in ipairs({ 30, 60, 120 }) do
    local widest = 0
    for _, line in ipairs(render(vim.list_extend({ ("word "):rep(80) }, source), width).lines) do widest = math.max(widest, vim.api.nvim_strwidth(line)) end
    check("fits in " .. width .. " columns", widest <= width or widest)
  end
  check("an empty file", (pcall(render, {}, 80)))
end)

suite("text", function()
  local wrap = require("ide.float").wrap
  check("wraps between words", wrap("one two three", 7), { "one two", "three" })
  check("keeps empty lines", wrap("a\n\nb", 10), { "a", "", "b" })
  check("a long word stays whole", wrap("abcdefghij k", 4), { "abcdefghij", "k" })
end)

suite("settings", function()
  local state = require("ide.state")
  local file = vim.fs.joinpath(vim.fn.stdpath("state"), "ide.json")
  check("stay in the test folder", vim.startswith(vim.fs.normalize(file), root))
  check("default value", state.get("theme"), "dark")
  state.set("theme", "light")
  check("saved in the file", vim.json.decode(table.concat(vim.fn.readfile(file), "")).theme, "light")
  check("read again", state.get("theme"), "light")
  state.set_project(root .. "/web", { opened = 2 })
  state.set_project(root .. "/py", { opened = 5 })
  state.set_project(root .. "/deleted", { opened = 9 })
  state.set_project(root .. "/web", { run = "npm run dev" })
  check("a project keeps its values", state.project(root .. "/web"), { opened = 2, run = "npm run dev" })
  check("recent projects, without the deleted ones", vim.tbl_map(function(item) return vim.fs.basename(item.root) end, state.recent_projects()), { "py", "web" })
  package.loaded["ide.state"] = nil
  vim.fn.writefile({ "{ broken" }, file)
  check("a broken file goes back to the defaults", require("ide.state").get("theme"), "dark")
end)

vim.fn.delete(root, "rf")
print(("%d unit tests passed, %d failed"):format(passed, #failed))
os.exit(#failed == 0 and 0 or 1)
