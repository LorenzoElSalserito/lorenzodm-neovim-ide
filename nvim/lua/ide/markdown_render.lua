-- Impagina un testo Markdown per l'anteprima: paragrafi rifluiti sulla larghezza della finestra,
-- tabelle, codice colorato, link. Non esegue nulla: dell'HTML legge solo i tag di formattazione.
-- L'anteprima vera e propria (finestre, clic, scorrimento) è in ide/markdown.lua.
local M = {}
local width_of = vim.api.nvim_strwidth

local ALERTS = {
  NOTE = { "\u{ea74}", "Note", "IdeMdNote" }, TIP = { "\u{ea61}", "Tip", "IdeMdTip" }, IMPORTANT = { "\u{ea6b}", "Important", "IdeMdImportant" },
  WARNING = { "\u{ea6c}", "Warning", "IdeMdWarning" }, CAUTION = { "\u{ea87}", "Caution", "IdeMdCaution" },
}
local BULLETS = { "•", "◦", "▪" }
local ENTITIES = {
  amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = "\u{a0}", copy = "©", reg = "®", trade = "™", hellip = "…",
  mdash = "—", ndash = "–", bull = "•", middot = "·", rarr = "→", larr = "←", uarr = "↑", darr = "↓", times = "×", check = "✓",
  laquo = "«", raquo = "»", ldquo = "“", rdquo = "”", lsquo = "‘", rsquo = "’", euro = "€", deg = "°", agrave = "à", egrave = "è", eacute = "é",
}

local function entity(text)
  local decimal, hex, name = text:match("^&#(%d+);$"), text:match("^&#[xX](%x+);$"), text:match("^&(%w+);$")
  local code = decimal and tonumber(decimal) or hex and tonumber(hex, 16)
  if code then return code > 0 and code < 0x110000 and vim.fn.nr2char(code, true) or text end
  return ENTITIES[name] or text
end

local function attribute(tag, name)
  return tag:match("%s" .. name .. '%s*=%s*"([^"]*)"') or tag:match("%s" .. name .. "%s*=%s*'([^']*)'") or tag:match("%s" .. name .. "%s*=%s*([^%s>\"']+)")
end

