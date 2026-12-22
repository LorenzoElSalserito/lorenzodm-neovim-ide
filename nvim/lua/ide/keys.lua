-- I tasti che ogni computer ha: copia, taglia, incolla, annulla, seleziona tutto, trova, Maiusc e frecce.
-- Si aggiungono a quelli di Neovim. Mentre si scrive la selezione è quella classica: digitare la sostituisce.
-- In modalità Normal una selezione accetta anche i comandi di Neovim (y, d, c…).
-- I comandi di Neovim coperti da questi tasti hanno un doppione: Ctrl+Q al posto di Ctrl+V, `+` e `-` al
-- posto di Ctrl+A e Ctrl+X, PagGiù al posto di Ctrl+F. I tasti di IntelliJ sono in intellij.lua.
local M = {}
local mac = vim.fn.has("mac") == 1

-- Su macOS gli stessi tasti valgono anche con Cmd.
local function map(modes, lhs, rhs, desc, opts)
  local set = function(key) vim.keymap.set(modes, key, rhs, vim.tbl_extend("force", { silent = true, desc = desc }, opts or {})) end
  set(lhs)
  if mac and lhs:match("^<C%-[%a%-]+>$") then set((lhs:gsub("^<C%-", "<D-"))) end
end

local function classic(on, select)
  -- Uno snippet in corso calcola le sue selezioni con il valore che trova: non cambia a metà.
  if on or not vim.snippet.active() then vim.o.selection = on and "exclusive" or "inclusive" end
  vim.o.keymodel = on and "startsel,stopsel" or ""
  vim.o.selectmode = on and select and "mouse,key" or ""
end

-- Cancella la selezione e resta in scrittura: una lettera la sostituisce, Backspace toglie la lettera.
local CLEAR = "x<BS>"

local VISUAL = { v = "v", V = "V", ["\22"] = "\22", s = "v", S = "V", ["\19"] = "\22" }

-- Una riga copiata senza selezione torna intera, sopra quella del cursore.
local whole_line

function M.copy()
  local kind = VISUAL[vim.fn.mode()]
  if kind then
    whole_line = nil
    local from, to = vim.fn.getpos("v"), vim.fn.getpos(".")
    if from[2] > to[2] or from[2] == to[2] and from[3] > to[3] then from, to = to, from end
    local lines = vim.fn.getregion(from, to, { type = kind })
    -- Una selezione che arriva alla riga dopo comprende anche l'a capo.
    local wraps
    if vim.o.selection == "exclusive" then wraps = to[3] == 1 and to[2] > from[2] else wraps = to[3] > #vim.fn.getline(to[2]) end
    if kind == "v" and wraps then lines[#lines + 1] = "" end
    return vim.fn.setreg("+", lines, kind)
  end
  whole_line = vim.api.nvim_get_current_line()
  vim.fn.setreg("+", { whole_line }, "V")
end

function M.cut_line()
  M.copy()
  vim.api.nvim_del_current_line()
end

-- Incolla nel punto del cursore: testo, caselle, riga dei comandi e terminale.
function M.paste()
  local text = vim.fn.getreg("+")
  if text == "" then return end
  if whole_line and vim.fn.mode() == "i" and text == whole_line .. "\n" and vim.bo.buftype == "" then
    return vim.api.nvim_put({ whole_line }, "l", false, false)
  end
  vim.api.nvim_paste(text, true, -1)
end

-- Ctrl+F apre la ricerca nel file. Se c'è una finestra di documentazione, la scorre.
function M.find()
  local ok, lsp = pcall(require, "noice.lsp")
  if ok and lsp.scroll(4) then return "" end
  local mode = vim.fn.mode()
  if mode == "i" then return "<C-o>/" end
  if mode ~= "v" then return mode == "n" and "/" or "<Esc>/" end
  local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = "v" })
  if #lines ~= 1 then return "<Esc>/" end
  return "<Esc>/\\V" .. vim.fn.escape(lines[1], "\\/"):gsub("<", "<lt>")
end

-- Fine parola, poi fine riga, poi riga dopo.
local function word_right()
  local rest = vim.api.nvim_get_current_line():sub(vim.fn.col("."))
  return (rest:match("^[%w_\128-\255]+$") or rest:match("^%p+$")) and "<End>" or "<C-o>w"
end

