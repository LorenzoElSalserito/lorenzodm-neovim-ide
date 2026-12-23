-- Installazione: scarica parser e strumenti dei linguaggi, poi controlla che ci sia tutto.
-- Lo usano gli script di installazione, :checkhealth ide e il menu Help.
-- Le versioni degli strumenti sono in tools-lock.json, le stesse su ogni computer, come lazy-lock.json per i plugin.
local M = {}
local windows, mac = vim.fn.has("win32") == 1, vim.fn.has("mac") == 1
local bundle = require("ide.bundle")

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
  local file = vim.fs.joinpath(bundle.config(), "tools-lock.json")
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
    -- La versione in pacchetto porta il font dentro l'applicazione.
    if bundle.root and #vim.fn.glob(bundle.root .. "/fonts/*.ttf", true, true) > 0 then return true end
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
-- Parser da scaricare. Neovim ne ha già alcuni, come lua e markdown, ma i colori sono scritti per queste versioni più nuove.
local function parsers_to_install(wanted)
  local folders = { vim.fs.joinpath(vim.fn.stdpath("data"), "site", "parser") }
  if bundle.root then folders[2] = vim.fs.joinpath(bundle.root, "site", "parser") end
  return vim.tbl_filter(function(language)
    return not vim.iter(folders):any(function(folder) return vim.uv.fs_stat(vim.fs.joinpath(folder, language .. ".so")) ~= nil end)
  end, wanted)
end
local function package_dir(name) return vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "packages", name) end

-- Strumenti utilizzabili su questo computer che non sono ancora stati scaricati.
function M.missing()
  local names = M.usable()
  return vim.tbl_filter(function(name) return not vim.uv.fs_stat(package_dir(name)) end, names), #names
end

