-- Mostra nel pannello Run l'uscita di ogni attività di overseer, da qualunque parte sia stata avviata.
return {
  desc = "Show the output in the Run panel",
  constructor = function()
    return {
      on_start = function(_, task)
        local cmd = type(task.cmd) == "table" and table.concat(task.cmd, " ") or task.cmd
        if task.strategy.term_id then pcall(vim.api.nvim_chan_send, task.strategy.term_id, "\27[2m" .. cmd:gsub("\n", " ") .. "\27[0m\r\n") end
        vim.schedule(function() require("ide.panel").task(task) end)
      end,
      on_complete = function() vim.schedule(function() vim.cmd("redrawtabline | redrawstatus!") end) end,
      on_dispose = function() vim.schedule(function() vim.cmd("redrawstatus!") end) end,
    }
  end,
}
