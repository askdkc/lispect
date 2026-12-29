"""Exercise the installer with a trusted cross build and a fresh destination."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

work = Path(sys.argv[1]).resolve()
tool = Path("tools/lispect").resolve()
with tempfile.TemporaryDirectory(dir=work.parent) as tmp:
    root = Path(tmp)
    source = root / "emacs-source"
    source.mkdir()
    env = dict(os.environ, HOME=str(root))
    default = root / "Applications/Lispect Emacs 31.app"
    auto = [tool, "emacs", "install"]
    missing = subprocess.run(auto, cwd=source, env=env, capture_output=True)
    assert missing.returncode and b"emacs cross all" in missing.stderr
    assert not default.exists()
    (root / "lispect-emacs31").symlink_to(work, target_is_directory=True)
    subprocess.run(auto, cwd=source, env=env, check=True)
    assert (default / "Contents/MacOS/Emacs").is_file()
    again = subprocess.run(auto, cwd=source, env=env, capture_output=True)
    assert again.returncode and b"Existing paths" in again.stderr
    app = root / "Applications/Lispect Emacs.app"
    cmd = [tool, "emacs", "install", work, app]
    subprocess.run(cmd, check=True)
    binary = app / "Contents/MacOS/Emacs"
    inode = binary.stat().st_ino
    again = subprocess.run(cmd, capture_output=True)
    assert again.returncode and b"Existing paths" in again.stderr
    assert binary.stat().st_ino == inode
    # The copied app must work with a different current directory.
    env = dict(os.environ, LISPECT_EDITOR_ELN=str(
        app / "Contents/Resources/site-lisp/lispect-commands.eln"))
    subprocess.run([binary, "-Q", "--batch", "-l", Path("tests/emacs-editor.el").resolve()],
                   cwd=root, env=env, check=True)
    selection = work / "build/selected.sexp"
    if selection.is_file():
        units, = (app / "Contents/Frameworks/native-lisp").glob("*/preloaded")
        subprocess.run([binary, "-Q", "--batch", "-l", Path("tests/emacs-preload.el").resolve(),
                        units, selection], cwd=root, check=True)
    if (work / "build/lispect-runtime.el").is_file():
        subprocess.run([binary, "-Q", "--batch", "-l",
                        Path("tests/emacs-closure-dispatch.el").resolve()], cwd=root, check=True)
    libraries = work / "build/libraries.tsv"
    if libraries.is_file():
        subprocess.run([binary, "-Q", "--batch", "-l", Path("tests/emacs-library.el").resolve(),
                        libraries], cwd=root, check=True)
        subprocess.run([binary, "-Q", "--batch", "-l", Path("tests/emacs-special.el").resolve()],
                       cwd=root, check=True)
    if libraries.is_file() and " macro)\n" in libraries.read_text():
        subprocess.run([binary, "-Q", "--batch", "-l", Path("tests/emacs-macros.el").resolve()],
                       cwd=root, check=True, stdout=subprocess.DEVNULL)
    if (work / "build/byte-compile/0000.elc").is_file():
        subprocess.run([sys.executable, Path("tests/emacs-bootstrap.py").resolve(),
                        work, "--installed", binary], cwd=root, check=True)
    invalid = root / "broken"
    app_link = invalid / "Lispect.app"
    (invalid / "editor").mkdir(parents=True)
    app_link.symlink_to(work / "Lispect.app")
    (invalid / "editor/commands.eln").write_bytes(b"invalid unit")
    failed_app = root / "Broken.app"
    failed = subprocess.run([tool, "emacs", "install", invalid, failed_app],
                            capture_output=True)
    assert failed.returncode and not failed_app.exists()
    assert not list(root.glob(".lispect-*"))
    print("Bundle relocation, existing destination and invalid ELN checks passed")
