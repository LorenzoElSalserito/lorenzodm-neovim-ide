#!/usr/bin/env bash
# Runs the tests with the programs added by the installer, even if the terminal was opened before it.
#   bash tests/run.sh                    unit and end-to-end tests
#   bash tests/run.sh unit               unit tests only
#   bash tests/run.sh e2e --installed    end-to-end tests of the installed configuration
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
  all) nvim -l tests/unit.lua; nvim -l tests/e2e.lua ;;
  *) sed -n '3,5s/^# *//p' "$0"; exit 2 ;;
esac
