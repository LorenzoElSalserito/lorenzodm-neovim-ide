return {
  {
    "folke/tokyonight.nvim",
    opts = {
      style = "night",
      transparent = false,
      styles = { sidebars = "dark", floats = "dark" },
      on_highlights = function(hl, c)
        hl.CursorLine = { bg = "#22283b" }
        hl.WinSeparator = { fg = "#394460" }
        hl.FloatBorder = { fg = c.blue }
        hl.Visual = { bg = "#36496c" }
      end,
    },
  },
  { "LazyVim/LazyVim", opts = { colorscheme = "tokyonight-night" } },
  {
    "neovim/nvim-lspconfig",
    opts = { servers = { html = {}, cssls = {}, emmet_language_server = {} } },
  },
}
