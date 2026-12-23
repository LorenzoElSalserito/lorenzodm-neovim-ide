-- Attività dei progetti: legge i comandi dai file del progetto e delle sue sottocartelle e decide come avviarli.
-- I comandi partono così come sono. Chi vuole può affidarli a programmi propri, su Linux, scrivendone il nome in
-- neovim-ide/helpers.json, accanto alla cartella della configurazione:
--   queue  fa girare i lavori pesanti uno alla volta:  queue run|light ETICHETTA -- COMANDO
--   npm    sostituisce npm sui dischi senza collegamenti simbolici (exFAT, FAT32)
--   copy   prepara i pacchetti su una copia, per gli stessi dischi:  copy --out CARTELLA -- COMANDO
local M = {}
local win32, linux = vim.fn.has("win32") == 1, vim.fn.has("linux") == 1

local function text_of(path)
  local handle = io.open(path, "r")
  if not handle then return "" end
  local text = handle:read("*a") or ""
  handle:close()
  return text
end
local function json(path)
  local ok, value = pcall(vim.json.decode, text_of(path), { luanil = { object = true, array = true } })
  return ok and type(value) == "table" and value or {}
end
-- Versione principale del Java che sta in una cartella, letta dal suo file "release". Il nome della cartella inganna: 17.0.21 non è Java 21.
function M.jdk(home)
  if not home or home == "" then return end
  return tonumber(text_of(home .. "/release"):match('JAVA_VERSION="(%d+)'))
end
local function join(...) return vim.fs.normalize(vim.fs.joinpath(...)) end
local function installed(name) return vim.fn.executable(name) == 1 end

local helpers = linux and json(join(vim.fs.dirname(vim.fn.stdpath("config")), "neovim-ide", "helpers.json")) or {}
-- Nome del programma scelto, se è installato.
local function helper(kind) return type(helpers[kind]) == "string" and installed(helpers[kind]) and helpers[kind] or nil end

-- Vero se il disco che contiene `path` non accetta collegamenti simbolici.
local LINKLESS = { [0x2011BAB0] = true, [0x4d44] = true } -- exFAT e FAT32
function M.linkless(path)
  local info = linux and vim.uv.fs_statfs(path)
  return info and LINKLESS[info.type] or false
end

-- Script npm -----------------------------------------------------------------

local function load_package(dir)
  local data = json(join(dir, "package.json"))
  return { dir = dir, data = data, name = data.name, scripts = type(data.scripts) == "table" and data.scripts or {} }
end

