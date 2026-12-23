#!/usr/bin/env python3
"""Builds the packages of Neovim IDE for the system it runs on.

    python3 packaging/build.py            Linux: deb and rpm. Windows: exe. macOS: dmg.
    python3 packaging/build.py --stage    only the program folder, without the packages

Everything a package contains comes from packaging/components.json, nvim/lazy-lock.json and nvim/tools-lock.json:
fixed versions, checked with their SHA-256 or their commit. The packages are written to dist/.
The work folder (~/.cache/neovim-ide-build, or NEOVIM_IDE_BUILD) can be deleted at any time.
"""
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import urllib.error
import urllib.request
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HERE = REPO / "packaging"
SYSTEM = {"Linux": "linux", "Darwin": "macos", "Windows": "windows"}[platform.system()]
VERSION = (REPO / "VERSION").read_text().strip()
WORK = Path(os.environ.get("NEOVIM_IDE_BUILD") or Path.home() / ".cache" / "neovim-ide-build")
DIST = REPO / "dist"
APP = WORK / "app"
COMPONENTS = json.loads((HERE / "components.json").read_text())
EXE = ".exe" if SYSTEM == "windows" else ""
SOURCE = "https://github.com/LorenzoElSalserito/lorenzodm-neovim-ide"
SUMMARY = "Neovim with the window of a classic IDE: menus, panels, Run and Debug"
# Folders of the plugins that only their authors need.
UNUSED = {".git", ".github", "tests", "test", "spec"}


def step(text):
    print(f"\n== {text}", flush=True)


def note(text):
    print(f"   {text}", flush=True)


def run(command, **options):
    return subprocess.run([str(part) for part in command], check=True, **options)


def fetch(url, tries=4):
    for attempt in range(tries):
        try:
            with urllib.request.urlopen(url, timeout=60) as answer:
                return answer.read()
        except urllib.error.HTTPError as problem:
            if problem.code == 404 or attempt == tries - 1:
                raise
        except OSError:
            if attempt == tries - 1:
                raise


def component(name):
    """Downloads a component, checks it and returns the file."""
    files = COMPONENTS[name]["files"]
    entry = files.get(SYSTEM) or files["all"]
    target = WORK / "downloads" / f'{COMPONENTS[name]["version"]}-{entry["url"].rsplit("/", 1)[1]}'
    if not target.exists() or hashlib.sha256(target.read_bytes()).hexdigest() != entry["sha256"]:
        note(entry["url"])
        data = fetch(entry["url"])
        if hashlib.sha256(data).hexdigest() != entry["sha256"]:
            sys.exit(f"{entry['url']}: the SHA-256 is not the expected one")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    return target


def unpack(archive, folder):
    """Unpacks into an empty folder. Returns the only folder inside, if there is one, as archives often have it."""
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive) as file:
            file.extractall(folder)
    else:
        with tarfile.open(archive) as file:
            file.extractall(folder, filter="data") if hasattr(tarfile, "data_filter") else file.extractall(folder)
    inside = list(folder.iterdir())
    return inside[0] if len(inside) == 1 and inside[0].is_dir() else folder


