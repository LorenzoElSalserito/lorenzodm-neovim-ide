#!/usr/bin/env bash
# Runs the tests with the programs added by the installer, even if the terminal was opened before it.
#   bash tests/run.sh                    unit and end-to-end tests
#   bash tests/run.sh unit               unit tests only
#   bash tests/run.sh e2e --installed    end-to-end tests of the installed configuration
#   bash tests/run.sh package APP        downloads the language tools of a package, then its end-to-end tests
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
for prefix in /opt/homebrew /usr/local; do
  if [ -x "$prefix/bin/brew" ]; then eval "$("$prefix/bin/brew" shellenv)"; fi
done
if command -v mise >/dev/null; then eval "$(mise env -s bash)"; fi

case "${1:-all}" in
  unit) nvim -l tests/unit.lua ;;
  e2e) shift; nvim -l tests/e2e.lua "$@" ;;
  package)
    app=$(cd "$2" && pwd)
    PATH="$PATH:$app/nvim/bin"
    config="${XDG_CONFIG_HOME:-$HOME/.config}/neovim-ide-app/init.lua"
    if [ ! -e "$config" ]; then
      mkdir -p "$(dirname "$config")"
      echo 'dofile(vim.env.NEOVIM_IDE_HOME .. "/config/init.lua")' > "$config"
    fi
    export NEOVIM_IDE_HOME="$app" NVIM_APPNAME=neovim-ide-app
    IDE_SETUP=1 "$app/nvim/bin/nvim" --headless -c "lua require('ide.check').provision()"
    IDE_SETUP=1 "$app/nvim/bin/nvim" --headless -c "lua require('ide.check').console()"
    "$app/nvim/bin/nvim" -l tests/e2e.lua --app "$app" ;;
  all) nvim -l tests/unit.lua; nvim -l tests/e2e.lua ;;
  *) sed -n '3,6s/^# *//p' "$0"; exit 2 ;;
esac
