-- Certifies a package: what it contains, how it starts on a computer that has never seen it, and its real window.
-- It runs with the Neovim of the package, in an empty home folder, without downloading anything.
--   APP/nvim/bin/nvim --clean -l tests/package.lua APP                     files and first start
--   APP/nvim/bin/nvim --clean -l tests/package.lua APP --window LAUNCHER   the same, then the window
--   ... --picture FILE.png                                                also saves a picture of the screen
--   ... --only "first start"                                              only one part: files, first start or window
local here = vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(vim.uv.fs_realpath(arg[0]))))
local windows, mac = vim.fn.has("win32") == 1, vim.fn.has("mac") == 1
local app, options, index = vim.fs.normalize(vim.uv.fs_realpath(arg[1])), {}, 2
while arg[index] do options[arg[index]:sub(3)], index = arg[index + 1], index + 2 end

local root = vim.fs.normalize(vim.fn.tempname())
vim.fn.mkdir(root, "p")
root = vim.fs.normalize(vim.uv.fs_realpath(root))
local function path(...) return vim.fs.joinpath(root, ...) end
local function read(file) local handle = assert(io.open(file, "rb")) local text = handle:read("*a") handle:close() return text end
local function write(file, text) vim.fn.mkdir(vim.fs.dirname(file), "p") local handle = assert(io.open(file, "wb")) handle:write(text) handle:close() end
local function exists(file) return vim.uv.fs_stat(file) ~= nil end

