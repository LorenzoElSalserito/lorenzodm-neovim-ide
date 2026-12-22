-- Pulsanti che si illuminano al passaggio del mouse, con il nome e la scorciatoia dopo un istante.
-- Neovim interrompe i comandi in attesa quando il mouse si muove. Per questo il movimento si ascolta
-- solo a tastiera ferma: il primo tasto premuto lo spegne, mezzo secondo di pausa lo riaccende.
local M = {}
local float = require("ide.float")
local ns = vim.api.nvim_create_namespace("ide_hover")
local zones = {}
local idle, wait
local tip_win

-- Una zona riceve la posizione del mouse e restituisce { id, tip, key, row, col } oppure nil.
function M.zone(name, find, redraw) zones[#zones + 1] = { name = name, find = find, redraw = redraw } end

function M.hide_tip()
  if wait then wait:stop() end
  if tip_win and vim.api.nvim_win_is_valid(tip_win) then vim.api.nvim_win_close(tip_win, true) end
  tip_win = nil
end

local function show_tip(hit)
  M.hide_tip()
  local key = hit.key and hit.key ~= "" and "  " .. hit.key or ""
  local line = " " .. hit.tip .. key .. " "
  local width = vim.api.nvim_strwidth(line)
  local win, buf = float.open({ line }, {
    row = math.min(hit.row, vim.o.lines - 2), col = math.max(0, math.min(hit.col, vim.o.columns - width - 1)),
    width = width, height = 1, filetype = "ide_tip", enter = false, focusable = false, zindex = 260,
  })
  vim.wo[win].winhighlight = "Normal:IdeButton,NormalFloat:IdeButton"
  if key ~= "" then vim.api.nvim_buf_set_extmark(buf, ns, 0, #line - #key - 1, { end_col = #line, hl_group = "IdeAccent" }) end
  tip_win = win
end

local function moved()
  local pos = vim.fn.getmousepos()
  local found, fresh
  for _, zone in ipairs(zones) do
    local hit = not found and zone.find(pos) or nil
    found = found or hit
    local id = hit and hit.id or nil
    if zone.id ~= id then
      zone.id = id
      zone.redraw()
      M.hide_tip()
      if hit and hit.tip then fresh = { zone = zone, hit = hit } end
    end
  end
  if fresh then
    wait:start(400, 0, vim.schedule_wrap(function() if fresh.zone.id == fresh.hit.id then show_tip(fresh.hit) end end))
  end
end

function M.clear()
  M.hide_tip()
  for _, zone in ipairs(zones) do
    if zone.id then zone.id = nil zone.redraw() end
  end
end

-- Pulsante della zona `name` che sta sotto il mouse.
function M.id(name)
  for _, zone in ipairs(zones) do
    if zone.name == name then return zone.id end
  end
end

function M.setup()
  idle, wait = assert(vim.uv.new_timer()), assert(vim.uv.new_timer())
  vim.keymap.set("n", "<MouseMove>", moved, { desc = "which_key_ignore" })
  local move, press, active = vim.keycode("<MouseMove>"), vim.keycode("<LeftMouse>"), false
  local function rearm()
    idle:start(500, 0, vim.schedule_wrap(function()
      -- state() è vuoto solo se Neovim non aspetta il resto di un comando.
      if vim.fn.mode(1) == "n" and vim.fn.state() == "" then
        vim.o.mousemoveevent, active = true, true
      else
        rearm()
      end
    end))
  end
  vim.on_key(function(key, typed)
    if key == move or typed == move then return end
    M.clicked = typed == press and vim.uv.now() or 0
    if active and not float.modal then
      active = false
      vim.o.mousemoveevent = false
      vim.schedule(M.clear)
    end
    rearm()
  end, ns)
  rearm()
end

return M
