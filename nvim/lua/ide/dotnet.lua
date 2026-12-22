-- .NET: legge soluzioni e progetti, e avvia i programmi nel debugger.
local M = {}
local windows = vim.fn.has("win32") == 1

local function text_of(path)
  local handle = io.open(path, "r")
  if not handle then return "" end
  local text = handle:read("*a") or ""
  handle:close()
  return text
end
local function is_project(name) return name:find("%.csproj$") ~= nil or name:find("%.fsproj$") ~= nil or name:find("%.vbproj$") ~= nil end
local function is_solution(name) return name:find("%.slnx?$") ~= nil end

function M.available() return vim.fn.executable("dotnet") == 1 end

-- Cartella e versione principale dell'SDK. Si guarda nelle cartelle: chiederlo a dotnet rallenterebbe ogni avvio.
local found
function M.sdk()
  if found then return found.root, found.major end
  found = { major = 0 }
  if not M.available() then return nil, 0 end
  local program = vim.fn.exepath("dotnet")
  local folder = vim.fs.dirname(vim.uv.fs_realpath(program) or program)
  local function look(root)
    local major = 0
    for name in vim.fs.dir(vim.fs.joinpath(root, "sdk")) do major = math.max(major, tonumber(name:match("^(%d+)%.")) or 0) end
    if major > 0 then found = { root = root, major = major } end
    return major > 0
  end
  -- Homebrew tiene l'SDK in libexec, accanto al comando.
  for _, root in ipairs({ vim.env.DOTNET_ROOT or "", folder, vim.fs.joinpath(vim.fs.dirname(folder), "libexec") }) do
    if root ~= "" and look(vim.fs.normalize(root)) then return found.root, found.major end
  end
  local ok, result = pcall(function() return vim.system({ program, "--list-sdks" }, { text = true }):wait(5000) end)
  for root in (ok and result.stdout or ""):gmatch("%[(.-)[/\\]sdk%]") do
    if look(vim.fs.normalize(root)) then break end
  end
  return found.root, found.major
end

-- Gli strumenti per C# e F# chiedono .NET 10 o più recente.
M.minimum = 10
function M.modern() return select(2, M.sdk()) >= M.minimum end

-- Gli strumenti cercano .NET solo nelle cartelle di sistema: per le altre ci vuole DOTNET_ROOT.
function M.environment()
  local root = M.sdk()
  if not root then return end
  vim.env.DOTNET_ROOT = vim.env.DOTNET_ROOT or root
  vim.env.DOTNET_NOLOGO = vim.env.DOTNET_NOLOGO or "1"
  vim.env.DOTNET_CLI_TELEMETRY_OPTOUT = vim.env.DOTNET_CLI_TELEMETRY_OPTOUT or "1"
end

-- Dati di un progetto, letti dal suo file.
function M.read(path)
  path = vim.fs.normalize(path)
  local text = text_of(path)
  local sdk = text:match('Sdk="([^"]+)"') or ""
  local output = (text:match("<OutputType>%s*(%w+)") or ""):lower()
  local desktop = text:find("<UseWPF>%s*true") or text:find("<UseWindowsForms>%s*true") or text:find("<TargetFrameworks?>[^<]*%-windows")
  local test = text:find("Microsoft%.NET%.Test%.Sdk") or text:find("<IsTestProject>%s*true") or text:find("MSTest%.Sdk") or text:find("TUnit") or text:find("xunit%.v3")
  local web = sdk:find("%.Web$") ~= nil or sdk:find("BlazorWebAssembly") ~= nil
  return {
    path = path, dir = vim.fs.dirname(path), name = vim.fs.basename(path):gsub("%.%w+$", ""),
    web = web, test = test ~= nil, windows = desktop ~= nil, entity = text:find("EntityFrameworkCore") ~= nil,
    runs = test == nil and (web or sdk:find("%.Worker$") ~= nil or output == "exe" or output == "winexe"),
    namespace = text:match("<RootNamespace>%s*([%w_.]+)"),
  }
end

