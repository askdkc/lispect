#!/usr/bin/env python3
"""Install the local tag-push hook and per-user release job on the signing Mac."""
import os
from pathlib import Path
import platform
import plistlib
import shlex
import shutil
import subprocess
import tempfile

LABEL = "com.github.askdkc.lispect.release"
TOOLS = Path(__file__).resolve().parent
HOME = Path.home()
STATE = HOME / ".local/share/lispect/release-agent"
PLIST = HOME / "Library/LaunchAgents" / (LABEL + ".plist")
MARKER = "# Lispect local release hook v1"


def write(path, data, executable=False):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        out.write(data)
    if executable:
        os.chmod(out.name, 0o700)
    os.replace(out.name, path)


def install():
    os.umask(0o077)
    if platform.system() != "Darwin" or platform.machine() != "arm64" or not os.getuid():
        raise SystemExit("Run as the signing user on Apple silicon")
    os.chdir(TOOLS.parent)
    git = Path(subprocess.check_output(["git", "rev-parse", "--path-format=absolute",
                                       "--git-common-dir"], text=True).strip())
    hook = git / "hooks/pre-push"
    if subprocess.run(["git", "config", "--get", "core.hooksPath"], capture_output=True).returncode != 1:
        raise SystemExit("Custom hooks path configured. Existing hooks left untouched.")
    if hook.is_symlink() or (hook.exists() and MARKER not in hook.read_text().splitlines()):
        raise SystemExit(f"Existing pre-push hook left untouched: {hook}")
    if (STATE / "git-dir").exists() and (STATE / "git-dir").read_text().strip() != str(git):
        raise SystemExit("A different clone owns the release agent")
    if PLIST.is_symlink() or (PLIST.exists() and plistlib.loads(PLIST.read_bytes()).get("Label") != LABEL):
        raise SystemExit("Unexpected LaunchAgent file")
    gh = shutil.which("gh")
    if not gh:
        raise SystemExit("Install GitHub CLI first")
    subprocess.run([gh, "auth", "status", "--hostname", "github.com"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, check=True)
    if "Developer ID Application:" not in subprocess.check_output(
            ["security", "find-identity", "-v", "-p", "codesigning"], text=True):
        raise SystemExit("Missing Developer ID Application identity")
    for directory in (STATE, STATE / "pending", STATE / "done", PLIST.parent, hook.parent):
        directory.mkdir(parents=True, exist_ok=True)
    domain = f"gui/{os.getuid()}"
    job = f"{domain}/{LABEL}"
    status = subprocess.run(["launchctl", "print", job], capture_output=True, text=True)
    if not status.returncode:
        if "state = running" in status.stdout:
            raise SystemExit("Release job is active. Retry after it finishes.")
    for name in ("local-release.py", "check-signed-archive.sh", "macos-signature.sh"):
        write(STATE / name, (TOOLS / name).read_bytes(), True)
    write(STATE / "git-dir", (str(git) + "\n").encode())
    cmd = ["/usr/bin/python3", "-I", "-u", str(STATE / "local-release.py"), str(STATE)]
    body = f'#!/bin/sh\n{MARKER}\nexec {shlex.join(cmd)} --push-url "$2"\n'
    plist = dict(Label=LABEL, ProgramArguments=cmd, RunAtLoad=True, StartInterval=120,
                 WatchPaths=[str(STATE / "pending")], WorkingDirectory=str(STATE),
                 StandardOutPath=str(STATE / "release.log"), StandardErrorPath=str(STATE / "release.log"),
                 EnvironmentVariables={"PATH": f"{Path(gh).parent}:/usr/bin:/bin:/usr/sbin:/sbin",
                                       "GH_PROMPT_DISABLED": "1", "HOME": str(HOME)})
    if not status.returncode:
        subprocess.run(["launchctl", "bootout", job], check=True)
    write(PLIST, plistlib.dumps(plist))
    subprocess.run(["launchctl", "bootstrap", domain, PLIST], check=True)
    write(hook, body.encode(), True)
    print(f"Installed {job}\n{hook}\n{STATE}/release.log")


if __name__ == "__main__":
    install()
