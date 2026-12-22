-- jdtls 1.64+ gira solo su Java 25. Se il Java predefinito è più vecchio si usa quello aggiunto dallo script di
-- installazione: con mise su Linux, con Scoop su Windows, con Homebrew su macOS.
-- In alternativa indica la sua cartella nella variabile JDTLS_JAVA_HOME. I progetti usano sempre il loro Java.
local function server_java()
  local home = vim.env.JDTLS_JAVA_HOME
  if not home and vim.fn.has("win32") == 1 then
    local folder = vim.fs.joinpath(vim.env.SCOOP or vim.fn.expand("~/scoop"), "apps", "temurin25-jdk", "current")
    home = vim.fn.isdirectory(folder) == 1 and folder or nil
  elseif not home and vim.fn.has("mac") == 1 then
    local found = vim.system({ "/usr/libexec/java_home", "-v", "25" }, { text = true }):wait()
    home = found.code == 0 and vim.trim(found.stdout) or nil
  end
  if not home and vim.fn.executable("mise") == 1 then
    local found = vim.system({ "mise", "where", "java@temurin-25" }, { text = true }):wait()
    home = found.code == 0 and vim.trim(found.stdout) or nil
  end
  local java = home and home .. "/bin/java" .. (vim.fn.has("win32") == 1 and ".exe" or "")
  return java and vim.fn.executable(java) == 1 and java or nil
end

local function project_jdk()
  for _, path in ipairs({ vim.env.JAVA_HOME or "", "/usr/lib/jvm/java-21-openjdk-amd64" }) do
    if path:find("21") and vim.fn.isdirectory(path) == 1 then return path end
  end
end

return {
  {
    "mfussenegger/nvim-jdtls",
    opts = function(_, opts)
      local java, jdk = server_java(), project_jdk()
      if java then table.insert(opts.cmd, "--java-executable=" .. java) end
      if jdk then
        opts.settings = vim.tbl_deep_extend("force", opts.settings or {}, {
          java = { configuration = { runtimes = { { name = "JavaSE-21", path = jdk, default = true } } } },
        })
      end
    end,
  },
}
