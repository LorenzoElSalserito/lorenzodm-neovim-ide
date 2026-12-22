-- Colori della cornice, ripresi dai temi Islands Dark e Islands Light di IntelliJ.
-- I colori del codice vengono da jb.nvim.
local M = {}

local palette = {
  dark = {
    frame = "#26282b", island = "#191a1c", popup = "#26282b", border = "#393b40", hover = "#393b40",
    text = "#d1d3d9", dim = "#9da0a8", off = "#6f737a", accent = "#548af7", select = "#2e436e", code = "#26282b", line = "#2b2d30", ours = "#1f3a29", theirs = "#25324d", important = "#b189f5", warning = "#d6ae58",
    tab = "#25324d", primary = "#3369d6", button = "#43454a", run = "#5fad65", stop = "#db5c5c",
    modified = "#70aeff", added = "#73bd79", untracked = "#e88f89", deleted = "#868a91",
    comment = "#8c9098", doc = "#73a081", number = "#6f737a", yellow = "#f2c55c", orange = "#e8a24a",
  },
  light = {
    frame = "#ebecf0", island = "#ffffff", popup = "#e9ebf0", border = "#c9ccd6", hover = "#d3d5db",
    text = "#1e1f22", dim = "#565967", off = "#a8adbd", accent = "#2b5cc4", select = "#c9dbff", code = "#f0f2f6", line = "#e6e8ee", ours = "#d8f0dc", theirs = "#dbe6ff", important = "#7a43d6", warning = "#8a5a00",
    tab = "#dfe9ff", primary = "#3369d6", button = "#dfe1e5", run = "#1f7536", stop = "#bc303e",
    modified = "#0033b3", added = "#1f7536", untracked = "#993333", deleted = "#6c707e",
    comment = "#676b79", doc = "#676b79", number = "#85899a", yellow = "#a87400", orange = "#b8560b",
  },
}
-- Colori della console, leggibili sui due sfondi.
local ansi = {
  dark = { "#43454a", "#f0524f", "#5fad65", "#d6ae58", "#56a8f5", "#c77dbb", "#2aacb8", "#bcbec4", "#6f737a", "#ff6b68", "#73bd79", "#f2c55c", "#70aeff", "#d99bd0", "#4cc3cf", "#ffffff" },
  light = { "#000000", "#bc303e", "#1f7536", "#806000", "#2e55a3", "#871094", "#0b7285", "#5a5d6b", "#494b57", "#cc3645", "#1f7536", "#806000", "#3369d6", "#871094", "#0b7285", "#1e1f22" },
}
local badges = { "#3369d6", "#1f7536", "#7a43d6", "#0b7285", "#a15a00", "#bc303e" }

function M.colors() return palette[vim.o.background] or palette.dark end

local icon_groups = {}
-- Gruppo con il colore dell'icona `source` sullo sfondo della scheda.
function M.icon_hl(source, active)
  local name = "IdeIcon" .. source .. (active and "On" or "Off")
  if not icon_groups[name] then
    local c = M.colors()
    vim.api.nvim_set_hl(0, name, { fg = vim.api.nvim_get_hl(0, { name = source, link = false }).fg, bg = active and c.tab or c.island })
    icon_groups[name] = true
  end
  return name
end

-- Colore del quadratino con le iniziali: sempre lo stesso per lo stesso progetto.
function M.badge(name)
  local sum = 0
  for index = 1, #name do sum = sum + name:byte(index) * index end
  return "IdeBadge" .. sum % #badges + 1
end

-- Alcuni plugin copiano Normal, che qui è il colore della cornice: gli lascio solo il colore del testo.
function M.fix_links()
  for name, hl in pairs(vim.api.nvim_get_hl(0, {})) do
    if hl.link == "Normal" then vim.api.nvim_set_hl(0, name, { link = "IdePlain" }) end
  end
end