-- Un elemento { livello, testo, rimedio } per ogni controllo. Livelli: ok, warn, error.
function M.results()
  local list = {}
  local function need(ok, text, fix, level) list[#list + 1] = { ok and "ok" or level or "error", text, not ok and fix or nil } end
  -- Il pacchetto contiene l'editor. I programmi dei linguaggi si aggiungono dopo: se mancano non è un errore.
  local again, optional = "Run the installer again", nil
  if bundle.root then again, optional = "Open Tools, Set Up Languages", "warn" end

  need(vim.fn.has("nvim-0.12") == 1, "Neovim " .. tostring(vim.version()), "Version 0.12 or later is required")
  need(has("rg"), "ripgrep", "Not found. " .. again)
  need(has("fd", "fdfind"), "fd", "Not found. " .. again)
  for _, item in ipairs({
    { "Git", "git" }, { "GitHub CLI", "gh" }, { "fzf", "fzf" }, { "LazyGit", "lazygit" },
    { "Node.js", "node" }, { "Python", "python3", "python" }, { "tree-sitter", "tree-sitter" }, { "C compiler", "cc", "gcc", "clang", "cl", "zig" },
    { "CMake", "cmake" }, { "just", "just" }, { "SQLite", "sqlite3" }, { "tsx", "tsx" }, { "prettier", "prettier" },
  }) do
    need(has(unpack(item, 2)), item[1], "Not found. " .. again, optional)
  end
  need(bundle.root ~= nil or has("neovide") or vim.fn.isdirectory("/Applications/Neovide.app") == 1, "Neovide", "Not found. " .. again)
  need(font(), "JetBrainsMono Nerd Font", "The icons need this font. " .. (bundle.root and "It is in the package: install it again" or again))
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

  local names
  absent, names = M.missing()
  need(#absent == 0, ("Language tools: %d of %d"):format(names - #absent, names), "Missing: " .. table.concat(absent, ", ") .. ". Open Tools, " .. (bundle.root and "Set Up Languages" or "Language Tools"), optional)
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

-- Installa uno strumento e chiama done(esito, ultima, motivo). Se la versione provata non si scarica più, prende l'ultima.
local function install(package, tool, done)
  for _, download in ipairs(tool.files and package.spec.source.download or {}) do
    download.files = vim.tbl_extend("force", download.files, tool.files)
  end
  if tool.asset then package.spec.source.asset = tool.asset end
  local function try(options, failed)
    local ok, problem = pcall(package.install, package, options, vim.schedule_wrap(function(success, reason)
      if success then done(true, options.version == nil) else failed(reason) end
    end))
    if not ok then failed(problem) end
  end
  try({ version = tool.version }, function(reason) try({}, function() done(false, false, reason) end) end)
end

-- Scarica e compila i parser. Quelli che non riescono si riprovano, poi si stampa il motivo. Restituisce i mancanti.
local function install_parsers(wanted)
  local reasons, logger = {}, require("nvim-treesitter.log").Logger
  local original = logger.error
  logger.error = function(self, message, ...)
    local text = original(self, message, ...)
    reasons[(self.ctx or ""):gsub("^install/", "")] = vim.trim(text)
    return text
  end
  local absent, general = parsers_to_install(wanted), nil
  for attempt = 1, 3 do
    if #absent == 0 then break end
    if attempt > 1 then
      say(("   Trying again: %s"):format(table.concat(absent, ", ")))
      vim.wait(2000)
    end
    local ok, err = pcall(function() require("nvim-treesitter").install(absent, { summary = false, force = attempt > 1 }):wait(900000) end)
    general = not ok and tostring(err) or nil
    absent = parsers_to_install(wanted)
  end
  logger.error = original
  for _, language in ipairs(absent) do
    say(("   %s FAILED: %s"):format(language, reasons[language] or general or "unknown reason"))
  end
  return absent
end

-- Scarica gli strumenti dei linguaggi che mancano o hanno un'altra versione, nelle versioni provate.
-- report(fatti, totale, nome, versione, motivo) a ogni strumento, done(mancanti) alla fine.
function M.download(report, done)
  require("lazy").load({ plugins = { "mason.nvim" } })
  local registry = require("mason-registry")
  local function begin()
    local names, tools = M.usable()
    local pending, failed = {}, {}
    for _, name in ipairs(names) do
      local found, package = pcall(registry.get_package, name)
      if not found then failed[#failed + 1] = name
      elseif not package:is_installed() or package:get_installed_version() ~= tools[name].version then pending[#pending + 1] = { name, package } end
    end
    report(0, #pending)
    -- Quattro alla volta: di più satura la rete e la memoria dei computer piccoli.
    local running, index, finished = 0, 0, 0
    local function next_one()
      if finished == #pending then return done(failed) end
      while running < 4 and index < #pending do
        index = index + 1
        running = running + 1
        local name, package = unpack(pending[index])
        install(package, tools[name], function(success, latest, reason)
          running, finished = running - 1, finished + 1
          if not success then failed[#failed + 1] = name end
          local why = type(reason) == "string" and vim.trim(reason:gsub("%s+", " ")):sub(1, 300) or reason ~= nil and vim.inspect(reason):gsub("%s+", " "):sub(1, 300) or "unknown reason"
          report(finished, #pending, name, latest and "latest version" or tools[name].version, not success and why or nil)
          next_one()
        end)
      end
    end
    next_one()
  end
  registry.refresh(vim.schedule_wrap(begin))
end

-- Compila i parser. Esce con 1 se ne manca qualcuno. Lo usa la costruzione dei pacchetti.
--   IDE_SETUP=1 nvim --headless -c "lua require('ide.check').build_parsers()"
function M.build_parsers()
  require("lazy").load({ plugins = { "nvim-treesitter" } })
  local wanted = parsers()
  say(("   Syntax parsers: %d"):format(#wanted))
  vim.cmd(#install_parsers(wanted) == 0 and "qall!" or "cquit 1")
end

-- Scarica parser e strumenti dei linguaggi. Esce con 1 se qualcosa non si scarica.
--   IDE_SETUP=1 nvim --headless -c "lua require('ide.check').provision()"
-- IDE_SETUP evita che LazyVim avvii per conto suo gli stessi scaricamenti (lua/plugins/setup.lua).
function M.provision()
  require("lazy").load({ plugins = { "nvim-treesitter" } })
  local wanted = parsers()
  say(("   Syntax parsers: %d"):format(#wanted))
  local absent, failed = install_parsers(wanted), nil
  M.download(function(finished, total, name, version, why)
    if not name then return say(("   Language tools: %d to download"):format(total)) end
    say(("   %d/%d %s %s"):format(finished, total, name, why and "FAILED: " .. why or version))
  end, function(list) failed = list end)
  vim.wait(2400000, function() return failed ~= nil end, 200)
  if not failed or #failed > 0 or #absent > 0 then
    say("   Not installed: " .. table.concat(vim.list_extend(failed or { "the download did not end" }, absent), ", "))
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
