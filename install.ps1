# Installs Neovim IDE on Windows: programs, font, languages, configuration, shortcut, plugins and language tools.
# It asks no questions. It installs what is missing and updates what comes from Scoop: run it again whenever you want the newest versions.
# An existing Neovim configuration is moved to a backup folder.
# No administrator needed: the programs come from Scoop, in the home folder.
#
# From the repository:   double click install.cmd, or: powershell -ExecutionPolicy Bypass -File .\install.ps1
# With a single line:    irm https://raw.githubusercontent.com/LorenzoElSalserito/lorenzodm-neovim-ide/main/install.ps1 | iex
#   -Minimal      without .NET, Go, Java, Rust and PHP
#   -ConfigOnly   configuration and shortcut only
#   -Tested       plugins and language tools in the versions tested together, and no update of the other programs
param([switch]$Minimal, [switch]$ConfigOnly, [switch]$Tested)
$ErrorActionPreference = 'Stop'

# Started with the single line: download the repository and go on from there.
if (-not $PSScriptRoot) {
    $repository = 'https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide'
    Write-Host "Downloading $repository"
    $folder = Join-Path $env:LOCALAPPDATA 'neovim-ide'
    $source = Join-Path $folder 'source'
    $archive = Join-Path $env:TEMP 'neovim-ide.zip'
    if (Test-Path $source) { Remove-Item $source -Recurse -Force }
    New-Item -ItemType Directory -Force $source | Out-Null
    Invoke-WebRequest "$repository/archive/refs/heads/main.zip" -OutFile $archive -UseBasicParsing
    Expand-Archive $archive $source -Force
    Remove-Item $archive
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $source 'lorenzodm-neovim-ide-main\install.ps1')
    return
}

$config = Join-Path $env:LOCALAPPDATA 'nvim'
$problems = New-Object System.Collections.Generic.List[string]

function Test-Tool($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }
function Write-Step($text) { Write-Host "`n== $text" }
function Add-Problem($text) { $problems.Add($text); Write-Host "   WARNING: $text" }

# Scoop and Git write normal messages to the error stream: they must not stop the script.
function Invoke-Scoop {
    $ErrorActionPreference = 'Continue'
    scoop @args
}

function Install-Scoop {
    if (Test-Tool scoop) { return }
    if ((Get-ExecutionPolicy -Scope CurrentUser) -in 'Undefined', 'Restricted', 'AllSigned') {
        # Windows saves the setting, then complains because this script was started with a different one.
        try { Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser -Force } catch [System.Security.SecurityException] { }
    }
    $script = Join-Path $env:TEMP 'install-scoop.ps1'
    Invoke-RestMethod 'https://get.scoop.sh' -OutFile $script
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($admin) { & $script -RunAsAdmin } else { & $script }
    $env:PATH = "$HOME\scoop\shims;$env:PATH"
}

# Updates the programs of the list that come from Scoop.
function Update-Programs($names) {
    $ours = @($names | Where-Object { Test-Path "$HOME\scoop\apps\$_\current" })
    if (-not $ours) { return }
    Write-Host "   Updating with Scoop: $ours"
    # The package of Java changes JAVA_HOME: put back the value that was there.
    $userHome, $processHome = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'User'), $env:JAVA_HOME
    try { Invoke-Scoop update; Invoke-Scoop update @ours } catch { Write-Host "   $_" }
    [Environment]::SetEnvironmentVariable('JAVA_HOME', $userHome, 'User')
    $env:JAVA_HOME = $processHome
}

# PHP from Scoop starts with every extension switched off, and Composer, Laravel and Symfony need some of them.
function Enable-PhpExtensions {
    $folder = Join-Path $HOME 'scoop\apps\php\current'
    $settings = Join-Path $folder 'cli\conf.d'
    if (-not (Test-Path $settings)) { return }
    $ErrorActionPreference = 'Continue'
    $loaded = @(& (Join-Path $folder 'php.exe') -m 2>$null)
    if ($LASTEXITCODE -ne 0) { Add-Problem 'PHP does not start: install the Microsoft Visual C++ Redistributable, then run this script again'; return }
    $lines = 'curl', 'fileinfo', 'intl', 'mbstring', 'openssl', 'pdo_sqlite', 'sqlite3', 'zip' |
        Where-Object { $loaded -notcontains $_ -and (Test-Path (Join-Path $folder "ext\php_$_.dll")) } | ForEach-Object { "extension=$_" }
    if ($lines) { Add-Content -Path (Join-Path $settings 'neovim-ide.ini') -Value $lines }
}

