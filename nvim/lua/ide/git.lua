-- Operazioni Git avviate da menu e pulsanti. Commit e push partono solo da un'azione esplicita.
local M = { info = { files = {}, ahead = 0, behind = 0 } }
local dialog = function(opts) require("ide.dialog").open(opts) end

function M.root() return vim.fs.root(vim.fn.getcwd(), ".git") end

-- opts: stdin, paths (elenco passato a git senza interpretare caratteri speciali), cwd
function M.git(args, opts, done)
  if type(opts) == "function" then opts, done = {}, opts end
  local cmd = { "git" }
  if opts.paths then
    table.insert(cmd, "--literal-pathspecs")
    args = vim.list_extend(vim.deepcopy(args), { "--pathspec-from-file=-", "--pathspec-file-nul" })
    opts.stdin = table.concat(opts.paths, "\0") .. "\0"
  end
  vim.list_extend(cmd, args)
  local ok = pcall(vim.system, cmd, {
    cwd = opts.cwd or M.root() or vim.fn.getcwd(), text = true, stdin = opts.stdin,
    env = { GIT_TERMINAL_PROMPT = "0", LC_ALL = "C" },
  }, vim.schedule_wrap(function(result)
    if done then done(result.code == 0, vim.trim(result.stdout or ""), vim.trim(result.stderr or ""), result.stdout or "") end
  end))
  if not ok then vim.notify("Git is not installed or not in PATH", vim.log.levels.ERROR) end
end

local function parse(raw)
  local info = { files = {}, ahead = 0, behind = 0 }
  local parts, index = vim.split(raw, "\0", { plain = true }), 1
  while parts[index] do
    local line = parts[index]
    local kind = line:sub(1, 1)
    if kind == "#" then
      info.branch = line:match("^# branch%.head (.+)") or info.branch
      info.upstream = line:match("^# branch%.upstream (.+)") or info.upstream
      info.oid = line:match("^# branch%.oid (.+)") or info.oid
      local ahead, behind = line:match("^# branch%.ab %+(%d+) %-(%d+)")
      if ahead then info.ahead, info.behind = tonumber(ahead), tonumber(behind) end
    elseif kind == "?" then
      table.insert(info.files, { path = line:sub(3), status = "untracked" })
    elseif kind == "1" or kind == "2" or kind == "u" then
      local fields = kind == "1" and 8 or kind == "2" and 9 or 10
      local path = line:match("^" .. ("%S+ "):rep(fields) .. "(.+)$")
      local xy = line:sub(3, 4)
      local status = kind == "u" and "conflict" or xy:find("D") and "deleted" or xy:sub(1, 1) == "A" and "added" or kind == "2" and "renamed" or "modified"
      local file = { path = path, status = status }
      if kind == "2" then
        index = index + 1
        file.from = parts[index]
      end
      if path then table.insert(info.files, file) end
    end
    index = index + 1
  end
  info.unborn = info.oid == "(initial)"
  return info
end

