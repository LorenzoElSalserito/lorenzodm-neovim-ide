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

suite("tested versions", function()
  local loaded = vim.fs.normalize(vim.api.nvim_get_runtime_file("lua/ide/check.lua", false)[1])
  check("the files under test are the ones in this folder", vim.startswith(loaded, here .. "/nvim/") or loaded)
  local check_module = require("ide.check")
  local tools, plugins = check_module.tools(), vim.json.decode(table.concat(vim.fn.readfile(here .. "/nvim/lazy-lock.json"), "\n"))
  check("language tools are listed", vim.tbl_count(tools) >= 40)
  for name, tool in pairs(tools) do
    check(name .. " has a version", type(tool.version) == "string" and tool.version ~= "")
    check(name .. " needs a known program", tool.needs == nil or vim.tbl_contains({ "node", "python", "go", "java", "php", "composer", "dotnet" }, tool.needs))
  end
  for name, plugin in pairs(plugins) do check(name .. " has a commit", (plugin.commit or ""):match("^%x+$") ~= nil and #plugin.commit == 40) end
  check("a tool can change on one system", { check_module.tools("linux_x64").netcoredbg.asset, check_module.tools("darwin_arm64").netcoredbg.asset.file }, { nil, "netcoredbg-osx-arm64.zip:libexec/" })
  local function has(system) local list = check_module.tools(system) return { list.phpactor ~= nil, list.intelephense ~= nil } end
  check("the PHP server depends on the system", { has("linux_x64"), has("darwin_arm64"), has("win_x64") }, { { true, false }, { true, false }, { false, true } })
  -- The command is a file next to the unpacked archive: with a folder of the same name it could not be created.
  local clash = {}
  for _, system in ipairs({ "linux_x64", "linux_arm64", "darwin_x64", "darwin_arm64", "win_x64" }) do
    for name, tool in pairs(check_module.tools(system)) do
      local folder = tool.asset and tool.asset.bin:match("^exec:([^/]+)/")
      if folder == name then clash[#clash + 1] = system .. " " .. name end
    end
  end
  check("a command never has the name of its folder", clash, {})
  -- The newest version comes first. If it does not download, the tested one takes its place. With --tested it is the opposite.
  local function install(broken, tested, installed)
    local tried, result = {}, nil
    local package = { spec = { source = { download = { { files = { archive = "newest address" } } } } } }
    function package:get_latest_version() return "2.0" end
    function package:get_installed_version() return installed end
    function package:install(options, callback)
      tried[#tried + 1] = (options.version or "newest") .. ", " .. self.spec.source.download[1].files.archive
      callback(options.version ~= broken, "not found")
    end
    check_module.install(package, { version = "1.0", files = { archive = "tested address" } }, tested, function(...) result = { ... } end)
    vim.wait(1000, function() return result ~= nil end, 5)
    return { tried, result[1], result[2] }
  end
  check("a tool gets its newest version", install("none"), { { "newest, newest address" }, true, "2.0" })
  check("if it does not download the tested one is used", install(nil), { { "newest, newest address", "1.0, tested address" }, true, "1.0" })
  check("the tested one is not downloaded twice", install(nil, false, "1.0"), { { "newest, newest address" }, true, "1.0" })
  check("--tested starts from the tested one", install("none", true), { { "1.0, tested address" }, true, "1.0" })
  check("--tested falls back to the newest", install("1.0", true), { { "1.0, tested address", "newest, newest address" }, true, "2.0" })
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
  write("spring/src/main/resources/application-dev.properties", "")
  write("spring/src/test/java/org/example/TestShopApplication.java", "")
  local spring = find("spring")
  check("Spring profile", vim.tbl_contains(spring["Spring Boot, profile dev"].cmd, "-Dspring-boot.run.profiles=dev"), true)
  check("the Spring image needs Docker", spring["Spring Boot image"] == nil)
  write("rust/Cargo.toml", "[package]")
  check("Cargo", find("rust")["cargo test"].kind, "test")
  write("go/go.mod", "module x")
  write("go/cmd/server/main.go", "package main")
  check("Go commands", find("go")["go run server"].cmd, { "go", "run", "./cmd/server" })
  write("php/artisan", "")
  check("Laravel", find("php")["Laravel server"] ~= nil)
  write("symfony/bin/console", "")
  write("symfony/composer.json", '{ "require": { "symfony/framework-bundle": "*" }, "require-dev": { "phpunit/phpunit": "*" } }')
  local symfony = find("symfony")
  check("Symfony", { symfony["Symfony server"] ~= nil, symfony["Symfony routes"] ~= nil, symfony["PHPUnit"].kind }, { true, true, "test" })
  write("net/Shop.slnx", '<Solution><Project Path="Api/Api.csproj" /><Project Path="Tests/Tests.csproj" /></Solution>')
  write("net/Api/Api.csproj", '<Project Sdk="Microsoft.NET.Sdk.Web"><ItemGroup><PackageReference Include="Microsoft.EntityFrameworkCore.Design" /></ItemGroup></Project>')
  write("net/Tests/Tests.csproj", '<Project Sdk="Microsoft.NET.Sdk"><ItemGroup><PackageReference Include="Microsoft.NET.Test.Sdk" /></ItemGroup></Project>')
  local net = find("net")
  check(".NET", { net["dotnet run"] ~= nil, net["dotnet build"].kind, net["dotnet test"].kind }, { true, "build", "test" })
  local migration = net["dotnet EF add migration…"]
  check("the name of a migration goes after the word add", { migration.cmd[migration.at - 1], migration.cmd[migration.at] }, { "add", "--project" })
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

suite("templates", function()
  local scaffold = require("ide.scaffold")
  local function create(folder, label, name)
    for _, kind in ipairs((scaffold.kinds(root .. "/" .. folder))) do
      if kind and kind[1] == label then return kind[3](name, root .. "/" .. folder) end
    end
    return { "no template called " .. label }
  end
  write("templates/net/Shop/Shop.csproj", '<Project Sdk="Microsoft.NET.Sdk.Web"></Project>')
  write("templates/net/Shop/Models/Old.cs", "")
  local lines, row = create("templates/net/Shop/Models", "C# Class…", "Order")
  check("C# class with its namespace", { lines[1], lines[3], row }, { "namespace Shop.Models;", "public class Order", 5 })
  check("API controller", vim.tbl_contains(create("templates/net/Shop/Models", "API Controller…", "OrderController"), "public class OrderController : ControllerBase"))
  write("templates/f/Tool.fsproj", '<Project Sdk="Microsoft.NET.Sdk">\n  <ItemGroup>\n    <Compile Include="Program.fs" />\n  </ItemGroup>\n</Project>')
  check("F# module", create("templates/f", "F# Module…", "Numbers")[1], "module Tool.Numbers")
  require("ide.dotnet").register_fsharp(write("templates/f/Numbers.fs", ""))
  local project = table.concat(vim.fn.readfile(root .. "/templates/f/Tool.fsproj"), "\n")
  check("a new F# file is compiled before the program", (project:find("Numbers.fs", 1, true) or math.huge) < project:find("Program.fs", 1, true))

  write("templates/spring/pom.xml", "<project>spring-boot spring-boot-starter-data-jpa</project>")
  write("templates/spring/src/main/java/org/example/shop/App.java", "")
  local java = "templates/spring/src/main/java/org/example/shop"
  lines = create(java, "Spring Repository…", "OrderRepository")
  check("Spring repository", { lines[1], vim.tbl_contains(lines, "public interface OrderRepository extends JpaRepository<Order, Long> {") }, { "package org.example.shop;", true })
  check("Spring controller address", vim.tbl_contains(create(java, "Spring REST Controller…", "OrderController"), '@RequestMapping("/order")'))
  check("package of a test", scaffold.package_of(root .. "/templates/spring/src/test/java/org/example"), "org.example")

  write("templates/php/composer.json", '{ "autoload": { "psr-4": { "Shop\\\\": "src/", "Shop\\\\Data\\\\": "data/" } } }')
  write("templates/php/src/Models/Old.php", "")
  write("templates/php/data/Old.php", "")
  check("PHP namespace", create("templates/php/src/Models", "PHP Class…", "Order")[3], "namespace Shop\\Models;")
  check("PHP namespace of another folder", scaffold.php_namespace(root .. "/templates/php/data"), "Shop\\Data")
  check("no templates in other projects", { (scaffold.kinds(root .. "/py")) }, { (scaffold.kinds(root .. "/go")) })
end)

suite("indentation", function()
  local editor = require("ide.editor")
  local function indent(filetype, lines, project)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.bo[buf].expandtab, vim.bo[buf].shiftwidth, vim.bo[buf].filetype = true, 2, filetype
    if project then vim.b[buf].editorconfig = project end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    editor.indent(buf)
    return { vim.bo[buf].expandtab, vim.bo[buf].shiftwidth }
  end
  check("an empty C# file", indent("cs", {}), { true, 4 })
  check("an empty JavaScript file", indent("javascript", {}), { true, 2 })
  check("a Java file with tabs", indent("java", { "/**", " * Text", " */", "class A {", "\tint n;" }), { false, 4 })
  check("a PHP file with two spaces", indent("php", { "<?php", "if (true) {", "  echo 1;" }), { true, 2 })
  check("a JavaScript file with four spaces", indent("javascript", { "{", "    a" }), { true, 4 })
  check("the project decides", indent("cs", {}, { indent_size = "2" }), { true, 2 })
end)

suite("running marks", function()
  local dotnet = require("ide.dotnet")
  write("marks/Lib/Lib.csproj", '<Project Sdk="Microsoft.NET.Sdk"></Project>')
  write("marks/Tool/Tool.csproj", '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><RootNamespace>Acme.Tool</RootNamespace></PropertyGroup></Project>')
  write("marks/Window/Window.csproj", '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>WinExe</OutputType><UseWPF>true</UseWPF></PropertyGroup></Project>')
  local function read(name) return dotnet.read(root .. "/marks/" .. name .. "/" .. name .. ".csproj") end
  check("a library does not run", { read("Lib").runs, read("Tool").runs, read("Tool").namespace }, { false, true, "Acme.Tool" })
  check("a Windows program runs only on Windows", dotnet.can_run(read("Window")), windows)
  check("the project of a file", dotnet.project_of(root .. "/marks/Tool/Program.cs").name, "Tool")
end)

-- On Windows the programs installed by Mason are .cmd files: a debugger finds them only by their full path.
suite("debuggers on Windows", function()
  local complete = require("ide.adapters").complete
  local paths = { ["debugpy-adapter"] = [[C:\bin\debugpy-adapter.cmd]], ["js-debug-adapter"] = [[C:\bin\js-debug-adapter.CMD]], dlv = [[C:\bin\dlv.exe]] }
  local function find(name) return paths[name] or "" end
  local python = { type = "executable", command = "debugpy-adapter", options = { source_filetype = "python" } }
  check("a .cmd program", complete(python, find), { type = "executable", command = paths["debugpy-adapter"], options = { source_filetype = "python", detached = false } })
  check("the original is not changed", python.command, "debugpy-adapter")
  check("a .cmd server", complete({ type = "server", port = 1, executable = { command = "js-debug-adapter", args = { "1" } } }, find), { type = "server", port = 1, executable = { command = paths["js-debug-adapter"], args = { "1" }, detached = false } })
  check("a .exe program", complete({ type = "executable", command = "dlv" }, find), { type = "executable", command = paths.dlv })
  check("an unknown program", complete({ type = "executable", command = "other" }, find), { type = "executable", command = "other" })
  check("a server without a program", complete({ type = "server", port = 1 }, find), { type = "server", port = 1 })
  local result
  complete(function(done, config) done({ type = "executable", command = config.name }) end, find)(function(found) result = found end, { name = "dlv" })
  check("an adapter given by a function", result, { type = "executable", command = paths.dlv })
end)

-- The path of a source file has to look like the one written by the compiler.
suite("breakpoints on Windows", function()
  local native = require("ide.adapters").native_path
  local original = { source = { path = "C:/shop/Program.cs", name = "Program.cs" }, breakpoints = { { line = 3 } } }
  check("the path uses backslashes", native(original), { source = { path = [[C:\shop\Program.cs]], name = "Program.cs" }, breakpoints = { { line = 3 } } })
  check("the original is not changed", original.source.path, "C:/shop/Program.cs")
  check("other addresses stay the same", { native({ source = { path = "jdt://contents/a/b" } }).source.path, native({ source = { path = "/home/a/b.py" } }).source.path }, { "jdt://contents/a/b", "/home/a/b.py" })
  check("other requests stay the same", { native({ threadId = 1 }), native(nil) == nil }, { { threadId = 1 }, true })
end)

suite("Java versions", function()
  local jdk = require("ide.tasks").jdk
  write("java/17.0.21/release", 'IMPLEMENTOR="Eclipse Adoptium"\nJAVA_VERSION="17.0.21"\n')
  write("java/lts/release", 'JAVA_VERSION="21.0.5"\n')
  check("the version comes from the release file", { jdk(root .. "/java/17.0.21"), jdk(root .. "/java/lts") }, { 17, 21 })
  check("no Java in the folder", { jdk(root) == nil, jdk("") == nil }, { true, true })
end)

-- For a moment, at its first request, the Java server answers that it does not know the libraries. Asking again is enough.
suite("Java debugger", function()
  local function prepare(failures, programs)
    local asked, finished = {}, 0
    local client = {}
    function client:request(method, params, reply)
      asked[#asked + 1] = method == "workspace/executeCommand" and params.command:match("[^.]+$") or method
      if asked[#asked] == "resolveMainClass" then return reply(nil, programs or { { mainClass = "org.example.Shop", projectName = "shop" } }) end
      asked[#asked] = asked[#asked] .. " " .. table.concat(params.arguments, " ")
      failures = failures - 1
      reply(failures >= 0 and { message = "not ready" } or nil, {})
    end
    require("ide.run").prepare_java(client, 0, function() finished = finished + 1 end, 1)
    vim.wait(1000, function() return finished > 0 end, 2)
    vim.wait(10)
    return { asked[2], #asked, finished }
  end
  check("asks for the libraries of a program", prepare(0), { "resolveClasspath org.example.Shop shop", 2, 1 })
  check("asks again after an error", prepare(3), { "resolveClasspath org.example.Shop shop", 5, 1 })
  check("goes on if the error remains", prepare(1000), { "resolveClasspath org.example.Shop shop", 11, 1 })
  check("goes on without programs", prepare(0, {}), { nil, 1, 1 })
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
  local answer
  local pipes = { shutdown = function(pipe) if answer then error(answer, 0) end return pipe end }
  require("ide.check").tolerate_closed_pipe(pipes)
  check("a pipe is closed as before", pipes.shutdown("pipe"), "pipe")
  answer = "ENOTCONN"
  check("a pipe already closed is not an error", { pcall(pipes.shutdown, "pipe") }, { true })
  answer = "EPIPE"
  check("other errors are still reported", { pcall(pipes.shutdown, "pipe") }, { false, "EPIPE" })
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

suite("project", function()
  local root_of = require("ide.project").root_of
  vim.fn.mkdir(root .. "/owner/.git", "p")
  check("a file belongs to its Git folder", root_of(write("owner/src/deep dir/main.py", "")), root .. "/owner")
  check("without Git, to its own folder", root_of(write("alone/notes.txt", "")), root .. "/alone")
  local start_root = require("ide.project").start_root
  check("the folder of the terminal stays", start_root(root .. "/alone/notes.txt", root), root)
  check("not when the file is somewhere else", start_root(root .. "/owner/src/deep dir/main.py", root .. "/alone"), root .. "/owner")
  check("the home folder is not a project", start_root(root .. "/owner/src/deep dir/main.py", "~"), root .. "/owner")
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
