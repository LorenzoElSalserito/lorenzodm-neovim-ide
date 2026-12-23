-- Aspetto e comandi col mouse ispirati a IntelliJ. Il codice è in lua/ide/.
-- Le scorciatoie da tastiera restano quelle di Neovim e LazyVim.
-- Senza questo file torna l'aspetto di LazyVim.

-- Riserva subito le righe della barra e delle schede, così il testo non si sposta all'avvio.
vim.o.showtabline, vim.o.tabline, vim.o.winbar = 2, " ", " "

local function act(name) return function() require("ide.actions")[name]() end end
local function edit(name) return function() require("ide.editor")[name]() end end
local function in_file() return vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) ~= "" end
local function wide() return in_file() and vim.o.columns >= 130 end
local function hints() return require("ide.state").get("hints") and vim.o.columns >= 100 end
local function click(fn) return function(_, button) if button == "l" then vim.schedule(fn) end end end

-- Il modo di Neovim, con il tasto per cambiarlo.
local function mode()
  local current = vim.fn.mode()
  local name, hint = "Normal", "i to write"
  if current == "i" then name, hint = "Insert", "Esc when done"
  elseif current == "R" then name, hint = "Replace", "Esc when done"
  elseif current:find("[vV\22sS]") then name, hint = "Visual", "y copy, d cut, Esc cancel"
  elseif current == "t" then name, hint = "Terminal", "Esc Esc to leave"
  elseif current == "c" then name, hint = "Command", "Enter to run, Esc cancel"
  elseif vim.bo.filetype == "ide_markdown" then name, hint = "Preview", "i to edit"
  elseif not vim.bo.modifiable or vim.bo.buftype ~= "" then hint = "" end
  return hints() and hint ~= "" and name .. " · " .. hint or name
end

local function indent()
  return vim.bo.expandtab and vim.fn.shiftwidth() .. " spaces" or "Tab " .. vim.bo.tabstop
end

