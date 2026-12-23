-- Programmi che fanno da tramite con i debugger.
-- Su Windows quelli installati da Mason sono file .cmd: il debugger li trova solo con il percorso intero, estensione compresa.
local M = {}

-- `find` restituisce il percorso intero di un programma, o una stringa vuota.
function M.complete(adapter, find)
  find = find or vim.fn.exepath
  if type(adapter) == "function" then
    return function(done, ...) return adapter(function(found) done(M.complete(found, find)) end, ...) end
  end
  if type(adapter) ~= "table" then return adapter end
  local result = vim.deepcopy(adapter)
  local server = result.type ~= "executable"
  local program = server and result.executable or not server and result or nil
  local full = program and type(program.command) == "string" and find(program.command) or ""
  if full == "" then return result end
  program.command = full
  -- Staccato dall'editor, un file .cmd aprirebbe una finestra nera.
  if full:lower():find("%.cmd$") or full:lower():find("%.bat$") then
    if server then program.detached = false
    else result.options = vim.tbl_extend("force", result.options or {}, { detached = false }) end
  end
  return result
end

-- I debugger confrontano il percorso del file con quello scritto dal compilatore, che su Windows usa la barra rovesciata.
-- Neovim usa la barra normale: il punto di interruzione resterebbe in attesa e il programma non si fermerebbe mai.
function M.native_path(arguments)
  local source = type(arguments) == "table" and arguments.source
  if type(source) ~= "table" or type(source.path) ~= "string" or not source.path:find("^%a:[/\\]") then return arguments end
  return vim.tbl_extend("force", arguments, { source = vim.tbl_extend("force", source, { path = (source.path:gsub("/", "\\")) }) })
end

-- Prima di ogni avvio sistema il debugger richiesto, da qualunque plugin arrivi.
function M.setup()
  local dap, ready = require("dap"), {}
  local session = require("dap.session")
  local request = session.request
  session.request = function(self, command, arguments, ...) return request(self, command, M.native_path(arguments), ...) end
  dap.listeners.on_config["ide_windows"] = function(config)
    local adapter = dap.adapters[config.type]
    if adapter and ready[config.type] ~= adapter then
      ready[config.type] = M.complete(adapter)
      dap.adapters[config.type] = ready[config.type]
    end
    return config
  end
end

return M
