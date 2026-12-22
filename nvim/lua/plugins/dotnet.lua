-- C#, F#, Visual Basic, Razor e Blazor. Senza l'SDK di .NET resta solo la colorazione.
local sdk = require("ide.dotnet").modern()
local windows = vim.fn.has("win32") == 1
local targets = not windows and { EnableWindowsTargeting = "true" } or {}

-- Per i file Razor il server risponde a ogni tipo di controllo con gli stessi errori: ne basta uno.
local function repeated(uri, kind)
  return (uri:find("%.razor$") or uri:find("%.cshtml$")) and kind ~= "DocumentCompilerSemantic"
end

vim.filetype.add({
  extension = { xaml = "xml", axaml = "xml", props = "xml", targets = "xml", resx = "xml", nuspec = "xml", ruleset = "xml", pubxml = "xml" },
  filename = { ["nuget.config"] = "xml", ["NuGet.Config"] = "xml", ["NuGet.config"] = "xml", ["app.config"] = "xml", ["App.config"] = "xml", ["web.config"] = "xml", ["Web.config"] = "xml", ["packages.config"] = "xml" },
})

return {
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "c_sharp", "fsharp", "razor", "xml" } } },
  { "mason-org/mason.nvim", opts = { ensure_installed = { "roslyn-language-server", "csharpier", "fantomas", "netcoredbg" } } },
  {
    "seblyng/roslyn.nvim",
    ft = { "cs", "razor" },
    cond = sdk,
    opts = {},
    -- Prima che il plugin si carichi: appena caricato avvia già il server per il file aperto.
    init = function()
      local server = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin", "roslyn-language-server" .. (windows and ".cmd" or ""))
      vim.lsp.config("roslyn", {
        -- Il server si chiude insieme all'editor: di suo resterebbe acceso un quarto d'ora, con tutta la sua memoria.
        cmd = { server, "--stdio", "--clientProcessId", tostring(vim.uv.os_getpid()), "--extensionLogDirectory", vim.fs.joinpath(vim.fn.stdpath("log"), "roslyn") },
        cmd_env = targets,
        handlers = {
          ["textDocument/diagnostic"] = function(err, result, ctx)
            if result and result.items and repeated(ctx.params.textDocument.uri, ctx.params.identifier) then result.items = {} end
            return vim.lsp.handlers["textDocument/diagnostic"](err, result, ctx)
          end,
          ["workspace/diagnostic"] = function(err, result, ctx)
            for _, report in ipairs(result and result.items or {}) do
              if report.items and repeated(report.uri, ctx.params.identifier) then report.items = {} end
            end
            return vim.lsp.handlers["workspace/diagnostic"](err, result, ctx)
          end,
        },
        settings = {
          ["csharp|background_analysis"] = { dotnet_analyzer_diagnostics_scope = "openFiles", dotnet_compiler_diagnostics_scope = "fullSolution" },
          ["csharp|completion"] = { dotnet_show_completion_items_from_unimported_namespaces = true, dotnet_show_name_completion_suggestions = true },
          ["csharp|code_lens"] = { dotnet_enable_references_code_lens = false, dotnet_enable_tests_code_lens = false },
          ["csharp|inlay_hints"] = {
            csharp_enable_inlay_hints_for_types = true, csharp_enable_inlay_hints_for_implicit_variable_types = true, csharp_enable_inlay_hints_for_lambda_parameter_types = true,
            dotnet_enable_inlay_hints_for_parameters = true, dotnet_enable_inlay_hints_for_literal_parameters = true,
            dotnet_suppress_inlay_hints_for_parameters_that_match_argument_name = true, dotnet_suppress_inlay_hints_for_parameters_that_match_method_intent = true,
          },
          ["csharp|symbol_search"] = { dotnet_search_reference_assemblies = true },
        },
      })
    end,
  },
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        -- Lo stesso server di C# parte già da roslyn.nvim, che gestisce anche Razor.
        roslyn_ls = { enabled = false },
        fsautocomplete = { enabled = sdk, cmd_env = targets },
        -- File di progetto, XAML, pom.xml e tutti gli altri XML.
        lemminx = { settings = { xml = { server = { workDir = vim.fs.joinpath(vim.fn.stdpath("cache"), "lemminx") } } } },
      },
    },
  },
  {
    "stevearc/conform.nvim",
    opts = { formatters_by_ft = { cs = { "csharpier" }, fsharp = { "fantomas" } } },
  },
  {
    "mfussenegger/nvim-dap",
    opts = function()
      local dap = require("dap")
      dap.adapters.netcoredbg = function(done)
        local command = vim.fn.exepath("netcoredbg")
        done({ type = "executable", command = command ~= "" and command or "netcoredbg", args = { "--interpreter=vscode" }, options = { detached = false } })
      end
      -- Qui arriva Debug With…: il pulsante e F5 passano da lua/ide/dotnet.lua, che prima compila.
      local configurations = {
        { type = "netcoredbg", name = "Attach to a running program", request = "attach", processId = function() return require("dap.utils").pick_process() end },
      }
      for _, language in ipairs({ "cs", "fsharp", "vb", "razor" }) do dap.configurations[language] = configurations end
    end,
  },
  {
    "nvim-neotest/neotest",
    optional = true,
    dependencies = { "Nsidorenco/neotest-vstest" },
    init = function()
      vim.g.neotest_vstest = {
        broad_recursive_discovery = false,
        dap_settings = { type = "netcoredbg" },
        timeout_ms = 60000,
      }
    end,
    opts = { adapters = { ["neotest-vstest"] = {} } },
  },
}
