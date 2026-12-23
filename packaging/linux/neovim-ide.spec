# The files are already built: this only puts them in a package.
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none

Name:           neovim-ide
Version:        @VERSION@
Release:        1
Summary:        @SUMMARY@
License:        Apache-2.0 AND MIT AND BSD-3-Clause AND GPL-2.0-only AND GPL-3.0-only AND AGPL-3.0-only AND OFL-1.1 AND Vim
URL:            @SOURCE@
BuildArch:      x86_64
AutoReqProv:    no

Requires:       bash, coreutils, git, ripgrep, (fd-find or fd), fontconfig
Requires:       libc.so.6(GLIBC_2.35)(64bit), libstdc++.so.6()(64bit), libgcc_s.so.1()(64bit)
Requires:       libfontconfig.so.1()(64bit), libfreetype.so.6()(64bit), libGL.so.1()(64bit), libEGL.so.1()(64bit)
Requires:       libxkbcommon.so.0()(64bit), libxkbcommon-x11.so.0()(64bit), libX11.so.6()(64bit), libX11-xcb.so.1()(64bit)
Requires:       libxcb.so.1()(64bit), libXcursor.so.1()(64bit), libXi.so.6()(64bit), libXrandr.so.2()(64bit)
Requires:       libwayland-client.so.0()(64bit), libwayland-egl.so.1()(64bit)
Recommends:     (xclip or wl-clipboard), wmctrl, (zenity or kdialog), fzf, gcc, gcc-c++, make, cmake, curl, unzip, xz, python3, sqlite
Suggests:       gh, php-cli, composer

%description
Neovim IDE is Neovim inside a graphical window with menus, a project tree,
panels, a debugger, Git and tests. The keys of Neovim and those of IntelliJ
work together.

The package contains Neovim, Neovide, the plugins and the configuration.
The tools of each language are downloaded at the first start, if you want.
A Neovim already installed on the computer is not touched.

%install
mkdir -p %{buildroot}
cp -a @ROOT@/. %{buildroot}/

%files
%defattr(-,root,root,-)
/usr/bin/neovim-ide
/usr/lib/neovim-ide
/usr/share/applications/neovim-ide.desktop
/usr/share/icons/hicolor/scalable/apps/neovim-ide.svg
/usr/share/fonts/truetype/neovim-ide
/usr/share/doc/neovim-ide
