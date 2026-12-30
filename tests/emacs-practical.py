"""Compare practical workflows in stock Emacs and a direct Lispect Emacs build."""
import argparse
from contextlib import contextmanager, nullcontext, suppress
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
from threading import Thread

TESTS = Path(__file__).resolve().parent
APP_EXE = Path("Contents/MacOS/Emacs")
COMMANDS = Path("Contents/Resources/site-lisp/lispect-commands.eln")
CASES = {
    "gptel": ("gptel", None),
    "slime": ("slime", "sbcl"),
    "sqlformat": ("sqlformat", "sqlformat"),
    "flyspell": (None, "hunspell"),
    "japanese": (None, None),
}
RESULT = "LISPECT-PRACTICAL "


class OllamaFixture(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            message = request["messages"][-1]
            valid = (self.path == "/api/chat" and self.headers.get("Authorization") is None
                     and request["model"] == "lispect-fixture" and request.get("stream") is False
                     and message == {"role": "user", "content": "日本語の質問"})
        except (KeyError, IndexError, TypeError, ValueError):
            valid = False
        if not valid:
            self.send_error(400, "Unexpected gptel request")
            return
        response = json.dumps({
            "model": "lispect-fixture", "done": True,
            "message": {"role": "assistant", "content": "日本語の応答"},
        }, ensure_ascii=False).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)

    def log_message(self, *_args):
        pass


@contextmanager
def ollama_fixture():
    with ThreadingHTTPServer(("127.0.0.1", 0), OllamaFixture) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"127.0.0.1:{server.server_port}"
        finally:
            server.shutdown()
            thread.join()


def run(emacs, mode, args, *, case=None, program=None):
    locale = "en_US.UTF-8" if sys.platform == "darwin" else "C.UTF-8"
    with tempfile.TemporaryDirectory(prefix="lispect-emacs-practical-") as directory:
        home = Path(directory)
        tmp = home / "tmp"
        tmp.mkdir()
        env = dict(HOME=directory, TMPDIR=str(tmp), PATH=os.defpath,
                   LANG=locale, LC_ALL=locale, TZ="UTC",
                   XDG_CONFIG_HOME=str(home / "config"), XDG_CACHE_HOME=str(home / "cache"),
                   XDG_DATA_HOME=str(home / "data"), XDG_STATE_HOME=str(home / "state"))
        # Synchronous libgccjit trampolines may need the GCC runtime search path.
        if os.environ.get("LIBRARY_PATH"):
            env["LIBRARY_PATH"] = os.environ["LIBRARY_PATH"]
        if program:
            env["LISPECT_PRACTICAL_PROGRAM"] = str(program)
        if case == "sqlformat":
            bin_dir = home / "bin"
            bin_dir.mkdir()
            (bin_dir / "sqlformat").symlink_to(program)
            env["PATH"] = os.pathsep.join((str(bin_dir), str(program.parent), env["PATH"]))
        if case == "flyspell":
            dictionary = home / "dictionary"
            dictionary.mkdir()
            (dictionary / "lispect-practical.aff").write_text("SET UTF-8\n", encoding="utf-8")
            (dictionary / "lispect-practical.dic").write_text(
                "3\nhello\nworld\nspelling\n", encoding="utf-8")
            env.update(DICPATH=str(dictionary), DICTIONARY="lispect-practical")
        with (ollama_fixture() if case == "gptel" else nullcontext()) as host:
            if host:
                env["LISPECT_PRACTICAL_OLLAMA"] = host
            cmd = [emacs, mode, "--batch",
                   "--eval", "(setq native-comp-jit-compilation nil "
                             "native-comp-deferred-compilation nil "
                             "enable-local-variables nil enable-local-eval nil)", *args]
            with subprocess.Popen(cmd, cwd=home, env=env, stdin=subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  start_new_session=True, encoding="utf-8", errors="replace") as proc:
                try:
                    output, _ = proc.communicate(timeout=90)
                except subprocess.TimeoutExpired:
                    with suppress(ProcessLookupError):
                        os.killpg(proc.pid, signal.SIGKILL)
                    output, _ = proc.communicate()
                    raise RuntimeError(f"{emacs} {mode} timed out after 90 seconds\n{output}") from None
            if proc.returncode:
                raise RuntimeError(f"{emacs} {mode} exited {proc.returncode}\n{output}")
            return output


