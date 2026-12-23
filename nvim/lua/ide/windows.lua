-- Rimedi per comportamenti di Windows che Neovim e i plugin non gestiscono.
local M = {}
local uv = vim.uv
local LIMIT = 10000

-- io.popen: con un terminale aperto nell'editor la lettura non finisce mai e la finestra resta bloccata.
-- Qui il comando gira senza fermare Neovim, poi il suo testo si legge da un file, come farebbe io.popen.
function M.popen(original)
  return function(command, mode)
    if (mode or "r"):find("w") or vim.in_fast_event() then return original(command, mode) end
    local parts, code, finished = {}, nil, false
    local pipe = assert(uv.new_pipe())
    local windows = vim.fn.has("win32") == 1
    local args = windows and { "/d", "/s", "/c", '"' .. command .. '"' } or { "-c", command }
    local handle
    handle = uv.spawn(windows and (vim.env.COMSPEC or "cmd.exe") or "/bin/sh", { args = args, stdio = { nil, pipe }, verbatim = true, hide = true }, function(status)
      code = status
      handle:close()
    end)
    if not handle then
      pipe:close()
      return nil, "cannot run " .. command
    end
    pipe:read_start(function(_, data)
      if data then parts[#parts + 1] = data return end
      finished = true
      pipe:close()
    end)
    if not vim.wait(LIMIT, function() return code ~= nil and finished end, 5) then
      if code == nil then handle:kill("sigkill") end
      if not pipe:is_closing() then pipe:close() end
    end
    local name = vim.fn.tempname()
    local file = assert(io.open(name, "wb"))
    file:write((table.concat(parts):gsub("\r\n", "\n")))
    file:close()
    return io.open(name, "rb")
  end
end

-- Il comando che esegue `cmd` e resta aperto un istante dopo la sua fine (lua/ide/hold.lua).
-- Da Windows 11 24H2 Neovim smette di leggere appena il programma finisce, e l'ultimo testo si perde:
-- di un programma breve resterebbe solo "Process exited".
function M.hold(cmd)
  local words = cmd
  if type(cmd) == "string" then
    local quote = vim.o.shellxquote == '"' and '"' or ""
    words = vim.list_extend({ vim.o.shell }, vim.split(vim.o.shellcmdflag, "%s+", { trimempty = true }))
    words[#words + 1] = quote .. cmd .. quote
  end
  local script = vim.api.nvim_get_runtime_file("lua/ide/hold.lua", false)[1]
  return vim.list_extend({ vim.v.progpath, "--clean", "-l", script }, words)
end

-- Avvia così i programmi del pannello Run. Se il programma non esiste l'errore resta quello di prima.
function M.hold_tasks(overseer)
  local start = overseer.builtin.jobstart
  overseer.builtin.jobstart = function(cmd, opts)
    local program = type(cmd) == "table" and cmd[1] or vim.o.shell
    local ready = opts and opts.pty and vim.fn.executable(program) == 1
    return start(ready and M.hold(cmd) or cmd, opts)
  end
end

return M
