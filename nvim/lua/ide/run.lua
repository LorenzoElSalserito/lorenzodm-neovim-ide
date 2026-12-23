-- Avvio dei programmi: file aperto o configurazioni del progetto, più il triangolo verde nel margine.
local M = {}
local state, tasks = require("ide.state"), require("ide.tasks")
local win32 = vim.fn.has("win32") == 1
local ns = vim.api.nvim_create_namespace("ide_run")
local last

M.CURRENT = "Current File"

-- Le attività girano in overseer: più di una alla volta, ognuna con la sua scheda nel pannello Run.
function M.tasks()
  if not package.loaded["overseer"] then return {} end
  local list = require("overseer").list_tasks({ include_ephemeral = true })
  table.sort(list, function(a, b) return a.id < b.id end)
  return list
end
local function running() return vim.iter(M.tasks()):any(function(task) return task:is_running() end) end

-- Attività mostrata nel pannello, altrimenti l'ultima ancora in esecuzione.
local function shown()
  local id = require("ide.panel").task_id()
  local list = M.tasks()
  for _, task in ipairs(list) do if task.id == id then return task end end
  for index = #list, 1, -1 do if list[index]:is_running() then return list[index] end end
end

function M.busy()
  local dap = package.loaded["dap"]
  return running() or (dap and dap.session() ~= nil) or false
end
-- Vero se il pulsante Run riavvierebbe qualcosa che sta già girando.
function M.active()
  local wanted = M.selected()
  return vim.iter(M.tasks()):any(function(task) return task:is_running() and task.metadata.config == wanted end)
end

local function save()
  -- Il comando può arrivare mentre è attivo un pannello: vale il file aperto nell'editor.
  local editor = require("ide.tools").editor_win()
  if editor then vim.api.nvim_set_current_win(editor) end
  if vim.bo.buftype ~= "" or vim.api.nvim_buf_get_name(0) == "" then
    vim.notify("Open a saved file first", vim.log.levels.WARN)
    return false
  end
  vim.cmd("silent update")
  return true
end

-- Ferma un'attività e aspetta che il programma sia davvero uscito: porte e file tornano liberi.
local function halt(task, done)
  if not task:is_running() then return done() end
  local job, tries = task.strategy.job_id, 0
  task:stop()
  local function poll()
    tries = tries + 1
    if job and tries < 100 and vim.fn.jobwait({ job }, 0)[1] == -1 then return vim.defer_fn(poll, 50) end
    done()
  end
  poll()
end

-- spec: name, cmd (stringa o elenco), cwd, env, config (nome della configurazione), notify, group.
-- Se la stessa attività c'è già la riavvia, come fa IntelliJ. `done` riceve l'attività avviata.
local function start(spec, done)
  done = done or function() end
  last = spec
  local key = spec.cwd .. "\0" .. spec.name
  for _, task in ipairs(M.tasks()) do
    if task.metadata.key == key then
      return halt(task, function()
        if task:is_disposed() then return start(spec, done) end
        task.cmd, task.env = spec.cmd, spec.env
        task:restart(true)
        done(task)
      end)
    end
  end
  local task = require("overseer").new_task({
    name = spec.name, cmd = spec.cmd, cwd = spec.cwd, env = spec.env,
    metadata = { ide = true, key = key, config = spec.config, group = spec.group },
    components = spec.notify and { "default", "on_complete_notify" } or { "default" },
  })
  task:start()
  done(task)
end
local function launch(cmd, cwd, name, env) start({ name = name, cmd = cmd, cwd = cwd, env = env, config = M.CURRENT }) end

-- Aggiunge un pacchetto o esegue un comando del progetto, nel pannello Run.
function M.start_task(cmd, argument, cwd)
  local words = vim.list_extend(vim.deepcopy(cmd), vim.split(argument, "%s+"))
  local fixed, changed = tasks.fix(table.concat(words, " "), cwd)
  start({ name = table.concat(vim.list_extend({ cmd[1] == "dotnet" and "dotnet add package" or table.concat(cmd, " ") }, { argument }), " "), cmd = changed and fixed or win32 and vim.list_extend({ "cmd.exe", "/c" }, words) or words, cwd = cwd, notify = true })