function Install-Programs {
    # Command to look for, Scoop package.
    $programs = @(
        @('git', 'git'), @('nvim', 'neovim'), @('neovide', 'extras/neovide'), @('gh', 'gh'), @('lazygit', 'extras/lazygit'),
        @('rg', 'ripgrep'), @('fd', 'fd'), @('fzf', 'fzf'), @('gcc', 'gcc'), @('cmake', 'cmake'), @('ninja', 'ninja'),
        @('node', 'nodejs-lts'), @('python', 'python'), @('tree-sitter', 'tree-sitter'), @('just', 'just'), @('sqlite3', 'sqlite'), @('unzip', 'unzip')
    )
    if (-not $Minimal) {
        $programs += @(@('dotnet', 'dotnet-sdk'), @('go', 'go'), @('java', 'java/temurin25-jdk'), @('mvn', 'maven'), @('cargo', 'rustup'), @('php', 'php'), @('composer', 'composer'))
    }
    # Scoop needs Git to add the other buckets.
    if (-not (Test-Tool git)) { Invoke-Scoop install git }
    # Before the installation: what is installed below is already new.
    if (-not $Tested) { Update-Programs (@($programs | ForEach-Object { $_[1] -replace '^.*/', '' }) + 'JetBrainsMono-NF' + 'temurin25-jdk' | Select-Object -Unique) }
    foreach ($bucket in 'extras', 'nerd-fonts', 'java') { Invoke-Scoop bucket add $bucket }
    foreach ($program in $programs) {
        # Windows has a fake python that opens the Store: it does not count.
        $found = Get-Command $program[0] -ErrorAction SilentlyContinue
        if ($found -and $found.Source -notlike '*\WindowsApps\*') { continue }
        Write-Host "   $($program[1])"
        try { Invoke-Scoop install $program[1] } catch { Write-Host "   $_" }
        if (-not (Test-Tool $program[0])) { Add-Problem "$($program[1]) was not installed" }
    }
    if (-not (Test-Path "$HOME\scoop\apps\JetBrainsMono-NF")) {
        try { Invoke-Scoop install nerd-fonts/JetBrainsMono-NF } catch { Write-Host "   $_" }
        if (-not (Test-Path "$HOME\scoop\apps\JetBrainsMono-NF")) { Add-Problem 'JetBrainsMono Nerd Font was not installed' }
    }
    # The Java language server needs Java 25. If there is an older Java, this one is added for the editor and JAVA_HOME does not change.
    $java = Get-Command java -ErrorAction SilentlyContinue
    if (-not $Minimal -and $java -and $java.Version.Major -lt 25 -and -not (Test-Path "$HOME\scoop\apps\temurin25-jdk")) {
        $userHome, $processHome = [Environment]::GetEnvironmentVariable('JAVA_HOME', 'User'), $env:JAVA_HOME
        try { Invoke-Scoop install java/temurin25-jdk } catch { Write-Host "   $_" }
        [Environment]::SetEnvironmentVariable('JAVA_HOME', $userHome, 'User')
        $env:JAVA_HOME = $processHome
        if (-not (Test-Path "$HOME\scoop\apps\temurin25-jdk")) { Add-Problem 'Java 25 was not installed: only Java projects need it' }
    }
    if (-not $Minimal) { Enable-PhpExtensions }
    if (-not $Minimal -and (Test-Tool rustup)) {
        if (-not $Tested) { rustup update stable }
        rustup component add rust-analyzer rust-src
    }
    $modules = "$(npm.cmd root -g)"
    $node = @('tsx', 'prettier' | Where-Object { -not (Test-Tool $_) -or (-not $Tested -and (Test-Path (Join-Path $modules $_))) } | ForEach-Object { "$_@latest" })
    if ($node) { npm.cmd install -g $node }
}