def program(archive, name):
    """The program called `name` inside a component."""
    folder = unpack(component(archive), WORK / "unpacked" / archive)
    found = next(path for path in sorted(folder.rglob(name + EXE)) if path.is_file())
    found.chmod(found.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return found


def install(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)
    target.chmod(0o755)


# --- The program folder ---------------------------------------------------------------------------


def programs():
    step("Neovim, Neovide and the font")
    shutil.copytree(unpack(component("neovim"), WORK / "unpacked" / "neovim"), APP / "nvim")
    if SYSTEM != "macos":  # On macOS it goes next to the launcher: see macos().
        install(program("neovide", "neovide"), APP / "bin" / f"neovide{EXE}")
    if SYSTEM != "linux":  # On Linux these come from the distribution.
        install(program("ripgrep", "rg"), APP / "bin" / f"rg{EXE}")
        install(program("fd", "fd"), APP / "bin" / f"fd{EXE}")
    if SYSTEM == "windows":
        # Neovim needs the C library of Visual Studio. A new Windows does not have it, so it goes next to nvim.exe.
        folders = [Path(os.environ[name]) / "Microsoft Visual Studio" for name in ("ProgramFiles", "ProgramFiles(x86)")]
        found = sorted(file for folder in folders for file in folder.glob("*/*/VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT/vcruntime140.dll"))
        if not found:
            sys.exit("vcruntime140.dll was not found: install the C++ tools of Visual Studio")
        for name in "vcruntime140.dll", "vcruntime140_1.dll":
            install(found[-1].parent / name, APP / "nvim" / "bin" / name)
    font = unpack(component("font"), WORK / "unpacked" / "font")
    (APP / "fonts").mkdir()
    for style in "Regular", "Bold", "Italic", "BoldItalic":
        shutil.copy2(font / f"JetBrainsMonoNerdFont-{style}.ttf", APP / "fonts")


def configuration():
    step("Configuration")
    tracked = subprocess.run(["git", "-C", str(REPO), "ls-files", "-z", "--cached", "--others", "--exclude-standard", "nvim"],
                             check=True, capture_output=True).stdout.decode().split("\0")
    for name in filter(None, tracked):
        if (REPO / name).exists():
            target = APP / "config" / Path(name).relative_to("nvim")
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(REPO / name, target)
    (APP / "setup").mkdir()
    shutil.copyfile(REPO / ("install.ps1" if SYSTEM == "windows" else "install.sh"), APP / "setup" / ("install.ps1" if SYSTEM == "windows" else "install.sh"))
    (APP / "VERSION").write_text(VERSION + "\n")


def neovim(*arguments, home):
    """Runs Neovim with folders of its own: the configuration of the person who builds is never read."""
    environment = {key: value for key, value in os.environ.items() if not key.startswith(("NVIM", "NEOVI", "XDG_", "GIT_"))}
    for kind in "config", "data", "state", "cache":
        environment[f"XDG_{kind.upper()}_HOME"] = str(home / kind)
    environment["IDE_SETUP"] = "1"
    # The parsers keep the names of their source files: without the folder of the computer that compiles them.
    if SYSTEM != "windows":
        environment["CFLAGS"] = environment["CXXFLAGS"] = f"-ffile-prefix-map={home}=."
    environment["PATH"] = str(WORK / "tools") + os.pathsep + environment["PATH"]
    return subprocess.run([str(APP / "nvim" / "bin" / f"nvim{EXE}"), "--headless", *arguments], env=environment, timeout=2400)


def plugins():
    """Downloads the plugins and compiles the parsers with the same steps as the installer, then takes only what is needed."""
    step("Plugins")
    lock = json.loads((REPO / "nvim" / "lazy-lock.json").read_text())
    home = WORK / "home"
    config, data = home / "config" / "nvim", home / "data" / ("nvim-data" if SYSTEM == "windows" else "nvim")
    shutil.rmtree(config, ignore_errors=True)
    shutil.copytree(APP / "config", config)
    install(program("tree-sitter", "tree-sitter"), WORK / "tools" / f"tree-sitter{EXE}")
    # The first pass may download newer versions, the second one goes back to the tested ones.
    neovim("+Lazy! restore", "+qa", home=home)
    shutil.copyfile(REPO / "nvim" / "lazy-lock.json", config / "lazy-lock.json")
    neovim("+Lazy! restore", "+qa", home=home)
    wrong = []
    for name, entry in sorted(lock.items()):
        folder = data / "lazy" / name
        head = subprocess.run(["git", "-C", str(folder), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
        if head != entry["commit"]:
            wrong.append(f"{name}: {head or 'missing'}, expected {entry['commit']}")
    if wrong:
        sys.exit("Plugins at the wrong version:\n" + "\n".join(wrong))
    note(f"{len(lock)} plugins at the tested versions")

    step("Syntax parsers")
    if neovim("-c", "lua require('ide.check').build_parsers()", home=home).returncode != 0:
        sys.exit("Some parsers were not compiled")
    # The library of the completion is downloaded the first time it is used.
    library = """lua require("lazy").load({ plugins = { "blink.cmp" } })
        local done
        require("blink.cmp.fuzzy.download").ensure_downloaded(function(problem, kind) done = problem or kind end)
        vim.wait(120000, function() return done ~= nil end)
        vim.cmd(done == "rust" and "qall!" or "cquit 1")"""
    if neovim("-c", library.replace("\n", " "), home=home).returncode != 0:
        sys.exit("The library of the completion was not downloaded")

    for name in lock:
        shutil.copytree(data / "lazy" / name, APP / "plugins" / name, symlinks=False,
                        ignore=lambda folder, names, top=data / "lazy" / name: UNUSED.intersection(names) if Path(folder) == top else {".git"}.intersection(names))
    # Without .git the plugin cannot compare its version: see lua/ide/bundle.lua.
    (APP / "plugins" / "blink.cmp" / "target" / "release" / "version").unlink(missing_ok=True)
    # The queries are links to the plugin: here they become files.
    shutil.copytree(data / "site", APP / "site", symlinks=False)
    for parser in (APP / "site" / "parser").iterdir():
        if SYSTEM == "linux":
            run(["strip", "--strip-unneeded", parser])
        elif SYSTEM == "macos":
            run(["strip", "-x", parser])
    note(f"{len(list((APP / 'site' / 'parser').iterdir()))} parsers")


def plugin_source(name):
    """The address of the exact version of a plugin."""
    folder = WORK / "home" / "data" / ("nvim-data" if SYSTEM == "windows" else "nvim") / "lazy" / name
    address = subprocess.run(["git", "-C", str(folder), "remote", "get-url", "origin"], check=True, capture_output=True, text=True).stdout.strip()
    commit = json.loads((REPO / "nvim" / "lazy-lock.json").read_text())[name]["commit"]
    return f"{re.sub(r'[.]git$', '', address)}/tree/{commit}"


def licenses():
    """The license of everything in the package. Without one of them there is no package."""
    step("Licenses")
    folder = APP / "licenses"
    folder.mkdir()
    shutil.copyfile(REPO / "LICENSE.md", folder / "neovim-ide.md")
    shutil.copyfile(REPO / "NOTICE", folder / "neovim-ide-NOTICE.txt")
    wanted = re.compile(r"^(licen[cs]e|copying|unlicense)", re.I)
    rows = []
    # Plugins: the text is in their folder.
    for plugin in sorted((APP / "plugins").iterdir()):
        text = next((file for file in sorted(plugin.iterdir()) if wanted.match(file.name)), None)
        if text is None and "same terms as Vim itself" not in "".join(file.read_text(errors="replace") for file in plugin.glob("README*")):
            sys.exit(f"{plugin.name} has no license")
        rows.append((plugin.name, plugin_source(plugin.name), f"plugins/{plugin.name}/{text.name}" if text else "licenses/neovim.txt (the license of Vim)"))
    # Programs, font and parsers: the text comes from their repository, at the version that is in the package.
    listing = APP / "config" / "parsers.lua"
    listing.write_text("""local all = dofile(arg[1]) local list = {}
        for name in vim.fs.dir(arg[2]) do name = name:gsub("%.so$", "") list[name] = { all[name].install_info.url, all[name].install_info.revision } end
        io.stdout:write(vim.json.encode(list))""")
    parsers = json.loads(subprocess.run(
        [str(APP / "nvim" / "bin" / f"nvim{EXE}"), "--clean", "-l", str(listing), str(APP / "plugins/nvim-treesitter/lua/nvim-treesitter/parsers.lua"), str(APP / "site" / "parser")],
        check=True, capture_output=True, text=True).stdout)
    listing.unlink()
    sources = {f"tree-sitter-{name}": (url, revision) for name, (url, revision) in parsers.items()}
    sources["neovim"] = ("https://github.com/neovim/neovim", "v" + COMPONENTS["neovim"]["version"])
    sources["neovide"] = ("https://github.com/neovide/neovide", COMPONENTS["neovide"]["version"])
    sources["jetbrains-mono"] = ("https://github.com/JetBrains/JetBrainsMono", "master")
    sources["nerd-fonts"] = ("https://github.com/ryanoasis/nerd-fonts", "v" + COMPONENTS["font"]["version"])
    if SYSTEM != "linux":
        sources["ripgrep"] = ("https://github.com/BurntSushi/ripgrep", COMPONENTS["ripgrep"]["version"])
        sources["fd"] = ("https://github.com/sharkdp/fd", "v" + COMPONENTS["fd"]["version"])

    def text_of(item):
        name, (url, revision) = item
        repository = re.sub(r"(\.git)?/?$", "", url).replace("https://github.com/", "https://raw.githubusercontent.com/")
        for file in "LICENSE", "LICENSE.txt", "LICENSE.md", "LICENSE-MIT", "OFL.txt", "COPYING", "LICENCE":
            try:
                return name, url, fetch(f"{repository}/{revision}/{file}")
            except urllib.error.HTTPError:
                continue
        return name, url, None

    with ThreadPoolExecutor(8) as pool:
        for name, url, text in pool.map(text_of, sorted(sources.items())):
            if text is None:
                sys.exit(f"{url} has no license")
            (folder / f"{name}.txt").write_bytes(text)
            rows.append((name, f"{re.sub(r'[.]git$', '', url)}/tree/{sources[name][1]}", f"licenses/{name}.txt"))
    if SYSTEM == "windows":
        (folder / "visual-c-runtime.txt").write_text(
            "vcruntime140.dll and vcruntime140_1.dll are part of the Microsoft Visual C++ Runtime.\nCopyright (c) Microsoft Corporation. All rights reserved.\n\n"
            "Microsoft allows programs to include them:\nhttps://learn.microsoft.com/visualstudio/releases/2022/redistribution\n")
        rows.append(("visual-c-runtime", "https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist", "licenses/visual-c-runtime.txt"))
    (APP / "LICENSES.md").write_text(
        "# Licenses\n\nNeovim IDE is under the Apache License 2.0. It is distributed together with the programs, plugins, parsers and font below.\n"
        "Each of them is a separate work and keeps its own license. The plugins are here as source code, without the folders of their tests.\n\n"
        "| Name | Source | License text |\n|---|---|---|\n" + "".join(f"| {name} | {source} | {text} |\n" for name, source, text in rows))
    note(f"{len(rows)} texts")


def stage():
    shutil.rmtree(APP, ignore_errors=True)
    APP.mkdir(parents=True)
    programs()
    configuration()
    plugins()
    licenses()
    if SYSTEM != "windows":
        install(REPO / "linux" / "neovim-ide", APP / "neovim-ide")
        for path in APP.rglob("*"):
            path.chmod(0o755 if path.is_dir() or os.access(path, os.X_OK) else 0o644)


# --- Packages ----------------------------------------------------------------------------------------


def fill(template, target, **values):
    text = template.read_text(encoding="utf-8")
    for key, value in {"VERSION": VERSION, "SUMMARY": SUMMARY, "SOURCE": SOURCE, **values}.items():
        text = text.replace(f"@{key}@", str(value))
    left = re.search(r"@[A-Z]+@", text)
    if left:
        sys.exit(f"{template}: {left[0]} has no value")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(text, encoding="utf-8", newline="\n")
    return target


def linux():
    step("deb and rpm")
    root = WORK / "root"
    shutil.rmtree(root, ignore_errors=True)
    home = root / "usr" / "lib" / "neovim-ide"
    shutil.copytree(APP, home)
    fonts = root / "usr" / "share" / "fonts" / "truetype" / "neovim-ide"
    fonts.parent.mkdir(parents=True)
    shutil.move(home / "fonts", fonts)
    (root / "usr" / "bin").mkdir()
    (root / "usr" / "bin" / "neovim-ide").symlink_to("../lib/neovim-ide/neovim-ide")
    desktop = (REPO / "linux" / "neovim-ide.desktop").read_text().replace("@HOME@/.local/bin/neovim-ide", "neovim-ide")
    for target, text in {
        "usr/share/applications/neovim-ide.desktop": desktop,
        "usr/share/icons/hicolor/scalable/apps/neovim-ide.svg": (REPO / "linux" / "neovim-ide.svg").read_text(),
        "usr/share/doc/neovim-ide/copyright": (HERE / "linux" / "copyright").read_text(),
    }.items():
        (root / target).parent.mkdir(parents=True, exist_ok=True)
        (root / target).write_text(text)
    for path in [root, *root.rglob("*")]:
        if not path.is_symlink():
            path.chmod(0o755 if path.is_dir() or os.access(path, os.X_OK) else 0o644)
    size = sum(path.stat().st_size for path in root.rglob("*") if path.is_file() and not path.is_symlink()) // 1024
    DIST.mkdir(exist_ok=True)

    # The rpm is made first: DEBIAN is a folder that only the deb needs.
    top = WORK / "rpm"
    shutil.rmtree(top, ignore_errors=True)
    spec = fill(HERE / "linux" / "neovim-ide.spec", top / "neovim-ide.spec", ROOT=root)
    # Without _buildhost the rpm would keep the name of this computer.
    run(["rpmbuild", "-bb", "--quiet", "--define", f"_topdir {top}", "--define", f"_dbpath {top / 'db'}", "--define", "_buildhost localhost", spec])
    rpm = next((top / "RPMS").rglob("*.rpm"))
    shutil.copyfile(rpm, DIST / f"neovim-ide-{VERSION}-1.x86_64.rpm")

    fill(HERE / "linux" / "control", root / "DEBIAN" / "control", SIZE=size)
    (root / "DEBIAN" / "control").chmod(0o644)
    (root / "DEBIAN").chmod(0o755)
    run(["dpkg-deb", "--root-owner-group", "-Zxz", "--build", root, DIST / f"neovim-ide_{VERSION}_amd64.deb"], stdout=subprocess.DEVNULL)
    shutil.rmtree(root / "DEBIAN")


def windows():
    step("exe")
    compiler = Path(os.environ["WINDIR"]) / "Microsoft.NET" / "Framework64" / "v4.0.30319" / "csc.exe"
    icon = REPO / "windows" / "neovim-ide.ico"
    shutil.copy2(icon, APP / "neovim-ide.ico")
    run([compiler, "/nologo", "/target:winexe", "/platform:x64", "/optimize", f"/win32icon:{icon}", "/reference:System.Windows.Forms.dll",
         f"/out:{APP / 'neovim-ide.exe'}", HERE / "windows" / "launcher.cs"])
    DIST.mkdir(exist_ok=True)
    inno = shutil.which("iscc") or r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe"
    run([inno, "/Q", f"/DVersion={VERSION}", f"/DApp={APP}", f"/DOutput={DIST}", f"/DIcon={icon}", HERE / "windows" / "neovim-ide.iss"])


def macos():
    step("dmg")
    bundle = WORK / "dmg" / "Neovim IDE.app"
    shutil.rmtree(WORK / "dmg", ignore_errors=True)
    contents = bundle / "Contents"
    shutil.copytree(APP, contents / "Resources", symlinks=True)
    shutil.copyfile(REPO / "macos" / "neovim-ide.icns", contents / "Resources" / "neovim-ide.icns")
    fill(HERE / "macos" / "Info.plist", contents / "Info.plist")
    mount = WORK / "neovide-dmg"
    mount.mkdir(exist_ok=True)
    run(["hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount, component("neovide")])
    try:
        install(next(mount.glob("*.app")) / "Contents" / "MacOS" / "neovide", contents / "MacOS" / "neovide")
    finally:
        run(["hdiutil", "detach", "-quiet", mount])
    # A real program and not a script: macOS keeps the signature of a script outside the file, and it gets lost.
    run(["clang", "-O2", "-arch", "arm64", "-mmacosx-version-min=12.0", "-o", contents / "MacOS" / "Neovim IDE", HERE / "macos" / "launcher.c"])
    # Every program and library inside, then the application. Without a paid certificate the signature is "ad hoc".
    kinds = subprocess.run(["find", str(contents), "-type", "f", "(", "-perm", "+111", "-o", "-name", "*.so", "-o", "-name", "*.dylib", "-o", "-name", "*.node", ")"],
                           check=True, capture_output=True, text=True).stdout.splitlines()
    for path in kinds:
        with open(path, "rb") as file:
            header = file.read(8)
        # Only the programs for Apple silicon need it. The Markdown preview is for Intel, and a new signature would break it.
        if header == b"\xcf\xfa\xed\xfe\x0c\x00\x00\x01":
            run(["codesign", "--force", "--sign", "-", path], stderr=subprocess.DEVNULL)
    run(["codesign", "--force", "--sign", "-", bundle])
    run(["codesign", "--verify", "--deep", "--strict", bundle])
    (WORK / "dmg" / "Applications").symlink_to("/Applications")
    DIST.mkdir(exist_ok=True)
    image = DIST / f"neovim-ide_{VERSION}_macos-arm64.dmg"
    image.unlink(missing_ok=True)
    run(["hdiutil", "create", "-quiet", "-volname", "Neovim IDE", "-srcfolder", WORK / "dmg", "-fs", "HFS+", "-format", "UDZO", image])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--stage", action="store_true", help="only the program folder")
    parser.add_argument("--pack", action="store_true", help="only the packages, from the program folder already there")
    options = parser.parse_args()
    if platform.machine().lower() not in {"linux": ("x86_64",), "windows": ("amd64",), "macos": ("arm64",)}[SYSTEM]:
        sys.exit(f"There is no package for this processor: {platform.machine()}")
    print(f"Neovim IDE {VERSION} for {SYSTEM}\nWork folder: {WORK}")
    if not options.pack:
        stage()
    if not options.stage:
        {"linux": linux, "windows": windows, "macos": macos}[SYSTEM]()
        step("Ready")
        for file in sorted(DIST.iterdir()):
            note(f"{file.name}  {file.stat().st_size / 1048576:.0f} MB")


if __name__ == "__main__":
    main()
