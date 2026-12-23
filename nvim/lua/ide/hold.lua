-- Programma a parte, avviato da lua/ide/windows.lua con: nvim --clean -l hold.lua PROGRAMMA ARGOMENTI
-- Esegue il programma nella stessa console, aspetta che il suo ultimo testo sia stato letto ed esce con lo stesso codice.
-- Il lavoro sta in un thread: Ctrl+C arriva anche a questo Neovim, che altrimenti si chiuderebbe prima del programma.
local function run(...)
  local uv, command = vim.uv or require("luv"), { ... }
  local program = command[1]
  -- cmd.exe legge la sua riga di comando così com'è, senza le virgolette aggiunte agli altri programmi.
  local shell = ("/" .. program:lower():gsub("\\", "/")):find("/cmd%.?e?x?e?$") ~= nil
  local handle, problem = uv.spawn(program, { args = { select(2, ...) }, stdio = { 0, 1, 2 }, verbatim = shell }, function(code, killed)
    uv.sleep(200)
    os.exit(killed > 0 and 128 + killed or code)
  end)
  if not handle then
    io.stderr:write(("%s: %s\n"):format(program, problem))
    os.exit(127)
  end
  uv.run()
end

vim.uv.new_thread(run, unpack(arg)):join(2147483647)