return {
  { "nickkadutskyi/jb.nvim", lazy = false, priority = 1000, opts = {} },
  { "akinsho/bufferline.nvim", enabled = false }, -- le schede sono in lua/ide/bars.lua
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "jb",
      -- Dopo un aggiornamento LazyVim aprirebbe le sue novità sopra la finestra, e riscriverebbe lazyvim.json.
      news = { lazyvim = false, neovim = false },
      icons = { dap = { Breakpoint = { "\u{f111} ", "IdeBreakpoint" }, BreakpointCondition = { "\u{f059} ", "IdeBreakpoint" } } },
    },
  },
  {
    "nvim-lualine/lualine.nvim",
    opts = function(_, opts)
      opts.options.theme = function() return require("ide.theme").lualine() end
      opts.options.section_separators = ""
      opts.options.component_separators = ""
      opts.options.disabled_filetypes = {}
      opts.extensions = {}
      opts.sections = {
        lualine_a = {},
        lualine_b = {},
        lualine_c = { { function() return require("ide.bars").breadcrumbs() end, padding = { left = 2, right = 1 }, on_click = click(act("locate")) } },
        lualine_x = {
          {
            function() return require("noice").api.status.mode.get() end,
            cond = function() return package.loaded["noice"] and require("noice").api.status.mode.has() end,
          },
          { "diagnostics", sources = { "nvim_workspace_diagnostic" }, sections = { "error", "warn" }, on_click = click(act("problems")) },
        },
        lualine_y = {
          { "%l:%c", cond = in_file, on_click = click(act("goto_line")) },
          { "fileformat", symbols = { unix = "LF", dos = "CRLF", mac = "CR" }, cond = wide, on_click = click(edit("line_endings")) },
          { function() return (vim.bo.fileencoding ~= "" and vim.bo.fileencoding or vim.o.encoding):upper() end, cond = wide, on_click = click(edit("encoding")) },
          { indent, cond = wide, on_click = click(edit("indentation")) },
          {
            function() return ("%d%%%%"):format(require("ide.state").get("zoom") * 100 + 0.5) end,
            cond = function() return vim.g.neovide ~= nil end,
            on_click = click(function()
              local pos = vim.fn.getmousepos()
              require("ide.popup").open(require("ide.settings").zoom_menu(), { name = "zoom", row = vim.o.lines - 1, col = pos.screencol - 4 })
            end),
          },
        },
        lualine_z = {
          { mode, color = function() return vim.fn.mode() == "i" and "IdePrimary" or "IdeBar" end, padding = { left = 1, right = 1 } },
        },
      }
    end,
  },
  {
    -- Debugger in basso, così l'editor resta largo. I pulsanti sono nel titolo di Variables.
    "rcarriga/nvim-dap-ui",
    opts = {
      controls = { enabled = false },
      layouts = {
        {
          position = "bottom",
          size = 13,
          elements = {
            -- Le larghezze definitive le mette lua/ide/tools.lua.
            { id = "stacks", size = 0.24 },
            { id = "scopes", size = 0.36 },
            { id = "console", size = 0.2 },
            { id = "repl", size = 0.2 },
          },
        },
      },
    },
  },
  {
    -- Valori accanto al codice: in fondo alla riga, così non si confondono con il codice.
    "theHamsta/nvim-dap-virtual-text",
    opts = {
      virt_text_pos = "eol",
      display_callback = function(variable)
        local value = variable.value:gsub("%s+", " ")
        if vim.fn.strchars(value) > 60 then value = vim.fn.strcharpart(value, 0, 59) .. "…" end
        return "  " .. variable.name .. " = " .. value
      end,
    },
  },
  {
    "folke/trouble.nvim",
    opts = { modes = { diagnostics = { open_no_results = true, warn_no_results = false, win = { position = "bottom", size = 13 } }, symbols = { win = { position = "right", size = 42 } } } },
  },
  {
    "nvim-neotest/neotest",
    opts = { summary = { open = "botright vsplit | vertical resize 42" } },
  },
  {
    "folke/snacks.nvim",
    opts = function(_, opts)
      local function chevron(item, picker)
        local chunks = Snacks.picker.format.file(item, picker)
        for _, chunk in ipairs(chunks) do
          if item.dir and chunk.virtual and type(chunk[1]) == "string" then
            chunk[1], chunk[2] = "\u{ea83}  ", "IdeFolder"
            break
          end
        end
        table.insert(chunks, item.parent and 2 or 1, { item.dir and (item.open and "\u{eab4} " or "\u{eab6} ") or "  ", "IdeDim" })
        if not item.parent then chunks[#chunks + 1] = { "  " .. vim.fn.fnamemodify(vim.fs.dirname(item.file), ":~"), "IdeDim" } end
        return chunks
      end
      return vim.tbl_deep_extend("force", opts, {
        scroll = { enabled = not vim.g.neovide }, -- Neovide ha già il suo scorrimento fluido
        dashboard = {
          enabled = require("ide.project").pending() == nil,
          sections = { { section = "header" }, { section = "keys", gap = 1, padding = 1 } },
          preset = {
            header = "Neovim IDE",
            -- stylua: ignore
            keys = {
              { icon = "\u{ea62} ", key = "p", desc = "Recent Projects", action = function() require("ide.popup").open(require("ide.project").menu(), { name = "home", row = math.floor(vim.o.lines / 3), col = math.floor(vim.o.columns / 2) - 30 }) end },
              { icon = "\u{eaf7} ", key = "o", desc = "Open Project", action = act("open_project") },
              { icon = "\u{ea60} ", key = "n", desc = "New Project", action = function() require("ide.project").create() end },
              { icon = "\u{ea84} ", key = "c", desc = "Clone Repository", action = function() require("ide.github").clone() end },
              { icon = "\u{ea94} ", key = "f", desc = "Open File", action = act("open_file") },
              { icon = "\u{eb51} ", key = "s", desc = "Settings", action = act("settings") },
              { icon = "\u{ea73} ", key = "t", desc = "Learn Neovim", action = ":Tutor" },
              { icon = "\u{ea76} ", key = "q", desc = "Exit", action = ":qa" },
            },
          },
        },
        picker = {
          formatters = { file = { icon_width = 3 } },
          -- Nella casella di ricerca Ctrl+V incolla. Per aprire in una colonna nuova c'è Alt+V.
          win = {
            input = {
              keys = {
                ["<c-v>"] = { function() require("ide.keys").paste() end, mode = "i", desc = "Paste" },
                ["<a-v>"] = { "edit_vsplit", mode = { "i", "n" } },
              },
            },
            list = { keys = { ["<a-v>"] = "edit_vsplit" } },
          },
          icons = {
            tree = { vertical = "  ", middle = "  ", last = "  " },
            -- Lo stato Git si legge dal colore del nome, come in IntelliJ.
            git = { staged = " ", added = " ", deleted = " ", ignored = " ", modified = " ", renamed = " ", unmerged = "!", untracked = " " },
          },
          sources = {
            explorer = {
              format = chevron,
              -- La casella di ricerca compare con `/` o `i`.
              layout = { preset = "sidebar", preview = false, auto_hide = { "input" }, layout = { width = 38, min_width = 30 } },
              win = {
                list = {
                  keys = {
                    ["<RightMouse>"] = function()
                      local pos = vim.fn.getmousepos()
                      if pos.line == 0 then return end
                      vim.api.nvim_input_mouse("left", "press", "", 0, pos.screenrow - 1, pos.screencol - 1)
                      vim.defer_fn(function() require("ide.menu").open("IdeProject") end, 40)
                    end,
                    -- Un clic sulla freccia apre la cartella. Il doppio clic apre tutto.
                    ["<LeftRelease>"] = function()
                      local picker, pos = Snacks.picker.get({ source = "explorer" })[1], vim.fn.getmousepos()
                      local item = picker and pos.line > 0 and picker:current()
                      if not item then return end
                      local depth, node = 0, item
                      while node.parent do depth, node = depth + 1, node.parent end
                      local on_chevron = item.dir and pos.wincol <= depth * 2 + 3
                      if on_chevron or (not item.dir and require("ide.state").get("single_click")) then picker:action("confirm") end
                    end,
                  },
                },
              },
            },
          },
        },
      })
    end,
  },
  -- Markdown: nell'editor il testo com'è, la resa sta nell'anteprima (lua/ide/markdown.lua).
  -- Le regole di stile di markdownlint segnano quasi ogni riga di un README normale: spente.
  { "MeanderingProgrammer/render-markdown.nvim", opts = { enabled = not require("ide.project").gui() } },
  { "mfussenegger/nvim-lint", opts = { linters_by_ft = { markdown = {} } } },
  -- Con l'elenco dei suggerimenti chiuso questi tasti valgono come in IntelliJ (lua/ide/intellij.lua).
  { "saghen/blink.cmp", opts = { keymap = { ["<C-y>"] = { "select_and_accept", "fallback" }, ["<C-k>"] = false } } },
  { "neovim/nvim-lspconfig", opts = { servers = { ["*"] = { keys = { { "<c-k>", false, mode = "i" } } } } } },
  {
    "folke/noice.nvim",
    keys = {
      { "<c-f>", function() return require("ide.keys").find() end, expr = true, mode = { "n", "i", "x", "s" }, desc = "Find in File" },
      { "<c-b>", function() if not require("noice.lsp").scroll(-4) then require("ide.intellij").declaration() end end, mode = { "n", "i", "s" }, desc = "Go to Declaration" },
    },
  },
  {
    -- Cursori multipli. Ctrl+N è la scorciatoia più diffusa tra chi usa Neovim (viene da vim-visual-multi).
    "jake-stewart/multicursor.nvim",
    event = "VeryLazy",
    config = function()
      local cursors = require("multicursor-nvim")
      cursors.setup()
      vim.keymap.set({ "n", "x" }, "<C-n>", function() cursors.matchAddCursor(1) end, { desc = "Add Cursor at Next Match" })
      vim.keymap.set({ "n", "x" }, "<leader>cn", cursors.matchAllAddCursors, { desc = "Cursors at All Matches" })
      -- Come in IntelliJ: Alt+Maiusc+clic aggiunge un cursore. Ctrl+clic va alla dichiarazione, vedi lua/ide/init.lua.
      vim.keymap.set("n", "<M-S-LeftMouse>", cursors.handleMouse, { desc = "Add or Remove Cursor" })
      vim.keymap.set("n", "<M-S-LeftDrag>", cursors.handleMouseDrag, { desc = "which_key_ignore" })
      vim.keymap.set("n", "<M-S-LeftRelease>", cursors.handleMouseRelease, { desc = "which_key_ignore" })
      cursors.addKeymapLayer(function(set)
        set("n", "<Esc>", function() if cursors.cursorsEnabled() then cursors.clearCursors() else cursors.enableCursors() end end)
      end)
    end,
  },
  {
    -- Barra di scorrimento con errori, modifiche e risultati di ricerca.
    "lewis6991/satellite.nvim",
    event = "VeryLazy",
    opts = {
      winblend = 60, zindex = 15, width = 1, -- trasparente: sotto c'è l'ultima colonna del testo
      excluded_filetypes = { "ide_menu", "ide_dialog", "ide_settings", "ide_stripe", "ide_changes", "ide_message", "ide_markdown", "snacks_layout_box", "snacks_dashboard", "trouble", "help", "qf" },
      handlers = { cursor = { enable = false }, marks = { enable = false }, quickfix = { enable = false } },
    },
  },
  { "pwntester/octo.nvim", opts = { suppress_missing_scope = { projects_v2 = true } } },
  {
    "folke/which-key.nvim",
    init = function()
      vim.api.nvim_create_autocmd("User", {
        pattern = "VeryLazy",
        once = true,
        callback = function() vim.schedule(function() require("ide").setup() end) end,
      })
    end,
  },
}
