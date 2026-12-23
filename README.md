<p align="center">
  <img src="linux/neovim-ide.svg" alt="" width="112">
</p>

<h1 align="center">Neovim IDE</h1>

<p align="center">
  Neovim with the window of a classic IDE.<br>
  For Windows, Linux and macOS.
</p>

<p align="center">
  <a href="https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide/actions/workflows/install.yml"><img src="https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide/actions/workflows/install.yml/badge.svg" alt="Installation test"></a>
  <a href="https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide/actions/workflows/packages.yml"><img src="https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide/actions/workflows/packages.yml/badge.svg" alt="Package test"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-is-inside">What is inside</a> ·
  <a href="#first-keys">First keys</a> ·
  <a href="#change-it">Change it</a> ·
  <a href="#copyright-and-license">License</a>
</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/light.png">
  <img src="screenshots/main.png" alt="The main window with a project open: menus and toolbar at the top, project tree on the left, code on the right">
</picture>

## What is this project?

[Neovim](https://neovim.io) is a fast text editor made for the keyboard. It is also hard to start with: it opens an empty window and expects you to know the commands.

This project gives Neovim the parts you know from other IDEs: menus, a toolbar with Run and Debug, a project tree, panels, a settings window. You can open a project, run it, debug it and commit it with the mouse. The menus show the keys next to each command, so you learn them while you work.

Under the window there is a normal Neovim configuration, written in Lua and built on [LazyVim](https://www.lazyvim.org). It runs in [Neovide](https://neovide.dev), a graphical window for Neovim. You can read all of it and change it.

It is for you if:

- you use an IDE and want to try Neovim without starting from zero
- you use Neovim and want buttons, panels and a debugger already set up
- you want the same editor on several computers

## Install

There are two ways. Choose one: with both on the same computer, the menu and the `neovim-ide` command open the second one.

| | [Package](#install-the-package) | [Script](#install-with-the-script) |
|---|---|---|
| What you get at once | The editor, ready to open | The editor, all the languages and their tools |
| Languages | You choose at the first start | All, or fewer with `--minimal` |
| Neovim already on the computer | Not touched | Its configuration is moved to a backup folder |
| To change the configuration | One file of yours, next to the package | You edit the configuration itself |
| Space | About 300 MB, plus the languages you add | About 8 GB |

## Install the package

Download the file for your system from the [Releases](https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide/releases) page.

| System | File | How to install it |
|---|---|---|
| Debian 12, Ubuntu 22.04, Linux Mint 21 or later | `.deb` | Double click, or `sudo apt install ./neovim-ide_*_amd64.deb` |
| Fedora | `.rpm` | Double click, or `sudo dnf install ./neovim-ide-*.x86_64.rpm` |
| Windows 10 and 11 | `-setup.exe` | Double click. No administrator needed |
| macOS 12 or later, Apple silicon | `.dmg` | Open it and drag Neovim IDE to Applications |

The packages are for 64-bit Intel and AMD processors, on macOS for Apple silicon. On a different computer use the script.

The exe and the dmg have no paid certificate, so the system warns you the first time:

- **Windows**: in the blue window choose **More info**, then **Run anyway**.
- **macOS**: close the warning, open **System Settings > Privacy & Security**, scroll down and choose **Open Anyway**.

### The first start

The editor works at once: you can open projects, edit, search and use Git. A window then asks what to do with the languages:

- **Everything** installs Python, Node.js, Java, .NET, Go, Rust, PHP and their tools. It needs about 8 GB and can take half an hour. Linux and macOS may ask for your password.
- **Only Tools** downloads the tools for the languages you already have.
- **Later** closes the window. You find it again in **Tools > Set Up Languages…**.

## Install with the script

The script asks no questions. It adds what is missing and leaves you with the same editor on every computer: same settings, same keys, same versions of the plugins and of the language tools.

### 1. Run it

**With one line.** Open a terminal and paste the line for your system.

Linux and macOS:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/LorenzoElSalserito/lorenzodm-neovim-ide/main/install.sh)"
```

Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/LorenzoElSalserito/lorenzodm-neovim-ide/main/install.ps1 | iex
```

**From the files.** [Download the ZIP](https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide/archive/refs/heads/main.zip) and extract it, or clone the repository:

```bash
git clone https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide.git
```

Then double click `install.cmd` on Windows, or run `bash install.sh` in the folder on Linux and macOS.

You need an internet connection, about 8 GB of free space and some patience: it can take half an hour. Linux and macOS may ask for your password. At the end it checks everything and lists what is missing, if anything. You can run it again at any time.

These options change what it does. They work when you start it from the files:

| Linux, macOS | Windows | Effect |
|---|---|---|
| `--minimal` | `-Minimal` | Skips .NET, Go, Java, Rust and PHP |
| `--config-only` | `-ConfigOnly` | Copies only the configuration and the launcher |

### What it installs

| | |
|---|---|
| Editor | Neovim, Neovide, the JetBrainsMono Nerd Font, this configuration, the launcher |
| Plugins | The versions in [`nvim/lazy-lock.json`](nvim/lazy-lock.json) |
| Language tools | Servers, debuggers, formatters and linters, in the versions in [`nvim/tools-lock.json`](nvim/tools-lock.json) |
| Languages | Python, Node.js, a C compiler, CMake, .NET, Go, Java, Maven, Rust, PHP, Composer |
| Command line tools | Git, GitHub CLI, LazyGit, ripgrep, fd, fzf, just, SQLite |

- An existing Neovim configuration is moved to a backup folder next to the new one.
- On Linux the programs come from your package manager (`apt`, `dnf`, `pacman` or `zypper`), from the official Neovim and Neovide releases and from [mise](https://mise.jdx.dev). On macOS they come from [Homebrew](https://brew.sh), on Windows from [Scoop](https://scoop.sh) without administrator rights.
- C# and F# need .NET 10 or later. If you have an older .NET, the installer leaves it alone and tells you.
- To stop PHP on a breakpoint you need Xdebug. On Linux the installer adds it, except on openSUSE. On Windows and macOS the editor tells you how to add it.
- The editor switches off the usage data that the .NET command line sends. Set `DOTNET_CLI_TELEMETRY_OPTOUT` to `0` to keep it.
- Neovide has no prebuilt program for Linux on ARM. Build it with `cargo install neovide`.

### 2. Open it

Open **Neovim IDE** from the applications menu, the Start menu or the Applications folder in your home. On Linux you can also type `neovim-ide`, followed by a folder or a file.

### 3. Try it

The folder [`esempio/spese`](esempio/spese) has a small Python project (in Italian) with a program, a web server, tests and HTTP requests.

1. Choose **File > Open Project…** and pick the folder.
2. Open `main.py` and press `F6` to run it.
3. Click in the margin next to a line to add a breakpoint, then press `F5` to debug.

If something is missing, choose **Help > Check Installation**.

## What is inside

### Run and debug

Run configurations come from the project: npm, Maven, Gradle, .NET, Composer, Go, Cargo, Python, Make, CMake, just, Docker Compose, VS Code tasks. Several can run together. The debugger has breakpoints with conditions, log points and watches, and it shows the values at the end of each line.

![The debugger stopped on a line, with frames, variables and output below](screenshots/debug.png)

### .NET, Spring and PHP

| | |
|---|---|
| **.NET** | C#, F#, Visual Basic, Razor and Blazor. Solutions and projects, NuGet packages, Entity Framework migrations, `dotnet watch`, tests in the margin, debugger for programs, web apps and running processes |
| **Spring** | Spring Boot with Maven or Gradle. Beans and web addresses of the project, completion in `application.properties` and `application.yml`, profiles, debugger |
| **PHP** | Laravel and Symfony, with Blade and Twig pages, their commands as tasks, PHPUnit and Pest, PHPStan, Pint, Xdebug |

If the connection drops while Java downloads the libraries of a project, choose **Tools > Reload Java Project** when it is back.

In Razor and Blazor pages the debugger can stop on the wrong line inside an `async` method. In `.cs` files it stops where you ask.

**File > New Project…** creates a project of any of these kinds. **File > New…** offers the files that fit the open project, for example an API controller, a Spring repository or a Laravel migration, with the right namespace or package. **Tools > Add Package…** adds a library.

### Tests

Run one test or the whole file. The result appears in the margin, next to the test.

![A failed test with its message](screenshots/tests.png)

### Git and GitHub

Commit, push, update, branches, history and stash have their own buttons and panels. Merge conflicts are solved with one click. You log in to GitHub from the browser, then share a project, clone one, or open pull requests and issues.

![A merge conflict with its three buttons](screenshots/conflict.png)

### Everything else

| Area | What you get |
|---|---|
| **Code** | Completion, errors while you type, quick fixes, rename, extract, multiple cursors, local history |
| **Files** | Markdown preview, databases, HTTP requests, terminal |
| **Look** | Dark and light theme, zoom, font size, settings window |
| **Languages** | Python, JavaScript, TypeScript, HTML, CSS, Java, C#, F#, Visual Basic, C, C++, Go, Rust, PHP, SQL, XML, Docker, JSON, YAML, TOML, Markdown |

## First keys

Neovim starts in Normal mode, where keys are commands. Press `i` to write and `Esc` to go back. The status bar always shows the mode. **Help > Learn Neovim** opens an interactive lesson.

`Space` means the space bar. Press the keys one after the other.

| Action | Keys |
|---|---|
| Find anything, find a command | `Space Space`, `Space f a` |
| Find a file, find text in the project | `Space f f`, `Space /` |
| Go to definition, usages, back | `g d`, `g r`, `Ctrl+O` |
| Quick fixes, rename | `Space c a`, `Space c r` |
| Debug, run, run a command, stop, breakpoint | `F5`, `F6`, `F7`, `F8`, `F9` |
| Step over, into, out | `F10`, `F11`, `F12` |
| Choose a task, list of tasks | `Space o o`, `Space o w` |
| Test near the cursor, tests in the file | `Space t r`, `Space t t` |
| Commit, push, update, history | `Space g c`, `Space g U`, `Space g u`, `Space g l` |
| Terminal | `Ctrl+/` |
| Zoom in, out, reset | `Ctrl+=`, `Ctrl+-`, `Ctrl+0` |

**Help > Keyboard Shortcuts** lists all of them.

### Keys you already know

The usual keys work everywhere: `Ctrl+C`, `Ctrl+X`, `Ctrl+V`, `Ctrl+Z`, `Ctrl+A`, `Ctrl+F`, and `Shift` with the arrows to select.

The IntelliJ IDEA keys for Windows and Linux work too, next to the Neovim ones:

| Action | Keys |
|---|---|
| Find an action, a file, a text | `Ctrl+Shift+A`, `Ctrl+Shift+N`, `Ctrl+Shift+F` |
| Declaration, usages, recent files | `Ctrl+B`, `Alt+F7`, `Ctrl+E` |
| Quick fixes, rename, reformat | `Alt+Enter`, `Shift+F6`, `Ctrl+Alt+L` |
| Duplicate, delete, move a line | `Ctrl+D`, `Ctrl+Y`, `Alt+Shift+Up` |
| Run, debug, stop | `Shift+F10`, `Shift+F9`, `Ctrl+F2` |
| Commit, push, update | `Ctrl+K`, `Ctrl+Shift+K`, `Ctrl+T` |
| Project, Problems, Terminal panels | `Alt+1`, `Alt+6`, `Alt+F12` |

Some keys have a meaning in both, for example `Ctrl+D`, `Ctrl+K` and `Ctrl+W`. They follow IntelliJ while you write or after you select with `Shift`, and Neovim in Normal mode. `Shift Shift` is not available: use `Space Space`. Your desktop may keep a few keys for itself, such as `Alt+F7`: use `Ctrl+F7`.

## Good to know

- Files are saved when you move to another file or window. You can turn this off in Settings.
- New projects are created in `~/progetti`. Set the `IDE_PROJECTS` environment variable to use another folder.
- Python uses the virtual environment of the project, `.venv` or `venv`.
- The GitHub key is kept by the GitHub CLI, never by this configuration.
- Database addresses are saved as you type them, password included, in your home folder.
- Settings and recent projects are in `ide.json`, in the folder shown by `:echo stdpath("state")`.

## Change it

### With the package

Your changes go in `init.lua`, in `~/.config/neovim-ide-app` (`%LOCALAPPDATA%\neovim-ide-app` on Windows). The first line starts Neovim IDE, and everything you write below it comes after. An update of the package never touches this file.

For more plugins create `lua/personal/plugins.lua` in the same folder, with the [format of LazyVim](https://www.lazyvim.org/configuration/plugins).

### With the script

Clone the repository, edit the files in `nvim/`, then run the installer with `--config-only` (`-ConfigOnly` on Windows). The single line installation keeps its own copy of the repository and replaces it at every update, so do not edit that one.

| Path | Content |
|---|---|
| `nvim/lua/config/` | Options and function keys |
| `nvim/lua/ide/keys.lua`, `intellij.lua` | Classic keys and IntelliJ keys |
| `nvim/lua/plugins/` | Plugins, one file per group |
| `nvim/lua/ide/` | The interface: bars, panels, menus, run, Git, preview |
| `nvim/lua/plugins/ui-intellij.lua` | Turns the interface on. Without it you get plain LazyVim |
| `nvim/lazy-lock.json`, `nvim/tools-lock.json` | Tested versions of plugins and language tools |
| `tests/` | Unit and end-to-end tests |
| `linux/`, `macos/`, `windows/` | Launcher and icons |
| `packaging/` | Builds the packages |

More languages: **Settings > Language packs…**.

To check your changes run `bash tests/run.sh` (on Windows `nvim -l tests/unit.lua` and `nvim -l tests/e2e.lua`). The tests open a hidden editor with temporary settings, press the keys and look at the screen. GitHub runs them on Windows, Linux and macOS after a full installation.

To build the packages of your system run `python3 packaging/build.py`: they appear in `dist/`. On Linux `bash packaging/certify.sh` then opens them in a closed box, without installing them. GitHub builds all of them, installs them on clean machines and runs the tests there.

## Update

Package: download the new file and install it over the old one. Your settings and your changes stay as they are.

Script: close the editor and run the installer again: the single line downloads the latest files by itself, otherwise download the repository again or run `git pull` first. Your settings stay as they are.

## Uninstall

### The package

Remove it like any other program: `sudo apt remove neovim-ide`, `sudo dnf remove neovim-ide`, the list of apps on Windows, the Trash on macOS. Your settings and the downloaded tools stay in these folders, which you can delete:

| | Linux, macOS | Windows |
|---|---|---|
| Your changes | `~/.config/neovim-ide-app` | `%LOCALAPPDATA%\neovim-ide-app` |
| Language tools | `~/.local/share/neovim-ide-app` | `%LOCALAPPDATA%\neovim-ide-app-data` |
| Settings and local history | `~/.local/state/neovim-ide-app` | with the tools |

### The script

| | Linux, macOS | Windows |
|---|---|---|
| Configuration | `~/.config/nvim` | `%LOCALAPPDATA%\nvim` |
| Plugins and tools | `~/.local/share/nvim` | `%LOCALAPPDATA%\nvim-data` |
| Settings and local history | `~/.local/state/nvim` | with the plugins |
| Files of the single line installation | `~/.local/share/neovim-ide` | `%LOCALAPPDATA%\neovim-ide` |

Delete these folders, then the launcher: `~/.local/bin/neovim-ide` and `~/.local/share/applications/neovim-ide.desktop` on Linux, `~/Applications/Neovim IDE.app` on macOS, the Start menu shortcut on Windows. The installed programs stay.

## Copyright and license

Copyright 2026 Lorenzo DM.

Neovim IDE is free software under the [Apache License 2.0](LICENSE.md), the license used by Neovim. You can use it, change it and share it, also at work, if you keep the copyright and license notices. It comes without any warranty.

The configuration started from the [LazyVim starter](https://github.com/LazyVim/starter) and the icon comes from [Neovide](https://github.com/neovide/neovide). The full credits are in [NOTICE](NOTICE). The programs, plugins and fonts keep their own licenses, both when the script downloads them and when they are in a package. Some plugins are under the GPL or the AGPL. Each package has the full list in `LICENSES.md`, with the text of every license.

This is an independent project. It is not affiliated with Neovim, Neovide, LazyVim or JetBrains.