-- Pacchetto principale con i suoi pacchetti interni (workspaces).
local function load_workspace(dir)
  local main = load_package(dir)
  main.members = {}
  local patterns = main.data.workspaces or {}
  for _, pattern in ipairs(patterns.packages or patterns) do
    for _, file in ipairs(vim.fn.glob(join(dir, pattern, "package.json"), true, true)) do
      main.members[#main.members + 1] = load_package(vim.fs.normalize(vim.fs.dirname(file)))
    end
  end
  return main
end

local function targets(main, package, segment)
  local wanted = segment:match("%-%-workspace[=%s]+(%S+)") or segment:match("%s%-w%s+(%S+)")
  local prefix = segment:match("%-%-prefix[=%s]+(%S+)")
  if prefix then return { load_package(join(package.dir, prefix)) } end
  if segment:find("--workspaces", 1, true) then return main.members end
  if not wanted then return { package } end
  return vim.tbl_filter(function(member) return member.name == wanted or vim.fs.basename(member.dir) == vim.fs.basename(wanted) end, main.members)
end

-- Tutto ciò che uno script finisce per eseguire, anche attraverso altri script. Restituisce anche se alza la versione.
local function expand(main, package, name, seen)
  seen = seen or {}
  local key = package.dir .. "\0" .. name
  if seen[key] then return "", false end
  seen[key] = true
  local text, bump = "", false
  for _, script in ipairs({ "pre" .. name, name, "post" .. name }) do
    local body = package.scripts[script]
    for segment in (type(body) == "string" and body or ""):gsub("&&", "\n"):gsub("||", "\n"):gsub(";", "\n"):gmatch("[^\n]+") do
      text = text .. segment .. "\n"
      local dry = segment:find("no-bump", 1, true) or segment:find("dry-run", 1, true) or segment:find("--check", 1, true)
      if segment:find("version[:_%-]bump") and not dry then bump = true end
      local called = segment:match("npm%s.-run%s+([%w:_%.-]+)") or segment:match("npm%s+(test)")
      if called and not dry then
        for _, target in ipairs(targets(main, package, segment)) do
          local more, more_bump = expand(main, target, called, seen)
          text, bump = text .. more, bump or more_bump
        end
      end
    end
  end
  return text, bump
end

local LIFECYCLE = { preinstall = true, install = true, postinstall = true, prepare = true, prepublish = true, prepublishOnly = true, prepack = true, postpack = true }
local function lifecycle(name, scripts)
  local base = name:match("^pre(.+)") or name:match("^post(.+)")
  return LIFECYCLE[name] or (base and scripts[base] ~= nil)
end

-- Tipo di uno script: dal nome e da ciò che esegue davvero.
--   dev  resta aperto, mai in coda      build, test, package, e2e, install  pesanti      check  medio      other  leggero
local function runs_e2e(text)
  for line in text:gmatch("[^\n]+") do
    if line:find("playwright test") or (line:find("e2e") and not line:find("prettier") and not line:find("eslint")) then return true end
  end
  return false
end
function M.kind(name, text)
  text = (text or ""):gsub("install%-app%-deps", "")
  if name:find("^dev") or name:find("^start") or name:find("^serve") or name:find("^preview") or name:find("^run$") or name:find("watch") then return "dev" end
  if name:find(":check$") then return "check" end
  if name:find("e2e") or runs_e2e(text) or name:find("^smoke") or name:find("^certify") then return "e2e" end
  if text:find("electron%-builder") or text:find("electron%-forge") then return "package" end
  if (name:find("^dist") or name:find("^package") or name:find("^make")) and not name:find("prepare") then return "package" end
  if text:find("vitest%s*\n") and not text:find("vitest%s+run") then return "dev" end
  if name:find("test") then return "test" end
  if name:find("lint") or name:find("typecheck") or name:find("^check") then return text:find("test") and "test" or "check" end
  if name:find("build") or name:find("^compile") or name:find("^bundle") or name:find("^bench") or name:find("^ensure") or name:find("prepare") or text:find("rebuild") or text:find("gradle") then return "build" end
  return "other"
end

local RANK = { dev = 3, build = 4, test = 5, e2e = 6, check = 7, package = 8, other = 9, install = 10 }

local function npm(root, dir, add)
  local main = load_workspace(dir)
  local function has(name) return vim.uv.fs_stat(join(dir, name)) ~= nil end
  local tool = has("pnpm-lock.yaml") and "pnpm" or has("yarn.lock") and "yarn" or "npm"
  local names = vim.tbl_keys(main.scripts)
  table.sort(names)
  for _, name in ipairs(names) do
    if not lifecycle(name, main.scripts) then
      local text, bump = expand(main, main, name)
      local kind = M.kind(name, text)
      add({
        name = tool .. " run " .. name, cmd = { tool, "run", name }, kind = kind, script = name, package = main,
        rank = (name == "dev" and 1) or (name == "start" and 2) or (name:find(":") and RANK[kind] + 0.5) or RANK[kind],
        bump = bump and not name:find("bump"), virtual = text:find("xvfb%-run") ~= nil,
      })
    end
  end
  if next(main.data.dependencies or {}) or next(main.data.devDependencies or {}) or #main.members > 0 then
    local installer = tool == "npm" and M.linkless(root) and helper("npm") or tool
    add({ name = installer .. " install", cmd = { installer, "install" }, kind = "install", installs = true })
    if tool == "npm" and has("package-lock.json") then add({ name = installer .. " ci", cmd = { installer, "ci" }, kind = "install", installs = true }) end
  end
end

-- Python ---------------------------------------------------------------------

-- Interprete per la cartella `dir`: l'ambiente virtuale più vicino, se funziona. Il terzo valore è l'ambiente rotto.
function M.python(dir)
  local system = win32 and "python" or "python3"
  local active = vim.env.VIRTUAL_ENV
  local root = vim.fs.root(dir, { ".venv", "venv" })
  local folder = active or root and join(root, vim.uv.fs_stat(join(root, ".venv")) and ".venv" or "venv")
  if not folder then return system end
  local bin = join(folder, win32 and "Scripts" or "bin")
  local python = join(bin, win32 and "python.exe" or "python")
  if not installed(python) then return system, nil, folder end
  return python, { VIRTUAL_ENV = folder, PATH = bin .. (win32 and ";" or ":") .. vim.env.PATH }
end

local function python(dir, files, add)
  local command, env, broken = M.python(dir)
  local count = 0
  local function entry(name, args, more)
    add(vim.tbl_extend("force", { name = name, cmd = vim.list_extend({ command }, args), env = env, broken = broken, kind = "dev", rank = 3 }, more or {}))
  end
  for _, name in ipairs(files.list) do
    if name:find("%.py$") and count < 12 and name ~= "manage.py" and text_of(join(dir, name)):find("__name__%s*==") then
      count = count + 1
      entry("python " .. name, { name }, { rank = name == "main.py" and 1 or 3 })
    end
  end
  for _, folder in ipairs(files.folders) do
    if vim.uv.fs_stat(join(dir, folder, "__init__.py")) then
      if vim.uv.fs_stat(join(dir, folder, "__main__.py")) then entry("python -m " .. folder, { "-m", folder }, { rank = 1 })
      elseif text_of(join(dir, folder, "main.py")):find("__name__%s*==") then entry("python -m " .. folder .. ".main", { "-m", folder .. ".main" }, { rank = 1 }) end
    end
  end
  if files["manage.py"] then entry("Django server", { "manage.py", "runserver" }, { rank = 1 }) end
  local tests = vim.iter({ "tests", "test" }):find(function(name) return files[name] and #vim.fn.glob(join(dir, name, "test_*.py"), true, true) > 0 end)
  if tests then
    local site = env and vim.fn.glob(join(env.VIRTUAL_ENV, win32 and "Lib/site-packages/pytest" or "lib/python*/site-packages/pytest"), true, true) or {}
    if #site > 0 then entry("pytest", { "-m", "pytest" }, { kind = "test", rank = 5 })
    else entry("python -m unittest", vim.uv.fs_stat(join(dir, tests, "__init__.py")) and { "-m", "unittest", "discover", "-s", tests, "-t", "." } or { "-m", "unittest", "discover", "-s", tests }, { kind = "test", rank = 5 }) end
  end
end

-- Altri linguaggi --------------------------------------------------------------

-- Profili di Spring: un file application-NOME.properties o .yml per ognuno.
local function profiles(dir)
  local names, seen = {}, {}
  for _, file in ipairs(vim.fn.glob(join(dir, "src/main/resources/application-*"), true, true)) do
    local name = vim.fs.basename(file):match("^application%-([%w_-]+)%.%a+$")
    if name and not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  return names
end
-- Applicazione di prova che accende da sola il database e gli altri servizi in Docker.
local function containers(dir) return #vim.fn.glob(join(dir, "src/test/**/Test*Application.*"), true, true) > 0 end

local function maven(dir, files, add)
  local wrapper = win32 and "mvnw.cmd" or "mvnw"
  local start = files[wrapper] and (win32 and { join(dir, wrapper) } or { "sh", join(dir, wrapper) }) or { "mvn" }
  local function goal(name, kind, rank, ...) add({ name = name, cmd = vim.list_extend(vim.deepcopy(start), { ... }), kind = kind, rank = rank }) end
  local pom = text_of(join(dir, "pom.xml"))
  if pom:find("spring%-boot") then
    goal("Spring Boot", "dev", 1, "spring-boot:run")
    for _, name in ipairs(profiles(dir)) do goal("Spring Boot, profile " .. name, "dev", 1.5, "spring-boot:run", "-Dspring-boot.run.profiles=" .. name) end
    if containers(dir) then goal("Spring Boot with test containers", "dev", 1.6, "spring-boot:test-run") end
    if pom:find("spring%-boot%-maven%-plugin") then goal("Spring Boot image", "package", 8, "spring-boot:build-image") end
  elseif pom:find("javafx%-maven%-plugin") then goal("JavaFX", "dev", 1, "javafx:run")
  elseif pom:find("<packaging>war</packaging>") then
    -- Un WAR ha bisogno di un server. Jetty si usa senza modificare il pom: la versione dipende dalle API (javax o jakarta).
    local jakarta = pom:find("jakarta%.servlet")
    goal("Web Server (Jetty)", "dev", 1, jakarta and "org.eclipse.jetty.ee10:jetty-ee10-maven-plugin:12.0.16:run" or "org.eclipse.jetty:jetty-maven-plugin:10.0.24:run")
  else goal("Maven run", "dev", 1, "compile", "exec:java") end
  goal("Maven package", "build", 4, "package")
  goal("Maven test", "test", 5, "test")
  goal("Maven verify", "test", 5.5, "verify")
  goal("Maven clean", "other", 9, "clean")
end

local function gradle(dir, files, add)
  local wrapper = win32 and "gradlew.bat" or "gradlew"
  local start = files[wrapper] and (win32 and { join(dir, wrapper) } or { "sh", join(dir, wrapper) }) or { "gradle" }
  local function task(name, kind, rank, goal, more)
    add(vim.tbl_extend("force", { name = name, cmd = vim.list_extend(vim.list_extend(vim.deepcopy(start), { goal }), more and more.args or {}), kind = kind, rank = rank }, more or {}))
  end
  local text = text_of(join(dir, "build.gradle")) .. text_of(join(dir, "build.gradle.kts"))
  local spring = text:find("springframework%.boot")
  if spring then
    task("Spring Boot", "dev", 1, "bootRun", { ready = "Started %S+ in [%d.,]+" })
    for _, name in ipairs(profiles(dir)) do task("Spring Boot, profile " .. name, "dev", 1.5, "bootRun", { args = { "--args=--spring.profiles.active=" .. name } }) end
    if containers(dir) then task("Spring Boot with test containers", "dev", 1.6, "bootTestRun") end
    task("Gradle bootJar", "build", 4.5, "bootJar")
    task("Spring Boot image", "package", 8, "bootBuildImage")
  else task("Gradle run", "dev", 1, "run") end
  task("Gradle build", "build", 4, "build")
  task("Gradle test", "test", 5, "test")
  task("Gradle clean", "other", 9, "clean")
end

local function dotnet(dir, files, add)
  local net = require("ide.dotnet")
  local found = net.scan(dir)
  local env = next(net.env) and vim.iter(found.projects):any(function(project) return project.windows end) and net.env or nil
  local function task(name, kind, rank, args, more)
    add(vim.tbl_extend("force", { name = "dotnet " .. name, cmd = vim.list_extend({ "dotnet" }, args), env = env, kind = kind, rank = rank }, more or {}))
  end
  local programs = vim.tbl_filter(net.can_run, found.projects)
  for index, project in ipairs(programs) do
    local path = vim.fs.relpath(dir, project.path)
    local label = #programs > 1 and " " .. project.name or ""
    -- I programmi web prima degli altri. Con `watch` ogni modifica salvata si vede subito.
    local rank = (project.web and 1 or 1.4) + math.min(index, 9) / 100
    task("run" .. label, "dev", rank, { "run", "--project", path })
    task("watch" .. label, "dev", rank + 0.2, { "watch", "--project", path }, { env = vim.tbl_extend("force", env or {}, { DOTNET_WATCH_SUPPRESS_EMOJIS = "1" }) })
  end
  -- Con più soluzioni nella cartella dotnet chiede quale: si usa il progetto, se è uno solo.
  if found.many then return end
  local target = found.solution and { found.solution } or {}
  local function with(...) return vim.list_extend({ ... }, target) end
  task("build", "build", 4, with("build"))
  if vim.iter(found.projects):any(function(project) return project.test end) then task("test", "test", 5, { "test" }) end
  task("format", "other", 9, with("format"))
  task("publish", "package", 8, with("publish", "-c", "Release"))
  task("clean", "other", 9, with("clean"))
  task("restore", "install", 10, with("restore"))
  -- Entity Framework: il suo programma si usa senza installarlo, se il progetto non ne ha già uno.
  local manifest = text_of(join(dir, ".config", "dotnet-tools.json")) .. text_of(join(dir, "dotnet-tools.json"))
  local ef = manifest:find("dotnet%-ef") and { "ef" } or { "tool", "exec", "--yes", "dotnet-ef", "--" }
  for _, project in ipairs(found.projects) do
    if project.entity then
      local label = vim.iter(found.projects):filter(function(other) return other.entity end):fold(0, function(count) return count + 1 end) > 1 and " " .. project.name or ""
      local where = { "--project", vim.fs.relpath(dir, project.path) }
      local start = programs[1] and { "--startup-project", vim.fs.relpath(dir, (project.runs and project or programs[1]).path) } or {}
      local function entity(name, args, more)
        local cmd = vim.list_extend(vim.list_extend(vim.list_extend(vim.deepcopy(ef), args), where), start)
        task("EF " .. name .. label, "other", 6.5, cmd, more)
      end
      entity("update database", { "database", "update" })
      entity("list migrations", { "migrations", "list" })
      entity("add migration…", { "migrations", "add" }, { ask = "Name of the migration", at = #ef + 4 })
    end
  end
end

local function php(dir, files, add)
  local data = json(join(dir, "composer.json"))
  local needs = vim.tbl_extend("keep", type(data.require) == "table" and data.require or {}, type(data["require-dev"]) == "table" and data["require-dev"] or {})
  local laravel, symfony = files["artisan"], files["bin"] and needs["symfony/framework-bundle"] ~= nil
  local function task(name, kind, rank, cmd, more)
    add(vim.tbl_extend("force", { name = name, cmd = cmd, kind = kind, rank = rank, vendor = files["composer.json"] }, more or {}))
  end
  if laravel then
    local function artisan(name, kind, rank, args, more) task(name, kind, rank, vim.list_extend({ "php", "artisan" }, args), more) end
    artisan("Laravel server", "dev", 1, { "serve" })
    artisan("Laravel queue", "dev", 3, { "queue:work" })
    artisan("Laravel scheduler", "dev", 3.1, { "schedule:work" })
    artisan("Laravel test", "test", 5, { "test" })
    artisan("Laravel migrate", "other", 6, { "migrate" })
    artisan("Laravel migrate and seed again", "other", 6.1, { "migrate:fresh", "--seed" }, { erases = true })
    artisan("Laravel routes", "other", 6.2, { "route:list" })
    artisan("Laravel clear caches", "other", 6.3, { "optimize:clear" })
    artisan("Laravel command…", "other", 6.4, {}, { ask = "php artisan" })
  elseif symfony then
    local function console(name, kind, rank, args, more) task(name, kind, rank, vim.list_extend({ "php", "bin/console" }, args), more) end
    task("Symfony server", "dev", 1, installed("symfony") and { "symfony", "server:start" } or { "php", "-S", "localhost:8000", "-t", "public" })
    if needs["symfony/messenger"] then console("Symfony messages", "dev", 3, { "messenger:consume", "-vv" }) end
    if needs["doctrine/doctrine-migrations-bundle"] or needs["symfony/orm-pack"] then
      console("Symfony migrate", "other", 6, { "doctrine:migrations:migrate", "--no-interaction" })
      if needs["symfony/maker-bundle"] then console("Symfony make migration", "other", 6.1, { "make:migration" }) end
    end
    console("Symfony routes", "other", 6.2, { "debug:router" })
    console("Symfony clear cache", "other", 6.3, { "cache:clear" })
    console("Symfony command…", "other", 6.4, {}, { ask = "php bin/console" })
  elseif files["index.php"] then task("PHP server", "dev", 1, { "php", "-S", "localhost:8000" })
  elseif vim.uv.fs_stat(join(dir, "public", "index.php")) then task("PHP server", "dev", 1, { "php", "-S", "localhost:8000", "-t", "public" }) end
  if not files["composer.json"] then return end
  if not laravel then
    if needs["pestphp/pest"] then task("Pest", "test", 5, { "php", "vendor/bin/pest" })
    elseif needs["phpunit/phpunit"] or needs["symfony/test-pack"] then task("PHPUnit", "test", 5, { "php", symfony and files["bin"] and vim.uv.fs_stat(join(dir, "bin/phpunit")) and "bin/phpunit" or "vendor/bin/phpunit" }) end
  end
  if needs["laravel/pint"] then task("Pint", "check", 7, { "php", "vendor/bin/pint" }) end
  if files["phpstan.neon"] or files["phpstan.neon.dist"] or files["phpstan.dist.neon"] then
    local own = needs["phpstan/phpstan"] or needs["larastan/larastan"] or needs["phpstan/phpstan-symfony"]
    task("PHPStan", "check", 7, own and { "php", "vendor/bin/phpstan", "analyse" } or { "phpstan", "analyse" })
  end
  -- Gli script scritti nel progetto. Quelli legati agli eventi di Composer partono da soli.
  local names = vim.tbl_keys(type(data.scripts) == "table" and data.scripts or {})
  table.sort(names)
  for _, name in ipairs(names) do
    if not name:find("^pre%-") and not name:find("^post%-") and name ~= "auto-scripts" then
      local body = data.scripts[name]
      local kind = M.kind(name, type(body) == "table" and table.concat(vim.tbl_filter(function(line) return type(line) == "string" end, body), "\n") or tostring(body))
      task("composer run " .. name, kind, (laravel and name == "dev") and 1.1 or RANK[kind], { "composer", "run", name }, { vendor = name ~= "setup" and true or nil })
    end
  end
  task("composer install", "install", 10, { "composer", "install" }, { installs = true, manager = "composer", vendor = false })
  task("composer update", "install", 10, { "composer", "update" }, { vendor = false })
end

local function make(dir, file, add)
  local text = text_of(join(dir, file)):gsub("\\\r?\n", " ")
  local phony, list, seen = {}, {}, {}
  for names in text:gmatch("%.PHONY%s*:([^\n]*)") do for name in names:gmatch("%S+") do phony[name] = true end end
  for line in text:gmatch("[^\n]+") do
    local names, rest = line:match("^([%w_][%w_ -]*):(.?)")
    for name in (rest ~= "=" and names or ""):gmatch("%S+") do
      if not seen[name] and (not next(phony) or phony[name] or name == "all") then
        seen[name] = true
        list[#list + 1] = name
      end
    end
  end
  for index = 1, math.min(#list, 40) do
    local name = list[index]
    local kind = M.kind(name)
    if name == "all" or name:find("^linux") or name:find("^windows") or name:find("^macos") or name:find("^package") then kind = "build" end
    add({ name = "make " .. name, cmd = { "make", name }, kind = kind, rank = name == "run" and 2 or name == "all" and 4 or RANK[kind] })
  end
end

local function cmake(dir, files, add)
  -- Se c'è anche un Makefile, viene prima lui.
  local later = (files.Makefile or files.makefile) and 2 or 0
  add({ name = "CMake build", cmd = { "cmake", "--build", "build" }, before = { "cmake", "-S", ".", "-B", "build" }, kind = "build", rank = 4 + later })
  if win32 then return end
  for name in text_of(join(dir, "CMakeLists.txt")):gmatch("add_executable%s*%(%s*([%w_.-]+)") do
    add({ name = "CMake run " .. name, cmd = { "./build/" .. name }, before = { "sh", "-c", "cmake -S . -B build && cmake --build build" }, kind = "other", rank = 3 + later })
  end
end

local function just(dir, file, add)
  local count = 0
  for line in text_of(join(dir, file)):gmatch("[^\n]+") do
    local recipe = not line:find("^[%w_-]+%s*:=") and line:match("^([%w_][%w_-]*)[^:]*:")
    if recipe and count < 24 then
      count = count + 1
      local kind = M.kind(recipe)
      add({ name = "just " .. recipe, cmd = { "just", recipe }, kind = kind, rank = RANK[kind] })
    end
  end
end

-- Ricerca ----------------------------------------------------------------------

local SKIP = { node_modules = true, build = true, dist = true, out = true, target = true, release = true, vendor = true, venv = true, __pycache__ = true, bin = true, obj = true }
local MARKERS = { "package.json", "pom.xml", "build.gradle", "build.gradle.kts", "Cargo.toml", "go.mod", "manage.py", "artisan", "composer.json", "*.sln", "*.slnx", "*.csproj", "*.fsproj", "*.vbproj" }

local function contents(dir)
  local files = { list = {}, folders = {} }
  for name, kind in vim.fs.dir(dir) do
    files[name] = true
    table.insert(kind == "directory" and files.folders or files.list, name)
  end
  table.sort(files.list)
  table.sort(files.folders)
  return files
end

local function scan(root, dir, files, parent, add)
  if files["package.json"] then npm(root, dir, add) end
  if files["pom.xml"] and not parent["pom.xml"] then maven(dir, files, add) end
  local function is_gradle(list) return list["build.gradle"] or list["build.gradle.kts"] end
  if is_gradle(files) and not is_gradle(parent) then gradle(dir, files, add) end
  if files["Cargo.toml"] and not parent["Cargo.toml"] then
    add({ name = "cargo run", cmd = { "cargo", "run" }, kind = "dev", rank = 1 })
    add({ name = "cargo build", cmd = { "cargo", "build" }, kind = "build", rank = 4 })
    add({ name = "cargo test", cmd = { "cargo", "test" }, kind = "test", rank = 5 })
  end
  if files["go.mod"] then
    if files["main.go"] then add({ name = "go run", cmd = { "go", "run", "." }, kind = "dev", rank = 1 }) end
    for _, main in ipairs(vim.fn.glob(join(dir, "cmd/*/main.go"), true, true)) do
      local name = vim.fs.basename(vim.fs.dirname(main))
      add({ name = "go run " .. name, cmd = { "go", "run", "./cmd/" .. name }, kind = "dev", rank = 1 })
    end
    add({ name = "go build", cmd = { "go", "build", "./..." }, kind = "build", rank = 4 })
    add({ name = "go test", cmd = { "go", "test", "./..." }, kind = "test", rank = 5 })
  end
  python(dir, files, add)
  local function is_dotnet(list) return vim.iter(list.list or {}):any(function(name) return name:find("%.slnx?$") ~= nil or name:find("%.%a+proj$") ~= nil end) end
  if is_dotnet(files) and not is_dotnet(parent) then dotnet(dir, files, add) end
  if files["artisan"] or files["composer.json"] or files["index.php"] then php(dir, files, add) end
  for _, name in ipairs({ "GNUmakefile", "makefile", "Makefile" }) do
    if files[name] then make(dir, name, add) break end
  end
  if files["CMakeLists.txt"] and dir == root then cmake(dir, files, add) end
  for _, name in ipairs({ "justfile", "Justfile" }) do
    if files[name] then just(dir, name, add) break end
  end
  for _, name in ipairs({ "compose.yaml", "compose.yml", "docker-compose.yml" }) do
    if files[name] then add({ name = "docker compose up", cmd = { "docker", "compose", "up" }, kind = "dev", rank = 3 }) break end
  end
  if win32 or dir ~= root then return end
  local _, env = M.python(dir)
  for _, folder in ipairs({ "", "scripts" }) do
    for index, file in ipairs(vim.fn.glob(join(dir, folder, "*.sh"), true, true)) do
      if index > 12 then break end
      local name = vim.fs.relpath(dir, vim.fs.normalize(file))
      local kind = M.kind(vim.fs.basename(file))
      add({ name = name, cmd = { "bash", name }, env = env, kind = kind == "dev" and "other" or kind, rank = name:find("run") and 3.5 or 9 })
    end
  end
end

-- Attività di un progetto, dalle più usate alle meno usate.
function M.find(root)
  root = vim.fs.normalize(root)
  local found = {}
  local function collect(dir, files, parent)
    local suffix = dir ~= root and " (" .. vim.fs.basename(dir) .. ")" or ""
    scan(root, dir, files, parent, function(task)
      task.name, task.cwd, task.root, task.order = task.name .. suffix, dir, root, #found
      task.rank = (task.rank or RANK[task.kind] or 9) + (suffix ~= "" and 0.2 or 0)
      found[#found + 1] = task
    end)
  end
  local top = contents(root)
  collect(root, top, {})
  local members = {}
  for _, task in ipairs(found) do for _, member in ipairs(task.package and task.package.members or {}) do members[member.dir] = true end end
  for _, name in ipairs(top.folders) do
    local dir = join(root, name)
    if not SKIP[name] and name:sub(1, 1) ~= "." and not members[dir] and vim.iter(MARKERS):any(function(file) return file:find("*", 1, true) and #vim.fn.glob(join(dir, file), true, true) > 0 or vim.uv.fs_stat(join(dir, file)) ~= nil end) then
      collect(dir, contents(dir), top)
    end
  end
  -- Backend Spring e interfaccia in una sottocartella: si possono avviare insieme, se il progetto non ha già un suo `dev`.
  local backend, front
  for _, task in ipairs(found) do
    if task.ready and task.cwd == root then backend = task end
    if task.script == "dev" then front = front or task end
  end
  if backend and front and front.cwd ~= root then
    found[#found + 1] = { name = "Backend and " .. vim.fs.basename(front.cwd), steps = { backend, front }, kind = "dev", rank = 0, order = #found, cwd = root, root = root }
  end
  table.sort(found, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.order < b.order end)
  return found
end

-- Avvio --------------------------------------------------------------------------

local GUARD = { build = "run", package = "run", test = "run", e2e = "run", install = "run", check = "light" }

local function guard(argv, kind, label)
  local mode = GUARD[kind]
  local queue = helper("queue")
  if not mode or not queue then return argv end
  return vim.list_extend({ queue, mode, (label:gsub("[^%w._:-]+", "-")), "--" }, argv)
end

-- Come `guard`, per le attività che arrivano da altri modelli di overseer. `cmd` può essere una stringa.
function M.guard(cmd, name)
  local kind = M.kind(name:match("(%S+)$") or name)
  if not GUARD[kind] or not helper("queue") then return cmd end
  return guard(type(cmd) == "string" and { "sh", "-c", cmd } or cmd, kind, name)
end

-- Cartelle in cui uno script npm lascia i pacchetti, rispetto alla radice del repository.
function M.outputs(task, base)
  local found = {}
  local function add(dir, value)
    local path = vim.fs.relpath(base, vim.fs.normalize(vim.fn.simplify(join(dir, value))))
    if path and path ~= "." then found[path] = true end
  end
  local packages = vim.list_extend({ task.package }, task.package.members)
  for _, package in ipairs(packages) do
    local config = package.data.build
    local output = type(config) == "table" and type(config.directories) == "table" and config.directories.output
    if output then add(package.dir, output) end
    for _, file in ipairs(vim.fn.glob(join(package.dir, "electron-builder*"), true, true)) do
      local value = text_of(file):match("[\"']?output[\"']?%s*:%s*[\"']?([^\"'\r\n,]+)")
      if value then add(package.dir, value) end
    end
    for _, file in ipairs(vim.fn.glob(join(package.dir, "forge.config.*"), true, true)) do
      add(package.dir, text_of(file):match("outDir%s*:%s*[\"']([^\"']+)") or "out")
    end
  end
  local list = vim.tbl_keys(found)
  table.sort(list)
  if #list < 2 then return list end
  -- Più cartelle con lo stesso contenitore: basta il contenitore.
  local common = vim.fs.dirname(list[1])
  while common ~= "." and not vim.iter(list):all(function(path) return vim.startswith(path, common .. "/") end) do common = vim.fs.dirname(common) end
  return common ~= "." and { common } or list
end

-- I pacchetti si preparano su una copia solo se il disco lo richiede.
function M.copied(task)
  return task.kind == "package" and task.package ~= nil and M.linkless(task.cwd) and helper("copy") ~= nil
end

-- Radice del repository: serve quando il pacchetto usa anche file fuori dalla sua cartella.
function M.base(task) return vim.fs.normalize(vim.fs.root(task.cwd, ".git") or task.root) end

-- Comando completo, cartella e ambiente. `outputs` sono le cartelle dei pacchetti, quando servono.
function M.command(task, outputs)
  local argv, cwd, env = vim.deepcopy(task.cmd), task.cwd, vim.deepcopy(task.env or {})
  if task.before and not win32 then
    argv = { "sh", "-c", table.concat(vim.tbl_map(vim.fn.shellescape, task.before), " ") .. " && exec " .. table.concat(vim.tbl_map(vim.fn.shellescape, argv), " ") }
  end
  if win32 and not argv[1]:find("%.exe$") then argv = vim.list_extend({ "cmd.exe", "/c" }, argv) end
  if task.kind == "e2e" then
    env.PLAYWRIGHT_WORKERS = "1"
    -- Le finestre delle prove restano su uno schermo virtuale.
    if linux and not task.virtual and installed("xvfb-run") then argv = vim.list_extend({ "xvfb-run", "-a" }, argv) end
  end
  if M.copied(task) and outputs and #outputs > 0 then
    local base = M.base(task)
    local prefix = vim.fs.relpath(base, task.cwd)
    if prefix and prefix ~= "." then argv = { "npm", "--prefix", prefix, "run", task.script } end
    local copy = { helper("copy") }
    for _, path in ipairs(outputs) do vim.list_extend(copy, { "--out", path }) end
    argv, cwd = vim.list_extend(vim.list_extend(copy, { "--" }), argv), base
  end
  argv = guard(argv, task.kind, vim.fs.basename(task.root) .. "-" .. (task.script or task.name))
  return argv, cwd, next(env) and env or nil
end

-- Che cosa succede in più rispetto al comando scritto nel nome.
function M.note(task)
  local notes = {}
  if GUARD[task.kind] and helper("queue") then notes[#notes + 1] = "queued" end
  if task.kind == "e2e" and linux and (task.virtual or installed("xvfb-run")) then notes[#notes + 1] = "hidden display" end
  if M.copied(task) then notes[#notes + 1] = "built on a copy" end
  if task.bump then notes[#notes + 1] = "raises the version" end
  return table.concat(notes, ", ")
end

-- Vero se mancano i pacchetti, di npm o di Composer, di cui l'attività ha bisogno.
function M.missing_packages(task)
  if task.vendor then return vim.uv.fs_stat(join(task.cwd, "vendor", "autoload.php")) == nil end
  if not task.script then return false end
  local data = task.package.data
  if not next(data.dependencies or {}) and not next(data.devDependencies or {}) then return false end
  return vim.fs.root(task.cwd, "node_modules") == nil
end

-- Comando scritto a mano: `npm install` fallisce sui dischi senza collegamenti simbolici.
-- Restituisce anche il nome del programma usato al posto di npm.
function M.fix(cmd, cwd)
  local action, rest = cmd:match("^%s*npm%s+(%a+)(.*)$")
  if not vim.tbl_contains({ "install", "i", "ci", "uninstall", "update" }, action) or not M.linkless(cwd) or not helper("npm") then return cmd end
  local queue = helper("queue")
  return (queue and queue .. " run " .. helper("npm") .. " -- " or "") .. helper("npm") .. " " .. action .. rest, helper("npm")
end

return M
