-- Linguaggi nella versione in pacchetto. Il pacchetto contiene l'editor; programmi e strumenti dei linguaggi, che pesano
-- alcuni GB e cambiano da persona a persona, si scaricano da qui. Con lo script di installazione ci sono già tutti.
local M = {}
local bundle, state = require("ide.bundle"), require("ide.state")
local downloading = false

local function say(text, level, stay)
  vim.notify(text, level or vim.log.levels.INFO, { id = "ide_languages", title = "Languages", timeout = not stay and 6000 or false })
end

-- Scarica gli strumenti che mancano per i linguaggi presenti su questo computer. L'editor si può usare nel frattempo.
function M.download()
  if downloading then return end
  downloading = true
  say("Reading the list of tools…", nil, true)
  require("ide.check").download(function(done, total, name)
    say(name and ("Language tools: %d of %d\n%s"):format(done, total, name) or ("Language tools to download: %d"):format(total), nil, true)
  end, function(failed)
    downloading = false
    if #failed == 0 then return say("The language tools are ready") end
    say("Not downloaded: " .. table.concat(failed, ", ") .. ".\nThey are tried again at the next start.", vim.log.levels.WARN)
  end)
end

-- Installa i linguaggi con lo script del pacchetto, in un terminale: può chiedere la password.
function M.command()
  local folder = vim.fs.joinpath(bundle.root, "setup")
  if vim.fn.has("win32") == 1 then
    return { "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (vim.fs.joinpath(folder, "install.ps1"):gsub("/", "\\")), "-Languages" }
  end
  return { "bash", vim.fs.joinpath(folder, "install.sh"), "--languages" }
end

function M.programs()
  require("ide.panel").terminal(M.command(), { label = "Languages", on_exit = function(code)
    if code ~= 0 then return end
    require("ide.dialog").open({
      title = "The languages are installed",
      text = "Close Neovim IDE and open it again. It will find them and download their tools.",
      buttons = { { "Close Now", function() vim.cmd("confirm qall") end }, { "Not Now" } },
    })
  end })
end

function M.ask()
  local missing = #require("ide.check").missing()
  local function choose(value, action)
    return function()
      state.set("languages", value)
      if action then action() end
    end
  end
  require("ide.dialog").open({
    title = "Set up the languages",
    width = 78,
    text = {
      "You can already open, edit and search files. To complete, run and debug code the editor also needs the tools of each language.",
      "",
      "Everything: installs Python, Node.js, Java, .NET, Go, Rust, PHP and all their tools. It needs about 8 GB and can take half an hour.",
      missing > 0 and ("Only Tools: downloads the %d tools for the languages already on this computer."):format(missing)
        or "Only Tools: the languages already on this computer have all their tools.",
      "",
      "You can come back here from Tools, Set Up Languages.",
    },
    buttons = {
      { "Everything", choose("ready", M.programs) },
      { "Only Tools", choose("ready", M.download) },
      { "Later", choose("later") },
    },
  })
end

function M.setup()
  if not bundle.root or not require("ide.project").gui() then return end
  vim.defer_fn(function()
    local choice = state.get("languages")
    if not choice then return M.ask() end
    if choice == "ready" and #require("ide.check").missing() > 0 then M.download() end
  end, 1500)
end

return M
