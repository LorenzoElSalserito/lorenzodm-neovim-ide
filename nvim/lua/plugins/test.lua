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

-- Aprendo i test l'editor aspetta due programmi senza un limite di tempo: se uno non risponde resta fermo per sempre.
-- Qui ogni attesa finisce dopo cinque secondi e il pannello si apre lo stesso.
local LIMIT = 5000

-- Rust: l'adattatore chiede a cargo la cartella del progetto, anche dove Rust non c'entra.
local function limit_cargo()
  local ok, rust = pcall(require, "rustaceanvim.neotest")
  if not ok then return end
  local known = {}
  rust.root = function(dir)
    local crate = vim.fs.root(dir, "Cargo.toml")
    if not crate then return vim.fs.root(dir, "rust-project.json") end
    if known[crate] then return known[crate] end
    if vim.fn.executable("cargo") == 0 then return crate end
    local command = { "cargo", "metadata", "--no-deps", "--format-version", "1", "--manifest-path", vim.fs.joinpath(crate, "Cargo.toml") }
    local started, job = pcall(vim.system, command, { cwd = crate, text = true })
    local result = started and job:wait(LIMIT) or {}
    local read, data = pcall(vim.json.decode, result.code == 0 and result.stdout or "")
    known[crate] = read and type(data) == "table" and data.workspace_root or crate
    return known[crate]
  end
end

-- neotest legge i test con un secondo Neovim nascosto. Se non risponde viene chiuso, e i test li legge questo.
local function limit_helper()
  local nio, helper = require("nio"), require("neotest.lib").subprocess
  local init = helper.init
  helper.init = function()
    local timer, start = assert(vim.uv.new_timer()), nio.fn.jobstart
    nio.fn.jobstart = function(...)
      local job = start(...)
      local pid = job > 0 and vim.fn.jobpid(job)
      if pid then timer:start(LIMIT, 0, function() vim.uv.kill(pid, "sigkill") end) end
      return job
    end
    local ok, problem = pcall(init)
    nio.fn.jobstart = start
    timer:stop()
    timer:close()
    if not ok then error(problem, 0) end
  end
end

-- .NET: l'adattatore cerca una soluzione anche dove .NET non c'entra, e interroga l'SDK senza un limite di tempo.
-- Qui si attiva solo dentro una soluzione o un progetto di test, con l'SDK già trovato.
local function limit_dotnet()
  local ok, adapter = pcall(require, "neotest-vstest")
  if not ok then return end
  local dotnet = require("ide.dotnet")
  local root, ready, known = adapter.root, nil, {}
  local function sdk()
    if ready ~= nil then return ready end
    ready = false
    if not dotnet.available() then return false end
    local started, job = pcall(vim.system, { "dotnet", "--info" }, { text = true, env = { DOTNET_CLI_UI_LANGUAGE = "en" } })
    local folder = started and (job:wait(LIMIT).stdout or ""):match("Base Path:%s*([^\r\n]+)")
    if not folder then return false end
    vim.g.neotest_vstest = vim.tbl_extend("force", vim.g.neotest_vstest or {}, { sdk_path = vim.fs.normalize(vim.trim(folder)) })
    ready = true
    return true
  end
  adapter.root = function(dir)
    dir = vim.fs.normalize(dir)
    if known[dir] == nil then
      local base = vim.fs.root(dir, function(name) return name:find("%.slnx?$") ~= nil end) or dir
      known[dir] = vim.iter(dotnet.scan(base).projects):any(function(project) return project.test end)
    end
    if not known[dir] or not sdk() then return nil end
    return root(dir)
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
        limit_cargo()
        limit_helper()
        limit_dotnet()
      end
      opts.adapters = vim.tbl_deep_extend("force", opts.adapters or {}, {
        -- PHPUnit considera suo ogni progetto con un .gitignore e nasconde i test degli altri linguaggi.
        -- Così si attiva solo nei progetti PHP.
        ["neotest-phpunit"] = { root_files = { "composer.json", "phpunit.xml", "phpunit.xml.dist", "phpunit.dist.xml" } },
        ["neotest-vitest"] = {
          filter_dir = function(name)
            return not vim.tbl_contains({ "node_modules", "dist", "build", "out", "release", "e2e" }, name)
          end,
        },
      })
    end,
  },
}