def result(output):
    rows = [line[len(RESULT):] for line in output.split("\n") if line.startswith(RESULT)]
    if len(rows) != 1:
        raise RuntimeError(f"Expected one result from Emacs\n{output}")
    return rows[0]


def check_builds(stock, lispect):
    version = ['--eval', f'(princ (concat "{RESULT}" emacs-version "\\n"))']
    stock_version = result(run(stock, "-Q", [
        "--eval", '(when (fboundp \'lispect--fn) (error "Expected stock Emacs"))', *version,
    ]))
    lispect_version = result(run(lispect, "-q", version))
    if stock_version != lispect_version:
        raise RuntimeError(f"Use matching upstream versions: stock {stock_version}, Lispect {lispect_version}")
    unit = lispect.parent.parent.parent / COMMANDS
    for mode, state in (("-q", "enabled"), ("-Q", "disabled")):
        run(lispect, mode, ["-l", TESTS / "emacs-installed.el", unit, state, "project"])
    print(f"Emacs {stock_version}: verified Lispect project startup with -q and -Q", flush=True)


def executable(path):
    found = shutil.which(os.path.expanduser(path)) if path else None
    return Path(found).absolute() if found else None


def app_executable(path):
    path = path.expanduser().absolute()
    return executable(path / APP_EXE if path.suffix == ".app" else path)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("stock", type=Path, help="stock Emacs .app or executable")
    cli.add_argument("lispect", type=Path, help="direct Lispect Emacs .app or its Contents/MacOS/Emacs")
    cli.add_argument("--load-path", action="append", type=Path, default=[],
                     help="directory containing package sources or installed Elisp (repeatable)")
    cli.add_argument("--case", choices=CASES, action="append", help="select a workflow (repeatable)")
    for name in ("sbcl", "sqlformat", "hunspell"):
        cli.add_argument("--" + name, default=name, help=f"path to {name} (default: look on PATH)")
    args = cli.parse_args()
    stock, lispect = app_executable(args.stock), app_executable(args.lispect)
    if not stock or not lispect or stock.samefile(lispect):
        cli.error("supply two distinct executable Emacs builds")
    if not (lispect.parent.parent.parent / COMMANDS).is_file():
        cli.error("the Lispect argument must point to a direct-build app with lispect-commands.eln")
    paths = [path.expanduser().resolve() for path in args.load_path]
    for path in paths:
        if not path.is_dir():
            cli.error(f"package path is not a directory: {path}")

    try:
        check_builds(stock, lispect)
    except (OSError, RuntimeError) as exc:
        print(f"FAIL startup: {exc}", file=sys.stderr)
        return 1
    failed = skipped = 0
    for case in dict.fromkeys(args.case or CASES):
        library, command = CASES[case]
        program = executable(getattr(args, command)) if command else None
        missing = []
        if library and not any((path / f"{library}{ext}").is_file()
                               for path in paths for ext in (".el", ".elc", ".el.gz")):
            missing.append(f"{library} on --load-path")
        if command and not program:
            missing.append(f"{command} executable")
        if missing:
            print(f"SKIP {case}: missing {', '.join(missing)}", flush=True)
            skipped += 1
            continue

        elisp = [arg for path in paths for arg in ("-L", path)]
        elisp += ["-l", TESTS / "emacs-practical.el", "-f", "lispect-practical-run", case]
        outcomes = {}
        for name, emacs, mode in (("stock", stock, "-Q"), ("Lispect", lispect, "-q")):
            try:
                outcomes[name] = result(run(emacs, mode, elisp, case=case, program=program))
            except (OSError, RuntimeError) as exc:
                print(f"FAIL {case} ({name}): {exc}", file=sys.stderr, flush=True)
        if len(outcomes) < 2:
            failed += 1
        elif outcomes["stock"] != outcomes["Lispect"]:
            print(f"FAIL {case}: stock {outcomes['stock']}, Lispect {outcomes['Lispect']}", file=sys.stderr)
            failed += 1
        else:
            print(f"PASS {case}: {outcomes['stock']}", flush=True)
    return 1 if failed else 2 if skipped else 0


if __name__ == "__main__":
    sys.exit(main())