local busy, again
local listeners = {}
function M.on_change(fn) listeners[#listeners + 1] = fn end
local function changed() for _, fn in ipairs(listeners) do fn() end end

function M.refresh()
  if busy then again = true return end
  if not M.root() then
    M.info = { files = {}, ahead = 0, behind = 0 }
    return changed()
  end
  busy = true
  M.git({ "status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all" }, function(ok, _, _, raw)
    busy = false
    if ok then M.info = parse(raw) end
    changed()
    if again then again = false M.refresh() end
  end)
end

-- Dopo un'operazione che cambia i file sul disco.
local function reload()
  vim.cmd("silent! checktime")
  M.refresh()
end

local function failed(title, stderr)
  dialog({ title = title, text = vim.list_slice(vim.split(stderr ~= "" and stderr or "Git did not explain the problem.", "\n"), 1, 14), width = 80, buttons = { { "Close" } } })
end

local function needs_login(stderr)
  for _, pattern in ipairs({ "could not read Username", "Authentication failed", "terminal prompts disabled", "Permission denied", "Repository not found", "403" }) do
    if stderr:find(pattern, 1, true) then return true end
  end
end
local function remote_failed(title, stderr, retry)
  if not needs_login(stderr) then return failed(title, stderr) end
  dialog({
    title = title,
    text = { "GitHub did not accept the request. Log in with an account that can access this repository.", "", vim.split(stderr, "\n")[1] },
    buttons = { { "Log In to GitHub…", function() require("ide.github").login(retry) end }, { "Cancel" } },
  })
end

function M.init(done)
  M.git({ "init", "-b", "main" }, { cwd = vim.fn.getcwd() }, function(ok, _, stderr)
    if not ok then return failed("Could Not Create the Repository", stderr) end
    vim.notify("Git repository created")
    M.refresh()
    if done then done() end
  end)
end

local function need_root(fn)
  return function(...)
    if M.root() then return fn(...) end
    dialog({
      title = "No Git Repository", text = "This project is not under version control yet.",
      buttons = { { "Create Git Repository", M.init }, { "Cancel" } },
    })
  end
end

-- Le azioni che hanno senso solo dentro un repository propongono di crearlo.
M.need_root = need_root
function M.need_commits(fn)
  return need_root(function(...)
    local args = { ... }
    M.git({ "rev-parse", "--verify", "--quiet", "HEAD" }, function(ok)
      if ok then return fn(unpack(args)) end
      vim.notify("No commits yet. The history starts with your first commit.")
    end)
  end)
end

-- Nome ed email compaiono in ogni commit: se mancano si chiedono una volta sola.
local function identity(done)
  M.git({ "config", "user.name" }, function(_, name)
    M.git({ "config", "user.email" }, function(_, email)
      if name ~= "" and email ~= "" then return done() end
      vim.ui.input({ prompt = "Your name for commits: ", default = name }, function(new_name)
        if not new_name or new_name == "" then return end
        vim.ui.input({ prompt = "Your email for commits: ", default = email }, function(new_email)
          if not new_email or new_email == "" then return end
          M.git({ "config", "--global", "user.name", new_name }, function()
            M.git({ "config", "--global", "user.email", new_email }, function() done() end)
          end)
        end)
      end)
    end)
  end)
end

-- Registra i file scelti, qualunque cosa ci sia già nell'area di stage. files: voci di M.info.files
function M.commit(files, message, opts, done)
  identity(function()
    vim.cmd("silent! wall")
    for _, file in ipairs(files) do
      local path = M.root() .. "/" .. file.path
      if file.status == "conflict" and vim.fn.filereadable(path) == 1 and vim.iter(vim.fn.readfile(path)):any(function(line) return line:sub(1, 7) == "<<<<<<<" end) then
        return dialog({
          title = "Conflicts Still Open", text = file.path .. " still contains both versions. Choose which one to keep, then commit.",
          buttons = { { "Show Conflicts", function() require("ide.conflict").list() end }, { "Cancel" } },
        })
      end
    end
    local paths = {}
    for _, file in ipairs(files) do
      paths[#paths + 1] = file.path
      if file.from then paths[#paths + 1] = file.from end
    end
    local text = vim.fn.tempname()
    vim.fn.writefile(vim.split(message, "\n"), text)
    local function finish(ok, _, stderr, raw)
      vim.fn.delete(text)
      reload()
      if not ok then return failed("Commit Failed", stderr ~= "" and stderr or raw) end
      vim.notify(("%d file%s committed: %s"):format(#files, #files == 1 and "" or "s", vim.split(message, "\n")[1]))
      done()
    end
    local args = { "commit", "-F", text }
    if opts.amend then table.insert(args, "--amend") end
    if #paths == 0 then return M.git(vim.list_extend(args, { "--only" }), finish) end
    M.git({ "add", "-A" }, { paths = paths }, function(added, _, stderr)
      if not added then return finish(false, "", stderr) end
      -- Durante un merge Git accetta solo il commit completo.
      if vim.uv.fs_stat(M.root() .. "/.git/MERGE_HEAD") then return M.git(args, finish) end
      table.insert(args, "--only")
      M.git(args, { paths = paths }, finish)
    end)
  end)
end

M.push = need_root(function()
  M.git({ "remote" }, function(_, remotes)
    if remotes == "" then
      return dialog({
        title = "No Remote Repository", text = "This project is only on this computer. Publish it on GitHub, or connect a repository that already exists.",
        buttons = {
          { "Share on GitHub…", function() require("ide.github").share() end },
          { "Add Remote…", function()
            vim.ui.input({ prompt = "Repository URL: " }, function(url)
              if url and url ~= "" then M.git({ "remote", "add", "origin", url }, function(ok, _, stderr) if ok then M.push() else failed("Could Not Add the Remote", stderr) end end) end
            end)
          end },
          { "Cancel" },
        },
      })
    end
    M.git({ "branch", "--show-current" }, function(_, branch)
      if branch == "" then return failed("Nothing to Push", "No branch is checked out. Create a branch first.") end
      M.git({ "for-each-ref", "--format=%(upstream:remotename)%09%(upstream:lstrip=3)", "refs/heads/" .. branch }, function(_, upstream)
        local remote, target = upstream:match("^(%S+)\t(%S+)$")
        local new = not remote
        remote, target = remote or (vim.split(remotes, "\n")[1]), target or branch
        local range = new and { "HEAD", "--not", "--remotes=" .. remote } or { remote .. "/" .. target .. "..HEAD" }
        M.git(vim.list_extend({ "log", "--format=%h  %s", "--max-count=200" }, range), function(ok, log)
          local commits = ok and log ~= "" and vim.split(log, "\n") or {}
          if #commits == 0 and not new then return vim.notify("Everything is already on " .. remote .. "/" .. target) end
          if M.info.unborn then return failed("Nothing to Push", "Make the first commit, then push.") end
          local text = { branch .. "  →  " .. remote .. "/" .. target .. (new and "  (new branch)" or ""), "" }
          vim.list_extend(text, vim.list_slice(commits, 1, 10))
          if #commits > 10 then text[#text + 1] = ("…and %d more"):format(#commits - 10) end
          dialog({
            title = ("Push %d Commit%s"):format(#commits, #commits == 1 and "" or "s"), text = text, width = 80,
            buttons = { { "Push", function()
              vim.notify("Pushing to " .. remote .. "…")
              local args = { "push", remote, "HEAD:refs/heads/" .. target }
              if new then table.insert(args, 2, "-u") end
              M.git(args, function(pushed, _, stderr)
                M.refresh()
                if pushed then return vim.notify("Pushed to " .. remote .. "/" .. target) end
                if stderr:find("fetch first", 1, true) or stderr:find("non-fast-forward", 1, true) then
                  return dialog({
                    title = "Push Rejected", text = "The remote branch has commits that you do not have. Update the project, then push again.",
                    buttons = { { "Update Project", function() M.update(M.push) end }, { "Cancel" } },
                  })
                end
                remote_failed("Push Failed", stderr, M.push)
              end)
            end }, { "Cancel" } },
          })
        end)
      end)
    end)
  end)
end)

M.update = need_root(function(done)
  vim.cmd("silent! wall")
  vim.notify("Updating…")
  local function finish(ok, _, stderr)
    reload()
    if not ok then return failed("Update Failed", stderr) end
    vim.notify("Project is up to date")
    if type(done) == "function" then done() end
  end
  M.git({ "pull", "--ff-only" }, function(ok, out, stderr)
    if ok then return finish(true, out, "") end
    if stderr:find("Not possible to fast-forward", 1, true) or stderr:find("divergent", 1, true) or stderr:find("Diverging", 1, true) then
      return dialog({
        title = "Update Project", text = "You and the remote branch both have new commits. Merge keeps both histories. Rebase puts your commits on top.",
        buttons = {
          { "Merge", function() M.git({ "pull", "--no-rebase", "--no-edit" }, finish) end },
          { "Rebase", function() M.git({ "pull", "--rebase" }, finish) end },
          { "Cancel" },
        },
      })
    end
    if stderr:find("no tracking information", 1, true) then return vim.notify("This branch is not on the remote yet. Push it first.") end
    remote_failed("Update Failed", stderr, M.update)
  end)
end)

M.fetch = need_root(function()
  M.git({ "fetch", "--all", "--prune" }, function(ok, _, stderr)
    M.refresh()
    if ok then vim.notify("Fetched") else remote_failed("Fetch Failed", stderr, M.fetch) end
  end)
end)

function M.switch(branch, remote)
  vim.cmd("silent! wall")
  M.git(remote and { "switch", "--track", branch } or { "switch", branch }, function(ok, _, stderr)
    if ok then vim.notify("Switched to " .. branch) else failed("Could Not Switch Branch", stderr) end
    reload()
  end)
end

M.new_branch = need_root(function()
  vim.ui.input({ prompt = "New branch: " }, function(name)
    if not name or name == "" then return end
    M.git({ "switch", "-c", name }, function(ok, _, stderr)
      if ok then vim.notify("Created " .. name) else failed("Could Not Create the Branch", stderr) end
      M.refresh()
    end)
  end)
end)

-- Prepara le voci del menu dei branch e le passa a `done`.
function M.branch_menu(done)
  if not M.root() then
    return done({ { "Create Git Repository", "", M.init }, { "Share Project on GitHub…", "", function() require("ide.github").share() end } })
  end
  M.git({ "for-each-ref", "--sort=-committerdate", "--format=%(refname)", "refs/heads", "refs/remotes" }, function(_, out)
    local items = {
      { "Update Project…", "Space g u", M.update, check = false },
      { "Commit…", "Space g c", function() require("ide.tools").show("commit") end, check = false },
      { "Push…", "Space g U", M.push, check = false },
      false,
      { "New Branch…", "", M.new_branch, check = false },
      { "Merge Branch…", "", M.merge, check = false },
    }
    local locals, remotes, known = {}, {}, {}
    local function label(name) return vim.fn.strchars(name) > 44 and vim.fn.strcharpart(name, 0, 43) .. "…" or name end
    for ref in out:gmatch("[^\n]+") do
      local name = ref:match("^refs/heads/(.+)")
      if name then locals[#locals + 1], known[name] = name, true end
    end
    for ref in out:gmatch("[^\n]+") do
      local name = ref:match("^refs/remotes/(.+)")
      local short = name and name:match("^[^/]+/(.+)")
      if short and short ~= "HEAD" and not known[short] then remotes[#remotes + 1] = name end
    end
    if #locals > 0 then vim.list_extend(items, { false, { header = "Local" } }) end
    for index = 1, math.min(#locals, 8) do
      items[#items + 1] = { label(locals[index]), "", function() M.switch(locals[index]) end, check = locals[index] == M.info.branch }
    end
    if #remotes > 0 then vim.list_extend(items, { false, { header = "Remote" } }) end
    for index = 1, math.min(#remotes, 6) do
      items[#items + 1] = { label(remotes[index]), "", function() M.switch(remotes[index], true) end, check = false }
    end
    if #locals > 8 or #remotes > 6 then vim.list_extend(items, { false, { "All Branches…", "", function() Snacks.picker.git_branches({ all = true }) end, check = false } }) end
    done(items)
  end)
end

-- Mette da parte le modifiche, compresi i file nuovi. Si riprendono da Unstash.
M.stash = need_root(function()
  if #M.info.files == 0 then return vim.notify("Nothing to stash: no changes") end
  vim.ui.input({ prompt = "Name for the stashed changes: " }, function(name)
    if not name then return end
    vim.cmd("silent! wall")
    M.git(vim.list_extend({ "stash", "push", "--include-untracked" }, name ~= "" and { "-m", name } or {}), function(ok, _, stderr)
      reload()
      if ok then vim.notify("Changes stashed. Get them back with Unstash.") else failed("Could Not Stash the Changes", stderr) end
    end)
  end)
end)

-- Unisce un altro ramo a quello attivo.
M.merge = need_root(function()
  M.git({ "for-each-ref", "--sort=-committerdate", "--format=%(refname:short)", "refs/heads", "refs/remotes" }, function(_, out)
    local names = vim.tbl_filter(function(name) return name ~= "" and name ~= M.info.branch and name:find("/HEAD$") == nil and name ~= "origin" end, vim.split(out, "\n"))
    if #names == 0 then return vim.notify("There is no other branch to merge") end
    vim.ui.select(names, { prompt = "Merge into " .. (M.info.branch or "the current branch") }, function(name)
      if not name then return end
      vim.cmd("silent! wall")
      M.git({ "merge", "--no-edit", name }, function(ok, stdout, stderr)
        reload()
        if ok then return vim.notify("Merged " .. name) end
        if not stdout:find("CONFLICT") then return failed("Could Not Merge", stderr ~= "" and stderr or stdout) end
        vim.notify("Some files changed in both branches. Choose what to keep.", vim.log.levels.WARN)
        vim.defer_fn(function() require("ide.conflict").list() end, 600)
      end)
    end)
  end)
end)

function M.abort_merge()
  dialog({
    title = "Cancel the Merge?", text = "The files go back to how they were before the merge. Conflicts you already solved are lost.",
    buttons = { { "Keep Merging" }, { "Cancel the Merge", function()
      M.git({ "merge", "--abort" }, function(ok, _, stderr)
        reload()
        if not ok then failed("Could Not Cancel the Merge", stderr) end
      end)
    end } },
  })
end

-- Riporta i file all'ultimo commit, dopo conferma.
function M.rollback(files)
  files = vim.tbl_filter(function(file) return file.status ~= "untracked" end, files)
  if #files == 0 then return vim.notify("Select changed files first") end
  local names = {}
  for index = 1, math.min(#files, 10) do names[index] = files[index].path end
  if #files > 10 then names[11] = ("…and %d more"):format(#files - 10) end
  dialog({
    title = ("Discard Changes in %d File%s?"):format(#files, #files == 1 and "" or "s"),
    text = vim.list_extend({ "The files go back to the last commit. This cannot be undone.", "" }, names),
    buttons = {
      { "Cancel" },
      { "Discard Changes", function()
        local known, new = {}, {}
        for _, file in ipairs(files) do
          table.insert(file.status == "added" and new or known, file.path)
          if file.from then known[#known], new[#new + 1] = file.from, file.path end
        end
        local function restore()
          if #known == 0 then return reload() end
          M.git({ "restore", "--source=HEAD", "--staged", "--worktree" }, { paths = known }, function(ok, _, stderr)
            reload()
            if not ok then failed("Could Not Discard the Changes", stderr) end
          end)
        end
        -- Un file mai registrato resta sul disco e torna non versionato.
        if #new > 0 then M.git({ "restore", "--staged" }, { paths = new }, restore) else restore() end
      end },
    },
  })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("ide_git", { clear = true })
  local timer = assert(vim.uv.new_timer())
  vim.api.nvim_create_autocmd({ "BufWritePost", "FocusGained", "DirChanged", "TermClose", "TermLeave" }, { group = group, callback = function()
    timer:start(200, 0, vim.schedule_wrap(M.refresh))
  end })
  M.refresh()
end

return M
