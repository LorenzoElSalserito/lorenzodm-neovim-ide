-- Accesso a GitHub con lo strumento ufficiale `gh`: il codice si conferma nel browser.
-- La chiave resta nel portachiavi del sistema, mai in questa configurazione.
local M = { account = nil } -- nil: non ancora verificato, false: nessun accesso
local dialog = function(opts) require("ide.dialog").open(opts) end

local function installed()
  if vim.fn.executable("gh") == 1 then return true end
  dialog({ title = "GitHub CLI Is Missing", text = "Install the program “gh” to connect GitHub. The README explains how. Then open the IDE again.", buttons = { { "Close" } } })
end

function M.check(done)
  if vim.fn.executable("gh") == 0 then M.account = false return done and done(false) end
  vim.system({ "gh", "auth", "status", "--hostname", "github.com" }, { text = true }, vim.schedule_wrap(function(result)
    local text = (result.stdout or "") .. (result.stderr or "")
    M.account = result.code == 0 and (text:match("account (%S+)") or text:match(" as (%S+)")) or false
    vim.cmd.redrawtabline()
    if done then done(M.account) end
  end))
end

function M.login(after)
  if not installed() then return end
  dialog({
    title = "Log In to GitHub",
    text = {
      "1. A one-time code is copied to the clipboard.", "2. Your browser opens on github.com.", "3. Paste the code there and authorize GitHub CLI.", "",
      "Git will use the same login for push and update.",
    },
    buttons = { { "Log In via Browser", function() M.start(type(after) == "function" and after or nil) end }, { "Cancel" } },
  })
end

function M.start(after)
  require("ide.tools").show("terminal")
  local buf, answered = nil, {}
  buf = require("ide.panel").terminal({ "gh", "auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web" }, {
    label = "GitHub",
    on_exit = function(code)
      if code ~= 0 then return vim.notify("GitHub login was not completed", vim.log.levels.WARN) end
      -- Git usa la stessa chiave di gh per github.com.
      vim.system({ "gh", "auth", "setup-git", "--hostname", "github.com" }, {}, vim.schedule_wrap(function()
        M.check(function(account)
          vim.notify(account and "Logged in to GitHub as " .. account or "GitHub login could not be verified")
          if account and after then after() end
        end)
      end))
    end,
  })
  local function answer(id)
    if answered[id] then return end
    answered[id] = true
    vim.defer_fn(function() pcall(vim.fn.chansend, vim.b[buf].terminal_job_id, "\r") end, 300)
  end
  vim.api.nvim_buf_attach(buf, false, { on_lines = function()
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(buf) then return end
      local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      if text:find("Authenticate Git with your GitHub credentials", 1, true) then answer("git") end
      local code = text:match("%f[%w](%w%w%w%w%-%w%w%w%w)%f[%W]")
      if code and text:find("Press Enter", 1, true) and not answered.browser then
        vim.fn.setreg("+", code)
        vim.notify("Code " .. code .. " copied. Paste it in the browser.")
        answer("browser")
      end
    end)
  end })
end

function M.manage()
  if not installed() then return end
  M.check(function(account)
    if not account then return M.login() end
    dialog({
      title = "GitHub Account", text = "Logged in as " .. account .. ".",
      buttons = {
        { "Close" },
        { "Log Out", function()
          vim.system({ "gh", "auth", "logout", "--hostname", "github.com", "--user", account }, { text = true }, vim.schedule_wrap(function(result)
            vim.notify(result.code == 0 and "Logged out of GitHub" or vim.trim(result.stderr or "Log out failed"))
            M.check()
          end))
        end },
      },
    })
  end)
end

local function logged_in(fn)
  if not installed() then return end
  M.check(function(account) if account then fn(account) else M.login(function() fn(M.account) end) end end)
end

-- Crea il repository su GitHub e lo collega a questo progetto. Il push si conferma a parte.
function M.share()
  local git = require("ide.git")
  logged_in(function()
    if not git.root() then return git.init(M.share) end
    vim.ui.input({ prompt = "Repository name: ", default = vim.fs.basename(git.root()) }, function(name)
      if not name or name == "" then return end
      local function create(visibility)
        return function()
          vim.notify("Creating " .. name .. "…")
          vim.system({ "gh", "repo", "create", name, "--" .. visibility, "--source", git.root(), "--remote", "origin" }, { text = true }, vim.schedule_wrap(function(result)
            if result.code ~= 0 then return dialog({ title = "Could Not Create the Repository", text = vim.trim(result.stderr or ""), buttons = { { "Close" } } }) end
            vim.notify("Repository created: " .. vim.trim(result.stdout or name))
            if git.info.unborn then vim.notify("Make the first commit, then push") else git.push() end
          end))
        end
      end
      dialog({
        title = "Share “" .. name .. "” on GitHub", text = "Private: only you and the people you invite can see it. Public: anyone can see it.",
        buttons = { { "Create Private", create("private") }, { "Create Public", create("public") }, { "Cancel" } },
      })
    end)
  end)
end

-- Le pull request esistono solo su un progetto già collegato a GitHub.
function M.pull_requests()
  local git = require("ide.git")
  git.need_root(function()
    git.git({ "remote", "-v" }, function(_, remotes)
      if remotes:find("github.com", 1, true) then return logged_in(function() vim.cmd("Octo pr list") end) end
      require("ide.dialog").open({
        title = "Project Not on GitHub", text = "Pull requests need a repository on GitHub.",
        buttons = { { "Share on GitHub…", M.share }, { "Cancel" } },
      })
    end)
  end)()
end

local function clone(url)
  local name = url:gsub("/+$", ""):match("([^/:]+)$"):gsub("%.git$", "")
  local parent = require("ide.project").home()
  vim.ui.input({ prompt = "Clone into: ", default = parent .. "/" .. name, completion = "dir" }, function(path)
    if not path or path == "" then return end
    path = vim.fs.normalize(path)
    if vim.uv.fs_stat(path) then return vim.notify(path .. " already exists", vim.log.levels.WARN) end
    vim.notify("Cloning " .. name .. "…")
    require("ide.git").git({ "clone", "--", url, path }, { cwd = parent }, function(ok, _, stderr)
      if ok then return require("ide.project").open(path) end
      dialog({
        title = "Clone Failed", text = vim.list_slice(vim.split(stderr, "\n"), 1, 8),
        buttons = { { "Log In to GitHub…", function() M.login(function() clone(url) end) end }, { "Close" } },
      })
    end)
  end)
end

function M.clone()
  local function by_url()
    vim.ui.input({ prompt = "Repository URL: " }, function(url) if url and url:find("%S") then clone(vim.trim(url)) end end)
  end
  M.check(function(account)
    if not account then return by_url() end
    vim.system({ "gh", "repo", "list", "--limit", "200", "--json", "nameWithOwner,url" }, { text = true }, vim.schedule_wrap(function(result)
      local ok, repos = pcall(vim.json.decode, result.stdout or "")
      if result.code ~= 0 or not ok or #repos == 0 then return by_url() end
      table.insert(repos, 1, { nameWithOwner = "Enter a URL…" })
      vim.ui.select(repos, { prompt = "Clone Repository", format_item = function(repo) return repo.nameWithOwner end }, function(repo)
        if repo then if repo.url then clone(repo.url) else by_url() end end
      end)
    end))
  end)
end

return M
