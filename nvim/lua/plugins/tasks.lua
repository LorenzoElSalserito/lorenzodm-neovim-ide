-- Attività dei progetti: overseer le esegue, lua/ide/tasks.lua le trova e lua/ide/run.lua le collega al pulsante Run.
return {
  {
    "stevearc/overseer.nvim",
    cmd = { "OverseerOpen", "OverseerClose", "OverseerToggle", "OverseerRun", "OverseerShell", "OverseerTaskAction" },
    keys = {
      { "<leader>oo", function() require("ide.run").choose() end, desc = "Run Task" },
      { "<leader>ow", "<cmd>OverseerToggle! right<cr>", desc = "Task List" },
      { "<leader>ot", "<cmd>OverseerTaskAction<cr>", desc = "Task Action" },
    },
    opts = {
      dap = false, -- si attiva sotto, solo quando serve il debugger
      -- Queste le trova già lua/ide/tasks.lua, con le regole per i lavori pesanti.
      disable_template_modules = { "overseer.template.npm", "overseer.template.make", "overseer.template.cargo", "overseer.template.just" },
      task_list = {
        max_width = { 60, 0.35 },
        min_width = { 44, 0.2 },
        separator = "",
        keymaps = { ["<C-j>"] = false, ["<C-k>"] = false },
        -- Nome con il suo stato, sotto la durata e l'ultima riga scritta dal programma.
        render = function(task)
          local render = require("overseer.render")
          local icon, hl = unpack(({
            RUNNING = { "\u{eb2c}", "IdeTitleRun" }, SUCCESS = { "\u{eab2}", "IdeTitleRun" }, FAILURE = { "\u{ea76}", "IdeTitleStop" },
          })[task.status] or { "\u{ead7}", "IdeTitleDim" })
          local time = vim.list_extend({ { "    ", "Comment" } }, render.duration(task, { hl_group = "Comment" }))
          for _, chunk in ipairs(render.time_since_completed(task, { hl_group = "Comment" })) do vim.list_extend(time, { { "  ", "Comment" }, chunk }) end
          local lines = { { { "  " .. icon .. " ", hl }, { task.name, "Normal" } }, time }
          for _, line in ipairs(render.output_lines(task, { num_lines = 1, prefix = "    ", prefix_hl_group = "Comment" })) do lines[#lines + 1] = line end
          return lines
        end,
      },
      component_aliases = {
        default = { "on_exit_set_status", { "on_complete_dispose", require_view = { "SUCCESS", "FAILURE" } }, "ide_panel" },
      },
    },
    config = function(_, opts)
      local overseer = require("overseer")
      overseer.setup(opts)
      if vim.fn.has("win32") == 1 then require("ide.windows").hold_tasks(overseer) end
      overseer.register_template(require("ide.run").provider)
      overseer.add_template_hook(nil, function(task)
        if not (task.metadata and task.metadata.ide) and task.cmd then task.cmd = require("ide.tasks").guard(task.cmd, task.name or "") end
      end)
    end,
  },
  { "folke/which-key.nvim", optional = true, opts = { spec = { { "<leader>o", group = "tasks" } } } },
  {
    "mfussenegger/nvim-dap",
    optional = true,
    opts = function()
      require("overseer").enable_dap()
      if vim.fn.has("win32") == 1 then require("ide.adapters").setup() end
    end,
  },
}