function M.apply()
  icon_groups = {}
  local c = M.colors()
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  local groups = {
    -- La cornice è lo sfondo di base. Ogni finestra usa IdeIsland (vedi winhighlight in ide.init).
    Normal = { fg = normal.fg, bg = c.frame },
    IdeIsland = { fg = normal.fg, bg = c.island },
    IdePlain = { fg = normal.fg },
    BlinkCmpLabel = { fg = normal.fg },
    NormalFloat = { fg = c.text, bg = c.popup },
    FloatBorder = { fg = c.border, bg = c.popup },
    WinSeparator = { fg = c.frame, bg = c.frame },
    StatusLine = { fg = c.dim, bg = c.frame },
    TabLineFill = { bg = c.frame },
    WinBar = { fg = c.text, bg = c.island },
    WinBarNC = { fg = c.dim, bg = c.island },
    IdeTitle = { fg = c.text, bg = c.island, bold = true },
    IdeTitleTab = { fg = c.dim, bg = c.island },
    IdeTitleTabOn = { fg = c.text, bg = c.tab, bold = true },
    IdeTitleDim = { fg = c.dim, bg = c.island },
    IdeTitleRun = { fg = c.run, bg = c.island },
    IdeTitleStop = { fg = c.stop, bg = c.island },
    IdeTitleOff = { fg = c.off, bg = c.island },
    IdeTab = { fg = c.dim, bg = c.island },
    IdeTabActive = { fg = c.text, bg = c.tab },
    IdeTabCap = { fg = c.tab, bg = c.island },
    IdeTabChanged = { fg = c.accent, bg = c.island },
    IdeTabChangedActive = { fg = c.accent, bg = c.tab },
    IdeStripe = { fg = c.dim, bg = c.frame },
    IdeStripeOpen = { fg = c.text, bg = c.button },
    IdeStripeFocus = { fg = "#ffffff", bg = c.primary },
    IdeStripeHover = { fg = c.text, bg = c.hover },
    IdePrimary = { fg = "#ffffff", bg = c.primary, bold = true },
    IdeButton = { fg = c.text, bg = c.button },
    IdeBreakpoint = { fg = c.stop },
    IdeBulb = { fg = c.warning },
    IdeMargin = { fg = c.line },
    IdeTitleWarn = { fg = c.warning, bg = c.island },
    IdeConflictOurs = { bg = c.ours },
    IdeConflictBase = { bg = c.code },
    IdeConflictTheirs = { bg = c.theirs },
    TreesitterContext = { bg = c.code },
    TreesitterContextLineNumber = { fg = c.off, bg = c.code },
    SatelliteBar = { bg = c.off },
    SatelliteBackground = {},
    SatelliteCursor = { fg = c.off },
    IdeRunMark = { fg = c.run },
    IdeMenu = { fg = c.text, bg = c.popup },
    IdeMenuKey = { fg = c.dim },
    IdeMenuLine = { fg = c.border },
    IdeMenuSel = { fg = c.text, bg = c.select },
    IdeHeading = { fg = c.text, bold = true },
    IdeText = { fg = c.text },
    IdeDim = { fg = c.dim },
    IdeAccent = { fg = c.accent },
    IdeFolder = { fg = c.dim },
    IdeModified = { fg = c.modified },
    IdeAdded = { fg = c.added },
    IdeUntracked = { fg = c.untracked },
    IdeDeleted = { fg = c.deleted, strikethrough = true },
    IdeNoCursor = { blend = 100, nocombine = true },
    SnacksNormal = { fg = c.text, bg = c.island },
    SnacksNormalNC = { fg = c.text, bg = c.island },
    SnacksPickerList = { fg = c.text, bg = c.island },
    SnacksPickerBox = { fg = c.text, bg = c.island },
    SnacksPickerBoxCursorLine = { bg = c.island },
    -- Riga scelta negli elenchi: blu se l'elenco ha il cursore, altrimenti come la riga corrente del codice.
    SnacksPickerListCursorLine = { bg = c.tab },
    CursorLine = { bg = c.code },
    CursorLineNr = { fg = c.text, bg = c.code },
    CursorLineSign = { bg = c.code },
    CursorLineFold = { fg = c.dim, bg = c.code },
    LineNr = { fg = c.number },
    -- Commenti e icone gialle: i colori di jb.nvim sono troppo tenui per leggerli bene.
    Comment = { fg = c.comment, italic = true },
    ["@comment.documentation"] = { fg = c.doc, italic = true },
    ["@string.documentation.python"] = { fg = c.doc, italic = true },
    MiniIconsYellow = { fg = c.yellow },
    MiniIconsOrange = { fg = c.orange },
    -- Valori delle variabili durante il debug, in fondo alla riga.
    NvimDapVirtualText = { fg = c.dim, italic = true },
    NvimDapVirtualTextChanged = { fg = c.warning, italic = true },
    NvimDapVirtualTextError = { fg = c.stop, italic = true },
    NvimDapVirtualTextInfo = { fg = c.dim, italic = true },
    SnacksWinSeparator = { fg = c.frame, bg = c.frame },
    SnacksWinBar = { fg = c.text, bg = c.island },
    SnacksWinBarNC = { fg = c.dim, bg = c.island },
    SnacksDashboardNormal = { fg = c.text, bg = c.island },
    SnacksDashboardHeader = { fg = c.text, bold = true },
    SnacksDashboardIcon = { fg = c.accent },
    SnacksDashboardDesc = { fg = c.text },
    SnacksDashboardKey = { fg = c.dim },
    IdeMdHeading = { fg = c.text, bold = true },
    IdeMdSubheading = { fg = c.dim, bold = true },
    IdeMdRule = { fg = c.border },
    IdeMdBold = { bold = true },
    IdeMdItalic = { italic = true },
    IdeMdStrike = { strikethrough = true },
    IdeMdUnder = { underline = true },
    IdeMdMark = { bg = c.select },
    IdeMdCode = { bg = c.code },
    IdeMdBlock = { fg = c.text, bg = c.code },
    IdeMdBlockHead = { fg = c.dim, bg = c.code },
    IdeMdLink = { fg = c.accent, underline = true },
    IdeMdImage = { fg = c.dim },
    IdeMdMarker = { fg = c.dim },
    IdeMdDone = { fg = c.accent },
    IdeMdNote = { fg = c.accent },
    IdeMdTip = { fg = c.run },
    IdeMdImportant = { fg = c.important },
    IdeMdWarning = { fg = c.warning },
    IdeMdCaution = { fg = c.stop },
    TroubleNormal = { fg = c.text, bg = c.island },
    TroubleNormalNC = { fg = c.text, bg = c.island },
  }
  for name, color in pairs({ Bar = c.text, BarDim = c.dim, BarRun = c.run, BarStop = c.stop, BarOff = c.off }) do
    groups["Ide" .. name] = { fg = color, bg = c.frame }
    groups["Ide" .. name .. "Hover"] = { fg = color, bg = c.hover }
  end
  for index, color in ipairs(badges) do groups["IdeBadge" .. index] = { fg = "#ffffff", bg = color, bold = true } end
  for name, hl in pairs(groups) do vim.api.nvim_set_hl(0, name, hl) end
  for index, color in ipairs(ansi[vim.o.background] or ansi.dark) do vim.g["terminal_color_" .. index - 1] = color end
  M.fix_links()
end

function M.lualine()
  local c = M.colors()
  local plain = { fg = c.dim, bg = c.frame }
  local mode = { a = plain, b = plain, c = plain, x = plain, y = plain, z = plain }
  return { normal = mode, insert = mode, visual = mode, replace = mode, command = mode, terminal = mode, inactive = mode }
end

return M