end

function M.rerun()
  local task = shown()
  if task then return halt(task, function() task:restart(true) end) end
  if last then start(last) else M.run() end
end

-- Attività Spring Boot del progetto che contiene `dir`: un file di Spring da solo non si avvia.
local function spring(dir)
  local base = vim.fs.root(dir, { "mvnw", "gradlew", "pom.xml", "build.gradle", "build.gradle.kts" })
  return base and vim.iter(tasks.find(base)):find(function(task) return task.name == "Spring Boot" end) or nil
end

function M.run_file()
  if not save() then return end
  local path = vim.api.nvim_buf_get_name(0)
  local dir, name, ft = vim.fs.dirname(path), vim.fs.basename(path), vim.bo.filetype
  local function root(marker) return vim.fs.root(dir, marker) end
  local python, env, broken = tasks.python(dir)
  if ft == "python" and broken then M.warn_broken(broken) end
  local simple = {
    python = { python, path }, javascript = { "node", path }, typescript = { "node", "--import", "tsx", path },
    php = { "php", path }, ruby = { "ruby", path }, lua = { "lua", path }, sh = { "bash", path },
  }
  if ft == "cs" or ft == "fsharp" or ft == "vb" or ft == "razor" then
    return require("ide.dotnet").command(path, function(cmd, cwd) launch(win32 and vim.list_extend({ "cmd.exe", "/c" }, cmd) or cmd, cwd, name) end)
  elseif (ft == "java" or ft == "kotlin") and spring(dir) then
    return M.launch(spring(dir))
  elseif ft == "java" and root("pom.xml") then
    return launch(win32 and { "cmd.exe", "/c", "mvn.cmd", "compile", "exec:java" } or { "mvn", "compile", "exec:java" }, root("pom.xml"), name)
  elseif ft == "java" then
    return launch({ "java", path }, dir, name)
  elseif ft == "go" then
    return launch({ "go", "run", "." }, dir, name)
  elseif ft == "rust" and root("Cargo.toml") then
    return launch({ "cargo", "run" }, root("Cargo.toml"), name)
  elseif ft == "c" or ft == "cpp" then
    local compiler, standard = ft == "c" and "gcc" or "g++", ft == "c" and "-std=c17" or "-std=c++20"
    if win32 then
      local script = compiler .. " " .. standard .. ' -g -O0 "$env:IDE_FILE" -o ide-debug.exe; if ($LASTEXITCODE -eq 0) { .\\ide-debug.exe }'
      return launch({ "powershell.exe", "-NoProfile", "-Command", script }, dir, name, { IDE_FILE = path })
    end
    return launch({ "sh", "-c", '"$1" "$2" -g -O0 "$3" -o "$4" && "./$4"', "ide", compiler, standard, path, "ide-debug" }, dir, name)
  elseif simple[ft] then
    return launch(simple[ft], dir, name, ft == "python" and env or nil)
  end
  vim.notify("This file type has no default command. Choose a configuration next to \u{eb2c}, or press F7 to type one.")
end

function M.warn_broken(folder)
  vim.notify(("The virtual environment in “%s” does not work any more, so the system Python is used. Create it again to get its packages back."):format(vim.fs.basename(folder)), vim.log.levels.WARN)
end

