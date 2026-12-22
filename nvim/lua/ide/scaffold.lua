-- Punto di partenza di progetti e file: Nuovo progetto, modelli per il tipo di progetto aperto, pacchetti da aggiungere.
local M = {}
local windows = vim.fn.has("win32") == 1

local function installed(name) return vim.fn.executable(name) == 1 end
local function read(path)
  local handle = io.open(path, "r")
  if not handle then return "" end
  local text = handle:read("*a") or ""
  handle:close()
  return text
end
local function argv(cmd) return windows and vim.list_extend({ "cmd.exe", "/c" }, cmd) or cmd end

-- Esegue i comandi uno dopo l'altro. Al primo che non riesce si ferma e mostra il motivo.
local function sequence(steps, title, done, index)
  index = index or 1
  local step = steps[index]
  if not step then return done() end
  local function failed(text)
    vim.notify("", vim.log.levels.INFO, { id = "ide_scaffold", timeout = 1 })
    require("ide.dialog").open({ title = title .. " did not succeed", text = vim.split(vim.trim(text):sub(-900), "\r?\n"), width = 90 })
  end
  local ok, problem = pcall(vim.system, argv(step.cmd), { cwd = step.cwd, text = true, env = step.env }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then return failed((result.stderr or "") .. "\n" .. (result.stdout or "")) end
    if step.after then step.after(result.stdout or "") end
    sequence(steps, title, done, index + 1)
  end))
  if not ok then failed(tostring(problem)) end
end

-- Modelli -------------------------------------------------------------------------

local function split(text) return vim.split(text, "\n") end
-- La riga con il segno ¦ è quella in cui si comincia a scrivere.
local function fill(text)
  local lines, row = split(text), nil
  for index, line in ipairs(lines) do
    if line:find("¦", 1, true) then lines[index], row = line:gsub("¦", ""), index end
  end
  return lines, row
end

local function csharp(body, using)
  return function(name, dir)
    local namespace = require("ide.dotnet").namespace(dir)
    return fill((using and using .. "\n\n" or "") .. (namespace and "namespace " .. namespace .. ";\n\n" or "") .. body:gsub("NAME", name))
  end
end
local function csharp_test(name, dir)
  local project = require("ide.dotnet").project_of(dir)
  local text = project and read(project.path) or ""
  local using, class, method = nil, "", "[Fact]"
  if text:find("NUnit") then using, method = "using NUnit.Framework;", "[Test]"
  elseif text:find("MSTest") then using, class, method = "using Microsoft.VisualStudio.TestTools.UnitTesting;", "[TestClass]\n", "[TestMethod]"
  else using = "using Xunit;" end
  -- I progetti nuovi dichiarano già questo spazio dei nomi per tutti i file.
  if text:find("<Using Include=") then using = nil end
  return csharp(class .. "public class NAME\n{\n    " .. method .. "\n    public void Works()\n    {\n        ¦\n    }\n}", using)(name, dir)
end

