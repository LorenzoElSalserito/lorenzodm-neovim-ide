#!/usr/bin/env bash
# Installs Neovim IDE on Linux or macOS: programs, font, languages, configuration, launcher, plugins and language tools.
# It asks no questions. It installs what is missing and updates what it installed: run it again whenever you want the newest versions.
# Programs that come from the system or from other installers are left to them. Only the administrator password may be needed.
# An existing Neovim configuration is moved to a backup folder.
#
# From the repository:   bash install.sh [options]
# With a single line:    bash -c "$(curl -fsSL https://raw.githubusercontent.com/LorenzoElSalserito/lorenzodm-neovim-ide/main/install.sh)"
set -euo pipefail

usage() {
  cat <<'END'
Usage: bash install.sh [options]
  (none)         everything
  --minimal      without .NET, Go, Java, Rust and PHP
  --config-only  configuration and launcher only
  --tested       plugins and language tools in the versions tested together, and no update of the other programs
END
}

repository=https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide
here=$(cd "$(dirname "$0")" && pwd)
os=$(uname)
arch=$(uname -m)
config="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
bin="$HOME/.local/bin"
minimal=false
config_only=false
update=true
for option in "$@"; do
  case "$option" in
    --minimal) minimal=true ;;
    --config-only) config_only=true ;;
    --tested) update=false ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

