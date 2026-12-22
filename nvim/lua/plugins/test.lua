-- Correzioni agli adattatori, applicate prima che neotest li usi.
local function patch()
  -- Vitest: le prove e2e aprono finestre e hanno un altro programma. Qui restano solo quelle di Vitest.
  local vitest = require("neotest-vitest")
  local is_test_file = vitest.is_test_file
  vitest.is_test_file = function(path)
    if path and (path:find("[/\\]e2e[/\\]") or path:find("%.e2e%.")) then return false end
    return is_test_file(path)
  end

  -- Go: per trovare un go.mod l'adattatore legge tutte le sottocartelle, node_modules compresa, e blocca l'editor.
  -- Bastano le cartelle superiori e i primi due livelli.
  local ok, find = pcall(require, "neotest-golang.lib.find")
  if not ok or not find.root_for_tests then return end
  local root_for_tests = find.root_for_tests
  find.root_for_tests = function(dir)
    if vim.fs.root(dir, { "go.work", "go.mod" }) then return root_for_tests(dir) end
    local found = {}
    local function skip(name) return not name:find("node_modules", 1, true) and not name:find("^%.") end
    for name in vim.fs.dir(dir, { depth = 2, skip = skip }) do
      if vim.fs.basename(name) == "go.mod" then found[#found + 1] = vim.fs.joinpath(dir, vim.fs.dirname(name)) end
    end
    if #found > 1 then return dir end
    return found[1]
  end
end

local patched = false
return {
  {
    "nvim-neotest/neotest",
    optional = true,
    dependencies = { "marilari88/neotest-vitest" },
    opts = function(_, opts)
      if not patched then
        patched = true
        patch()
      end
      opts.adapters = vim.tbl_deep_extend("force", opts.adapters or {}, {
        -- PHPUnit considera suo ogni progetto con un .gitignore e nasconde i test degli altri linguaggi.
        -- Così si attiva solo nei progetti PHP.
        ["neotest-phpunit"] = { root_files = { "composer.json", "phpunit.xml", "phpunit.xml.dist" } },
        ["neotest-vitest"] = {
          filter_dir = function(name)
            return not vim.tbl_contains({ "node_modules", "dist", "build", "out", "release", "e2e" }, name)
          end,
        },
      })
    end,
  },
}
