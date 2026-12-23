#!/usr/bin/env bash
# Certifies the deb and the rpm on this computer without installing them.
# Each package is unpacked over a read-only copy of the system, in a sandbox with an empty home and no network:
# the programs and the configuration of the user are not visible. Then tests/package.lua runs with the real window.
#
#   bash packaging/certify.sh [deb|rpm]      needs bwrap (bubblewrap), xvfb and, for the rpm, rpm2cpio and cpio
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
work="${NEOVIM_IDE_BUILD:-$HOME/.cache/neovim-ide-build}/certify"
version=$(cat "$here/VERSION")
kinds=("${@:-deb}")
[ $# -gt 0 ] || kinds=(deb rpm)
failed=0
for kind in "${kinds[@]}"; do
  root="$work/$kind"
  rm -rf "$root" && mkdir -p "$root" || exit 1
  case "$kind" in
    deb) dpkg-deb -x "$here/dist/neovim-ide_${version}_amd64.deb" "$root" ;;
    rpm) (cd "$root" && rpm2cpio "$here/dist/neovim-ide-$version-1.x86_64.rpm" | cpio -idm --quiet) ;;
    *) echo "Unknown package: $kind"; exit 2 ;;
  esac || exit 1
  echo "== $kind"
  # HOME is a new folder in memory. Only /usr/bin and /bin are in PATH. Of the screens, only the virtual one is visible.
  # shellcheck disable=SC2016
  xvfb-run -a -s "-screen 0 1600x1000x24" bash -c 'screen=/tmp/.X11-unix/X${DISPLAY#:}
    exec bwrap --clearenv --tmpfs /tmp --ro-bind "$screen" "$screen" --ro-bind "$XAUTHORITY" /run/xauthority --setenv DISPLAY "$DISPLAY" --setenv XAUTHORITY /run/xauthority "$@"' sandbox \
    --unshare-all --die-with-parent --new-session \
    --overlay-src /usr --overlay-src "$root/usr" --ro-overlay /usr \
    --symlink usr/bin /bin --symlink usr/sbin /sbin --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
    --ro-bind /etc /etc --ro-bind-try /var/cache/fontconfig /var/cache/fontconfig \
    --proc /proc --dev /dev --tmpfs /home --dir /home/tester --ro-bind "$here" /work --bind "$work" /out \
    --setenv HOME /home/tester --setenv PATH /usr/bin:/bin --setenv LANG C.UTF-8 --setenv LIBGL_ALWAYS_SOFTWARE 1 \
    --chdir /home/tester \
    /usr/lib/neovim-ide/nvim/bin/nvim --clean -l /work/tests/package.lua /usr/lib/neovim-ide --window /usr/bin/neovim-ide --picture "/out/$kind.png" ${ONLY:+--only "$ONLY"} || failed=1
done
exit $failed