local function tab(keys)
  return require("ide.actions").in_source(function() vim.cmd.normal(keys) end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("ide_keys", {})
  local function on(pattern, fn) vim.api.nvim_create_autocmd("ModeChanged", { group = group, pattern = pattern, callback = fn }) end
  on("*:i*", function() classic(true, true) end)
  on("*:n", function() classic(false) end)
  -- Il testo sostituito scrivendo non prende il posto di quello negli appunti.
  on("*:[sS\19]", function() vim.api.nvim_feedkeys("\18_", "ni", false) end)

  -- Copia, taglia, incolla
  local paste = "<Cmd>lua require('ide.keys').paste()<CR>"
  for _, key in ipairs({ "<C-c>", "<C-Insert>" }) do map({ "n", "i", "x", "s" }, key, M.copy, "Copy") end
  map({ "x", "s" }, "<C-S-c>", M.copy, "Copy")
  for _, key in ipairs({ "<C-x>", "<S-Del>" }) do
    map({ "n", "i" }, key, M.cut_line, "Cut Line")
    map("x", key, "<Cmd>lua require('ide.keys').copy()<CR>\"_d", "Cut")
    map("s", key, "<Cmd>lua require('ide.keys').copy()<CR>" .. CLEAR, "Cut")
  end
  map({ "c", "t" }, "<C-S-v>", paste, "Paste")
  for _, key in ipairs({ "<C-v>", "<S-Insert>" }) do
    map("n", key, '"+p', "Paste")
    map("x", key, '"+P', "Paste")
    map("i", key, "<C-g>u" .. paste .. "<C-g>u", "Paste")
    map("s", key, CLEAR .. paste, "Paste")
    map({ "c", "t" }, key, paste, "Paste")
  end

  -- Seleziona tutto, annulla, ripeti
  map("n", "<C-a>", "ggVG", "Select All")
  map("x", "<C-a>", "<Esc>ggVG", "Select All")
  map("i", "<C-a>", "<C-o>gg<C-o>0<C-o>gh<C-o>G<C-o>$", "Select All")
  map("s", "<C-a>", "<C-o>gg<C-o>0<C-o>o<C-o>G<C-o>$", "Select All")
  -- Dopo <Esc> da una selezione fatta scrivendo, il comando è in Normal e poi la scrittura riprende da sola.
  local function edit(key, command, desc)
    map("n", key, command, desc)
    map("x", key, "<Esc>" .. command, desc)
    map("i", key, "<C-o>" .. command, desc)
    map("s", key, "<Esc>" .. command, desc)
  end
  edit("<C-z>", "u", "Undo")
  edit("<C-S-z>", "<C-r>", "Redo")
  map({ "n", "x" }, "+", "<C-a>", "Increase Number")
  map({ "n", "x" }, "-", "<C-x>", "Decrease Number")

  -- Trova. Ctrl+F è in lua/plugins/ui-intellij.lua, perché lo usa anche noice.
  for key, command in pairs({ ["<F3>"] = "n", ["<S-F3>"] = "N" }) do
    map({ "n", "x" }, key, command, "Next Match")
    map("i", key, "<C-o>" .. command, "Next Match")
  end

  -- Selezione con Maiusc. Mentre si scrive ci pensa già l'opzione keymodel.
  for _, key in ipairs({ "<S-Left>", "<S-Right>", "<S-Up>", "<S-Down>", "<S-Home>", "<S-End>", "<S-PageUp>", "<S-PageDown>", "<C-S-Home>", "<C-S-End>" }) do
    map("n", key, function() classic(true) return key end, "Select", { expr = true })
  end

  -- Una parola alla volta
  local left, right = mac and "<M-Left>" or "<C-Left>", mac and "<M-Right>" or "<C-Right>"
  local function stop(command) return function() return (vim.o.keymodel ~= "" and "<Esc>" or "") .. command end end
  map("n", left, "b", "Previous Word")
  map("n", right, "w", "Next Word")
  map("x", left, stop("b"), "Previous Word", { expr = true })
  map("x", right, stop("w"), "Next Word", { expr = true })
  map("i", left, "<C-o>b", "Previous Word")
  map("i", right, word_right, "Next Word", { expr = true })
  map("s", left, "<Esc>b", "Previous Word")
  map("s", right, "<Esc>w", "Next Word")
  for key, command in pairs({ [left:gsub("%-", "-S-", 1)] = "b", [right:gsub("%-", "-S-", 1)] = "w" }) do
    map("n", key, function() classic(true) return "v" .. command end, "Select Word", { expr = true })
    map("x", key, command, "Select Word")
    map("i", key, "<C-o>gh<C-o>" .. command, "Select Word")
    map("s", key, "<C-o>" .. command, "Select Word")
  end
  if mac then
    map({ "n", "x", "i", "s" }, "<D-Left>", "<Home>", "Line Start")
    map({ "n", "x", "i", "s" }, "<D-Right>", "<End>", "Line End")
  else
    map({ "n", "i" }, "<M-Right>", tab("]b"), "Next Tab")
    map({ "n", "i" }, "<M-Left>", tab("[b"), "Previous Tab")
  end

  -- Canc, Backspace e Tab, anche su una selezione. Il testo cancellato non va negli appunti.
  map("n", "<Del>", '"_x', "Delete")
  map("x", "<Del>", '"_d', "Delete")
  map("x", "<BS>", '"_d', "Delete")
  map("s", "<Del>", CLEAR, "Delete")
  map("s", "<BS>", CLEAR, "Delete")
  map("i", "<C-BS>", "<C-g>u<C-w>", "Delete Previous Word")
  map("c", "<C-BS>", "<C-w>", "Delete Previous Word", { silent = false })
  map("i", "<C-Del>", function() return vim.fn.col(".") >= vim.fn.col("$") and "<Del>" or '<C-o>"_dw' end, "Delete Next Word", { expr = true })
  map("x", "<Tab>", ">gv", "Indent")
  map("x", "<S-Tab>", "<gv", "Unindent")
  local function indent(direction, command)
    return function()
      if vim.snippet.active({ direction = direction }) then return "<Cmd>lua vim.snippet.jump(" .. direction .. ")<CR>" end
      return "<C-g>" .. command .. "<C-o>gv<C-g>"
    end
  end
  map("s", "<Tab>", indent(1, ">"), "Indent", { expr = true })
  map("i", "<S-Tab>", function()
    return vim.snippet.active({ direction = -1 }) and "<Cmd>lua vim.snippet.jump(-1)<CR>" or "<C-d>"
  end, "Unindent", { expr = true })
  map("s", "<S-Tab>", indent(-1, "<lt>"), "Unindent", { expr = true })

  -- Schede
  map({ "n", "i" }, "<C-Tab>", tab("]b"), "Next Tab")
  map({ "n", "i" }, "<C-S-Tab>", tab("[b"), "Previous Tab")
  map({ "n", "i" }, "<C-F4>", tab(" bd"), "Close Tab")

  require("ide.intellij").setup()
end

return M
