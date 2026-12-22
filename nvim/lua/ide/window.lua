-- Finestre su Linux X11: IDE massimizzato all'avvio e finestre di scelta davanti all'editor.
local M = {}

local function x11() return vim.fn.has("linux") == 1 and vim.env.DISPLAY and vim.fn.executable("wmctrl") == 1 end

-- Cerca la finestra di un processo, o con un certo titolo, finché non compare: al massimo per 20 secondi.
local function find(pid, title, fn)
  local tries, owner_pid = 0, tostring(pid)
  local timer = assert(vim.uv.new_timer())
  local function stop() if not timer:is_closing() then timer:close() end end
  timer:start(0, 120, function()
    tries = tries + 1
    if tries > 160 then return stop() end
    vim.system({ "wmctrl", "-lp" }, { text = true }, function(list)
      if timer:is_closing() then return end
      for line in (list.stdout or ""):gmatch("[^\n]+") do
        local id, owner, name = line:match("^(0x%x+)%s+%S+%s+(%d+)%s+%S+%s?(.*)$")
        if owner == owner_pid or (title and name == title) then
          stop()
          return fn(id)
        end
      end
    end)
  end)
end

-- L'opzione --maximized di Neovide agisce quando la finestra è ancora nascosta e molti gestori di
-- finestre la ignorano. Qui la richiesta si ripete dopo che la finestra è apparsa.
function M.maximize()
  if not x11() then return end
  find(vim.uv.os_getppid(), nil, function(id) vim.system({ "wmctrl", "-i", "-r", id, "-b", "add,maximized_vert,maximized_horz" }) end)
end

-- Una finestra di scelta è un programma a parte e non dichiara di appartenere all'IDE: il desktop può
-- aprirla sotto. Qui resta davanti finché è aperta e riceve la tastiera. Il titolo serve quando a
-- disegnarla è un servizio del desktop, con un altro processo.
function M.bring_forward(pid, title)
  if not x11() then return end
  find(pid, title, function(id)
    vim.system({ "wmctrl", "-i", "-r", id, "-b", "add,above" }, {}, function() vim.system({ "wmctrl", "-i", "-a", id }) end)
  end)
end

return M
