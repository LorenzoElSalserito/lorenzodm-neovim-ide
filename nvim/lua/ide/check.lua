-- Installazione: scarica parser e strumenti dei linguaggi, poi controlla che ci sia tutto.
-- Lo usano gli script di installazione, :checkhealth ide e il menu Help.
-- Di solito si installano le ultime versioni. Quelle provate insieme sono in tools-lock.json, come lazy-lock.json per i plugin:
-- si usano quando l'ultima non si scarica, oppure per tutto con l'opzione --tested dello script (IDE_TESTED).
local M = {}
local windows, mac = vim.fn.has("win32") == 1, vim.fn.has("mac") == 1

local function has(...)
  for _, name in ipairs({ ... }) do
    if vim.fn.executable(name) == 1 then return true end
  end
  return false
end

-- Vero se c'è il programma di cui uno strumento ha bisogno: node, python, go, java, php, composer o dotnet.
-- Composer da solo non basta: gli strumenti che scarica girano con PHP.
function M.runtime(name)
  if name == "python" then return has("python3", "python") end
  if name == "composer" then return has("composer") and has("php") end
  if name == "dotnet" then return require("ide.dotnet").modern() end
  return name == nil or has(name)
end

-- Strumenti con la loro versione: { nome = { version, needs, os, files, systems } }.
-- os elenca i sistemi in cui lo strumento serve: linux, darwin, win. Senza, vale per tutti.
-- files sostituisce gli indirizzi del catalogo di Mason: serve quando quelli puntano a versioni provvisorie, che spariscono.
-- systems cambia queste voci, e l'archivio da scaricare (asset), solo su un sistema: darwin_arm64, darwin_x64, linux_x64, win_x64...
function M.tools(system)
  local file = vim.fs.joinpath(vim.fn.stdpath("config"), "tools-lock.json")
  local tools = vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))
  local machine = vim.uv.os_uname().machine:lower()
  system = system or (windows and "win" or mac and "darwin" or "linux") .. ((machine == "arm64" or machine == "aarch64") and "_arm64" or "_x64")
  for name, tool in pairs(tools) do
    local own = (tool.systems or {})[system]
    if own then tools[name] = vim.tbl_extend("force", tool, own) end
    if tool.os and not vim.tbl_contains(tool.os, (system:match("^%a+"))) then tools[name] = nil end
  end
  return tools
end

-- Strumenti utilizzabili su questo computer, in ordine alfabetico.
function M.usable()
  local tools = M.tools()
  local names = vim.tbl_filter(function(name) return M.runtime(tools[name].needs) end, vim.tbl_keys(tools))
  table.sort(names)
  return names, tools
end

local function output(cmd)
  local ok, result = pcall(function() return vim.system(cmd, { text = true }):wait(15000) end)
  return ok and result.code == 0 and (result.stdout or "") or ""
end

local function font()
  if windows then
    local key = [[\Software\Microsoft\Windows NT\CurrentVersion\Fonts]]
    return (output({ "reg", "query", "HKCU" .. key }) .. output({ "reg", "query", "HKLM" .. key })):find("JetBrainsMono", 1, true) ~= nil
  elseif mac then
    return #vim.fn.glob("~/Library/Fonts/JetBrainsMono*Nerd*", true, true) + #vim.fn.glob("/Library/Fonts/JetBrainsMono*Nerd*", true, true) > 0
  end
  return output({ "fc-list", ":", "family" }):find("JetBrainsMono Nerd Font", 1, true) ~= nil
end

local function parsers()
  local opts = require("lazyvim.util").opts("nvim-treesitter")
  return opts.setup_parsers or opts.ensure_installed or {}
end
-- Si guarda anche nella cartella dei parser: se nasce durante l'installazione, Neovim la vede solo al prossimo avvio.
local function absent_parsers(wanted)
  local folder = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "parser")
  return vim.tbl_filter(function(language)
    return not vim.uv.fs_stat(vim.fs.joinpath(folder, language .. ".so")) and #vim.api.nvim_get_runtime_file("parser/" .. language .. ".*", false) == 0
  end, wanted)
end
-- Parser che mancano o che non sono alla versione indicata da nvim-treesitter. Quelli dentro Neovim contano come mancanti:
-- i colori sono scritti per queste versioni, più nuove.
local function parsers_to_install(wanted)
  local folder, known = vim.fs.joinpath(vim.fn.stdpath("data"), "site"), require("nvim-treesitter.parsers")
  return vim.tbl_filter(function(language)
    if not vim.uv.fs_stat(vim.fs.joinpath(folder, "parser", language .. ".so")) then return true end
    local revision = vim.tbl_get(known, language, "install_info", "revision")
    local file = io.open(vim.fs.joinpath(folder, "parser-info", language .. ".revision"))
    local installed = file and file:read("*a")
    if file then file:close() end
    return revision ~= nil and installed ~= revision
  end, wanted)