-- Progetti e soluzione di una cartella. Si guarda fino a tre livelli sotto, senza le cartelle generate.
local SKIP = { bin = true, obj = true, node_modules = true, packages = true, artifacts = true, TestResults = true }
local function skip(path)
  local name = vim.fs.basename(path)
  return not SKIP[name] and name:sub(1, 1) ~= "."
end
function M.scan(root)
  local found = { projects = {} }
  for name, kind in vim.fs.dir(root, { depth = 4, skip = skip }) do
    if kind ~= "directory" then
      if is_project(name) then found.projects[#found.projects + 1] = M.read(vim.fs.joinpath(root, name))
      elseif is_solution(name) and not name:find("/", 1, true) then found.solution = found.solution and math.huge or name end
    end
  end
  -- Con più soluzioni nella stessa cartella non se ne sceglie una a caso.
  if found.solution == math.huge then found.solution, found.many = nil, true end
  table.sort(found.projects, function(a, b) return a.path < b.path end)
  return found
end

-- Progetto a cui appartiene un file o una cartella.
function M.project_of(path)
  local dir = vim.fs.root(path, function(name) return is_project(name) end)
  if not dir then return end
  for name in vim.fs.dir(dir) do if is_project(name) then return M.read(vim.fs.joinpath(dir, name)) end end
end

-- Spazio dei nomi di una cartella: quello del progetto più le sottocartelle.
function M.namespace(dir)
  local project = M.project_of(dir)
  if not project then return end
  local base = project.namespace or project.name:gsub("[^%w_.]", "_")
  local rest = vim.fs.relpath(project.dir, vim.fs.normalize(dir))
  if not rest or rest == "." then return base end
  return base .. "." .. rest:gsub("[^%w_/]", "_"):gsub("/", ".")
end

-- F# compila i file nell'ordine scritto nel progetto: quello nuovo va prima dell'ultimo, che di solito è il programma.
function M.register_fsharp(path)
  local project = M.project_of(vim.fs.dirname(path))
  if not project or not project.path:find("%.fsproj$") then return end
  local relative = vim.fs.relpath(project.dir, vim.fs.normalize(path))
  local lines, last = vim.fn.readfile(project.path), nil
  for index, line in ipairs(lines) do
    if line:find("<Compile ", 1, true) then
      if line:find('"' .. relative .. '"', 1, true) then return end
      last = index
    end
  end
  if not last then return end
  table.insert(lines, last, lines[last]:match("^%s*") .. '<Compile Include="' .. relative .. '" />')
  vim.fn.writefile(lines, project.path)
end

-- I progetti per Windows si compilano ovunque, ma si avviano solo lì.
function M.can_run(project) return project.runs and (windows or not project.windows) end
M.env = not windows and { EnableWindowsTargeting = "true" } or {}

-- Progetto da avviare: quello del file aperto se è un programma, altrimenti uno della soluzione. Se sono più di uno si chiede.
function M.choose(path, done)
  local own = M.project_of(path)
  if own and M.can_run(own) then return done(own) end
  local root = vim.fs.root(path, function(name) return is_solution(name) end) or vim.fn.getcwd()
  local list = vim.tbl_filter(M.can_run, M.scan(root).projects)
  if #list == 1 then return done(list[1]) end
  if #list == 0 then
    local blocked = own and own.runs and own.windows
    return vim.notify(blocked and "This project runs only on Windows. Here you can edit and build it." or "This project has no program to run. To run its tests, open Tests.", vim.log.levels.WARN)
  end
  vim.ui.select(list, { prompt = "Project to Run", format_item = function(item) return item.name end }, function(item) if item then done(item) end end)
end

-- Primo profilo di avvio del progetto: indirizzo, variabili e argomenti, gli stessi di `dotnet run`.
function M.profile(project)
  local text = text_of(vim.fs.joinpath(project.dir, "Properties", "launchSettings.json")):gsub("^\239\187\191", "")
  local ok, data = pcall(vim.json.decode, text, { luanil = { object = true, array = true }, skip_comments = true })
  local profiles = ok and type(data) == "table" and type(data.profiles) == "table" and data.profiles or {}
  local names = vim.tbl_filter(function(name) return type(profiles[name]) == "table" and profiles[name].commandName == "Project" end, vim.tbl_keys(profiles))
  -- `http` prima di `https`: non richiede un certificato.
  table.sort(names)
  local chosen = profiles[names[1]] or {}
  local env = vim.tbl_extend("force", {}, chosen.environmentVariables or {})
  if chosen.applicationUrl then env.ASPNETCORE_URLS = chosen.applicationUrl end
  local args = chosen.commandLineArgs and vim.split(vim.trim(chosen.commandLineArgs), "%s+", { trimempty = true }) or {}
  return env, args
end

-- Compila il progetto e chiama done(programma). Gli errori di compilazione finiscono in Problems.
function M.build(project, done, again)
  vim.notify("Building " .. project.name .. "…", vim.log.levels.INFO, { id = "ide_dotnet", title = ".NET" })
  local cmd = { "dotnet", "msbuild", project.path, "-restore", "-t:Build", "-p:Configuration=Debug", "-getProperty:TargetPath", "-nologo" }
  local ok, problem = pcall(vim.system, cmd, { cwd = project.dir, text = true, env = vim.tbl_extend("force", M.env, again or {}) }, vim.schedule_wrap(function(result)
    local output = vim.trim(result.stdout or "")
    if result.code == 0 then return done((vim.fs.normalize(output:match("[^\r\n]+$") or ""))) end
    local items, seen = {}, {}
    for line in (output .. "\n" .. (result.stderr or "")):gmatch("[^\r\n]+") do
      local file, row, col, message = line:match("^%s*(.-)%((%d+),(%d+)%): error (.-)%s*%[[^%]]*%]$")
      if file and not seen[line] then
        seen[line] = true
        items[#items + 1] = { filename = file, lnum = tonumber(row), col = tonumber(col), text = message, type = "E" }
      end
    end
    if #items > 0 then
      vim.fn.setqflist({}, " ", { title = "Build " .. project.name, items = items })
      vim.cmd("Trouble qflist open focus=false")
    elseif not again then
      -- Nessun errore nel codice: a volte non risponde il compilatore rimasto acceso da prima. Si riprova con uno nuovo.
      return M.build(project, done, { MSBUILDUSESERVER = "0", DOTNET_CLI_USE_MSBUILD_SERVER = "0", MSBUILDDISABLENODEREUSE = "1", UseSharedCompilation = "false" })
    end
    local reason = vim.trim((result.stderr or "") .. "\n" .. output)
    vim.notify(#items > 0 and ("The build has %d errors"):format(#items) or (reason ~= "" and reason:sub(-600) or "The build failed"), vim.log.levels.ERROR, { id = "ide_dotnet", title = "Build Failed" })
  end))
  if not ok then vim.notify("Could not start dotnet. Check that the .NET SDK is installed.\n" .. tostring(problem), vim.log.levels.ERROR) end
end

function M.debug(path)
  if not M.available() then return vim.notify("The .NET SDK is not installed", vim.log.levels.WARN) end
  M.choose(path, function(project)
    M.build(project, function(program)
      local env, args = M.profile(project)
      vim.notify("Starting " .. project.name, vim.log.levels.INFO, { id = "ide_dotnet", title = ".NET" })
      require("dap").run({ name = project.name, type = "netcoredbg", request = "launch", program = program, cwd = project.dir, env = env, args = args, console = "internalConsole" }, { filetype = "cs" })
    end)
  end)
end

-- Comando per avviare il file aperto, con la sua cartella. Senza un progetto C# e F# avviano anche un file solo.
function M.command(path, done)
  if not M.available() then return vim.notify("The .NET SDK is not installed", vim.log.levels.WARN) end
  local dir, name = vim.fs.dirname(path), vim.fs.basename(path)
  if name:find("%.fsx$") then return done({ "dotnet", "fsi", path }, dir) end
  if not M.project_of(path) and name:find("%.cs$") then return done({ "dotnet", "run", path }, dir) end
  M.choose(path, function(project) done({ "dotnet", "run", "--project", project.path }, project.dir) end)
end

return M
