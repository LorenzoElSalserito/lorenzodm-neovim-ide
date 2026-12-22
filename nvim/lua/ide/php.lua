-- PHP nel debugger. Serve l'estensione Xdebug, che è un pacchetto a parte.
local M = {}

local HELP = {
  linux = "On Debian and Ubuntu: sudo apt install php-xdebug",
  mac = "Type in the terminal: pecl install xdebug",
  windows = "Type in the terminal: scoop install extras/php-xdebug. It must be made for your version of PHP.",
}

-- Opzioni per caricare Xdebug: nessuna se PHP lo ha già, una se c'è ma è spento, nil se manca.
local known
local function options(done)
  if known then return done(known) end
  local loaded = { "-r", 'echo extension_loaded("xdebug") ? "yes" : "no";' }
  local function try(extra, failed)
    vim.system(vim.list_extend(vim.list_extend({ "php" }, extra), loaded), { text = true, env = { XDEBUG_MODE = "off" } }, vim.schedule_wrap(function(result)
      if not (result.stdout or ""):find("yes") then return failed() end
      known = extra
      done(known)
    end))
  end
  try({}, function() try({ "-dzend_extension=xdebug" }, function() done(nil) end) end)
end

-- Una pagina di Laravel o Symfony non si avvia da sola: il debugger aspetta, e il server parte con Xdebug acceso.
-- Ogni pagina aperta nel browser si ferma sui punti di interruzione.
function M.listen(root, extra)
  local run, tasks, dap = require("ide.run"), require("ide.tasks"), require("dap")
  local server = vim.iter(tasks.find(root)):find(function(task) return task.name == "Laravel server" or task.name == "Symfony server" end)
  if server then
    server.name, server.env = server.name .. ", debug", { XDEBUG_MODE = "debug", XDEBUG_SESSION = "1" }
    -- Il server apre altri processi di PHP: un'opzione sulla riga di comando non arriverebbe fino a loro.
    if #extra > 0 then
      local folder = vim.fs.joinpath(vim.fn.stdpath("cache"), "xdebug")
      vim.fn.mkdir(folder, "p")
      vim.fn.writefile({ "zend_extension=xdebug" }, vim.fs.joinpath(folder, "xdebug.ini"))
      server.env.PHP_INI_SCAN_DIR = (vim.env.PHP_INI_SCAN_DIR or "") .. (vim.fn.has("win32") == 1 and ";" or ":") .. folder
    end
    -- Prima il debugger in ascolto, poi il server: al contrario Xdebug non troverebbe nessuno.
    dap.listeners.after.event_initialized.ide_php = function()
      dap.listeners.after.event_initialized.ide_php = nil
      vim.schedule(function() run.launch(server) end)
    end
  end
  dap.run({ type = "php", request = "launch", name = "Listen for Xdebug", port = 9003 }, { filetype = "php" })
end

function M.debug(path)
  if vim.fn.executable("php") == 0 then return vim.notify("PHP is not installed", vim.log.levels.WARN) end
  options(function(extra)
    if not extra then
      local system = vim.fn.has("win32") == 1 and "windows" or vim.fn.has("mac") == 1 and "mac" or "linux"
      return require("ide.dialog").open({ title = "Xdebug is missing", text = { "PHP needs the Xdebug extension to stop on a breakpoint.", "", HELP[system] }, buttons = { { "OK" } } })
    end
    local root = vim.fs.root(path, { "artisan", "symfony.lock" })
    if root then return M.listen(root, extra) end
    local config = {
      type = "php", request = "launch", name = vim.fs.basename(path), program = path, cwd = vim.fs.dirname(path), port = 0,
      runtimeArgs = vim.list_extend(vim.deepcopy(extra), { "-dxdebug.mode=debug", "-dxdebug.start_with_request=yes", "-dxdebug.client_port=${port}" }),
    }
    require("dap").run(config, { filetype = "php" })
  end)
end

return M
