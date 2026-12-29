"""Stage, sign and verify a Darwin app from a trusted Lispect cross build."""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
SITE = Path("Contents/Resources/site-lisp")
EXE = Path("Contents/MacOS/Emacs")
COMMANDS = SITE / "lispect-commands.eln"


def isolated_environment():
    # A shell inside another Emacs can supply runtime search paths even
    # with -Q. Capture and audit output paths are local to a single job.
    internal = {"INSIDE_EMACS", "LISPECT_TREE", "LISPECT_SITES", "LISPECT_REPLAY",
                "LISPECT_INITIALIZERS", "LISPECT_PRELOAD_RANGES", "LISPECT_INIT_AUDIT",
                "LISPECT_EDITOR_ELN"}
    return {k: v for k, v in os.environ.items()
            if not k.startswith(("EMACS", "XDG_")) and k not in internal}


def run(*cmd, **options):
    subprocess.run(cmd, check=True, **options)


def check_port(binary):
    symbols = subprocess.check_output(["/usr/bin/nm", binary], text=True)
    defined = {row[2] for line in symbols.splitlines()
               if len(row := line.split()) == 3 and row[1] in ("T", "t")}
    required = {"_rt_lp_" + name for name in (
        "new_region_cache", "xmalloc", "xstrdup", "tparam", "dynlib_open",
        "dynlib_open_for_eln", "dynlib_sym", "dynlib_func", "dynlib_error",
        "dynlib_close", "dynlib_addr")}
    required.update({"_tim_sort", "_lp_sort_abi", "_rt_lp_sort_power", "_rt_lp_sort_reverse"})
    required.update({"_dp_positions", "_lp_wrong_list", "_lp_wrong_cons", "_Fcar", "_Fsetcdr"})
    missing = required - defined
    if missing:
        raise SystemExit("Missing Lispect entry points: " + ", ".join(sorted(missing)))


def verify(app, *, project):
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    # Ignore external search paths and user init files. Check the actual
    # loaded compilation units in both startup modes after relocation.
    env = isolated_environment()
    for mode in ("-q", "-Q"):
        # tempfile can have cached the caller's SSD directory before the
        # compiler set TMPDIR. Keep both startup probes on the build volume.
        with tempfile.TemporaryDirectory(dir=env.get("LISPECT_STAGE_DIR")) as home:
            run(app / EXE, mode, "--batch", "-l", ROOT / "tests/emacs-installed.el",
                app / COMMANDS, "enabled" if mode == "-q" else "disabled",
                "project" if project else "legacy", cwd=home, env=dict(env, HOME=home))


def publish(app, dest):
    # Darwin renamex_np(..., RENAME_EXCL) cannot clobber a concurrently
    # installed bundle or move the new app into an existing directory.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    if rename(os.fsencode(app), os.fsencode(dest), 0x00000004):
        err = ctypes.get_errno()
        raise OSError(err, os.strerror(err), str(dest))


def startup_source(work):
    build = work / "build"
    receipt = build / "runtime.json"
    if receipt.exists() or (build / "runtime").is_dir():
        path = build / "runtime/site-start.el"
        if (receipt.is_symlink() or not receipt.is_file() or path.parent.is_symlink()
                or path.is_symlink() or not path.is_file()):
            raise SystemExit("Missing projected site startup source or receipt")
        data = path.read_bytes()
        try:
            expected = json.loads(receipt.read_text())["site-start"][1]
        except (ValueError, KeyError, IndexError, TypeError) as exc:
            raise SystemExit("Invalid project startup receipt") from exc
        if hashlib.sha256(data).hexdigest() != expected:
            raise SystemExit("Projected site startup source changed after compilation")
        return data
    return (ROOT / "emacs/site-start.el").read_bytes()


def install(work, dest, *, before_publish=None):
    src = work / "Lispect.app"
    editor = work / "editor/commands.eln"
    if dest.suffix != ".app" or os.path.lexists(dest):
        raise SystemExit("Choose a new .app destination. Existing paths are preserved.")
    if src.is_symlink() or not (src / EXE).is_file() or not editor.is_file():
        raise SystemExit("Expected Lispect.app and editor/commands.eln from emacs cross all")
    if src.resolve() in dest.resolve().parents:
        raise SystemExit("Choose a destination outside the source app")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", src)
    check_port(src / EXE)
    startup = startup_source(work)
    project = (work / "build/runtime.json").is_file()
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".lispect-", dir=dest.parent) as stage:
        app = Path(stage) / dest.name
        # Keep the source and the signed destination independent while
        # sharing unchanged file data on a local APFS volume.
        if src.stat().st_dev == dest.parent.stat().st_dev:
            run("/bin/cp", "-cRp", src, app)
        else:
            run("/usr/bin/ditto", src, app)
        site = app / SITE
        if (site.resolve() != site or not site.is_dir() or any(site.glob("site-start.*"))
                or os.path.lexists(app / COMMANDS)):
            raise SystemExit("Expected an unmodified bundle site-lisp directory")
        (site / "site-start.el").write_bytes(startup)
        shutil.copyfile(editor, app / COMMANDS)
        run("/usr/bin/codesign", "--force", "--deep", "--sign", "-", app)
        verify(app, project=project)
        if before_publish is not None:
            before_publish(app, project)
        publish(app, dest)
    verify(dest, project=project)
    print(f"Installed and verified {dest}")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        # Match cross all's default sibling directory, even through a symlink.
        work = Path.cwd().parent / "lispect-emacs31"
        destination = Path.home() / "Applications/Lispect Emacs 31.app"
    elif len(sys.argv) == 3:
        work = Path(sys.argv[1]).expanduser()
        destination = Path(sys.argv[2]).expanduser()
    else:
        raise SystemExit("usage: lispect emacs install [WORK DEST.app]")
    install(work.resolve(), destination.parent.resolve() / destination.name)
