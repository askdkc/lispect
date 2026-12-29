"""Stage, sign and verify a Darwin app from a trusted Lispect cross build."""
import ctypes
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


def verify(app):
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    # Ignore external search paths and user init files. Check the actual
    # loaded compilation units in both startup modes after relocation.
    env = {k: v for k, v in os.environ.items() if not k.startswith("EMACS")}
    for mode in ("-q", "-Q"):
        run(app / EXE, mode, "--batch", "-l", ROOT / "tests/emacs-installed.el",
            app / COMMANDS, "enabled" if mode == "-q" else "disabled", env=env)


def publish(app, dest):
    # Darwin renamex_np(..., RENAME_EXCL) cannot clobber a concurrently
    # installed bundle or move the new app into an existing directory.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    if rename(os.fsencode(app), os.fsencode(dest), 0x00000004):
        err = ctypes.get_errno()
        raise OSError(err, os.strerror(err), str(dest))


def install(work, dest):
    src = work / "Lispect.app"
    editor = work / "editor/commands.eln"
    if dest.suffix != ".app" or os.path.lexists(dest):
        raise SystemExit("Choose a new .app destination. Existing paths are preserved.")
    if not (src / EXE).is_file() or not editor.is_file():
        raise SystemExit("Expected Lispect.app and editor/commands.eln from emacs cross all")
    if src.resolve() in dest.resolve().parents:
        raise SystemExit("Choose a destination outside the source app")
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", src)
    check_port(src / EXE)
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".lispect-", dir=dest.parent) as stage:
        app = Path(stage) / dest.name
        run("/usr/bin/ditto", src, app)
        site = app / SITE
        if (site.resolve() != site or not site.is_dir() or any(site.glob("site-start.*"))
                or os.path.lexists(app / COMMANDS)):
            raise SystemExit("Expected an unmodified bundle site-lisp directory")
        shutil.copyfile(ROOT / "emacs/site-start.el", site / "site-start.el")
        shutil.copyfile(editor, app / COMMANDS)
        run("/usr/bin/codesign", "--force", "--deep", "--sign", "-", app)
        verify(app)
        publish(app, dest)
    verify(dest)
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
