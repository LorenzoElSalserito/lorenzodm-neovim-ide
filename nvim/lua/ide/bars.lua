-- Barra in alto, schede dei file e titoli dei pannelli.
local M = {}
local A = require("ide.actions")
local menu = require("ide.menu")
local theme = require("ide.theme")
local tools = require("ide.tools")
local width_of = vim.api.nvim_strwidth

local function text(value) return (value:gsub("%%", "%%%%")) end
local handlers = {}
function M.click(id, _, button)
  if button ~= "l" then return end
  local pos = vim.fn.getmousepos()
  vim.schedule(function() handlers[id](pos.winid, pos) end)
end
local function handler(fn)
  handlers[#handlers + 1] = fn
  return #handlers
end
local function clickable(id, value) return ("%%%d@v:lua.require'ide.bars'.click@%s%%X"):format(id, value) end

-- Barra in alto. Ogni voce ha un nome: serve al clic, all'evidenziazione e al suggerimento.
local buttons = {}
local function button(name, fn, tip, key) buttons[name] = { id = handler(fn), tip = tip, key = key } end
local hot = {} -- zone della barra: { da, a, nome }

-- Apre un menu sotto la voce `name` della barra.
local function below(name, items)
  for _, zone in ipairs(hot) do
    if zone[3] == name then
      return require("ide.popup").open(items, { name = name, row = 1, col = zone.right and zone[2] or zone[1], right = zone.right })
    end
  end
end

button("menu", function() menu.open("IdeMain") end, "Main Menu")
button("project", function() below("project", require("ide.project").menu()) end, "Projects")
button("branch", function() require("ide.git").branch_menu(function(items) below("branch", items) end) end, "Git Branches")
button("config", function() below("config", require("ide.run").menu()) end, "Run Configurations")
button("run", A.run, "Run", "F6")
button("debug", A.debug, "Debug", "F5")
button("stop", A.stop, "Stop", "F8")
button("account", function() require("ide.github").manage() end, "GitHub Account")
button("search", A.search, "Search Everywhere", "Space Space")
button("settings", A.settings, "Settings")
for _, name in ipairs(menu.order) do button("menu:" .. name, function() menu.open(name) end) end

local function initials(name)
  local letters = {}
  for word in name:gmatch("[^%s%._%-]+") do letters[#letters + 1] = vim.fn.strcharpart(word, 0, 1) end
  local short = #letters > 1 and letters[1] .. letters[2] or vim.fn.strcharpart(name, 0, 2)
  return vim.fn.toupper(short)
end
local function short(name, max) return width_of(name) > max and vim.fn.strcharpart(name, 0, max - 1) .. "…" or name end

local function toolbar_items(level)
  local project, git, run = require("ide.project"), require("ide.git"), require("ide.run")
  local down = " \u{eab4} "
  local left, right = { { nil, " ", "IdeBar" } }, {}
  if level == 0 and require("ide.state").get("menu") == "toolbar" then
    for _, name in ipairs(menu.order) do left[#left + 1] = { "menu:" .. name, " " .. name .. " ", "IdeBar" } end
    left[#left + 1] = { nil, "  ", "IdeBar" }
  else
    left[#left + 1] = { "menu", " \u{eb94} ", "IdeBar" }
    left[#left + 1] = { nil, " ", "IdeBar" }
  end
  local name = project.current and project.name() or "Open Project"
  if project.current then left[#left + 1] = { "project", " " .. initials(name) .. " ", theme.badge(name), fixed = true } end
  left[#left + 1] = { "project", " " .. short(name, level > 1 and 12 or 28) .. down, "IdeBar" }
  if project.current and level < 3 then
    local info = git.info
    local label = info.branch and short(info.branch == "(detached)" and "Detached" or info.branch, 24) or "Version Control"
    if (info.ahead or 0) > 0 then label = label .. " ↑" .. info.ahead end
    if (info.behind or 0) > 0 then label = label .. " ↓" .. info.behind end
    left[#left + 1] = { nil, " ", "IdeBar" }
    left[#left + 1] = { "branch", " \u{ea68} " .. label .. down, "IdeBarDim" }
  end
  if project.current or A.source_win() then
    local busy = run.busy()
    if level < 3 then right[#right + 1] = { "config", " " .. short(run.selected(), 26) .. down, "IdeBar" } end
    right[#right + 1] = { "run", run.active() and " \u{eb37}  " or " \u{eb2c}  ", "IdeBarRun" }
    right[#right + 1] = { "debug", " \u{eb91}  ", "IdeBarRun" }
    right[#right + 1] = { "stop", " \u{ead7}  ", busy and "IdeBarStop" or "IdeBarOff" }
    right[#right + 1] = { nil, "  ", "IdeBar" }
  end
  if level < 3 then right[#right + 1] = { "account", " \u{ea84}  ", require("ide.github").account and "IdeBar" or "IdeBarDim" } end
  right[#right + 1] = { "search", " \u{ea6d}  ", "IdeBar" }
  right[#right + 1] = { "settings", " \u{eb51}  ", "IdeBar" }
  return left, right
end

function M.toolbar()
  local left, right, used
  for level = 0, 3 do
    left, right = toolbar_items(level)
    used = 0
    for _, item in ipairs(left) do used = used + width_of(item[2]) end
    for _, item in ipairs(right) do used = used + width_of(item[2]) end
    if used + 2 <= vim.o.columns then break end
  end
  local hover, open = require("ide.hover").id("toolbar"), require("ide.popup").current()
  hot, menu.columns = {}, {}
  local col = 0
  local function render(items, from_right)
    local line = ""
    for _, item in ipairs(items) do
      local name, value, hl = item[1], item[2], item[3]
      local size = width_of(value)
      if name then
        if not item.fixed and open and (open == name or open == name:match("^menu:(.+)")) then hl = "IdeMenuSel"
        elseif not item.fixed and hover == name then hl = hl .. "Hover" end
        hot[#hot + 1] = { col, col + size, name, right = from_right }
        local title = name:match("^menu:(.+)")
        if title then menu.columns[title] = col end
        line = line .. "%#" .. hl .. "#" .. clickable(buttons[name].id, text(value))
      else
        line = line .. "%#" .. hl .. "#" .. value
      end
      col = col + size
    end
    return line
  end
  local line = render(left) .. "%#IdeBar#%="
  col = math.max(col, vim.o.columns - (used - col))
  return line .. render(right, true)
end

function M.hover(pos)
  if pos.screenrow ~= 1 then return end
  for _, zone in ipairs(hot) do
    if pos.screencol > zone[1] and pos.screencol <= zone[2] then
      local item = buttons[zone[3]]
      local tip = item.tip
      if zone[3] == "run" and tip then tip = "Run “" .. require("ide.run").selected() .. "”" end
      return { id = zone[3], tip = tip, key = item.key, row = 1, col = zone[1] }
    end
  end
end

-- Schede dei file.
function _G.IdeTab(buf, _, mouse)
  local win = vim.fn.getmousepos().winid
  vim.schedule(function()
    if not vim.api.nvim_buf_is_valid(buf) then return end
    if mouse == "m" then return Snacks.bufdelete(buf) end
    if mouse == "r" then
      menu.tab_buf = buf
      return menu.open("IdeTabs")
    end
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_set_current_win(win) end
    vim.api.nvim_set_current_buf(buf)
  end)
end
function _G.IdeTabClose(buf, _, mouse)
  if mouse == "l" then vim.schedule(function() Snacks.bufdelete(buf) end) end
end

local function tab_buffers()
  return vim.tbl_filter(function(buf)
    return vim.bo[buf].buflisted and vim.bo[buf].buftype == "" and (vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].modified)
  end, vim.api.nvim_list_bufs())
end

-- Chiude le schede a sinistra (-1) o a destra (1) di quella attiva.
function M.close_side(side)
  local current, passed = vim.api.nvim_get_current_buf(), false
  for _, buf in ipairs(tab_buffers()) do
    if buf == current then passed = true
    elseif passed == (side == 1) then Snacks.bufdelete(buf) end
  end
end

local function tabs(win)
  local current, buffers, seen = vim.api.nvim_win_get_buf(win), tab_buffers(), {}
  for _, buf in ipairs(buffers) do
    local base = vim.fs.basename(vim.api.nvim_buf_get_name(buf))
    seen[base] = (seen[base] or 0) + 1
  end
  local cells, active = {}, 1
  for index, buf in ipairs(buffers) do
    local path = vim.api.nvim_buf_get_name(buf)
    local base = vim.fs.basename(path)
    local label = base == "" and "Untitled" or base
    if seen[base] > 1 and base ~= "" then label = vim.fs.basename(vim.fs.dirname(path)) .. "/" .. base end
    local on = buf == current
    if on then active = index end
    local icon, icon_hl = Snacks.util.icon(path, "file")
    local hl = on and "%#IdeTabActive#" or "%#IdeTab#"
    local changed = vim.bo[buf].modified
    cells[index] = {
      width = width_of(label) + width_of(icon) + 8,
      text = ("%s%%%d@v:lua.IdeTab@ %%#%s#%s%s  %s %%X%%%d@v:lua.IdeTabClose@%s%s %%X%s"):format(
        on and "%#IdeTabCap#\u{e0b6}%#IdeTabActive#" or "%#IdeTab# ", buf, theme.icon_hl(icon_hl or "Normal", on), icon, hl, text(label), buf,
        changed and (on and "%#IdeTabChangedActive#" or "%#IdeTabChanged#") or "", changed and "●" or "\u{ea76}",
        on and "%#IdeTabCap#\u{e0b4}" or "%#IdeTab# "
      ),
    }
  end
  -- Se non ci stanno tutte, mostra quelle attorno alla scheda attiva.
  local views = require("ide.markdown").bar(win)
  local problems, taken = require("ide.editor").inspections(current)
  local room = vim.api.nvim_win_get_width(win) - 4 - taken - (views ~= "" and require("ide.markdown").width or 0)
  local first, last = active, active
  local used = cells[active] and cells[active].width or 0
  while true do
    local grown = false
    if cells[last + 1] and used + cells[last + 1].width <= room then
      last, used, grown = last + 1, used + cells[last + 1].width, true
    end
    if cells[first - 1] and used + cells[first - 1].width <= room then
      first, used, grown = first - 1, used + cells[first - 1].width, true
    end
    if not grown then break end
  end
  local line = first > 1 and "%#IdeTitleDim#‹" or ""
  for index = first, math.min(last, #cells) do line = line .. cells[index].text end
  return line .. (last < #cells and "%#IdeTitleDim#›" or "") .. "%#IdeTitle#%=" .. problems .. views
end

-- Titoli dei pannelli.
local close = clickable(handler(A.close_win), " \u{ea76}  ")
local function tool_button(icon, fn) return clickable(handler(fn), " " .. icon .. "  ") end
local icons = {
  locate = tool_button("\u{ebf8}", A.locate), collapse = tool_button("\u{eac5}", A.collapse),
  rerun = tool_button("\u{eb37}", A.rerun), stop = tool_button("\u{ead7}", A.stop),
  refresh = tool_button("\u{eb37}", function() require("ide.git").refresh() end),
  rollback = tool_button("\u{eae2}", function() require("ide.commit").rollback() end),
  new_terminal = tool_button("\u{ea60}", function() require("ide.panel").terminal() end),
  fetch = tool_button("\u{eac2}", function() require("ide.git").fetch() end),
  continue = tool_button("\u{eacf}", function() require("dap").continue() end),
  over = tool_button("\u{ead6}", function() require("dap").step_over() end),
  into = tool_button("\u{ead4}", function() require("dap").step_into() end),
  out = tool_button("\u{ead5}", function() require("dap").step_out() end),
}
local commit_button = clickable(handler(function() require("ide.commit").submit(false) end), " Commit ")
local push_button = clickable(handler(function() require("ide.commit").submit(true) end), " Commit and Push… ")
local amend = handler(function() require("ide.commit").toggle_amend() end)

local tab_ids = {}
for _, name in ipairs(tools.bottom) do
  tab_ids[name] = handler(function() if not tools.window(name) then tools.show(name) end end)
end
-- Schede del pannello in basso.
local function bottom_tabs(active)
  local line = "%#IdeTitle# "
  for _, name in ipairs(tools.bottom) do
    line = line .. (name == active and "%#IdeTitleTabOn#" or "%#IdeTitleTab#") .. clickable(tab_ids[name], " " .. tools.list[name].label .. " ")
  end
  return line .. "%#IdeTitleDim#  "
end

function _G.IdeTerminal(buf, _, mouse)
  vim.schedule(function()
    if mouse == "m" then require("ide.panel").close_terminal(buf) else require("ide.panel").select_terminal(buf) end
  end)
end
local function terminal_tabs()
  local panel = require("ide.panel")
  if #panel.terminals == 1 and vim.b[panel.terminals[1]].ide_label == "Local" then return "" end
  local line, count = "", 0
  for _, buf in ipairs(panel.terminals) do
    local label = vim.b[buf].ide_label or "Local"
    if label == "Local" then
      count = count + 1
      label = count > 1 and "Local " .. count or label
    end
    line = line .. (buf == panel.current_terminal() and "%#IdeTitleTabOn#" or "%#IdeTitleTab#") .. ("%%%d@v:lua.IdeTerminal@ %s %%X"):format(buf, text(label))
  end
  return line .. "%#IdeTitleDim#"
end

-- Schede delle attività avviate, quando sono più di una. Clic centrale: ferma e chiude.
function _G.IdeTask(id, _, mouse)
  vim.schedule(function()
    for _, task in ipairs(require("ide.run").tasks()) do
      if task.id == id then
        if mouse ~= "m" then return require("ide.panel").task(task, true) end
        return require("ide.run").close(task)
      end
    end
  end)
end
local function task_tabs(buf)
  local list = require("ide.run").tasks()
  if #list < 2 then return text(vim.b[buf].ide_label or "") end
  local line = ""
  for _, task in ipairs(list) do
    local on = task.id == vim.b[buf].overseer_task
    line = line .. ("%%%d@v:lua.IdeTask@"):format(task.id) .. (on and "%#IdeTitleTabOn#" or task:is_running() and "%#IdeTitleRun#" or "%#IdeTitleTab#")
      .. (task:is_running() and " \u{eb2c}" or "") .. (on and "" or "%#IdeTitleTab#") .. " " .. text(short(task.name, 28)) .. " %X"
  end
  return line .. "%#IdeTitleDim#"
end

local plain = {
  snacks_layout_box = "Project", dapui_scopes = "Variables", dapui_breakpoints = "Breakpoints", dapui_stacks = "Frames",
  dapui_watches = "Watches", dapui_console = "Program Output", ["dap-repl"] = "Debug Console", qf = "Find", OverseerList = "Tasks", OverseerOutput = "Task Output", ["neotest-summary"] = "Tests",
  ["neotest-output-panel"] = "Test Output", dbui = "Database", dbout = "Query Result", help = "Help", ["grug-far"] = "Replace in Files",
  ["html.kulala_ui"] = "HTTP Response", ["json.kulala_ui"] = "HTTP Response", ["text.kulala_ui"] = "HTTP Response",
}

function M.winbar()
  local win = vim.g.statusline_winid
  local buf = vim.api.nvim_win_get_buf(win)
  local ft = vim.bo[buf].filetype
  if ft == "snacks_dashboard" then return "%#IdeIsland#%=" end
  if ft == "ide_stripe" then return "%#IdeStripe#%=" end
  if ft == "ide_markdown" then return "%#IdeTitle#  Preview%=" .. require("ide.markdown").bar(win) end
  local busy = require("ide.run").busy()
  local stop = (busy and "%#IdeTitleStop#" or "%#IdeTitleOff#") .. icons.stop .. "%#IdeTitleDim#"
  if ft == "snacks_layout_box" then return "%#IdeTitle#  Project%=%#IdeTitleDim#" .. icons.locate .. icons.collapse .. close end
  if ft == "ide_changes" then return "%#IdeTitle#  Commit%=%#IdeTitleDim#" .. icons.refresh .. icons.rollback .. close end
  if ft == "ide_message" then
    local box = require("ide.commit").amending() and "\u{f0132}" or "\u{f0131}"
    return "%#IdeTitleDim#" .. clickable(amend, " " .. box .. " Amend ") .. "%=%#IdePrimary#" .. commit_button .. "%#IdeTitle# %#IdeButton#" .. push_button .. "%#IdeTitle# "
  end
  if ft == "ide_run" then
    return bottom_tabs("run") .. "%<" .. task_tabs(buf) .. "%=%#IdeTitleRun#" .. icons.rerun .. stop .. close
  end
  if ft == "ide_terminal" then return bottom_tabs("terminal") .. terminal_tabs() .. "%=%#IdeTitleDim#" .. icons.new_terminal .. close end
  if ft == "ide_log" then return bottom_tabs("git") .. "%=%#IdeTitleDim#" .. icons.fetch .. close end
  if ft == "trouble" then
    local mode = vim.w[win].trouble and vim.w[win].trouble.mode
    if mode == "diagnostics" then return bottom_tabs("problems") .. "%=" .. close end
    return "%#IdeTitle#  " .. (mode == "symbols" and "Structure" or "Results") .. "%=%#IdeTitleDim#" .. close
  end
  if ft == "dapui_stacks" then return vim.api.nvim_win_get_width(win) > 50 and bottom_tabs("debug") or "%#IdeTitle#  Debug" end
  if ft == "dapui_scopes" then
    return "%#IdeTitle#  Variables%=%#IdeTitleRun#" .. icons.continue .. "%#IdeTitleDim#" .. icons.over .. icons.into .. icons.out .. stop
  end
  if plain[ft] then return "%#IdeTitle#  " .. plain[ft] .. "%=%#IdeTitleDim#" .. close end
  if vim.b[buf].ide_title then return "%#IdeTitle#  " .. text(vim.b[buf].ide_title) .. "%=%#IdeTitleDim#" .. close end
  if vim.bo[buf].buftype == "" then return tabs(win) end
  return "%=%#IdeTitleDim#" .. close
end

-- Percorso nella barra di stato: progetto › cartella › file
function M.breadcrumbs()
  local project = vim.fs.basename(vim.fn.getcwd())
  local win = A.source_win()
  if not win then return text(project) end
  local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
  local relative = vim.fs.relpath(vim.fn.getcwd(), name)
  local parts = relative and { project } or {}
  vim.list_extend(parts, vim.split(relative or vim.fn.fnamemodify(name, ":~"), "/", { plain = true }))
  if #parts > 6 then parts = vim.list_extend({ parts[1], "…" }, vim.list_slice(parts, #parts - 3)) end
  return text(table.concat(parts, " › "))
end

return M