local function dotnet_kinds(dir)
  local dotnet = require("ide.dotnet")
  local project = dotnet.project_of(dir)
  if not project then
    local root = vim.fs.root(dir, function(name) return name:find("%.slnx?$") ~= nil end)
    if not root then return end
  end
  local path = project and project.path or ".csproj"
  if path:find("%.fsproj$") then
    return { { "F# Module…", ".fs", function(name, folder)
      local namespace = dotnet.namespace(folder)
      return fill("module " .. (namespace and namespace .. "." or "") .. name .. "\n\n¦")
    end, after = dotnet.register_fsharp }, { "F# Script…", ".fsx" } }
  elseif path:find("%.vbproj$") then
    return { { "Visual Basic Class…", ".vb", function(name) return fill("Public Class " .. name .. "\n    ¦\nEnd Class") end }, { "Visual Basic Module…", ".vb", function(name) return fill("Module " .. name .. "\n    ¦\nEnd Module") end } }
  end
  local list = {
    { "C# Class…", ".cs", csharp("public class NAME\n{\n    ¦\n}") },
    { "C# Interface…", ".cs", csharp("public interface NAME\n{\n    ¦\n}") },
    { "C# Record…", ".cs", csharp("public record NAME(¦);") },
    { "C# Struct…", ".cs", csharp("public struct NAME\n{\n    ¦\n}") },
    { "C# Enum…", ".cs", csharp("public enum NAME\n{\n    ¦\n}") },
  }
  if project and project.test then list[#list + 1] = { "C# Test…", ".cs", csharp_test } end
  if project and project.web then
    vim.list_extend(list, {
      { "API Controller…", ".cs", csharp('[ApiController]\n[Route("api/[controller]")]\npublic class NAME : ControllerBase\n{\n    [HttpGet]\n    public IActionResult Get()\n    {\n        return Ok();¦\n    }\n}', "using Microsoft.AspNetCore.Mvc;"), suffix = "Controller" },
      { "Razor Component…", ".razor", function(name) return fill("<h3>" .. name .. "</h3>\n\n@code {\n    ¦\n}") end },
      { "Razor Component with Address…", ".razor", function(name) return fill('@page "/' .. name:lower() .. '"\n\n<PageTitle>' .. name .. "</PageTitle>\n\n<h1>" .. name .. "</h1>\n\n@code {\n    ¦\n}") end },
      { "Razor View…", ".cshtml", function(name) return fill('@{\n    ViewData["Title"] = "' .. name .. '";\n}\n\n<h1>@ViewData["Title"]</h1>\n¦') end },
    })
  end
  return list
end

-- Package Java o Kotlin di una cartella dei sorgenti.
function M.package_of(dir)
  dir = vim.fs.normalize(dir) .. "/"
  local path = dir:match("/src/%a+/java/(.*)$") or dir:match("/src/%a+/kotlin/(.*)$") or dir:match("/src/(.*)$")
  path = path and path:gsub("/+$", "")
  return path and path ~= "" and path:gsub("/", ".") or nil
end
local function spring_class(body, imports)
  return function(name, dir)
    local package = M.package_of(dir)
    local subject = name:gsub("Controller$", ""):gsub("Repository$", ""):gsub("Service$", "")
    local text = body:gsub("NAME", name):gsub("SUBJECT", subject):gsub("ADDRESS", subject:lower())
    return fill((package and "package " .. package .. ";\n\n" or "") .. "import " .. table.concat(imports, ";\nimport ") .. ";\n\n" .. text)
  end
end
local WEB, STEREO = "org.springframework.web.bind.annotation.", "org.springframework.stereotype."
local function spring_kinds(dir)
  local root = vim.fs.root(dir, { "pom.xml", "build.gradle", "build.gradle.kts" })
  local build = root and read(root .. "/pom.xml") .. read(root .. "/build.gradle") .. read(root .. "/build.gradle.kts") or ""
  if not build:find("spring%-boot") and not build:find("springframework%.boot") then return end
  local list = {
    { "Spring REST Controller…", ".java", spring_class('@RestController\n@RequestMapping("/ADDRESS")\npublic class NAME {\n\n    @GetMapping\n    public String list() {\n        return "";¦\n    }\n}', { WEB .. "GetMapping", WEB .. "RequestMapping", WEB .. "RestController" }), suffix = "Controller" },
    { "Spring Service…", ".java", spring_class("@Service\npublic class NAME {\n    ¦\n}", { STEREO .. "Service" }), suffix = "Service" },
    { "Spring Component…", ".java", spring_class("@Component\npublic class NAME {\n    ¦\n}", { STEREO .. "Component" }) },
    { "Spring Configuration…", ".java", spring_class("@Configuration\npublic class NAME {\n    ¦\n}", { "org.springframework.context.annotation.Configuration" }) },
    { "Spring Properties…", ".java", spring_class('@ConfigurationProperties("ADDRESS")\npublic record NAME(¦) {\n}', { "org.springframework.boot.context.properties.ConfigurationProperties" }) },
  }
  if build:find("data%-jpa") then
    vim.list_extend(list, {
      { "Spring Entity…", ".java", spring_class("@Entity\npublic class NAME {\n\n    @Id\n    @GeneratedValue\n    private Long id;\n    ¦\n}", { "jakarta.persistence.Entity", "jakarta.persistence.GeneratedValue", "jakarta.persistence.Id" }) },
      { "Spring Repository…", ".java", spring_class("public interface NAME extends JpaRepository<SUBJECT, Long> {\n    ¦\n}", { "org.springframework.data.jpa.repository.JpaRepository" }), suffix = "Repository" },
    })
  end
  list[#list + 1] = { "Spring Test…", ".java", spring_class("@SpringBootTest\nclass NAME {\n\n    @Test\n    void works() {\n        ¦\n    }\n}", { "org.junit.jupiter.api.Test", "org.springframework.boot.test.context.SpringBootTest" }), suffix = "Tests",
    -- I test stanno nella cartella gemella, src/test.
    folder = function(folder) return (vim.fs.normalize(folder):gsub("/src/main/", "/src/test/")) end }
  return list, true
end

-- Spazio dei nomi di PHP, dalle regole PSR-4 di composer.json.
function M.php_namespace(dir)
  local root = vim.fs.root(dir, "composer.json")
  if not root then return end
  local ok, data = pcall(vim.json.decode, read(root .. "/composer.json"), { luanil = { object = true, array = true } })
  if not ok or type(data) ~= "table" then return end
  local best, longest
  for _, section in ipairs({ "autoload", "autoload-dev" }) do
    for prefix, folders in pairs((data[section] or {})["psr-4"] or {}) do
      for _, folder in ipairs(type(folders) == "table" and folders or { folders }) do
        local base = vim.fs.normalize(vim.fs.joinpath(root, folder)):gsub("/+$", "")
        local rest = vim.fs.relpath(base, vim.fs.normalize(dir))
        if rest and (not longest or #base > longest) then
          longest, best = #base, prefix:gsub("\\+$", "") .. (rest ~= "." and "\\" .. rest:gsub("/", "\\") or "")
        end
      end
    end
  end
  return best
end
local function php(body, uses)
  return function(name, dir)
    local namespace = M.php_namespace(dir)
    return fill("<?php\n\n" .. (namespace and "namespace " .. namespace .. ";\n\n" or "") .. (uses and uses .. "\n\n" or "") .. body:gsub("NAME", name))
  end
end
-- File creato da un comando del framework, che conosce già cartelle e modelli giusti.
local function generated(label, root, cmd, found)
  return { label, "", run = function(name)
    local path
    sequence({ { cmd = vim.list_extend(vim.deepcopy(cmd), { name }), cwd = root, after = function(output)
      -- Symfony scrive i percorsi come collegamenti del terminale: resta solo il testo.
      path = output:gsub("\27%]8;.-\27\\", ""):gsub("\27%[[%d;]*m", ""):match(found)
    end } }, label:gsub("…", ""), function()
      if path then require("ide.actions").edit(vim.fs.joinpath(root, (path:gsub("\\", "/")))) end
    end)
  end }
end
local function php_kinds(dir)
  local root = vim.fs.root(dir, { "artisan", "composer.json" })
  if not root then return end
  local list = {
    { "PHP Class…", ".php", php("class NAME\n{\n    ¦\n}") },
    { "PHP Interface…", ".php", php("interface NAME\n{\n    ¦\n}") },
    { "PHP Trait…", ".php", php("trait NAME\n{\n    ¦\n}") },
    { "PHP Enum…", ".php", php("enum NAME: string\n{\n    ¦\n}") },
  }
  if vim.uv.fs_stat(root .. "/artisan") then
    local function artisan(label, ...)
      list[#list + 1] = generated(label, root, vim.list_extend({ "php", "artisan", "--no-ansi", "--no-interaction" }, { ... }), "%[(.-)%]")
    end
    list[#list + 1] = false
    artisan("Laravel Controller…", "make:controller")
    artisan("Laravel Model and Migration…", "make:model", "--migration")
    artisan("Laravel Migration…", "make:migration")
    artisan("Laravel Form Request…", "make:request")
    artisan("Laravel Middleware…", "make:middleware")
    artisan("Laravel Job…", "make:job")
    artisan("Laravel Command…", "make:command")
    artisan("Laravel Test…", "make:test")
    artisan("Blade View…", "make:view")
  else
    list[#list + 1] = { "PHPUnit Test…", ".php", php("class NAME extends TestCase\n{\n    public function testWorks(): void\n    {\n        ¦\n    }\n}", "use PHPUnit\\Framework\\TestCase;"), suffix = "Test" }
    local composer = read(root .. "/composer.json")
    if composer:find("symfony/framework-bundle", 1, true) then
      list[#list + 1] = false
      if composer:find("symfony/maker-bundle", 1, true) then
        local function console(label, ...) list[#list + 1] = generated(label, root, { "php", "bin/console", "--no-ansi", "--no-interaction", ... }, "created:%s*(%S+)") end
        console("Symfony Controller…", "make:controller")
        console("Symfony Command…", "make:command")
        console("Symfony Form…", "make:form")
      end
      list[#list + 1] = { "Twig Template…", ".html.twig", function(name) return fill("{% extends 'base.html.twig' %}\n\n{% block title %}" .. name .. "{% endblock %}\n\n{% block body %}\n    ¦\n{% endblock %}") end }
    end
  end
  return list
end

-- Modelli adatti alla cartella. Il secondo valore è vero se restano utili anche quelli di Java.
function M.kinds(dir)
  for _, find in ipairs({ dotnet_kinds, spring_kinds, php_kinds }) do
    local list, java = find(dir)
    if list then return list, java end
  end
  return {}, true
end

-- Nuovo progetto --------------------------------------------------------------------

local function plain(name) return (name:gsub("[^%w_.-]+", "")) end

local function dotnet(template, extra)
  return function(path, name)
    name = plain(name)
    local inner = vim.fs.joinpath(path, name)
    return {
      { cmd = { "dotnet", "new", "gitignore", "-o", path } },
      { cmd = { "dotnet", "new", "sln", "-n", name, "-o", path } },
      { cmd = vim.list_extend({ "dotnet", "new", template, "-n", name, "-o", inner }, extra or {}) },
      { cmd = { "dotnet", "sln", "add", inner }, cwd = path },
    }
  end
end

-- Versione di Java del computer, tra quelle proposte da Spring.
local function java_version()
  local ok, result = pcall(function() return vim.system({ "java", "-version" }, { text = true }):wait(5000) end)
  local major = ok and tonumber((result.stderr or ""):match('version "(%d+)')) or 21
  for _, version in ipairs({ 25, 21, 17 }) do if major >= version then return version end end
  return 17
end
local SETS = {
  { "REST API", "web,validation,actuator,devtools" },
  { "REST API with a database", "web,validation,data-jpa,h2,actuator,devtools" },
  { "Web pages with Thymeleaf", "web,thymeleaf,validation,devtools" },
  { "Web pages with login", "web,thymeleaf,security,validation,devtools" },
  { "Other parts…" },
}
local function spring(kind)
  return function(path, name, ready)
    local id = plain(name):lower():gsub("[_.]", "-")
    local package = "org.example." .. id:gsub("[^%w]", ""):gsub("^%d+", "")
    local function go(parts)
      local archive = vim.fn.tempname() .. ".tgz"
      local cmd = { "curl", "-fsSL", "--retry", "2", "-G", "https://start.spring.io/starter.tgz", "-o", archive }
      for key, value in vim.spairs({ type = kind, language = "java", groupId = "org.example", artifactId = id, name = id, packageName = package, javaVersion = tostring(java_version()), dependencies = parts }) do
        vim.list_extend(cmd, { "--data-urlencode", key .. "=" .. value })
      end
      vim.fn.mkdir(path, "p")
      ready({ { cmd = cmd }, { cmd = { "tar", "-xzf", archive, "-C", path }, after = function() vim.uv.fs_unlink(archive) end } })
    end
    vim.ui.select(SETS, { prompt = "What It Contains", format_item = function(item) return item[1] end }, function(item)
      if not item then return end
      if item[2] then return go(item[2]) end
      vim.ui.input({ prompt = "Parts, separated by commas: ", default = "web" }, function(parts) if parts and parts:find("%S") then go((parts:gsub("%s+", ""))) end end)
    end)
  end
end

local function composer(package, more)
  return function(path)
    local steps = { { cmd = { "composer", "create-project", "--no-interaction", "--prefer-dist", package, path } } }
    for _, step in ipairs(more or {}) do steps[#steps + 1] = { cmd = step, cwd = path } end
    return steps
  end
end

function M.projects()
  local list = { { "Empty folder", function() return {} end } }
  local function add(needs, items) if installed(needs) then vim.list_extend(list, items) end end
  add("dotnet", {
    { ".NET: console program", dotnet("console") },
    { ".NET: web API", dotnet("webapi") },
    { ".NET: web API with controllers", dotnet("webapi", { "--use-controllers" }) },
    { ".NET: Blazor web app", dotnet("blazor") },
    { ".NET: web app with Razor Pages", dotnet("webapp") },
    { ".NET: web app with MVC", dotnet("mvc") },
    { ".NET: background service", dotnet("worker") },
    { ".NET: gRPC service", dotnet("grpc") },
    { ".NET: library", dotnet("classlib") },
    { ".NET: tests with xUnit", dotnet("xunit") },
    { ".NET: console program in F#", dotnet("console", { "-lang", "F#" }) },
    { ".NET: console program in Visual Basic", dotnet("console", { "-lang", "VB" }) },
  })
  if windows then add("dotnet", { { ".NET: WPF window", dotnet("wpf") }, { ".NET: Windows Forms window", dotnet("winforms") } }) end
  add("java", { { "Spring Boot with Maven", spring("maven-project") }, { "Spring Boot with Gradle", spring("gradle-project") } })
  add("composer", {
    { "Laravel", composer("laravel/laravel") },
    { "Symfony: web app", composer("symfony/skeleton", { { "composer", "require", "--no-interaction", "webapp" } }) },
    { "Symfony: API or service", composer("symfony/skeleton") },
    { "PHP library", function(path, name)
      vim.fn.mkdir(path .. "/src", "p")
      local id = plain(name):lower()
      return { { cmd = { "composer", "init", "--no-interaction", "--name=example/" .. id, "--autoload=src/", "--require-dev=phpunit/phpunit:*" }, cwd = path }, { cmd = { "composer", "install", "--no-interaction" }, cwd = path } }
    end },
  })
  return list
end

function M.new_project()
  local project = require("ide.project")
  vim.ui.select(M.projects(), { prompt = "New Project", format_item = function(item) return item[1] end }, function(kind)
    if not kind then return end
    vim.fn.mkdir(project.home(), "p")
    vim.ui.input({ prompt = "New project: ", default = vim.fn.fnamemodify(project.home(), ":~") .. "/", completion = "dir" }, function(path)
      if not path or path:sub(-1) == "/" or path == "" then return end
      path = vim.fs.normalize(path)
      local name = vim.fs.basename(path)
      -- I programmi che creano i progetti scrivono solo in una cartella nuova o vuota.
      if kind[1] ~= "Empty folder" and vim.uv.fs_stat(path) and vim.fs.dir(path)() then
        return vim.notify("“" .. name .. "” already exists and is not empty. Choose another name.", vim.log.levels.WARN)
      end
      local function create(steps)
        if #steps > 0 then vim.notify("Creating " .. name .. "… It can take a minute.", vim.log.levels.INFO, { id = "ide_scaffold", title = kind[1], timeout = false }) end
        sequence(steps, kind[1], function()
          vim.fn.mkdir(path, "p")
          if #steps > 0 then vim.notify(name .. " is ready", vim.log.levels.INFO, { id = "ide_scaffold", title = kind[1], timeout = 3000 }) end
          project.open(path)
        end)
      end
      local steps = kind[2](path, name, create)
      if steps then create(steps) end
    end)
  end)
end

-- Aggiungi un pacchetto ---------------------------------------------------------------

function M.package_command(from)
  local dotnet = require("ide.dotnet")
  local root = vim.fs.root(from, function(name) return name:find("%.%a+proj$") ~= nil or vim.tbl_contains({ "composer.json", "package.json", "Cargo.toml", "go.mod" }, name) end)
  if not root then return end
  local own = dotnet.project_of(from)
  if own and own.dir == vim.fs.normalize(root) then return { "dotnet", "add", own.path, "package" }, root, "NuGet package" end
  for _, item in ipairs({
    { "composer.json", { "composer", "require" }, "Composer package" }, { "package.json", { "npm", "install" }, "npm package" },
    { "Cargo.toml", { "cargo", "add" }, "crate" }, { "go.mod", { "go", "get" }, "Go module" },
  }) do
    if vim.uv.fs_stat(vim.fs.joinpath(root, item[1])) then return item[2], root, item[3] end
  end
end
function M.add_package()
  local win = require("ide.actions").source_win()
  local from = win and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)) or vim.fn.getcwd()
  local cmd, root, label = M.package_command(from)
  if not cmd then cmd, root, label = M.package_command(vim.fn.getcwd()) end
  if not cmd then return vim.notify("This project keeps its packages in a file: write them there, for example in pom.xml") end
  vim.ui.input({ prompt = "Name of the " .. label .. ": " }, function(name)
    if not name or not name:find("%S") then return end
    name = vim.trim(name)
    require("ide.run").start_task(cmd, name, root)
  end)
end

return M
