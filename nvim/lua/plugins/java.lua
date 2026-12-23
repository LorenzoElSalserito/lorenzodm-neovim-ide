-- Java e Spring Boot.
-- jdtls 1.64+ gira solo su Java 25. Se il Java predefinito è più vecchio si usa quello aggiunto dallo script di
-- installazione: con mise su Linux, con Scoop su Windows, con Homebrew su macOS.
-- In alternativa indica la sua cartella nella variabile JDTLS_JAVA_HOME. I progetti usano sempre il loro Java.
local function server_java()
  local home = vim.env.JDTLS_JAVA_HOME
  if not home and vim.fn.has("win32") == 1 then
    local folder = vim.fs.joinpath(vim.env.SCOOP or vim.fn.expand("~/scoop"), "apps", "temurin25-jdk", "current")
    home = vim.fn.isdirectory(folder) == 1 and folder or nil
  elseif not home and vim.fn.has("mac") == 1 then
    local found = vim.system({ "/usr/libexec/java_home", "-v", "25" }, { text = true }):wait(5000)
    home = found.code == 0 and vim.trim(found.stdout) or nil
  end
  if not home and vim.fn.executable("mise") == 1 then
    local found = vim.system({ "mise", "where", "java@temurin-25" }, { text = true }):wait(5000)
    home = found.code == 0 and vim.trim(found.stdout) or nil
  end
  local java = home and home .. "/bin/java" .. (vim.fn.has("win32") == 1 and ".exe" or "")
  return java and vim.fn.executable(java) == 1 and java or nil
end

local function project_jdk()
  for _, path in ipairs({ vim.env.JAVA_HOME or "", "/usr/lib/jvm/java-21-openjdk-amd64" }) do
    if require("ide.tasks").jdk(path) == 21 then return path end
  end
end

-- Il server di Spring cerca le sue librerie accanto al proprio file. Su Windows Mason ne fa una copia altrove, senza librerie:
-- si usa sempre quello del pacchetto.
local function spring_server()
  local folder = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "packages", "vscode-spring-boot-tools", "extension", "language-server")
  return vim.fn.glob(folder .. "/spring-boot-language-server*.jar", true, true)[1]
end

-- Il server di Spring completa application.properties e application.yml, e trova bean ed endpoint.
-- Parte solo nei progetti Spring Boot, con lo stesso Java di jdtls.
local function spring(root)
  return require("spring_boot.util").has_spring_boot_dependency(root)
end

return {
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "groovy", "kotlin", "properties" } } },
  { "mason-org/mason.nvim", opts = { ensure_installed = { "vscode-spring-boot-tools" } } },
  {
    "JavaHello/spring-boot.nvim",
    ft = { "java", "yaml", "jproperties" },
    dependencies = { "mfussenegger/nvim-jdtls" },
    cond = function() return vim.env.IDE_SETUP ~= nil or vim.fn.executable("java") == 1 and vim.uv.fs_stat(vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "packages", "vscode-spring-boot-tools")) ~= nil end,
    opts = function()
      -- Su Windows senza un file di log vero il server scriverebbe su NUL, che non è un file.
      local log = vim.fn.has("win32") == 1 and vim.fs.joinpath(vim.fn.stdpath("log"), "spring-boot.log") or nil
      return { project_filter = spring, java_cmd = server_java(), log_file = log, ls_path = spring_server() }
    end,
    config = function(_, opts)
      require("spring_boot").setup(opts)
      -- Il comando non restituisce nulla, ma Neovim vuole comunque una risposta per jdtls.
      local name = "vscode-spring-boot.ls.start"
      local start = vim.lsp.commands[name]
      if start then vim.lsp.commands[name] = function(...) start(...) return vim.NIL end end
    end,
  },
  {
    "mfussenegger/nvim-jdtls",
    opts = function(_, opts)
      local java, jdk = server_java(), project_jdk()
      -- jdtls riceve le estensioni di Spring: da lì il suo server conosce le librerie del progetto.
      opts.jdtls = function(config)
        -- Il debugger parte solo quando il progetto ha caricato le sue librerie (lua/ide/run.lua).
        config.handlers = { ["language/status"] = function(_, status)
          if status.type == "ServiceReady" then require("ide.run").java_ready[config.root_dir or vim.fn.getcwd()] = true end
        end }
        if not LazyVim.has("spring-boot.nvim") then return end
        local bundles = vim.deepcopy(config.init_options.bundles)
        config.init_options.bundles = vim.list_extend(bundles, require("spring_boot").java_extensions())
      end
      if java then table.insert(opts.cmd, "--java-executable=" .. java) end
      if jdk then
        opts.settings = vim.tbl_deep_extend("force", opts.settings or {}, {
          java = { configuration = { runtimes = { { name = "JavaSE-21", path = jdk, default = true } } } },
        })
      end
    end,
  },
}
