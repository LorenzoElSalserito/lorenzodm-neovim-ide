-- Le versioni successive di Kulala scaricano un backend esterno che ora richiede un token di licenza.
-- La 5.3.4 è l'ultima che usa soltanto curl.
return {
  {
    "mistweaverco/kulala.nvim", tag = "v5.3.4", submodules = false,
    -- Senza queste due voci un avviso (novità o auguri) resta sopra la finestra dopo la prima richiesta.
    opts = { disable_news_popup = true, ui = { grinch_mode = true, default_winbar_panes = { "body", "headers", "help" } } },
  },
}