have() { command -v "$1" >/dev/null 2>&1; }
step() { printf '\n== %s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
problems=""
problem() { problems="$problems
 - $*"; note "WARNING: $*"; }
as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Started with the single line: download the repository and go on from there.
if [ ! -f "$here/nvim/tools-lock.json" ] || [ ! -f "$here/linux/neovim-ide" ]; then
  source="$data/neovim-ide/source"
  step "Downloading $repository"
  curl -fsSL --retry 3 -o "$work/source.tar.gz" "$repository/archive/refs/heads/main.tar.gz"
  mkdir -p "$work/source" "$data/neovim-ide"
  tar -xzf "$work/source.tar.gz" -C "$work/source" --strip-components 1
  rm -rf "$source"
  mv "$work/source" "$source"
  rm -rf "$work"
  exec bash "$source/install.sh" "$@"
fi

mkdir -p "$bin"
export PATH="$bin:$PATH"

# --- System packages on Linux -------------------------------------------------------------

# True if PHP has the module, also when it is installed but switched off.
php_module() { [ "$(php -d display_errors=0 -d display_startup_errors=0 -d "$1=$2" -m 2>/dev/null | grep -cix "$2")" -gt 0 ]; }

linux_packages() {
  local missing="" tool list name available=""
  for tool in git curl unzip xz cc cmake ninja rg fzf gh python3 sqlite3 fc-list wmctrl zenity; do
    have "$tool" || missing="$missing $tool"
  done
  have fd || have fdfind || missing="$missing fd"
  have xclip || have wl-copy || missing="$missing clipboard"
  if have python3 && ! python3 -c 'import venv, ensurepip' 2>/dev/null; then missing="$missing python3-venv"; fi
  if ! $minimal; then
    have php || missing="$missing php"
    have composer || missing="$missing composer"
    if have php; then
      # What Laravel, Symfony and the PHP debugger need.
      for name in curl intl mbstring pdo_sqlite xml zip; do php_module extension "$name" || missing="$missing php-$name"; done
      # openSUSE has no package for the debugger.
      have zypper || php_module zend_extension xdebug || missing="$missing php-xdebug"
    fi
    # .NET does not start without these libraries.
    [ -n "$(ls /usr/lib*/libicuuc.so.* /usr/lib/*/libicuuc.so.* 2>/dev/null)" ] || missing="$missing icu"
  fi
  if [ -z "$missing" ]; then note "All of them are already here: they are updated with the system"; return 0; fi
  note "Missing:$missing"
  note "Installing them may require your password."
  if have apt-get; then
    list="git curl unzip xz-utils build-essential cmake ninja-build ripgrep fd-find fzf xclip wl-clipboard wmctrl zenity gh python3 python3-venv sqlite3 fontconfig desktop-file-utils"
    $minimal || list="$list php-cli php-xml php-mbstring php-curl php-zip php-intl php-sqlite3 php-xdebug composer $(apt-cache search --names-only '^libicu[0-9]+$' | cut -d ' ' -f 1 | sort -V | tail -n 1)"
    as_root apt-get update || return 1
    for name in $list; do
      if apt-cache show "$name" >/dev/null 2>&1; then available="$available $name"; else problem "this distribution has no package called $name"; fi
    done
    # shellcheck disable=SC2086
    as_root apt-get install -y $available
  elif have dnf; then
    list="git curl unzip xz gcc gcc-c++ make cmake ninja-build ripgrep fd-find fzf xclip wl-clipboard wmctrl zenity gh python3 sqlite fontconfig desktop-file-utils"
    $minimal || list="$list php-cli php-xml php-mbstring php-pdo php-intl php-pecl-zip php-pecl-xdebug3 composer libicu"
    # shellcheck disable=SC2086
    as_root dnf install -y --setopt=strict=0 $list
  elif have pacman; then
    list="git curl unzip xz base-devel cmake ninja ripgrep fd fzf xclip wl-clipboard wmctrl zenity github-cli python sqlite fontconfig desktop-file-utils neovim neovide lazygit"
    $minimal || list="$list php php-sqlite xdebug composer icu"
    # shellcheck disable=SC2086
    as_root pacman -S --needed --noconfirm $list
  elif have zypper; then
    list="git curl unzip xz gcc gcc-c++ make cmake ninja ripgrep fd fzf xclip wl-clipboard wmctrl zenity gh python3 sqlite3 fontconfig desktop-file-utils"
    $minimal || list="$list php8-cli php8-curl php8-intl php8-mbstring php8-sqlite php8-zip php-composer2"
    # shellcheck disable=SC2086
    as_root zypper --non-interactive install $list
  else
    note "Package manager not recognised."
    return 1
  fi
}

# Downloads a file from the latest GitHub release and checks its SHA-256 digest.
release() { # project, file name, destination
  local info url digest
  # With GITHUB_TOKEN (on CI) GitHub does not limit the requests.
  info=$(curl -fsSL --retry 3 ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "https://api.github.com/repos/$1/releases/latest" | python3 -c '
import json, sys
for asset in json.load(sys.stdin)["assets"]:
    if asset["name"] == sys.argv[1]:
        print(asset["browser_download_url"] + " " + (asset.get("digest") or "").replace("sha256:", ""))
' "$2") || return 1
  [ -n "$info" ] || return 1
  url=${info%% *}
  digest=${info#* }
  curl -fsSL --retry 3 -o "$3" "$url" || return 1
  if [ -n "$digest" ]; then echo "$digest  $3" | sha256sum -c --quiet - || return 1; fi
}

# The name of the latest GitHub release, for example v0.13.0.
latest() {
  curl -fsSL --retry 3 ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "https://api.github.com/repos/$1/releases/latest" |
    python3 -c 'import json, sys; print(json.load(sys.stdin)["tag_name"])' 2>/dev/null
}

neovim_ok() { have nvim && nvim --clean --headless -c 'lua os.exit(vim.fn.has("nvim-0.12") == 1 and 0 or 1)' >/dev/null 2>&1; }

linux_neovim() {
  local name="nvim-linux-x86_64" folder="$HOME/.local/opt/neovim-ide-nvim" newest
  if neovim_ok; then
    if ! $update; then note "Neovim is already installed"; return 0; fi
    case "$(readlink "$bin/nvim" 2>/dev/null)" in
      "$HOME"/.local/opt/*) ;;
      *) note "Neovim comes from the system or from another installer, which also updates it"; return 0 ;;
    esac
    newest=$(latest neovim/neovim)
    if [ -z "$newest" ]; then note "Neovim was not updated: GitHub did not answer"; return 0; fi
    if [ "$(nvim --version | head -n 1)" = "NVIM $newest" ]; then note "Neovim is up to date"; return 0; fi
    note "Updating Neovim to $newest"
  fi
  case "$arch" in aarch64 | arm64) name="nvim-linux-arm64" ;; esac
  release neovim/neovim "$name.tar.gz" "$work/nvim.tar.gz" || return 1
  tar -xzf "$work/nvim.tar.gz" -C "$work" || return 1
  mkdir -p "$HOME/.local/opt"
  rm -rf "$folder"
  mv "$work/$name" "$folder" || return 1
  ln -sfn "$folder/bin/nvim" "$bin/nvim"
  neovim_ok
}

linux_neovide() {
  local newest
  if have neovide; then
    if ! $update; then note "Neovide is already installed"; return 0; fi
    if [ "$(command -v neovide)" != "$bin/neovide" ] || [ -L "$bin/neovide" ]; then note "Neovide comes from the system or from another installer, which also updates it"; return 0; fi
    newest=$(latest neovide/neovide)
    if [ -z "$newest" ]; then note "Neovide was not updated: GitHub did not answer"; return 0; fi
    if [ "$(neovide --version)" = "neovide $newest" ]; then note "Neovide is up to date"; return 0; fi
    note "Updating Neovide to $newest"
  fi
  if [ "$arch" != x86_64 ]; then note "Neovide has no prebuilt program for $arch: run cargo install neovide."; return 1; fi
  release neovide/neovide neovide-linux-x86_64.tar.gz "$work/neovide.tar.gz" || return 1
  tar -xzf "$work/neovide.tar.gz" -C "$work" || return 1
  install -m 755 "$work/neovide" "$bin/neovide" || return 1
  "$bin/neovide" --version >/dev/null 2>&1
}

linux_font() {
  if [ "$(fc-list : family | grep -c 'JetBrainsMono Nerd Font')" -gt 0 ]; then note "The font is already installed"; return 0; fi
  release ryanoasis/nerd-fonts JetBrainsMono.tar.xz "$work/font.tar.xz" || return 1
  mkdir -p "$data/fonts/JetBrainsMonoNerd"
  tar -xJf "$work/font.tar.xz" -C "$data/fonts/JetBrainsMonoNerd" || return 1
  fc-cache -f "$data/fonts"
}

# Tools that distributions do not have, or have too old. mise keeps them in the home folder.
linux_runtimes() {
  local wanted="" tool file
  if have mise; then eval "$(mise env -s bash)"; fi
  have node || wanted="$wanted node@lts"
  have lazygit || wanted="$wanted lazygit@latest"
  have just || wanted="$wanted just@latest"
  have gh || wanted="$wanted gh@latest"
  if ! $minimal; then
    have go || wanted="$wanted go@latest"
    have mvn || wanted="$wanted maven@3"
    have java || wanted="$wanted java@temurin-25"
    have dotnet || wanted="$wanted dotnet@latest"
  fi
  if ! have mise && { [ -n "$wanted" ] || ! $minimal; }; then
    curl -fsSL --retry 3 https://mise.run -o "$work/mise.sh" && sh "$work/mise.sh" || return 1
    for file in "$HOME/.bashrc" "$HOME/.zshrc"; do
      [ -e "$file" ] || continue
      grep -q 'mise.* activate' "$file" || printf '\n# Neovim IDE tools\neval "$("$HOME/.local/bin/mise" activate %s)"\n' "$(basename "$file" | sed 's/^\.\(.*\)rc$/\1/')" >> "$file"
    done
  fi
  for tool in $wanted; do
    note "$tool"
    mise use -g -y "$tool" || problem "mise could not install $tool"
  done
  if $update && have mise; then
    # A mise that comes from the system is updated with it.
    if [ "$(command -v mise)" = "$bin/mise" ]; then mise self-update -y || note "mise was not updated: the version you have stays"; fi
    # Only the tools in this list, each inside the range that you chose. From the home folder, to leave out the settings of a project.
    set --
    for tool in node lazygit just gh go maven java dotnet; do
      if [ -n "$(cd "$HOME" && mise ls -g -i "$tool" 2>/dev/null)" ]; then set -- "$@" "$tool"; fi
    done
    if [ $# -gt 0 ]; then
      note "Updating with mise: $*"
      (cd "$HOME" && mise upgrade -y "$@") || note "mise did not update some of them: the versions you have stay"
    fi
  fi
  # The Java language server needs Java 25. Your own Java stays the default: this one is for the editor.
  if ! $minimal; then
    if ! mise where java@temurin-25 >/dev/null 2>&1; then
      note "java@temurin-25, for the editor only"
      mise install -y java@temurin-25 || problem "mise could not install Java 25"
    elif $update; then
      (cd "$HOME" && mise upgrade -y java@temurin-25) || note "Java 25 was not updated: the version you have stays"
    fi
  fi
  if have mise; then eval "$(mise env -s bash)"; fi
}

# --- Programs on macOS ------------------------------------------------------------------------

brew_ready() {
  local prefix
  for prefix in /opt/homebrew /usr/local; do
    if [ -x "$prefix/bin/brew" ]; then eval "$("$prefix/bin/brew" shellenv)"; return 0; fi
  done
  return 1
}

# Updates the programs of the list that come from Homebrew.
brew_update() { # kind (formula or cask), names
  local kind=$1 name installed ours=""
  shift
  installed=" $(brew list "--$kind" -1 2>/dev/null | tr '\n' ' ' || true) "
  for name in "$@"; do
    case "$installed" in *" $name "*) ours="$ours $name" ;; esac
  done
  [ -n "$ours" ] || return 0
  note "Updating with Homebrew:$ours"
  # shellcheck disable=SC2086
  brew upgrade "--$kind" $ours || note "Homebrew did not update some of them: the versions you have stay"
}

macos_packages() {
  local wanted="" pair
  if ! brew_ready; then
    note "Installing Homebrew: it may ask for your password."
    curl -fsSL --retry 3 https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$work/brew.sh" || return 1
    NONINTERACTIVE=1 /bin/bash "$work/brew.sh" || return 1
    brew_ready || return 1
    # shellcheck disable=SC2016
    grep -qs 'brew shellenv' "$HOME/.zprofile" || printf '\neval "$(%s shellenv)"\n' "$(command -v brew)" >> "$HOME/.zprofile"
  fi
  for pair in nvim:neovim git:git gh:gh lazygit:lazygit rg:ripgrep fd:fd fzf:fzf node:node tree-sitter:tree-sitter-cli cmake:cmake ninja:ninja just:just; do
    have "${pair%%:*}" || wanted="$wanted ${pair##*:}"
  done
  if ! $minimal; then
    for pair in dotnet:dotnet go:go mvn:maven php:php composer:composer; do have "${pair%%:*}" || wanted="$wanted ${pair##*:}"; done
  fi
  # shellcheck disable=SC2086
  if [ -n "$wanted" ]; then note "$wanted"; brew install $wanted || return 1; fi
  neovim_ok || brew upgrade neovim || return 1
  have neovide || [ -d /Applications/Neovide.app ] || brew install --cask neovide-app || return 1
  if ! ls "$HOME"/Library/Fonts/JetBrainsMono*Nerd* /Library/Fonts/JetBrainsMono*Nerd* >/dev/null 2>&1; then
    brew install --cask font-jetbrains-mono-nerd-font || return 1
  fi
  if ! $minimal && ! /usr/libexec/java_home -v 25 >/dev/null 2>&1; then
    brew install --cask temurin@25 || problem "Java 25 was not installed: only Java projects need it"
  fi
  if $update; then
    brew_update formula neovim git gh lazygit ripgrep fd fzf node tree-sitter-cli cmake ninja just dotnet go maven php composer
    brew_update cask neovide-app font-jetbrains-mono-nerd-font temurin@25
  fi
}

# --- Common parts ------------------------------------------------------------------------------

rust() {
  $minimal && return 0
  if ! have cargo && [ ! -x "$HOME/.cargo/bin/cargo" ]; then
    curl --proto '=https' --tlsv1.2 -fsSL --retry 3 https://sh.rustup.rs -o "$work/rustup.sh" || return 1
    sh "$work/rustup.sh" -y || return 1
  fi
  # shellcheck disable=SC1091
  [ -s "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
  if $update && have rustup; then rustup update stable || note "Rust was not updated: the version you have stays"; fi
  if have rustup && ! rust-analyzer --version >/dev/null 2>&1; then rustup component add rust-analyzer rust-src || return 1; fi
  note "$(cargo --version)"
}

node_tools() {
  local wanted="" pair folder
  # Node from a distribution installs into /usr, which needs an administrator: use the home folder in that case.
  if [ ! -w "$(npm prefix -g)" ]; then set -- --prefix "$HOME/.local"; else set --; fi
  folder=$(npm root -g ${1+"$@"})
  for pair in tree-sitter:tree-sitter-cli tsx:tsx prettier:prettier; do
    if ! have "${pair%%:*}" || { $update && [ -d "$folder/${pair##*:}" ]; }; then wanted="$wanted ${pair##*:}@latest"; fi
  done
  [ -n "$wanted" ] || return 0
  # shellcheck disable=SC2086
  npm install -g ${1+"$@"} $wanted
}

configuration() {
  if [ -d "$config" ] && diff -rq -x lazy-lock.json "$here/nvim" "$config" >/dev/null 2>&1; then
    note "The configuration is already up to date"
  else
    if [ -e "$config" ] || [ -L "$config" ]; then
      local backup
      backup="$config.backup-$(date +%Y%m%d-%H%M%S)"
      mv "$config" "$backup"
      note "The previous configuration is in $backup"
    fi
    mkdir -p "$config"
    cp -R "$here/nvim/." "$config/"
  fi
  install -m 755 "$here/linux/neovim-ide" "$bin/neovim-ide"
  if [ "$os" = Linux ]; then
    mkdir -p "$data/applications" "$data/icons/hicolor/scalable/apps"
    cp "$here/linux/neovim-ide.svg" "$data/icons/hicolor/scalable/apps/neovim-ide.svg"
    sed "s|@HOME@|$HOME|" "$here/linux/neovim-ide.desktop" > "$data/applications/neovim-ide.desktop"
    if have update-desktop-database; then update-desktop-database "$data/applications"; fi
  else
    local app="$HOME/Applications/Neovim IDE.app/Contents" neovide_config="${XDG_CONFIG_HOME:-$HOME/.config}/neovide/config.toml"
    mkdir -p "$app/MacOS" "$app/Resources"
    cp "$here/macos/Info.plist" "$app/Info.plist"
    cp "$here/macos/neovim-ide.icns" "$app/Resources/neovim-ide.icns"
    install -m 755 "$here/linux/neovim-ide" "$app/MacOS/neovim-ide"
    # Tells the Finder which files the app opens.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${app%/Contents}" || true
    # Neovide can also be opened from the Dock, without the launcher: ask for a large window here.
    if [ ! -e "$neovide_config" ]; then
      mkdir -p "$(dirname "$neovide_config")"
      echo 'maximized = true' > "$neovide_config"
    fi
  fi
}

plugins() {
  local action=sync
  $update || action=restore
  note "This can take a few minutes."
  # The first pass downloads LazyVim, which has a list of plugins of its own. The second one completes them.
  nvim --headless "+Lazy! $action" +qa > "$work/plugin.log" 2>&1 || true
  $update || cp "$here/nvim/lazy-lock.json" "$config/lazy-lock.json"
  if nvim --headless "+Lazy! $action" +qa >> "$work/plugin.log" 2>&1; then return 0; fi
  tail -n 20 "$work/plugin.log"
  return 1
}

# Syntax parsers and language tools.
language_tools() {
  note "This can take several minutes."
  nvim --headless -c "lua require('ide.check').provision()" 2> "$work/tools.log" && return 0
  tail -n 20 "$work/tools.log"
  return 1
}

check() { nvim --headless -c "lua require('ide.check').console()" 2>/dev/null; }

# --- Run --------------------------------------------------------------------------------

if ! $config_only; then
  echo "Neovim IDE: this installs the programs, the font, the languages, the configuration, the plugins and the language tools."
  if $update; then echo "What is already here is updated to the newest version."; fi
  echo "It needs an Internet connection and about 8 GB of free space. You can leave it alone until the end."
  case "$os" in
    Linux)
      step "System packages"; linux_packages || problem "some system packages were not installed"
      step "Neovim and Neovide"
      linux_neovim || problem "Neovim 0.12 or later was not installed"
      linux_neovide || problem "Neovide was not installed"
      step "Font"; linux_font || problem "JetBrainsMono Nerd Font was not installed"
      step "Tools"; linux_runtimes || problem "mise was not installed"
      ;;
    Darwin) step "Programs"; macos_packages || problem "Homebrew did not install some programs" ;;
    *) echo "Unsupported system: $os. On Windows use install.cmd."; exit 1 ;;
  esac
  step "Rust"; rust || problem "Rust was not installed"
  step "Node tools"
  if have npm; then node_tools || problem "tree-sitter-cli, tsx or prettier were not installed"; else problem "Node.js was not installed"; fi
fi

step "Configuration and launcher"
configuration
if ! $config_only && have nvim; then
  # The configuration does not start its own downloads while this is set.
  export IDE_SETUP=1
  # With this set the language tools have the versions listed in nvim/tools-lock.json.
  if $update; then unset IDE_TESTED; else export IDE_TESTED=1; fi
  step "Plugins"
  plugins || problem "some plugins were not downloaded: run this script again"
  step "Language tools"
  language_tools || problem "some language tools were not downloaded: run this script again"
  step "Check"
  check || problem "the check found something missing: see the lines with ERROR above"
fi

if [ -n "$problems" ]; then
  printf '\nFinished, with these things to fix:%s\n' "$problems"
  exit 1
fi
printf '\nDone. Open "Neovim IDE" from the applications menu, or type: neovim-ide\n'
