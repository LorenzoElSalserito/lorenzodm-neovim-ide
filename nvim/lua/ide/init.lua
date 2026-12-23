-- Cornice in stile IntelliJ per Neovim: barra in alto, striscia di icone, schede, pannelli, Git e impostazioni.
-- Attivata da lua/plugins/ui-intellij.lua.
local M = {}

-- Nel selettore di Snacks un aggiornamento annullato prima di cominciare parte lo stesso.
-- Se all'avvio ne arrivano due insieme, il pannello Project mostra ogni file due volte.
local function fix_cancelled_updates()
  local async = require("snacks.picker.util.async")
  local new = async.new
  function async.new(fn)
    return new(function(...)
      local task = async.running()
      if task and task:aborted() then error("aborted", 0) end
      return fn(...)
    end)
  end
end

function M.setup()
  fix_cancelled_updates()
  local theme, tools, stripe, project = require("ide.theme"), require("ide.tools"), require("ide.stripe"), require("ide.project")
  local group = vim.api.nvim_create_augroup("ide", { clear = true })
  local function on(event, callback, pattern) vim.api.nvim_create_autocmd(event, { group = group, pattern = pattern, callback = callback }) end
  local function map(mode, lhs, rhs, desc, opts) vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", { desc = desc, silent = true }, opts or {})) end

  theme.apply()
  on("ColorScheme", theme.apply)
  on("User", function() vim.schedule(theme.fix_links) end, "LazyLoad")
  -- La cornice è lo sfondo di base. Editor e pannelli ci stanno sopra con il loro colore.
  vim.o.winhighlight = "Normal:IdeIsland,NormalNC:IdeIsland"
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.wo[win].winhighlight == "" then vim.wo[win].winhighlight = vim.o.winhighlight end
  end
  vim.opt.fillchars:append({ vert = " ", horiz = " ", horizup = " ", horizdown = " ", vertleft = " ", vertright = " ", verthoriz = " ", diff = " " })
  vim.o.equalalways = false
  vim.o.mousemodel = "extend"
  vim.o.showtabline = 2
  vim.o.tabline = "%!v:lua.require'ide.bars'.toolbar()"
  vim.o.winbar = "%!v:lua.require'ide.bars'.winbar()"

  require("ide.settings").setup()
  require("ide.hover").setup()
  require("ide.hover").zone("toolbar", function(pos) return require("ide.bars").hover(pos) end, function() vim.cmd.redrawtabline() end)
  if project.gui() then stripe.setup() end
  require("ide.run").setup()
  require("ide.markdown").setup()
  require("ide.editor").setup()
  require("ide.conflict").setup()
  require("ide.git").on_change(function() stripe.draw() vim.cmd.redrawtabline() end)

  -- Mouse
  map({ "n", "x", "i", "s" }, "<RightMouse>", function() require("ide.menu").context() end, "Context menu")
  map({ "n", "x", "i", "s", "t" }, "<LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if stripe.over(pos) then stripe.click() return "" end
    local action = require("ide.empty").at(pos) or require("ide.conflict").at(pos)
    if action then vim.schedule(action) return "" end
    return "<LeftMouse>"
  end, "Click", { expr = true })

  map({ "n", "i" }, "<C-LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos.winid == 0 or pos.line == 0 or vim.bo[vim.api.nvim_win_get_buf(pos.winid)].buftype ~= "" then return end
    if vim.fn.mode() == "i" then vim.cmd.stopinsert() end
    vim.api.nvim_set_current_win(pos.winid)
    vim.api.nvim_win_set_cursor(pos.winid, { pos.line, math.max(0, pos.column - 1) })
    vim.schedule(function() Snacks.picker.lsp_definitions() end)
  end, "Go to Declaration")
  map({ "n", "i" }, "<C-LeftRelease>", "<Nop>", "which_key_ignore")

  -- Tasti: quelli di Neovim e LazyVim, più i comandi che LazyVim non ha.
  map("n", "<leader>bl", function() require("ide.bars").close_side(-1) end, "Delete Buffers to the Left")
  map("n", "<leader>br", function() require("ide.bars").close_side(1) end, "Delete Buffers to the Right")
  map("n", "<leader>bj", function() Snacks.picker.buffers() end, "Pick Buffer")
  map("n", "<leader>gc", function() tools.toggle("commit") end, "Commit Panel")
  map("n", "<leader>gl", function() tools.toggle("git") end, "Git History")
  map("n", "<leader>gu", function() require("ide.git").update() end, "Update Project (pull)")
  map("n", "<leader>gU", function() require("ide.git").push() end, "Push")
  map({ "n", "t" }, "<C-/>", function() tools.toggle("terminal") end, "Terminal")
  map({ "n", "t" }, "<C-_>", function() tools.toggle("terminal") end, "which_key_ignore")
  map("n", "<leader>ft", function() tools.toggle("terminal") end, "Terminal")
  map("n", "<leader><space>", function() require("ide.actions").search() end, "Search Everywhere")

  -- Un solo controllo dopo ogni gruppo di cambiamenti delle finestre.
  local queued = false
  local function sync()
    if queued then return end
    queued = true
    vim.schedule(function()
      queued = false
      if package.loaded["ide.commit"] then require("ide.commit").sync() end
      require("ide.markdown").sync()
      tools.sync()
      stripe.fix()
      require("ide.empty").refresh()
    end)
  end
  on({ "WinNew", "WinClosed", "WinEnter", "BufWinEnter", "VimResized", "TabEnter" }, sync)
  on({ "InsertEnter", "InsertLeave" }, function()
    if vim.api.nvim_buf_get_name(0) == "" then sync() end
  end)
  on("DiagnosticChanged", function() vim.schedule(stripe.draw) end)
  on("VimResized", tools.resized)
  on("WinResized", tools.remember_widths)
  -- La striscia non prende mai il cursore.
  on("WinEnter", function()
    if vim.api.nvim_get_current_win() ~= stripe.window() then return end
    -- Alcuni pannelli gestiscono i clic da soli: qui il clic arriva sulla striscia già attiva.
    if vim.uv.now() - (require("ide.hover").clicked or 0) < 200 then stripe.click() end
    vim.schedule(function()
      local editor = tools.editor_win()
      if vim.api.nvim_get_current_win() == stripe.window() and editor then vim.api.nvim_set_current_win(editor) end
    end)
  end)
  -- Chiudere l'ultimo editor con :q chiude il programma, non lascia i pannelli da soli.
  on("QuitPre", function()
    local editors = vim.tbl_filter(tools.is_editor, vim.api.nvim_tabpage_list_wins(0))
    local current = vim.api.nvim_get_current_win()
    -- Dall'anteprima a tutto spazio :q vale per il file che sta sotto.
    local host = require("ide.markdown").host(current)
    if host and require("ide.markdown").mode() == "preview" then
      return require("ide.markdown").quit_host()
    end
    if #editors ~= 1 or editors[1] ~= current or #vim.api.nvim_list_tabpages() > 1 then return end
    local panel = tools.was_open("project")
    require("ide.markdown").close()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if win ~= current and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
    -- Si arriva qui solo se l'uscita è stata annullata.
    vim.defer_fn(function()
      if panel and not tools.window("project") then
        tools.show("project")
        vim.defer_fn(function() if vim.api.nvim_win_is_valid(current) then vim.api.nvim_set_current_win(current) end end, 150)
      end
    end, 100)
  end)

  -- Clic nel margine. Triangolo verde: menu Run. Icona di un blocco: apre o chiude. Altrove: breakpoint.
  require("snacks.statuscolumn").click_fold = function()
    local pos = vim.fn.getmousepos()
    local buf = vim.api.nvim_win_get_buf(pos.winid)
    if vim.bo[buf].buftype ~= "" then return end
    vim.api.nvim_set_current_win(pos.winid)
    local taken = require("ide.editor").gutter(pos, buf)
    vim.api.nvim_win_set_cursor(pos.winid, { pos.line, 0 })
    if taken then return end
    local items = pos.wincol <= 2 and require("ide.run").gutter_menu(buf, pos.line)
    if items then
      return vim.schedule(function() require("ide.popup").open(items, { name = "gutter", row = pos.screenrow, col = pos.screencol }) end)
    end
    local gutter = vim.fn.getwininfo(pos.winid)[1].textoff
    local starts_fold = vim.fn.foldlevel(pos.line) > vim.fn.foldlevel(pos.line - 1) or vim.fn.foldclosed(pos.line) ~= -1
    if pos.wincol >= gutter - 1 and starts_fold then return vim.cmd("normal! za") end
    require("dap").toggle_breakpoint()
  end

  -- Schermata iniziale: le voci rispondono al clic.
  local function clickable_home()
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].filetype == "snacks_dashboard" then
        vim.keymap.set("n", "<LeftRelease>", function()
          local pos = vim.fn.getmousepos()
          local line = vim.fn.getline(pos.line)
          if pos.column <= #line and line:sub(1, pos.column):find("%S") then vim.api.nvim_input("<CR>") end
        end, { buffer = buf })
      end
    end
  end
  on("User", function() vim.schedule(clickable_home) end, "SnacksDashboardOpened")
  clickable_home()

  -- Ridimensionando le finestre Neovim può aggiungere una riga vuota sotto la barra di stato:
  -- i comandi compaiono già in un riquadro a parte, quella riga non serve.
  local function trim_bottom()
    if package.loaded["noice"] and vim.o.cmdheight > 0 and vim.fn.mode() ~= "c" then vim.o.cmdheight = 0 end
  end
  on({ "WinResized", "WinClosed", "WinNew" }, function() vim.schedule(trim_bottom) end)
  vim.schedule(trim_bottom)

  project.setup()
  require("ide.git").setup()
  require("ide.languages").setup()
  if project.gui() then vim.defer_fn(function() require("ide.github").check() end, 1500) end
  sync()
end

return M