local passed, failed, group = 0, {}, ""
local function check(name, ok, detail)
  if ok then passed = passed + 1 else failed[#failed + 1] = group .. ": " .. name end
  io.stdout:write(("  %s  %s%s\n"):format(ok and "OK" or "KO", name, not ok and detail ~= nil and "\n      " .. vim.inspect(detail):gsub("%s+", " "):sub(1, 1500) or ""))
  io.stdout:flush()
end
local function part(name, run)
  group = name
  io.stdout:write(name .. "\n")
  local ok, problem = xpcall(run, debug.traceback)
  if not ok then check("runs to the end", false, problem) end
end

local lock = vim.json.decode(read(here .. "/nvim/lazy-lock.json"))
local parts = options.only and { [options.only] = true } or { files = true, ["first start"] = true, window = true }
local suffix = windows and "neovim-ide-app-data" or "neovim-ide-app"

if parts.files then part("files", function()
  check("version", vim.trim(read(app .. "/VERSION")) == vim.trim(read(here .. "/VERSION")), read(app .. "/VERSION"))
  local absent = vim.tbl_filter(function(name) return not exists(app .. "/plugins/" .. name) end, vim.tbl_keys(lock))
  check(("all the %d plugins"):format(vim.tbl_count(lock)), #absent == 0, absent)
  local different = {}
  for name, kind in vim.fs.dir(here .. "/nvim", { depth = 9 }) do
    if kind == "file" and vim.trim(read(here .. "/nvim/" .. name)):gsub("\r", "") ~= (exists(app .. "/config/" .. name) and vim.trim(read(app .. "/config/" .. name)):gsub("\r", "") or nil) then different[#different + 1] = name end
  end
  check("the configuration is the one in this folder", #different == 0, different)
  -- No traces of the computer that built it, no repositories, no broken links.
  local traces, repositories, broken, count = {}, {}, {}, 0
  for name, kind in vim.fs.dir(app, { depth = 30 }) do
    if vim.fs.basename(name) == ".git" then repositories[#repositories + 1] = name end
    local stat = vim.uv.fs_stat(app .. "/" .. name)
    if not stat then broken[#broken + 1] = name end
    if kind == "file" then
      count = count + 1
      if stat and stat.size < 3000000 then
        local text = read(app .. "/" .. name)
        if text:find("neovim-ide-build", 1, true) then traces[#traces + 1] = name end
      end
    end
  end
  -- On Windows the folder is C:\neovim-ide-build, the same for everyone.
  if not windows then check(("no path of the computer that built it, in %d files"):format(count), #traces == 0, vim.list_slice(traces, 1, 12)) end
  check("no Git repository", #repositories == 0, repositories)
  check("no broken link", #broken == 0, broken)
  if windows then
    -- The C libraries that a new Windows does not have must be next to nvim.exe.
    local absent = {}
    for name, kind in vim.fs.dir(app, { depth = 30 }) do
      if kind == "file" and name:find("%.[dse][lxo][le]?$") and vim.uv.fs_stat(app .. "/" .. name).size < 20000000 then
        for library in read(app .. "/" .. name):lower():gmatch("[%w_%-%+]+%.dll") do
          if (library:find("^vcruntime") or library:find("^msvcp") or library:find("^libgcc") or library:find("^libstdc") or library:find("^libwinpthread"))
            and not exists(app .. "/nvim/bin/" .. library) then absent[library] = name end
        end
      end
    end
    check("every C library is in the package", next(absent) == nil, absent)
  end
  local listed, missing = 0, {}
  for file in read(app .. "/LICENSES.md"):gsub("\r", ""):gmatch("https?://[^|]+ | ([%w%-_./]+)[^|]* |\n") do
    listed = listed + 1
    if not exists(app .. "/" .. file) then missing[#missing + 1] = file end
  end
  check(("the text of all the %d licenses"):format(listed), listed > vim.tbl_count(lock) and #missing == 0, missing)
end) end

-- An editor in an empty home. Only the programs of the system and of the package are in PATH.
local serial = 0
local function environment(home)
  local env = {
    HOME = home, USERPROFILE = windows and (home:gsub("/", "\\")) or nil, IDE_PROJECTS = home .. "/projects", GIT_CONFIG_NOSYSTEM = "1", NVIM = "", VIMRUNTIME = "", VIM = "",
    XDG_CONFIG_HOME = home .. "/config", XDG_DATA_HOME = home .. "/data", XDG_STATE_HOME = home .. "/state", XDG_CACHE_HOME = home .. "/cache", MISE_DATA_DIR = home .. "/mise",
  }
  if not windows then env.PATH = "/usr/bin:/bin:/usr/sbin:/sbin" end
  return env
end
-- Neovide reads a file from its standard input when there is one: with stdin = "null" it starts as from a menu.
-- What the started programs write: it is shown when they do not answer.
local output = {}
local function keep(_, lines) vim.list_extend(output, vim.tbl_filter(function(line) return line ~= "" end, lines)) end
local function connect(address, seconds)
  local channel
  vim.wait(seconds * 1000, function()
    local ok, value = pcall(vim.fn.sockconnect, "pipe", address, { rpc = true })
    channel = ok and value > 0 and value or nil
    return channel ~= nil
  end, 200)
  assert(channel, "Neovim did not answer at " .. address .. "\n" .. table.concat(vim.list_slice(output, 1, 40), "\n"))
  local editor = {}
  function editor.lua(code, ...) return vim.rpcrequest(channel, "nvim_exec_lua", code, { ... }) end
  function editor.keys(keys) vim.rpcrequest(channel, "nvim_input", keys) vim.wait(400) end
  function editor.wait(code, timeout)
    return (vim.wait(timeout or 10000, function() local ok, value = pcall(editor.lua, code) return ok and value and value ~= vim.NIL end, 200))
  end
  function editor.errors()
    return editor.lua([[
      local out = {}
      for _, item in ipairs(Snacks.notifier.get_history()) do if item.level == "error" or item.level == "warn" then out[#out + 1] = item.msg:sub(1, 300) end end
      for line in vim.fn.execute("messages"):gmatch("[^\n]+") do if line:find("E%d+:") or line:find("stack traceback") or line:find("[Ff]ont") then out[#out + 1] = line end end
      return out]])
  end
  function editor.quit() pcall(vim.rpcnotify, channel, "nvim_command", "qall!") vim.wait(1500) end
  return editor
end
local function address()
  serial = serial + 1
  return windows and ([[\\.\pipe\neovim-ide-package-%d-%d]]):format(vim.fn.getpid(), serial) or path("socket" .. serial)
end
local SAMPLE = 'def greet(name):\n    return "Hello " + name\n\n\nprint(greet("world"))\n'

if parts["first start"] then part("first start", function()
  local home, server = path("home"), address()
  write(home .. "/projects/sample/main.py", SAMPLE)
  write(home .. "/config/neovim-ide-app/init.lua", 'dofile(vim.env.NEOVIM_IDE_HOME .. "/config/init.lua")\nvim.g.my_change = "kept"\n')
  local env = vim.tbl_extend("force", environment(home), { NEOVIM_IDE_HOME = app, NVIM_APPNAME = "neovim-ide-app", IDE_GUI = "1" })
  env.PATH = (env.PATH or vim.env.PATH) .. (windows and ";" or ":") .. app .. "/bin"
  local job = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "--listen", server, "main.py" }, { cwd = home .. "/projects/sample", env = env })
  local editor = connect(server, 20)
  editor.lua([[vim.o.columns, vim.o.lines = 160, 45 vim.api.nvim_exec_autocmds("UIEnter", {})]])
  check("the window appears", editor.wait([[return package.loaded["ide"] ~= nil and vim.o.tabline ~= ""]], 30000))
  check("it asks about the languages", editor.wait([[return require("ide.dialog").is_open()]]))
  editor.keys("<Tab><Tab><CR>")
  check("Later closes the question and is remembered", editor.wait([[return not require("ide.dialog").is_open() and require("ide.state").get("languages") == "later"]]))
  check("the program comes from the package", editor.lua([[return require("ide.bundle").root]]) == app)
  check("the changes of the user are loaded", editor.lua([[return vim.g.my_change]]) == "kept")
  local outside = editor.lua([[
    local out = {}
    for name, plugin in pairs(require("lazy.core.config").plugins) do
      if not plugin._.installed or not vim.startswith(vim.fs.normalize(plugin.dir), (...)) then out[#out + 1] = name .. " " .. plugin.dir end
    end
    return out]], app)
  check("every plugin comes from the package", #outside == 0, outside)
  local broken = editor.lua([[
    require("lazy").load({ plugins = { "nvim-treesitter" } })
    local out = {}
    for name in vim.fs.dir(... .. "/site/parser") do
      local language = name:gsub("%.so$", "")
      local ok, problem = vim.treesitter.language.add(language)
      if ok then ok, problem = pcall(vim.treesitter.query.get, language, "highlights") end
      if not ok then out[#out + 1] = language .. ": " .. tostring(problem) end
    end
    return out]], app)
  check("every parser works", #broken == 0, broken)
  check("colours in the code", editor.wait([[return vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil]]))
  editor.lua([[require("lazy").load({ plugins = { "blink.cmp" } }) vim.cmd("doautocmd InsertEnter")]])
  check("the completion uses its fast library", editor.wait([[return require("blink.cmp.fuzzy").implementation_type == "rust"]]), editor.lua([[return tostring(require("blink.cmp.fuzzy").implementation_type)]]))
  local problems = {}
  for _, item in ipairs(editor.lua([[return require("ide.check").results()]])) do
    -- The font is there only after a real installation: the window checks it.
    if item[1] == "error" and not (item[2]:find("Font") and not options.window) then problems[#problems + 1] = item[2] .. ". " .. item[3] end
  end
  check("Check Installation finds no errors", #problems == 0, problems)
  local errors = editor.errors()
  check("no errors and no warnings", #errors == 0, errors)
  editor.quit()
  vim.fn.jobstop(job)
  local downloaded = {}
  for _, folder in ipairs({ "lazy", "mason/packages", "site/parser" }) do
    for name in vim.fs.dir(home .. "/data/" .. suffix .. "/" .. folder) do downloaded[#downloaded + 1] = folder .. "/" .. name end
  end
  check("nothing was downloaded", #downloaded == 0, downloaded)
end) end

local function picture(file)
  local command = windows and { "powershell", "-NoProfile", "-Command", ([[Add-Type -AssemblyName System.Windows.Forms, System.Drawing; $s = [System.Windows.Forms.SystemInformation]::VirtualScreen; $b = New-Object System.Drawing.Bitmap $s.Width, $s.Height; [System.Drawing.Graphics]::FromImage($b).CopyFromScreen($s.Location, [System.Drawing.Point]::Empty, $s.Size); $b.Save('%s')]]):format(file) }
    or mac and { "screencapture", "-x", file } or { "import", "-window", "root", file }
  pcall(function() vim.system(command):wait(30000) end)
end

if options.window and parts.window then
  part("window", function()
    local home = path("window")
    local own = home .. "/config/neovim-ide-app/init.lua"
    write(home .. "/projects/sample/main.py", SAMPLE)
    -- As in the menu of the system: no arguments and no configuration yet.
    local job = vim.fn.jobstart({ options.window }, { env = environment(home), detach = true, stdin = "null", on_stdout = keep, on_stderr = keep })
    check("the launcher starts", job > 0)
    check("it writes the file for the changes of the user", vim.wait(20000, function() return exists(own) end, 200))
    vim.wait(4000)
    if vim.fn.has("unix") == 1 then vim.fn.jobstop(job) else vim.system({ "taskkill", "/IM", "neovide.exe", "/F" }):wait() end
    vim.wait(1500)

    local server = address()
    local text = read(own)
    check("that file starts the package", text:find("NEOVIM_IDE_HOME", 1, true) ~= nil, text)
    -- The door opens when the start is over, so the questions find the window ready.
    write(own, text .. ("\nvim.defer_fn(function() vim.fn.serverstart(%q) end, 3000)\n"):format(server))
    write(home .. "/state/" .. suffix .. "/ide.json", '{ "languages": "later" }')
    job = vim.fn.jobstart({ options.window, home .. "/projects/sample" }, { env = environment(home), detach = true, stdin = "null", on_stdout = keep, on_stderr = keep })
    local editor = connect(server, os.getenv("CI") and 60 or 25)
    check("Neovide draws the window", editor.wait([[return vim.g.neovide == true and #vim.api.nvim_list_uis() == 1 and package.loaded["ide"] ~= nil and vim.o.tabline ~= ""]], 40000), editor.lua([[return { vim.g.neovide or false, vim.api.nvim_list_uis() }]]))
    editor.lua([[vim.cmd.edit("main.py")]])
    vim.wait(4000)
    check("the folder is open as a project", vim.fs.basename(editor.lua([[return vim.fn.getcwd()]])) == "sample")
    check("the font of the package is in use", editor.lua([[return vim.o.guifont]]):find("JetBrainsMono Nerd Font", 1, true) ~= nil)
    local complaints = table.concat(output, "\n"):match("Font can't be updated.*")
    check("Neovide found that font", complaints == nil, complaints)
    check("the size is that of a real window", editor.lua([[return vim.o.columns]]) > 60, editor.lua([[return { vim.o.columns, vim.o.lines }]]))
    check("a Neovim in the terminal is the one of the user", vim.deep_equal(editor.lua([[return require("ide.bundle").terminal()]]), { NVIM_APPNAME = "", NEOVIM_IDE_HOME = "" }))
    local problems = {}
    for _, item in ipairs(editor.lua([[return require("ide.check").results()]])) do if item[1] == "error" then problems[#problems + 1] = item[2] .. ". " .. item[3] end end
    check("Check Installation finds no errors", #problems == 0, problems)
    local errors = editor.errors()
    check("no errors and no warnings", #errors == 0, errors)
    if options.picture then picture(options.picture) end
    editor.quit()
    if vim.fn.has("unix") == 1 then vim.fn.jobstop(job) end
  end)
end

vim.fn.delete(root, "rf")
io.stdout:write(("\n%d package checks passed, %d failed\n"):format(passed, #failed))
for _, name in ipairs(failed) do io.stdout:write("  KO  " .. name .. "\n") end
os.exit(#failed == 0 and 0 or 1)