function M.configurations()
  local root = vim.fn.getcwd()
  local list = tasks.find(root)
  for _, item in ipairs(state.project(root).custom or {}) do list[#list + 1] = { name = item.name, cmd = item.cmd, cwd = root, root = root, custom = true } end
  return list
end

local function find(name)
  for _, item in ipairs(M.configurations()) do
    if item.name == name then return item end
  end
end

-- Nome mostrato nella barra. Il file del progetto si rilegge solo quando cambia la scelta.
local cache = {}
function M.selected()
  local root = vim.fn.getcwd()
  local wanted = state.project(root).config
  if not wanted then return M.CURRENT end
  local key = root .. "\0" .. wanted
  if cache.key ~= key then cache = { key = key, name = find(wanted) and wanted or M.CURRENT } end
  return cache.name
end

function M.select(name)
  cache = {}
  state.set_project(vim.fn.getcwd(), { config = name == M.CURRENT and false or name })
  vim.cmd.redrawtabline()
end

function M.run()
  local item = M.selected() ~= M.CURRENT and find(M.selected())
  if not item then return M.run_file() end
  M.launch(item)
end

local function ask(title, text, button, action)
  require("ide.dialog").open({ title = title, text = text, buttons = { { button, action }, { "Cancel" } } })
end

local function begin(item, outputs, done, group)
  if item.custom then return start({ name = item.name, cmd = item.cmd, cwd = item.cwd, config = item.name }, done) end
  local cmd, cwd, env = tasks.command(item, outputs)
  start({ name = item.name, cmd = cmd, cwd = cwd, env = env, config = not item.installs and item.name or nil, notify = item.kind ~= "dev" and item.kind ~= "other", group = group }, done)
end

-- Avvia più attività in ordine: la seconda parte quando la prima annuncia di essere pronta.
local function together(item)
  local first, second = item.steps[1], item.steps[2]
  begin(first, nil, function(task)
    task.metadata.config = item.name
    local gone = false
    local function follow()
      if gone or not task:is_running() then return end
      gone = true
      begin(second, nil, function(other) other.metadata.config = item.name end, item.name)
    end
    task:subscribe("on_output_lines", function(_, lines)
      if vim.iter(lines):any(function(line) return line:find(first.ready) ~= nil end) then vim.schedule(follow) end
      return gone
    end)
    vim.defer_fn(follow, 120000)
  end, item.name)
end

-- Avvia una configurazione, dopo le domande che servono.
function M.launch(item, confirmed)
  vim.cmd("silent! wall")
  confirmed = confirmed or {}
  if item.steps then
    for _, step in ipairs(item.steps) do
      if tasks.missing_packages(step) and not confirmed.packages then return M.install(step, function() M.launch(item, { packages = true }) end) end
    end
    return together(item)
  end
  if item.custom then return begin(item) end
  if item.bump and not confirmed.bump then
    return ask("Raise the version?", ("“%s” also raises the version of the project."):format(item.name), "Run Anyway", function()
      M.launch(item, vim.tbl_extend("force", confirmed, { bump = true }))
    end)
  end
  if item.erases and not confirmed.erases then
    return ask("Delete the data?", ("“%s” deletes everything in the database of this project and creates it again."):format(item.name), "Delete and Run", function()
      M.launch(item, vim.tbl_extend("force", confirmed, { erases = true }))
    end)
  end
  if tasks.missing_packages(item) and not confirmed.packages then
    return M.install(item, function() M.launch(item, vim.tbl_extend("force", confirmed, { packages = true })) end)
  end
  if item.ask then
    return vim.ui.input({ prompt = item.ask .. ": " }, function(text)
      if not text or not text:find("%S") then return end
      -- Le parole si aggiungono in fondo al comando, o nel punto indicato.
      local ready, at = vim.deepcopy(item), item.at or #item.cmd + 1
      for index, word in ipairs(vim.split(vim.trim(text), "%s+")) do table.insert(ready.cmd, at + index - 1, word) end
      ready.ask, ready.name = nil, item.name:gsub("…$", "") .. ": " .. vim.trim(text)
      M.launch(ready, confirmed)
    end)
  end
  if item.broken then M.warn_broken(item.broken) end
  if not tasks.copied(item) then return begin(item) end
  local outputs = tasks.outputs(item, tasks.base(item))
  if #outputs > 0 then return begin(item, outputs) end
  -- La cartella non si ricava dai file del progetto: si chiede una volta e si ricorda.
  local saved = state.project(item.root).outputs or {}
  if saved[item.name] then return begin(item, { saved[item.name] }) end
  vim.ui.input({ prompt = "Folder where “" .. item.name .. "” leaves the packages: ", default = "dist" }, function(folder)
    if not folder or not folder:find("%S") then return end
    saved[item.name] = vim.trim(folder)
    state.set_project(item.root, { outputs = saved })
    begin(item, { saved[item.name] })
  end)
end

-- Propone di installare i pacchetti mancanti e poi continua.
function M.install(item, continue)
  local installer
  for _, task in ipairs(tasks.find(item.root)) do
    if task.installs and task.cwd == item.cwd and (task.manager == "composer") == (item.vendor ~= nil) then installer = installer or task end
  end
  if not installer then return continue() end
  ask("Install the packages first?", "The packages this project needs are not installed yet.", "Install and Run", function()
    begin(installer, nil, function(task)
      task:subscribe("on_complete", function(_, status)
        if status == "SUCCESS" then vim.schedule(continue) end
        return true
      end)
    end)
  end)
end

-- Elenco di tutte le attività del progetto, comprese quelle degli altri modelli di overseer (per esempio .vscode/tasks.json).
-- La scelta parte subito e resta selezionata accanto al pulsante Run.
function M.choose()
  local items = M.configurations()
  local search = { dir = vim.fn.getcwd() }
  require("overseer.template").list(search, function(templates)
    local known = {}
    for _, item in ipairs(items) do known[item.name] = true end
    for _, template in ipairs(templates) do
      if not known[template.name] and not template.hide then items[#items + 1] = { name = template.name, template = true } end
    end
    if #items == 0 then return vim.notify("No tasks found in this project. Press F7 to type a command.") end
    vim.ui.select(items, {
      prompt = "Run Task",
      format_item = function(item, chunks)
        local note = (item.template or item.custom or item.steps) and "" or tasks.note(item)
        if chunks then return { { item.name }, { note ~= "" and "   " .. note or "", "Comment" } } end
        return item.name .. (note ~= "" and "   " .. note or "")
      end,
    }, function(item)
      if not item then return end
      if item.template then return require("overseer").run_task({ name = item.name, search_params = search }) end
      if not item.installs then M.select(item.name) end
      M.launch(item)
    end)
  end)
end

-- Le stesse attività per il comando :OverseerRun.
M.provider = {
  name = "ide",
  generator = function()
    local list = {}
    for _, item in ipairs(tasks.find(vim.fn.getcwd())) do
      if not item.steps and not tasks.copied(item) then
        list[#list + 1] = { name = item.name, desc = tasks.note(item), builder = function()
          local cmd, cwd, env = tasks.command(item)
          return { name = item.name, cmd = cmd, cwd = cwd, env = env, metadata = { ide = true, key = cwd .. "\0" .. item.name, config = item.name } }
        end }
      end
    end
    return list
  end,
}

-- C e C++: compila il file aperto con le informazioni di debug, poi lo avvia nel debugger.
local function debug_native(ft)
  local path = vim.api.nvim_buf_get_name(0)
  local dir, program = vim.fs.dirname(path), win32 and "ide-debug.exe" or "ide-debug"
  local cmd = { ft == "c" and "gcc" or "g++", ft == "c" and "-std=c17" or "-std=c++20", "-g", "-O0", path, "-o", program }
  local ok, err = pcall(vim.system, cmd, { cwd = dir, text = true }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then return vim.notify(vim.trim(result.stderr or "Build failed"), vim.log.levels.ERROR, { title = "Build Failed" }) end
    require("dap").run({ name = vim.fs.basename(path), type = "codelldb", request = "launch", program = dir .. "/" .. program, cwd = dir }, { filetype = ft })
  end))
  if not ok then vim.notify("Could not start the compiler. Check that it is installed.\n" .. tostring(err), vim.log.levels.ERROR) end
end

-- Per ogni libreria che non è riuscito a scaricare Maven lascia un segnaposto .lastUpdated, e per un giorno non ci riprova.
-- Dentro non c'è altro: tolto il segnaposto, la libreria si scarica di nuovo.
local function forget_failed_downloads()
  local folder = vim.fs.joinpath(vim.uv.os_homedir(), ".m2", "repository")
  for _, file in ipairs(vim.fs.find(function(name) return name:find("%.lastUpdated$") ~= nil end, { path = folder, type = "file", limit = math.huge })) do vim.uv.fs_unlink(file) end
end

-- La cartella in cui il server di Java tiene la sua copia del progetto. Vale solo se sta nella cache dell'editor.
local function java_copy(client)
  local cmd = type(client.config.cmd) == "table" and client.config.cmd or {}
  local cache = vim.fs.normalize(vim.fn.stdpath("cache")) .. "/"
  for index, word in ipairs(cmd) do
    local folder = word == "-data" and cmd[index + 1] and vim.fs.normalize(cmd[index + 1])
    if folder and vim.startswith(folder, cache) then return folder end
  end
end

-- Riavvia i server di Java e di Spring e legge il progetto da capo, scaricando le librerie che mancano.
function M.reload_java()
  local editor = require("ide.tools").editor_win()
  if editor then vim.api.nvim_set_current_win(editor) end
  local buf, clients = vim.api.nvim_get_current_buf(), {}
  for _, name in ipairs({ "jdtls", "spring-boot" }) do vim.list_extend(clients, vim.lsp.get_clients({ name = name })) end
  if vim.bo[buf].filetype ~= "java" or #clients == 0 then return vim.notify("Open a Java file first", vim.log.levels.WARN) end
  M.java_ready = {}
  for _, client in ipairs(clients) do client:stop(5000) end
  vim.notify("Loading the project and its libraries again", vim.log.levels.INFO, { id = "ide_java", title = "Java" })
  local tries = 0
  local function again()
    tries = tries + 1
    if tries < 80 and vim.iter(clients):any(function(client) return not client:is_stopped() end) then return vim.defer_fn(again, 100) end
    if not vim.api.nvim_buf_is_valid(buf) then return end
    forget_failed_downloads()
    for _, client in ipairs(clients) do
      local copy = java_copy(client)
      if copy then vim.fn.delete(copy, "rf") end
      -- Gli errori dei file non aperti resterebbero nell'elenco anche dopo la chiusura del server.
      vim.diagnostic.reset(vim.lsp.diagnostic.get_namespace(client.id))
    end
    vim.api.nvim_buf_call(buf, function() vim.cmd("doautocmd <nomodeline> FileType java") end)
  end
  again()
end

-- Alla prima richiesta di librerie il server di Java prepara un elenco, e chi lo consulta in quell'istante lo trova vuoto:
-- riceve un errore e il debug non parte. Capita quando chiede anche un'altra parte dell'editor, o con più programmi nel progetto.
-- Qui si fa una richiesta sola e la si ripete finché riesce. Se l'errore è vero, resta e lo mostra la richiesta successiva.
function M.prepare_java(client, buf, done, pause)
  local function ask(command, arguments, reply)
    client:request("workspace/executeCommand", { command = command, arguments = arguments }, vim.schedule_wrap(reply), buf)
  end
  ask("vscode.java.resolveMainClass", nil, function(_, programs)
    local program = type(programs) == "table" and programs[1]
    if not program then return done() end
    local tries = 0
    local function try()
      tries = tries + 1
      ask("vscode.java.resolveClasspath", { program.mainClass, program.projectName }, function(err)
        if err and tries < 10 then return vim.defer_fn(try, pause or 300) end
        done()
      end)
    end
    try()
  end)
end

-- Java: i programmi si chiedono al server in quel momento. All'apertura del progetto l'elenco è ancora vuoto.
M.java_ready = {}
local function debug_java(tries)
  local buf = vim.api.nvim_get_current_buf()
  local client = vim.lsp.get_clients({ bufnr = buf, name = "jdtls" })[1]
  local note = { id = "ide_java", title = "Java" }
  if not client or not M.java_ready[client.config.root_dir or ""] then
    -- Prima di allora mancano le librerie, e il programma si fermerebbe con un errore.
    tries = tries or 0
    if tries == 0 then vim.notify("Java is loading the project. The program starts as soon as it is ready.", vim.log.levels.INFO, vim.tbl_extend("force", note, { timeout = 8000 })) end
    if tries >= 240 then return vim.notify("Java did not finish loading the project. Look at Problems, or open the file again.", vim.log.levels.WARN, note) end
    return vim.defer_fn(function() if vim.api.nvim_get_current_buf() == buf then debug_java(tries + 1) end end, 500)
  end
  local path = vim.fs.normalize(vim.api.nvim_buf_get_name(buf))
  local prefix = require("ide.scaffold").package_of(vim.fs.dirname(path))
  local class = (prefix and prefix .. "." or "") .. vim.fs.basename(path):gsub("%.java$", "")

  local function launch()
    if vim.api.nvim_get_current_buf() ~= buf then return end
    require("jdtls.dap").fetch_main_configs({}, vim.schedule_wrap(function(list)
      list = vim.tbl_filter(function(config) return config.request == "launch" end, list or {})
      if #list == 0 then return vim.notify("No program with a main method was found in this project", vim.log.levels.WARN, note) end
      local function go(config)
        if not config then return end
        -- Il programma scrive nel pannello Debug.
        config.console = "internalConsole"
        require("dap").run(config, { filetype = "java" })
      end
      for _, config in ipairs(list) do if config.mainClass == class then return go(config) end end
      if #list == 1 then return go(list[1]) end
      vim.ui.select(list, { prompt = "Program to Debug", format_item = function(config) return config.mainClass end }, go)
    end))
  end
  local function start() M.prepare_java(client, buf, launch) end

  -- Il server risponde a questa richiesta solo dopo aver caricato le librerie e compilato tutto.
  -- 0 = fallita, 1 = riuscita, 2 = ci sono errori, 3 = annullata.
  client:request("java/buildWorkspace", false, vim.schedule_wrap(function(_, status)
    if status ~= 2 then return start() end
    vim.ui.select({ "Debug anyway", "Show the problems", "Load the project and its libraries again" }, { prompt = "The project has errors" }, function(choice, index)
      if index == 1 then start() elseif index == 2 then vim.cmd("Trouble diagnostics open focus=true") elseif choice then M.reload_java() end
    end)
  end), buf)
end

-- Senza domande quando il file aperto basta. Con `ask`, o con un launch.json nel progetto, si sceglie dall'elenco.
function M.debug(ask)
  local dap = require("dap")
  if dap.session() then return dap.continue() end
  if not save() then return end
  local ft = vim.bo.filetype
  if ask ~= true and not vim.uv.fs_stat(vim.fn.getcwd() .. "/.vscode/launch.json") then
    if ft == "c" or ft == "cpp" then return debug_native(ft) end
    if ft == "cs" or ft == "fsharp" or ft == "vb" or ft == "razor" then return require("ide.dotnet").debug(vim.api.nvim_buf_get_name(0)) end
    if ft == "java" and package.loaded["jdtls"] then return debug_java() end
    if ft == "php" then return require("ide.php").debug(vim.api.nvim_buf_get_name(0)) end
    if ft == "rust" and vim.fn.exists(":RustLsp") == 2 then return vim.cmd.RustLsp("debuggables") end
    for _, config in ipairs(dap.configurations[ft] or {}) do
      if config.request == "launch" and config.program == "${file}" and not config.args and not config.mode then return dap.run(config, { filetype = ft }) end
    end
  end
  dap.continue()
end
function M.debug_with() M.debug(true) end

function M.stop()
  local dap = package.loaded["dap"]
  if dap and dap.session() then
    dap.terminate()
    return
  end
  local task = shown()
  if not task or not task:is_running() then
    -- La scheda visibile è già ferma: vale l'ultima ancora attiva.
    task = nil
    for _, other in ipairs(M.tasks()) do if other:is_running() then task = other end end
  end
  if not task then return vim.notify("Nothing is running") end
  local group = task.metadata.group
  for _, other in ipairs(M.tasks()) do
    if other:is_running() and (other == task or (group and other.metadata.group == group)) then other:stop() end
  end
end

-- Chiude la scheda di un'attività, fermandola se serve.
function M.close(task)
  halt(task, function()
    local list = vim.tbl_filter(function(other) return other ~= task end, M.tasks())
    if #list > 0 then require("ide.panel").task(list[#list]) else require("ide.tools").hide("run") end
    task:dispose(true)
  end)
end

function M.command()
  vim.ui.input({ prompt = "Run in " .. vim.fs.basename(vim.fn.getcwd()) .. ": " }, function(cmd)
    if not cmd or not cmd:find("%S") then return end
    vim.cmd("silent! wall")
    local fixed, changed = tasks.fix(cmd, vim.fn.getcwd())
    if changed then vim.notify(("This disk does not support links, so %s is used instead of npm."):format(changed)) end
    start({ name = cmd, cmd = fixed, cwd = vim.fn.getcwd() })
  end)
end

function M.add()
  vim.ui.input({ prompt = "Command: " }, function(cmd)
    if not cmd or not cmd:find("%S") then return end
    vim.ui.input({ prompt = "Name: ", default = cmd }, function(name)
      if not name or not name:find("%S") then return end
      local root = vim.fn.getcwd()
      local custom = vim.tbl_filter(function(item) return item.name ~= name end, state.project(root).custom or {})
      custom[#custom + 1] = { name = name, cmd = cmd }
      state.set_project(root, { custom = custom })
      M.select(name)
    end)
  end)
end

function M.remove(name)
  local root = vim.fn.getcwd()
  state.set_project(root, { custom = vim.tbl_filter(function(item) return item.name ~= name end, state.project(root).custom or {}) })
  M.select(M.CURRENT)
end

-- Voci del menu accanto al pulsante Run: le più usate. Tutte le altre stanno in All Tasks.
local SHORT = 12
function M.menu()
  local selected = M.selected()
  local items = { { M.CURRENT, "", function() M.select(M.CURRENT) end, check = selected == M.CURRENT } }
  local list = M.configurations()
  if #list > 0 then items[#items + 1] = false end
  local chosen, count = nil, 0
  for _, item in ipairs(list) do
    if item.name == selected then chosen = item end
    if item.custom or item.name == selected or (count < SHORT and not item.installs) then
      count = count + 1
      items[#items + 1] = { item.name, "", function() M.select(item.name) end, check = item.name == selected }
    end
  end
  items[#items + 1] = false
  if #list > 0 then items[#items + 1] = { "All Tasks…", "Space o o", M.choose, check = false } end
  items[#items + 1] = { "Add Configuration…", "", M.add, check = false }
  if chosen and chosen.custom then items[#items + 1] = { "Delete “" .. chosen.name .. "”", "", function() M.remove(chosen.name) end, check = false } end
  items[#items + 1] = { "Run Command…", "F7", M.command, check = false }
  return items
end

-- Triangolo verde nel margine: { schema, "main" | "test" }
local marks = {
  python = { { "^if%s+__name__%s*==", "main" }, { "^%s*def%s+test_", "test" }, { "^%s*async%s+def%s+test_", "test" }, { "^class%s+Test", "test" } },
  java = { { "static%s+void%s+main%s*%(", "main" }, { "^%s*void%s+main%s*%(", "main" }, { "^%s*@Test", "test" }, { "^%s*@ParameterizedTest", "test" } },
  go = { { "^func%s+main%s*%(", "main" }, { "^func%s+Test%w*%s*%(", "test" } },
  rust = { { "^%s*fn%s+main%s*%(", "main" }, { "^%s*pub%s+fn%s+main%s*%(", "main" }, { "^%s*#%[.*test%]", "test" } },
  c = { { "^%s*int%s+main%s*%(", "main" } },
  cpp = { { "^%s*int%s+main%s*%(", "main" }, { "^%s*auto%s+main%s*%(", "main" } },
  php = { { "function%s+test[%w_]*%s*%(", "test" }, { "^%s*#%[Test%]", "test" }, { "^%s*test%s*%(", "test" }, { "^%s*it%s*%(", "test" } },
  kotlin = { { "^%s*fun%s+main%s*%(", "main" }, { "^%s*@Test", "test" }, { "^%s*@ParameterizedTest", "test" } },
  cs = { { "static%s+.*%f[%w]Main%s*%(", "main" }, { "^%s*%[Fact[%](]", "test" }, { "^%s*%[Theory[%](]", "test" }, { "^%s*%[Test[%](]", "test" }, { "^%s*%[TestCase[%](]", "test" }, { "^%s*%[TestMethod[%](]", "test" }, { "^%s*%[DataTestMethod[%](]", "test" } },
  fsharp = { { "^%s*%[<EntryPoint>%]", "main" }, { "^%s*%[<Fact", "test" }, { "^%s*%[<Theory", "test" }, { "^%s*%[<Test", "test" } },
  vb = { { "^%s*%a*%s*[Ss]hared%s+[Ss]ub%s+Main", "main" }, { "^%s*[Ss]ub%s+Main", "main" }, { "^%s*<Fact", "test" }, { "^%s*<Test", "test" } },
  javascript = { { "^%s*test%s*%(", "test" }, { "^%s*it%s*%(", "test" }, { "^%s*describe%s*%(", "test" } },
}
marks.typescript, marks.javascriptreact, marks.typescriptreact = marks.javascript, marks.javascript, marks.javascript

function M.mark(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local patterns = marks[vim.bo[buf].filetype]
  if not patterns or vim.bo[buf].buftype ~= "" or vim.api.nvim_buf_line_count(buf) > 20000 then return end
  local found
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for row, line in ipairs(lines) do
    for _, pattern in ipairs(patterns) do
      if line:find(pattern[1]) then
        vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { sign_text = "\u{eb2c}", sign_hl_group = "IdeRunMark", priority = 15 })
        found = true
        break
      end
    end
  end
  -- C# senza Main: il programma comincia dalla prima istruzione di Program.cs.
  if found or vim.bo[buf].filetype ~= "cs" or not vim.api.nvim_buf_get_name(buf):find("[/\\]Program%.cs$") then return end
  for row, line in ipairs(lines) do
    if line:find("%S") and not line:find("^\239?\187?\191?%s*using%s+[%w_.]+;") and not line:find("^%s*//") and not line:find("^#") then
      return vim.api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { sign_text = "\u{eb2c}", sign_hl_group = "IdeRunMark", priority = 15 })
    end
  end
end

-- Menu del triangolo alla riga `line`, se c'è.
function M.gutter_menu(buf, line)
  if #vim.api.nvim_buf_get_extmarks(buf, ns, { line - 1, 0 }, { line - 1, -1 }, {}) == 0 then return end
  local text, kind = vim.api.nvim_buf_get_lines(buf, line - 1, line, false)[1] or "", "main"
  for _, pattern in ipairs(marks[vim.bo[buf].filetype] or {}) do
    if text:find(pattern[1]) then kind = pattern[2] break end
  end
  local name = vim.fs.basename(vim.api.nvim_buf_get_name(buf))
  if kind == "main" then return { { "Run “" .. name .. "”", "", M.run_file }, { "Debug “" .. name .. "”", "F5", M.debug } } end
  return {
    { "Run Test", "Space t r", function() require("neotest").run.run() end },
    { "Debug Test", "Space t d", function() require("neotest").run.run({ strategy = "dap" }) end },
    { "Run All Tests in File", "Space t t", function() require("neotest").run.run(vim.fn.expand("%")) end },
  }
end

function M.setup()
  local group = vim.api.nvim_create_augroup("ide_run", { clear = true })
  local timer = assert(vim.uv.new_timer())
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType", "BufWritePost" }, { group = group, callback = function(ev) vim.schedule(function() M.mark(ev.buf) end) end })
  vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, { group = group, callback = function(ev)
    timer:start(300, 0, vim.schedule_wrap(function() M.mark(ev.buf) end))
  end })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do if vim.api.nvim_buf_is_loaded(buf) then M.mark(buf) end end
end

return M