end
local function package_dir(name) return vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "packages", name) end

-- Un elemento { livello, testo, rimedio } per ogni controllo. Livelli: ok, warn, error.
function M.results()
  local list = {}
  local function need(ok, text, fix, level) list[#list + 1] = { ok and "ok" or level or "error", text, not ok and fix or nil } end
  local again = "Run the installer again"

  need(vim.fn.has("nvim-0.12") == 1, "Neovim " .. tostring(vim.version()), "Version 0.12 or later is required")
  for _, item in ipairs({
    { "Git", "git" }, { "GitHub CLI", "gh" }, { "ripgrep", "rg" }, { "fd", "fd", "fdfind" }, { "fzf", "fzf" }, { "LazyGit", "lazygit" },
    { "Node.js", "node" }, { "Python", "python3", "python" }, { "tree-sitter", "tree-sitter" }, { "C compiler", "cc", "gcc", "clang", "cl", "zig" },
    { "CMake", "cmake" }, { "just", "just" }, { "SQLite", "sqlite3" }, { "tsx", "tsx" }, { "prettier", "prettier" },
  }) do
    need(has(unpack(item, 2)), item[1], "Not found. " .. again)
  end
  need(has("neovide") or vim.fn.isdirectory("/Applications/Neovide.app") == 1, "Neovide", "Not found. " .. again)
  need(font(), "JetBrainsMono Nerd Font", "The icons need this font. " .. again)
  if not windows and not mac then
    need(has("xclip", "xsel", "wl-copy"), "Clipboard", "Install xclip or wl-clipboard")
    need(vim.env.XDG_SESSION_TYPE == "wayland" or has("wmctrl"), "wmctrl", "Needed to open the window maximized", "warn")
  end

  local absent, total = {}, 0
  for name, plugin in pairs(require("lazy.core.config").plugins) do
    total = total + 1
    if not plugin._.installed then absent[#absent + 1] = name end
  end
  need(#absent == 0, ("Plugins: %d of %d"):format(total - #absent, total), "Missing: " .. table.concat(absent, ", ") .. ". Run :Lazy restore")

  local wanted = parsers()
  absent = absent_parsers(wanted)
  need(#absent == 0, ("Syntax parsers: %d of %d"):format(#wanted - #absent, #wanted), "Missing: " .. table.concat(absent, ", ") .. ". Run :TSInstall with these names")

  for _, item in ipairs({
    { "Java", "java" }, { "Maven", "mvn" }, { "Go", "go" }, { "Rust", "cargo" }, { "PHP", "php" }, { "Composer", "composer" },
  }) do
    need(has(item[2]), item[1], "Install it only if you use this language", "warn")
  end
  local dotnet = require("ide.dotnet")
  local major = select(2, dotnet.sdk())
  need(dotnet.modern(), ".NET SDK" .. (major > 0 and " " .. major or ""), major > 0 and "C# and F# need version 10 or later" or "Install it only if you use this language", "warn")
  if has("cargo") then need(output({ "rust-analyzer", "--version" }) ~= "", "rust-analyzer", "Run: rustup component add rust-analyzer", "warn") end

  local names = M.usable()
  absent = vim.tbl_filter(function(name) return not vim.uv.fs_stat(package_dir(name)) end, names)
  need(#absent == 0, ("Language tools: %d of %d"):format(#names - #absent, #names), "Missing: " .. table.concat(absent, ", ") .. ". Open Tools, Language Tools")
  return list
end

local function say(text)
  io.stdout:write(text .. "\n")
  io.stdout:flush()
end

-- Stampa l'esito ed esce con 1 se manca qualcosa di necessario.
--   nvim --headless -c "lua require('ide.check').console()"
function M.console()
  local ok, results = pcall(M.results)
  if not ok then
    say("ERROR " .. tostring(results))
    vim.cmd("cquit 1")
  end
  local failed = false
  for _, item in ipairs(results) do
    failed = failed or item[1] == "error"
    say(("   %-5s %s%s"):format(item[1]:upper(), item[2], item[3] and ". " .. item[3] or ""))
  end
  vim.cmd(failed and "cquit 1" or "qall!")
end

-- Installa uno strumento e chiama done(esito, versione, motivo). Se l'ultima versione non si scarica prende quella provata.
-- Con tested fa il contrario.
function M.install(package, tool, tested, done)
  local source = package.spec.source
  local function try(version, failed)
    package.spec.source = vim.deepcopy(source)
    if tool.asset then package.spec.source.asset = tool.asset end
    for _, download in ipairs(version and tool.files and package.spec.source.download or {}) do
      download.files = vim.tbl_extend("force", download.files, tool.files)
    end
    if version and package:get_installed_version() == version then return done(true, version) end
    local ok, problem = pcall(package.install, package, { version = version }, vim.schedule_wrap(function(success, reason)
      if success then done(true, version or package:get_latest_version()) else failed(reason) end
    end))
    if not ok then failed(problem) end
  end
  local first, second = nil, tool.version
  if tested then first, second = second, first end
  try(first, function(reason) try(second, function() done(false, nil, reason) end) end)
end

-- Scarica e compila i parser che mancano o sono vecchi. Quelli che non riescono si riprovano, poi si stampa il motivo.
-- Restituisce quelli rimasti indietro.
local function install_parsers(wanted)
  local reasons, logger = {}, require("nvim-treesitter.log").Logger
  local original = logger.error
  logger.error = function(self, message, ...)
    local text = original(self, message, ...)
    reasons[(self.ctx or ""):gsub("^install/", "")] = vim.trim(text)
    return text
  end
  local absent, general = parsers_to_install(wanted), nil
  say(("   Syntax parsers: %d, %d to download"):format(#wanted, #absent))
  for attempt = 1, #absent > 0 and 3 or 0 do
    if attempt > 1 then
      say(("   Trying again: %s"):format(table.concat(absent, ", ")))
      vim.wait(2000)
    end
    local ok, err = pcall(function() require("nvim-treesitter").install(absent, { summary = false, force = true }):wait(900000) end)
    general = not ok and tostring(err) or nil
    absent = parsers_to_install(wanted)
    if #absent == 0 then break end
  end
  logger.error = original
  for _, language in ipairs(absent) do
    say(("   %s FAILED: %s"):format(language, reasons[language] or general or "unknown reason"))
  end
  return absent
end

-- Scarica e aggiorna parser e strumenti dei linguaggi. Esce con 1 se qualcosa non si scarica.
--   IDE_SETUP=1 nvim --headless -c "lua require('ide.check').provision()"
-- IDE_SETUP evita che LazyVim avvii per conto suo gli stessi scaricamenti (lua/plugins/setup.lua).
function M.provision()
  require("lazy").load({ plugins = { "nvim-treesitter", "mason.nvim" } })
  local tested = vim.env.IDE_TESTED ~= nil
  local absent = install_parsers(parsers())

  local registry, ready = require("mason-registry"), false
  registry.refresh(function() ready = true end)
  vim.wait(120000, function() return ready end, 100)
  local names, tools = M.usable()
  local pending, failed = {}, {}
  for _, name in ipairs(names) do
    local found, package = pcall(registry.get_package, name)
    if not found then failed[#failed + 1] = name
    elseif not package:is_installed() or package:get_installed_version() ~= (tested and tools[name].version or package:get_latest_version()) then pending[#pending + 1] = { name, package } end
  end
  say(("   Language tools: %d to download"):format(#pending))

  -- Quattro alla volta: di più satura la rete e la memoria dei computer piccoli.
  local running, index, done = 0, 0, 0
  local function next_one()
    while running < 4 and index < #pending do
      index = index + 1
      running = running + 1
      local name, package = unpack(pending[index])
      M.install(package, tools[name], tested, function(success, version, reason)
        running, done = running - 1, done + 1
        if not success then failed[#failed + 1] = name end
        local why = "FAILED: " .. (type(reason) == "string" and vim.trim(reason:gsub("%s+", " ")):sub(1, 300) or reason ~= nil and vim.inspect(reason):gsub("%s+", " "):sub(1, 300) or "unknown reason")
        say(("   %d/%d %s %s"):format(done, #pending, name, success and version or why))
        next_one()
      end)
    end
  end
  next_one()
  vim.wait(2400000, function() return done == #pending end, 200)
  if #failed > 0 or #absent > 0 or done < #pending then
    say("   Not installed: " .. table.concat(vim.list_extend(failed, absent), ", "))
    vim.cmd("cquit 1")
  end
  vim.cmd("qall!")
end

-- Su macOS, quando un download finisce subito, Mason trova già chiuso l'ingresso di curl e mostra l'errore ENOTCONN.
-- Il download è riuscito: quell'errore si può ignorare, gli altri no.
function M.tolerate_closed_pipe(pipes)
  local shutdown = pipes.shutdown
  pipes.shutdown = function(...)
    local ok, result = pcall(shutdown, ...)
    if ok then return result end
    if not tostring(result):find("ENOTCONN", 1, true) then error(result, 0) end
  end
end

return M