# Names and text of the files of a configuration, except the list of plugins, which every update rewrites.
function Read-Configuration($folder) {
    $names = Get-ChildItem $folder -Recurse -File -Force -Name | Where-Object { (Split-Path $_ -Leaf) -ne 'lazy-lock.json' } | Sort-Object
    ($names | ForEach-Object { $_; [IO.File]::ReadAllText((Join-Path $folder $_)).Replace("`r`n", "`n") }) -join "`n"
}

function Install-Configuration {
    $new = Join-Path $PSScriptRoot 'nvim'
    if ((Test-Path $config -PathType Container) -and (Read-Configuration $config) -ceq (Read-Configuration $new)) {
        Write-Host '   The configuration is already up to date'
    } else {
        if (Test-Path $config) {
            $backup = "$config.backup-$(Get-Date -Format yyyyMMdd-HHmmss)"
            Move-Item $config $backup
            Write-Host "   The previous configuration is in $backup"
        }
        Copy-Item $new $config -Recurse
    }

    # The real program. Scoop's shim would also open a black window.
    $neovide = Join-Path $HOME 'scoop\apps\neovide\current\neovide.exe'
    if (-not (Test-Path $neovide)) { $neovide = (Get-Command neovide -ErrorAction SilentlyContinue).Source }
    if (-not $neovide) { Add-Problem 'Neovide is not installed: the shortcut was not created'; return }
    $projects = Join-Path $HOME 'progetti'
    New-Item -ItemType Directory -Force $projects | Out-Null
    $icons = Join-Path $env:LOCALAPPDATA 'neovim-ide'
    New-Item -ItemType Directory -Force $icons | Out-Null
    Copy-Item (Join-Path $PSScriptRoot 'windows\neovim-ide.ico') $icons -Force
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut(
        (Join-Path ([Environment]::GetFolderPath('Programs')) 'Neovim IDE.lnk'))
    $link.TargetPath = $neovide
    $link.Arguments = '--maximized'
    $link.WorkingDirectory = $projects
    $link.IconLocation = Join-Path $icons 'neovim-ide.ico'
    $link.Save()
}

if (-not $ConfigOnly) {
    Write-Host 'Neovim IDE: this installs the programs, the font, the languages, the configuration, the plugins and the language tools.'
    if (-not $Tested) { Write-Host 'What is already here is updated to the newest version.' }
    Write-Host 'It needs an Internet connection and about 8 GB of free space. You can leave it alone until the end.'
    Write-Step 'Scoop'
    Install-Scoop
    Write-Step 'Programs'
    Install-Programs
}
Write-Step 'Configuration and shortcut'
Install-Configuration
if (-not $ConfigOnly -and (Test-Tool nvim)) {
    # The configuration does not start its own downloads while this is set.
    $env:IDE_SETUP = '1'
    # With this set the language tools have the versions listed in nvim\tools-lock.json.
    $env:IDE_TESTED = if ($Tested) { '1' } else { $null }
    $action = if ($Tested) { 'restore' } else { 'sync' }
    Write-Step 'Plugins'
    # The first pass downloads LazyVim, which has a list of plugins of its own. The second one completes them.
    nvim --headless "+Lazy! $action" +qa
    if ($Tested) { Copy-Item (Join-Path $PSScriptRoot 'nvim\lazy-lock.json') $config -Force }
    nvim --headless "+Lazy! $action" +qa
    if ($LASTEXITCODE -ne 0) { Add-Problem 'some plugins were not downloaded: run this script again' }
    Write-Step 'Language tools'
    nvim --headless -c "lua require('ide.check').provision()"
    if ($LASTEXITCODE -ne 0) { Add-Problem 'some language tools were not downloaded: run this script again' }
    Write-Step 'Check'
    nvim --headless -c "lua require('ide.check').console()"
    if ($LASTEXITCODE -ne 0) { Add-Problem 'the check found something missing: see the lines with ERROR above' }
    $env:IDE_SETUP = $env:IDE_TESTED = $null
}

if ($problems.Count -gt 0) {
    Write-Host "`nFinished, with these things to fix:"
    $problems | ForEach-Object { Write-Host " - $_" }
    exit 1
}
Write-Host "`nDone. Open `"Neovim IDE`" from the Start menu."