-- Testo con stile. Ogni pezzo: { testo, gruppi di colore, link }.
local STYLE = {
  b = "IdeMdBold", strong = "IdeMdBold", i = "IdeMdItalic", em = "IdeMdItalic", code = "IdeMdCode", kbd = "IdeMdCode", samp = "IdeMdCode",
  s = "IdeMdStrike", del = "IdeMdStrike", strike = "IdeMdStrike", u = "IdeMdUnder", ins = "IdeMdUnder", mark = "IdeMdMark", summary = "IdeMdBold",
}
local function writer()
  local self = { pieces = {}, open = {} }
  function self.add(text, style, link, raw)
    if text == "" then return end
    if not raw then text = text:gsub("%s*\n%s*", " ") end
    local groups = vim.deepcopy(style or {})
    for _, item in ipairs(self.open) do
      if item.group then groups[#groups + 1] = item.group end
      link = link or item.link
    end
    if link then groups[#groups + 1] = "IdeMdLink" end
    local last = self.pieces[#self.pieces]
    if last and last[3] == link and vim.deep_equal(last[2], groups) then
      last[1] = last[1] .. text
    else
      self.pieces[#self.pieces + 1] = { text, groups, link }
    end
  end
  function self.image(alt, target, style, link)
    local name = alt and alt:find("%S") and alt or vim.fs.basename((target or ""):gsub("[?#].*$", ""))
    self.add("\u{eaea}  " .. (name ~= "" and name or "image"), vim.list_extend({ "IdeMdImage" }, style or {}), link or target)
  end
  function self.tag(raw, style)
    local closing, name = raw:match("^<(/?)%s*([%a][%w]*)")
    if not name then return end
    name = name:lower()
    if name == "br" then return self.add("\n", nil, nil, true) end
    if name == "img" then return self.image(attribute(raw, "alt"), attribute(raw, "src"), style) end
    if name ~= "a" and not STYLE[name] then return end
    if closing == "" then
      self.open[#self.open + 1] = { name = name, group = STYLE[name], link = name == "a" and attribute(raw, "href") or nil }
    else
      for index = #self.open, 1, -1 do
        if self.open[index].name == name then return table.remove(self.open, index) end
      end
    end
  end
  return self
end

-- Gli indirizzi scritti senza parentesi diventano link, come su GitHub.
local function autolink(pieces)
  local result = {}
  for _, piece in ipairs(pieces) do
    local text = piece[1]
    if piece[3] or vim.tbl_contains(piece[2], "IdeMdCode") or not text:find("https?://") then
      result[#result + 1] = piece
    else
      local pos = 1
      while true do
        local from, to = text:find("https?://[^%s<>]+", pos)
        if not from then break end
        while text:sub(to, to):find("[%.,;:!%?%)'\"]") do to = to - 1 end
        if from > pos then result[#result + 1] = { text:sub(pos, from - 1), piece[2] } end
        local url = text:sub(from, to)
        result[#result + 1] = { url, vim.list_extend({ "IdeMdLink" }, piece[2]), url }
        pos = to + 1
      end
      if pos <= #text then result[#result + 1] = { text:sub(pos), piece[2] } end
    end
  end
  return result
end

local function child_text(node, kind, text)
  for child in node:iter_children() do
    if child:type() == kind then return vim.treesitter.get_node_text(child, text), child end
  end
end
local function plus(style, group) return vim.list_extend({ group }, style) end
local function clean_url(url) return url and (url:gsub("^<(.*)>$", "%1"):gsub("\\(%p)", "%1")) end

local cache, cache_size = {}, 0
local function inline(text, refs)
  local key = text
  if cache[key] then return cache[key] end
  local out = writer()
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, "markdown_inline")
  if not ok then
    out.add(text)
    return out.pieces
  end
  local uses_refs = false
  local walk
  local function reference(label)
    uses_refs = true
    return refs[vim.fn.tolower(label or ""):gsub("^%[(.*)%]$", "%1")]
  end
  local function handle(node, style, link)
    local kind, raw = node:type(), vim.treesitter.get_node_text(node, text)
    if not node:named() then return out.add(raw, style, link) end
    if kind == "emphasis" then return walk(node, plus(style, "IdeMdItalic"), link) end
    if kind == "strong_emphasis" then return walk(node, plus(style, "IdeMdBold"), link) end
    if kind == "strikethrough" then return walk(node, plus(style, "IdeMdStrike"), link) end
    if kind == "emphasis_delimiter" or kind == "code_span_delimiter" then return end
    if kind == "code_span" then
      local ticks = #raw:match("^`+")
      local code = raw:sub(ticks + 1, -ticks - 1):gsub("\n", " ")
      if code:find("^ .*%S.* $") then code = code:sub(2, -2) end
      return out.add(code, plus(style, "IdeMdCode"), link)
    end
    if kind == "inline_link" or kind == "full_reference_link" or kind == "collapsed_reference_link" or kind == "shortcut_link" then
      local label, inner = child_text(node, "link_text", text)
      local url
      if kind == "inline_link" then url = child_text(node, "link_destination", text) or ""
      else url = reference(kind == "full_reference_link" and child_text(node, "link_label", text) or label) end
      if not url then return out.add(raw, style, link) end
      if inner then walk(inner, style, link or clean_url(url)) end
      return
    end
    if kind == "image" then
      local url = child_text(node, "link_destination", text) or reference(child_text(node, "link_label", text) or child_text(node, "image_description", text))
      return out.image((child_text(node, "image_description", text)), clean_url(url), style, link)
    end
    if kind == "uri_autolink" then return out.add(raw:sub(2, -2), style, link or raw:sub(2, -2)) end
    if kind == "email_autolink" then return out.add(raw:sub(2, -2), style, link or "mailto:" .. raw:sub(2, -2)) end
    if kind == "html_tag" then return out.tag(raw, style) end
    if kind == "backslash_escape" then return out.add(raw:sub(2), style, link) end
    if kind == "entity_reference" or kind == "numeric_character_reference" then return out.add(entity(raw), style, link) end
    if kind == "hard_line_break" then return out.add("\n", nil, nil, true) end
    if kind == "latex_block" then return out.add(raw, plus(style, "IdeMdCode"), link) end
    walk(node, style, link)
  end
  function walk(node, style, link)
    local _, _, pos = node:start()
    for child in node:iter_children() do
      local _, _, from = child:start()
      local _, _, to = child:end_()
      if from > pos then out.add(text:sub(pos + 1, from), style, link) end
      handle(child, style, link)
      pos = math.max(pos, to)
    end
    local _, _, last = node:end_()
    if last > pos then out.add(text:sub(pos + 1, last), style, link) end
  end
  walk(parser:parse()[1]:root(), {})
  local pieces = autolink(out.pieces)
  if not uses_refs then
    if cache_size > 4000 then cache, cache_size = {}, 0 end
    cache[key], cache_size = pieces, cache_size + 1
  end
  return pieces
end

local function plain(pieces)
  local text = ""
  for _, piece in ipairs(pieces) do text = text .. piece[1] end
  return text
end
local function pieces_width(pieces) return width_of(plain(pieces)) end

-- Spezza i pezzi in righe larghe al massimo `width`. Le parole restano intere finché ci stanno.
local function wrap(pieces, width)
  width = math.max(4, width)
  local lines, line, used = {}, {}, 0
  local word, word_width, space = {}, 0, nil
  local function push() lines[#lines + 1], line, used = line, {}, 0 end
  local function flush()
    if word_width == 0 then return end
    if used > 0 and used + (space and 1 or 0) + word_width > width then push()
    elseif used > 0 and space then line[#line + 1], used = { " ", space[2], space[3] }, used + 1 end
    for _, piece in ipairs(word) do
      local text = piece[1]
      while used + width_of(text) > width do
        local count = 0
        local room = width - used
        while count < vim.fn.strchars(text) and width_of(vim.fn.strcharpart(text, 0, count + 1)) <= room do count = count + 1 end
        if count > 0 then line[#line + 1] = { vim.fn.strcharpart(text, 0, count), piece[2], piece[3] } end
        text = vim.fn.strcharpart(text, count)
        push()
      end
      if text ~= "" then line[#line + 1], used = { text, piece[2], piece[3] }, used + width_of(text) end
    end
    word, word_width, space = {}, 0, nil
  end
  for _, piece in ipairs(pieces) do
    for chunk in piece[1]:gmatch("[^ \t\n]+[ \t\n]*") do
      local text, gap = chunk:match("^([^ \t\n]*)([ \t\n]*)$")
      word[#word + 1], word_width = { text, piece[2], piece[3] }, word_width + width_of(text)
      if gap ~= "" then
        flush()
        space = piece
        for _ = 1, select(2, gap:gsub("\n", "")) do push() space = nil end
      end
    end
    local lead = piece[1]:match("^[ \t\n]+")
    if lead and not piece[1]:find("%S") then
      flush()
      space = piece
      for _ = 1, select(2, lead:gsub("\n", "")) do push() space = nil end
    end
  end
  flush()
  if #line > 0 or #lines == 0 then push() end
  return lines
end

-- Gli spazi in testa a un pezzo separano due parole: li sposta in un pezzo a parte.
local function split_leading(pieces)
  local result = {}
  for _, piece in ipairs(pieces) do
    local lead, rest = piece[1]:match("^([ \t\n]+)(.+)$")
    if lead then
      result[#result + 1] = { lead, piece[2], piece[3] }
      result[#result + 1] = { rest, piece[2], piece[3] }
    else
      result[#result + 1] = piece
    end
  end
  return result
end

-- Colori del codice: { riga, da, a, gruppo } in byte, dal parser del linguaggio se installato.
local color_cache, color_count = {}, 0
local function code_colors(code, language)
  local key = (language or "") .. "\0" .. code
  if color_cache[key] then return color_cache[key] end
  local lang = language and vim.treesitter.language.get_lang(language) or language
  local alias = { sh = "bash", shell = "bash", zsh = "bash", console = "bash", js = "javascript", ts = "typescript", py = "python", yml = "yaml", rs = "rust", ["c++"] = "cpp", html = "html", jsonc = "json", ps1 = "powershell" }
  lang = alias[language or ""] or lang
  if not lang or not pcall(vim.treesitter.language.add, lang) then return {} end
  local ok, parser = pcall(vim.treesitter.get_string_parser, code, lang)
  local query = ok and vim.treesitter.query.get(lang, "highlights")
  if not query then return {} end
  local colors = {}
  for id, node in query:iter_captures(parser:parse()[1]:root(), code) do
    local name = query.captures[id]
    if not name:find("^_") and not name:find("spell") and name ~= "none" and not name:find("^conceal") then
      local row, from, last, to = node:range()
      for line = row, last do colors[#colors + 1] = { line, line == row and from or 0, line == last and to or math.huge, "@" .. name .. "." .. lang } end
    end
  end
  if color_count > 500 then color_cache, color_count = {}, 0 end
  color_cache[key], color_count = colors, color_count + 1
  return colors
end

local function slug(text)
  local result = ""
  for _, char in ipairs(vim.fn.split(vim.fn.tolower(text), "\\zs")) do
    if char == " " then result = result .. "-" elseif char == "-" or char == "_" or vim.fn.charclass(char) == 2 or vim.fn.charclass(char) > 3 then result = result .. char end
  end
  return result
end

-- Restituisce { lines, marks, rows, links, copy, anchors }.
-- rows[n] è la riga del sorgente (da 1) da cui nasce la riga n dell'anteprima.
function M.render(source, total)
  local text = table.concat(source, "\n") .. "\n"
  local result = { lines = {}, marks = {}, rows = {}, links = {}, copy = {}, anchors = {} }
  local width = math.min(math.max(24, total - 4), 104)
  local margin = math.max(2, math.floor((total - width) / 2))
  local stack = {} -- contenitori aperti: citazioni e voci di elenco
  local align = {} -- allineamenti aperti da tag HTML
  local refs = {}

  local function inner() -- larghezza che resta dentro i contenitori
    local used = 0
    for _, box in ipairs(stack) do used = used + width_of(box.rest[1]) end
    return math.max(10, width - used)
  end
  -- Scrive una riga. `pieces` è una lista di { testo, gruppi, link }.
  local function put(pieces, row, blank)
    local line, at = (" "):rep(margin), #result.lines
    local function add(piece)
      local from = #line
      line = line .. piece[1]
      for _, group in ipairs(type(piece[2]) == "table" and piece[2] or { piece[2] }) do
        result.marks[#result.marks + 1] = { at, from, #line, group }
      end
      if piece[3] then result.links[#result.links + 1] = { at, from, #line, piece[3] } end
    end
    for _, box in ipairs(stack) do
      if box.first and not blank then
        add(box.first)
        box.first = nil
      else
        add(box.rest)
      end
    end
    for _, piece in ipairs(pieces) do add(piece) end
    result.lines[#result.lines + 1] = blank and line:gsub("%s+$", "") or line
    -- Una riga vuota appartiene a quello che la precede.
    result.rows[#result.rows + 1] = blank and result.rows[#result.rows] or row + 1
    return at
  end
  local ruled = 0 -- dopo la linea sotto un titolo non serve una riga vuota
  local function gap(row)
    if #result.lines > 0 and #result.lines ~= ruled and not result.lines[#result.lines]:match("^[%s▎]*$") then put({}, row, true) end
  end
  local function centered(pieces, room)
    local pad = align[#align] == "center" and math.floor((room - pieces_width(pieces)) / 2) or align[#align] == "right" and room - pieces_width(pieces) or 0
    return pad > 0 and vim.list_extend({ { (" "):rep(pad) } }, pieces) or pieces
  end
  local function paragraph(pieces, row, count)
    local lines = wrap(split_leading(pieces), inner())
    for index, line in ipairs(lines) do put(centered(line, inner()), row + math.floor((index - 1) * count / #lines)) end
  end
  local function heading(level, pieces, row)
    gap(row)
    local name = slug(plain(pieces))
    local key, count = name, 0
    while result.anchors[key] do count = count + 1 key = name .. "-" .. count end
    result.anchors[key] = #result.lines + 1
    local styled = {}
    for _, piece in ipairs(pieces) do styled[#styled + 1] = { piece[1], vim.list_extend({ level > 3 and "IdeMdSubheading" or "IdeMdHeading" }, piece[2]), piece[3] } end
    paragraph(styled, row, 1)
    if level < 3 then
      put({ { (level == 1 and "━" or "─"):rep(inner()), "IdeMdRule" } }, row)
      ruled = #result.lines
    end
  end
  local function code_block(code, language, row)
    local room = inner()
    local body = room - 4
    local label = language and language ~= "" and language or ""
    local button = "\u{ebcc}  Copy "
    local head = "  " .. label
    head = head .. (" "):rep(room - width_of(head) - width_of(button))
    local at = put({ { head, "IdeMdBlockHead" }, { button, "IdeMdBlockHead" } }, row)
    local last = #result.lines[at + 1]
    result.copy[at] = { last - #button, last, code }
    local chunks = {} -- riga del codice -> pezzi { da, a, riga dell'anteprima, colonna }
    for index, line in ipairs(vim.split(code, "\n", { plain = true })) do
      line = line:gsub("\r$", "")
      local shown = line:gsub("\t", " ")
      local pos = 0
      chunks[index - 1] = {}
      repeat
        local piece = shown:sub(pos + 1)
        if width_of(piece) > body then
          local count = body
          while width_of(vim.fn.strcharpart(piece, 0, count)) > body do count = count - 1 end
          piece = vim.fn.strcharpart(piece, 0, math.max(1, count))
        end
        local out = put({ { "  " .. piece .. (" "):rep(room - 2 - width_of(piece)), "IdeMdBlock" } }, row + index)
        local start = #result.lines[out + 1] - (room - 2 - width_of(piece)) - #piece
        table.insert(chunks[index - 1], { pos, pos + #piece, out, start })
        pos = pos + #piece
      until pos >= #shown
    end
    for _, color in ipairs(code_colors(code, label:lower())) do
      for _, chunk in ipairs(chunks[color[1]] or {}) do
        local from, to = math.max(color[2], chunk[1]), math.min(color[3], chunk[2])
        if from < to then result.marks[#result.marks + 1] = { chunk[3], chunk[4] + from - chunk[1], chunk[4] + to - chunk[1], color[4] } end
      end
    end
  end
  local function table_block(rows, aligns, first)
    local columns = 0
    for _, row in ipairs(rows) do columns = math.max(columns, #row.cells) end
    local natural = {}
    for column = 1, columns do
      natural[column] = 1
      for _, row in ipairs(rows) do
        for _, line in ipairs(vim.split(plain(row.cells[column] or {}), "\n", { plain = true })) do natural[column] = math.max(natural[column], width_of(line)) end
      end
    end
    -- Le colonne strette tengono la loro misura, le altre si dividono lo spazio che resta.
    local room, open, sizes = inner() - columns * 3 - 1, {}, {}
    for column = 1, columns do open[column] = true end
    while next(open) do
      local fair, changed = math.max(4, math.floor(room / vim.tbl_count(open))), false
      for column in pairs(open) do
        if natural[column] <= fair then sizes[column], room, open[column], changed = natural[column], room - natural[column], nil, true end
      end
      if not changed then
        for column in pairs(open) do sizes[column] = fair end
        break
      end
    end
    local function rule(left, middle, right, row)
      local parts = {}
      for column = 1, columns do parts[column] = ("─"):rep(sizes[column] + 2) end
      put({ { left .. table.concat(parts, middle) .. right, "IdeMdRule" } }, row)
    end
    local cells, tall = {}, false
    for index, row in ipairs(rows) do
      cells[index] = {}
      for column = 1, columns do
        cells[index][column] = wrap(split_leading(row.cells[column] or {}), sizes[column])
        tall = tall or (index > 1 and #cells[index][column] > 1)
      end
    end
    rule("┌", "┬", "┐", first)
    for index, row in ipairs(rows) do
      local height = 1
      for column = 1, columns do height = math.max(height, #cells[index][column]) end
      for line = 1, height do
        local pieces = { { "│ ", "IdeMdRule" } }
        for column = 1, columns do
          local content = cells[index][column][line] or {}
          local free = sizes[column] - pieces_width(content)
          local left = aligns[column] == "right" and free or aligns[column] == "center" and math.floor(free / 2) or 0
          if left > 0 then pieces[#pieces + 1] = { (" "):rep(left) } end
          for _, piece in ipairs(content) do pieces[#pieces + 1] = index == 1 and { piece[1], vim.list_extend({ "IdeMdHeading" }, piece[2]), piece[3] } or piece end
          pieces[#pieces + 1] = { (" "):rep(free - left) }
          pieces[#pieces + 1] = { column < columns and " │ " or " │", "IdeMdRule" }
        end
        put(pieces, row.row)
      end
      if index == 1 or (tall and index < #rows) then rule("├", "┼", "┤", row.row) end
    end
    rule("└", "┴", "┘", rows[#rows].row)
  end

  -- HTML: formattazione, titoli, immagini e allineamento. Script e stili si saltano.
  local BREAK = { p = true, div = true, center = true, ul = true, ol = true, li = true, table = true, tr = true, details = true, summary = true, blockquote = true, section = true, picture = true }
  local function html_block(raw, row)
    raw = raw:gsub("<!%-%-.-%-%->", ""):gsub("<[sS][cC][rR][iI][pP][tT].-</[sS][cC][rR][iI][pP][tT]>", ""):gsub("<[sS][tT][yY][lL][eE].-</[sS][tT][yY][lL][eE]>", "")
    local out, level = writer(), nil
    local function flush()
      local pieces = out.pieces
      out.pieces = {}
      if not plain(pieces):find("%S") then return end
      while pieces[1] and not pieces[1][1]:find("%S") do table.remove(pieces, 1) end
      pieces[1] = { pieces[1][1]:gsub("^%s+", ""), pieces[1][2], pieces[1][3] }
      if level then return heading(level, pieces, row) end
      paragraph(autolink(pieces), row, 1)
    end
    local pos = 1
    while pos <= #raw do
      local from, to = raw:find("<[^>]+>", pos)
      out.add((raw:sub(pos, (from or #raw + 1) - 1):gsub("&#?%w+;", entity)))
      if not from then break end
      local tag = raw:sub(from, to)
      local closing, name = tag:match("^<(/?)%s*([%a][%w]*)")
      name = (name or ""):lower()
      local title = name:match("^h([1-6])$")
      if title or BREAK[name] then
        flush()
        if closing == "" then align[#align + 1] = name == "center" and "center" or (attribute(tag, "align") or align[#align] or "left"):lower()
        elseif #align > 0 then align[#align] = nil end
        level = title and closing == "" and tonumber(title) or nil
        if name == "li" and closing == "" then out.add("• ", { "IdeMdMarker" }) end
        if name == "summary" and closing == "" then out.add("\u{eab4} ", { "IdeMdMarker" }) end
      elseif name == "hr" then
        flush()
        put({ { ("─"):rep(inner()), "IdeMdRule" } }, row)
      end
      if name == "td" or name == "th" then if closing ~= "" then out.add("   ") end else out.tag(tag) end
      pos = to + 1
    end
    flush()
  end

  local block
  local function blocks(node, tight)
    local first = true
    for child in node:iter_children() do
      if child:named() then
        local kind = child:type()
        if kind == "section" then blocks(child)
        elseif not kind:find("marker") and kind ~= "block_continuation" and kind ~= "link_reference_definition" then
          if not (tight or first) or (first and #stack == 0) then gap((child:start())) end
          block(child)
          first = false
        end
      end
    end
  end
  -- Testo di un nodo senza i segni delle citazioni che lo attraversano.
  local function content(node)
    local raw = vim.treesitter.get_node_text(node, text)
    local quoted = false
    for _, box in ipairs(stack) do quoted = quoted or box.quote end
    if quoted then raw = raw:gsub("\n[ \t]*>[ \t]?>?[ \t]?", "\n") end
    return raw
  end
  local function find_child(node, kind)
    for child in node:iter_children() do
      if child:type() == kind then return child end
    end
  end
  function block(node)
    local kind, row, last = node:type(), node:start(), node:end_()
    if kind == "paragraph" then
      return paragraph(inline(content(find_child(node, "inline") or node):gsub("%s+$", ""), refs), row, math.max(1, last - row))
    elseif kind == "atx_heading" or kind == "setext_heading" then
      local level
      for child in node:iter_children() do level = level or tonumber(child:type():match("_h(%d)_")) end
      local body = find_child(node, "inline") or find_child(node, "paragraph")
      return heading(level or 1, body and inline(vim.trim(content(body)):gsub("%s+#+$", ""), refs) or {}, row)
    elseif kind == "fenced_code_block" then
      local info, body = find_child(node, "info_string"), find_child(node, "code_fence_content")
      local language = info and vim.treesitter.get_node_text(info, text):match("^{?%.?([%w%+#_-]+)")
      return code_block(body and content(body):gsub("\n$", "") or "", language, row)
    elseif kind == "indented_code_block" then
      return code_block(("\n" .. content(node)):gsub("\n    ", "\n"):gsub("^\n", ""):gsub("^    ", ""):gsub("%s+$", ""), nil, row - 1)
    elseif kind == "minus_metadata" or kind == "plus_metadata" then
      return code_block(content(node):gsub("^[-+]+\n", ""):gsub("\n[-+]+%s*$", ""), kind == "minus_metadata" and "yaml" or "toml", row)
    elseif kind == "thematic_break" then
      return put({ { ("─"):rep(inner()), "IdeMdRule" } }, row)
    elseif kind == "html_block" then
      return html_block(content(node), row)
    elseif kind == "block_quote" then
      local body = find_child(node, "paragraph")
      local name = body and vim.treesitter.get_node_text(body, text):match("^%[!(%a+)%]")
      local alert = name and ALERTS[name:upper()]
      stack[#stack + 1] = { rest = { "▎ ", alert and alert[3] or "IdeMdRule" }, quote = true }
      if alert then
        put({ { alert[1] .. "  " .. alert[2], { alert[3], "IdeMdBold" } } }, row)
        local rest = content(body):gsub("^%[!%a+%][^\n]*\n?", "")
        if rest:find("%S") then paragraph(inline(rest:gsub("%s+$", ""), refs), row + 1, 1) end
        for child in node:iter_children() do
          if child:named() and child ~= body and not child:equal(body) and not child:type():find("marker") and child:type() ~= "block_continuation" then
            gap((child:start()))
            block(child)
          end
        end
      else
        blocks(node)
      end
      stack[#stack] = nil
      return
    elseif kind == "list" then
      local depth = 0
      for _, box in ipairs(stack) do depth = depth + (box.list and 1 or 0) end
      local previous
      for item in node:iter_children() do
        if item:type() == "list_item" then
          local start = item:start()
          local loose = previous and (source[start] or ""):find("^[%s>]*$") ~= nil
          if loose then gap(start) end
          local marker, task
          for child in item:iter_children() do
            local name = child:type()
            if name:find("^list_marker") then marker = vim.trim(vim.treesitter.get_node_text(child, text))
            elseif name == "task_list_marker_checked" then task = { "\u{f0132}  ", "IdeMdDone" }
            elseif name == "task_list_marker_unchecked" then task = { "\u{f0131}  ", "IdeMdMarker" } end
          end
          local label = task or { (marker and marker:find("%d") and marker or BULLETS[math.min(depth + 1, #BULLETS)]) .. " ", "IdeMdMarker" }
          stack[#stack + 1] = { first = label, rest = { (" "):rep(width_of(label[1])) }, list = true }
          blocks(item, true)
          if stack[#stack].first then put({}, start) end
          stack[#stack] = nil
          previous = item
        end
      end
      return
    elseif kind == "pipe_table" then
      local rows, aligns = {}, {}
      for child in node:iter_children() do
        local name = child:type()
        if name == "pipe_table_header" or name == "pipe_table_row" then
          local cells = {}
          for cell in child:iter_children() do
            if cell:type() == "pipe_table_cell" then cells[#cells + 1] = inline(vim.trim(vim.treesitter.get_node_text(cell, text)):gsub("\\|", "|"), refs) end
          end
          rows[#rows + 1] = { cells = cells, row = child:start() }
        elseif name == "pipe_table_delimiter_row" then
          for cell in child:iter_children() do
            if cell:type() == "pipe_table_delimiter_cell" then
              local left, right = find_child(cell, "pipe_table_align_left"), find_child(cell, "pipe_table_align_right")
              aligns[#aligns + 1] = left and right and "center" or right and "right" or "left"
            end
          end
        end
      end
      if #rows > 0 then table_block(rows, aligns, row) end
      return
    end
    -- Costrutto non riconosciuto: meglio il testo com'è che niente.
    paragraph({ { content(node), {} } }, row, math.max(1, last - row))
  end

  local ok, parser = pcall(vim.treesitter.get_string_parser, text, "markdown")
  if not ok then
    for index, line in ipairs(source) do put({ { line } }, index - 1) end
    return result
  end
  local root = parser:parse()[1]:root()
  local function collect(node)
    for child in node:iter_children() do
      if child:type() == "link_reference_definition" then
        local label, url = child_text(child, "link_label", text), child_text(child, "link_destination", text)
        if label and url then refs[vim.fn.tolower(label):gsub("^%[(.*)%]$", "%1")] = url end
      elseif child:type() == "section" then
        collect(child)
      end
    end
  end
  collect(root)
  put({}, 0, true)
  blocks(root)
  put({}, math.max(0, #source - 1), true)
  return result
end

return M
