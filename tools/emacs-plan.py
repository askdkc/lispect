"""Validate all captured units before compiling any, with per-unit diagnostics."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import tempfile
from threading import Event, Lock
import zlib

ROOT = Path(__file__).resolve().parent.parent
BIN = Path(os.environ.get("LISPECT_EMACS_BIN", ROOT / "target/arm64"))
TOOL = BIN / "lispect-emacs"


def save(path, text):
    data = text if isinstance(text, bytes) else text.encode()
    if (not path.is_symlink() and path.is_file() and path.stat().st_size == len(data)
            and path.read_bytes() == data):
        return
    with tempfile.NamedTemporaryFile('wb', dir=path.parent, delete=False) as out:
        out.write(data)
    Path(out.name).replace(path)


def preload_units(build):
    """Read the exact definitions present at the end of loadup."""
    rows = {}
    for i, row in enumerate((build / 'selected.sexp').read_text().splitlines()):
        match = re.match(r'^\(((?:\\.|[^\\\s])+) "([^"]+)" ', row)
        if not match:
            raise ValueError(f"Invalid preload selection at line {i+1}")
        name, owner = match.groups()
        src = build / f'lispect-preload-{i//100:03d}.el'
        rows.setdefault(src, []).append((owner, name, row.endswith(' macro))')))
    if not rows:
        raise ValueError("No preloads in selection")
    return rows


def runtime_names(build):
    source = (build / "library-loader.el").read_text()
    names = re.findall(r'^\(defun ([^\s()]+) ', source, re.M)
    if (not names or len(names) != len(set(names))
            or any(not name.startswith("lispect--") for name in names)):
        raise ValueError("Missing, duplicate or unexpected Lispect runtime functions")
    return names


def units(build):
    """Read slot order from the capture manifests, not a directory glob."""
    rows = preload_units(build)
    hook = build / "site-load.el"
    if hook.exists() and "lispect-runtime.eln" in hook.read_text():
        rows[build / "lispect-runtime.el"] = [
            ("library-loader.el", name, False) for name in runtime_names(build)]
    manifest = (build / 'libraries.tsv').read_text().splitlines()
    if (build / "lispect-elisp").is_dir():
        manifest.extend((build / "initializers.tsv").read_text().splitlines())
    for line in manifest:
        owner, name, unit, slot, _, _, sig = line.split('\t')
        src = build / 'libraries' / f'lib-{int(unit)}.el'
        entries = rows.setdefault(src, [])
        if len(entries) != int(slot) or int(slot) >= 100:
            raise ValueError(f"Invalid slot in {line}")
        entries.append((owner, name, sig.endswith(' macro)')))
    if not any(src.parent != build for src in rows):
        raise ValueError("No captured libraries")
    return rows


def program_path(build, src):
    if (build / "lispect-elisp").is_dir():
        return build / "lispect-elisp" / src.relative_to(build).with_suffix(".lisp")
    return src


HEADER = b"(elisp-module 1)"
ZERO = b"\n;lispect-zero "


def batches(paths, jobs, max_files=64, max_bytes=1024 * 1024):
    # Keep the largest sources independent and bound each worker's live IR.
    pending = []
    size = 0
    limit = min(max_files, max(1, (len(paths) + jobs - 1) // jobs))
    for n, path in sorted(((p.stat().st_size, p) for p in paths), reverse=True):
        if pending and (len(pending) >= limit or size + n > max_bytes):
            yield pending
            pending, size = [], 0
        pending.append(path)
        size += n
    if pending:
        yield pending


def encode_zero(data):
    # Lispect's text runtime rejects embedded zeroes. Reserve one unused
    # private-use character in generated Unicode tables for transport.
    if b"\x00" not in data:
        return data, b""
    for cp in range(0xE000, 0xF900):
        mark = chr(cp).encode()
        if mark not in data:
            return data.replace(b"\x00", mark), mark
    raise ValueError("No free Unicode transport character")


def translate_packets(tool, mode, inputs):
    emit = mode == "emit-lispect"
    markers = []
    parts = []
    for data in inputs:
        marker = b""
        if emit:
            data, marker = encode_zero(data)
        elif data.startswith(HEADER + ZERO):
            meta, sep, rest = data[len(HEADER + ZERO):].partition(b"\n")
            if not sep or not re.fullmatch(rb"[0-9a-f]{6}", meta):
                raise ValueError("Invalid zero-byte metadata")
            marker = bytes.fromhex(meta.decode("ascii"))
            if not 0xE000 <= ord(marker.decode()) < 0xF900:
                raise ValueError("Invalid zero-byte marker")
            data = HEADER + b"\n" + rest
        parts.append(data)
        markers.append(marker)
    command = [tool, mode, "--batch", *(str(len(data)) for data in parts)]
    raw = subprocess.check_output(command, input=b"".join(parts), stderr=subprocess.PIPE)
    pos = 0
    outputs = []
    for marker in markers:
        end = raw.find(b"\n", pos, pos + 16)
        if end < 0 or not raw[pos:end].isdigit():
            raise ValueError("Invalid module length")
        length = int(raw[pos:end])
        pos = end + 1 + length
        if pos > len(raw):
            raise ValueError("Truncated Elisp module batch")
        data = raw[end+1:pos]
        if emit:
            if not data.startswith(HEADER):
                raise ValueError("Missing Elisp IR")
            if marker:
                data = HEADER + ZERO + marker.hex().encode() + data[len(HEADER):]
        elif marker:
            data = data.replace(marker, b"\x00")
        outputs.append(data)
    if pos != len(raw):
        raise ValueError("Unexpected Elisp batch output")
    return outputs


def translate_files(paths, jobs, tool, mode, publish, failure=None):
    stopped = Event()

    def process(group, inputs=None):
        if stopped.is_set():
            return
        if inputs is None:
            inputs = [src.read_bytes() for src in group]
        try:
            outputs = translate_packets(tool, mode, inputs)
        except subprocess.CalledProcessError as error:
            if len(group) > 1:
                mid = len(group) // 2
                process(group[:mid], inputs[:mid])
                process(group[mid:], inputs[mid:])
                return
            detail = error.stderr.decode(errors="replace").strip() or str(error)
            if failure:
                failure(group[0], detail)
                return
            raise ValueError(f"{group[0]}: {detail}") from error
        for path, content, data in zip(group, inputs, outputs):
            publish(path, content, data)
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        try:
            list(pool.map(process, batches(paths, jobs)))
        except KeyboardInterrupt:
            stopped.set()
            pool.shutdown(wait=True, cancel_futures=True)
            raise


def program_inputs(build, rows):
    sources = set(rows)
    sources.add(build / "inline.el")
    sources.update(s.with_suffix(".inline.el") for s in rows
                   if s.parent != build and s.with_suffix(".inline.el").is_file())
    return sources


def definition_order(content, entries):
    expected = [('defmacro' if macro else 'defun', name) for _, name, macro in entries]
    actual = re.findall(r'^\((defun|defmacro) ((?:\\.|[^\\\s])+) ', content.decode(), re.M)
    return actual == expected


def prepare_programs(build, rows, jobs, tool, version, order):
    if not (build / "lispect-elisp").is_dir():
        return {}
    cache = build / "preflight/programs.json"
    old = json.loads(cache.read_text()) if cache.exists() else {}
    sources = program_inputs(build, rows)
    records, pending, failures = {}, [], []
    seed = sha256(version.encode("ascii"))

    def key(content):
        digest = seed.copy()
        digest.update(content)
        return digest.hexdigest()

    for src in sorted(sources):
        name = str(src.relative_to(build))
        out = program_path(build, src)
        prior = old.get(name)
        if not src.is_file():
            failures.append((name, "Missing input"))
        elif (prior and prior[0] == key(src.read_bytes()) and out.is_file() and not out.is_symlink()
                and sha256(out.read_bytes()).hexdigest() == prior[1]):
            records[name] = prior
        else:
            pending.append(src)

    def publish(src, content, data):
        name = str(src.relative_to(build))
        out = program_path(build, src)
        if src.read_bytes() != content:
            raise ValueError(f"Source changed while translating {src}")
        # Retain one boolean per new unit, not all of the source buffers.
        # The final pre-publication pass still rehashes both inputs.
        if src in rows:
            try:
                order[src] = definition_order(content, rows[src])
            except UnicodeError as exc:
                failure(src, str(exc))
                return
        out.parent.mkdir(parents=True, exist_ok=True)
        save(out, data)
        records[name] = [key(content), sha256(data).hexdigest()]

    def failure(src, detail):
        failures.append((str(src.relative_to(build)), detail.replace("\n", " ").replace("\t", " ")))

    if pending:
        translate_files(pending, jobs, tool, "emit-lispect", publish, failure)
    if records != old:
        save(cache, json.dumps(records, sort_keys=True))
    if failures:
        save(cache.parent / "errors.tsv", "".join(
            f"{name}\t-\t-\t{err}\n" for name, err in sorted(failures)))
        raise ValueError(f"Elisp conversion failed for {len(failures)} units")
    return records


class CheckedCode:
    """Short-lived output from strict lowering. Never persist generated C."""
    def __init__(self, profile, budget=96 << 20):
        self.profile = profile.encode()
        self.remaining = budget
        self.lock = Lock()
        self.blocks = {}

    def unchanged(self, build, tool):
        # Rehash the actual inputs. Do not re-run conversion, repair edited
        # IR, rewrite caches, or run a second set of compiler workers here.
        if self.rows != units(build) or self.version != checker_version(tool):
            return False
        if not self.programs:
            return False
        sources = program_inputs(build, self.rows)
        if len(sources) != len(self.programs):
            return False
        seed = sha256(self.version.encode("ascii"))
        for src in sources:
            rel = src.relative_to(build)
            out = build / "lispect-elisp" / rel.with_suffix(".lisp")
            digest = seed.copy()
            digest.update(src.read_bytes())
            if out.is_symlink() or self.programs.get(str(rel)) != [
                    digest.hexdigest(), sha256(out.read_bytes()).hexdigest()]:
                return False
        return True

    @staticmethod
    def frames(expected, data, *, diagnostics=False):
        spans = []
        offset = 0
        for line in expected:
            if diagnostics and data.startswith(b"reject\t", offset) and data.endswith(b"\n"):
                return spans, data[offset:].decode().splitlines()
            prefix = line.encode() + b"\t"
            if not data.startswith(prefix, offset):
                raise ValueError("Invalid checked unit count")
            start = offset + len(prefix)
            end = data.find(b"\n", start, start + 16)
            if end < 0 or not data[start:end].isdigit():
                raise ValueError("Invalid checked code length")
            offset = end + 1 + int(data[start:end])
            if offset <= end + 1 or offset > len(data):
                raise ValueError("Incomplete checked code")
            spans.append((end + 1, offset))
        if offset != len(data) or diagnostics:
            raise ValueError("Unexpected checked code")
        return spans, []

    def accept(self, group, expected, data):
        # Validate every frame before making any of this batch available.
        spans, _ = self.frames(expected, data)
        if len(group) != len(spans):
            raise ValueError("Unexpected checked code")
        for src, (start, end) in zip(group, spans):
            block = zlib.compress(memoryview(data)[start:end], 1)
            with self.lock:
                if len(block) <= self.remaining:
                    self.blocks[src] = block
                    self.remaining -= len(block)


def checker_version(tool):
    return sha256(tool.read_bytes() + Path(__file__).read_bytes()).hexdigest()


def check(build, jobs, tool=TOOL, *, code=None):
    if not 1 <= jobs <= 64:
        raise ValueError("jobs must be 1..64")
    rows = units(build)
    directory = build / 'preflight'
    directory.mkdir(exist_ok=True)
    cache = directory / 'checked.json'
    old = json.loads(cache.read_text()) if cache.is_file() else {}
    version = checker_version(tool)
    order = {}
    programs = prepare_programs(build, rows, jobs, tool, version, order)
    if code is not None:
        code.rows, code.version, code.programs = rows, version, programs
    # Remember required helpers so removing an input cannot silently
    # turn a compile-time expansion into a runtime lookup on a retry.
    required = directory / 'helpers.json'
    if not required.exists():
        helpers = [str(p.relative_to(build)) for p in rows
                   if p.parent != build and p.with_suffix('.inline.el').is_file()]
        save(required, json.dumps(helpers))
    required_helpers = set(json.loads(required.read_text()))

    def inspect(src):
        label = str(src.relative_to(build))
        preload = src.parent == build
        mode = 'check-preload' if preload else 'check-library'
        private = build / 'inline.el' if preload else src.with_suffix('.inline.el')
        cmd = [tool, mode, program_path(build, src)]
        try:
            digest = sha256(json.dumps([version, mode, rows[src]]).encode())
            if programs:
                digest.update("".join(programs[label]).encode())
            else:
                content = src.read_bytes()
                digest.update(sha256(content).digest())
            if preload or label in required_helpers or private.exists():
                cmd.append('--inline=' + str(program_path(build, private)))
                if programs:
                    helper = programs.get(str(private.relative_to(build)))
                    if not helper:
                        raise ValueError(f"Missing inline helper: {private}")
                    digest.update("".join(helper).encode())
                else:
                    digest.update(sha256(private.read_bytes()).digest())
            key = digest.hexdigest()
            if old.get(label) == key:
                return label, key, [], True
            if programs and src not in order:
                content = src.read_bytes()
                if sha256(version.encode("ascii") + content).hexdigest() != programs[label][0]:
                    raise ValueError(f"Changed source: {src}")
            if not (order[src] if src in order else definition_order(content, rows[src])):
                return label, None, [(label, '-', '-', 'definition order or kind differs from manifest')], False
            return label, key, cmd, None
        except (OSError, UnicodeError, ValueError, subprocess.CalledProcessError) as exc:
            return label, None, [(label, '-', '-', str(exc))], False

    def rejected(src, lines):
        failures = []
        label = pending[src][0]
        for line in lines:
            if not line.startswith("reject\t"):
                raise ValueError("Unexpected checker diagnostic")
            _, pos, name, reason = line.split("\t", 3)
            index = int(pos) - 1
            if not 0 <= index < len(rows[src]) or rows[src][index][1] != name:
                raise ValueError("Unexpected rejected definition")
            failures.append((label, rows[src][index][0], name, reason))
        return label, None, failures, False

    def inspect_group(group):
        command = [tool, pending[group[0]][2][1], "--batch"]
        expected = []
        for src in group:
            _, _, cmd, _ = pending[src]
            command.extend([cmd[2], cmd[3] if len(cmd) > 3 else "-"])
            expected.append(f"checked\t{len(rows[src])}")
        try:
            if code is not None and code.remaining:
                command[2] = "--emit-batch"
                proc = subprocess.run(command, capture_output=True, input=code.profile)
                if not proc.returncode:
                    code.accept(group, expected, proc.stdout)
                    return [(pending[p][0], pending[p][1], [], False) for p in group]
                # The checker stops at the first failed unit. Keep the exact
                # prefix only if a complete, attributable rejection follows.
                # No C from a failed batch can reach the linker.
                try:
                    spans, lines = code.frames(expected, proc.stdout, diagnostics=True)
                    failed = rejected(group[len(spans)], lines)
                except ValueError:
                    pass  # Truncated output: fall back to diagnostic mode.
                else:
                    count = len(spans)
                    passed = [(pending[p][0], pending[p][1], [], False) for p in group[:count]]
                    del proc
                    rest = group[count+1:]
                    return passed + [failed] + (inspect_group(rest) if rest else [])
                command[2] = "--batch"
            if len(group) == 1:
                command = pending[group[0]][2]
            proc = subprocess.run(command, capture_output=True, text=True)
            if proc.returncode == 0 and proc.stdout.splitlines() == expected:
                return [(pending[p][0], pending[p][1], [], False) for p in group]
            if len(group) > 1:
                # Retain the verified prefix. Collect precise diagnostics for
                # every remaining file even if a compiler stopped on the first.
                passed = []
                for path, actual, wanted in zip(group, proc.stdout.splitlines(), expected):
                    if actual != wanted:
                        break
                    passed.append((pending[path][0], pending[path][1], [], False))
                if len(passed) == len(group):
                    passed.clear()
                rest = group[len(passed):]
                lines = proc.stdout.splitlines()[len(passed):]
                if lines and proc.returncode:
                    try:
                        failure = rejected(rest[0], lines)
                    except ValueError:
                        pass
                    else:
                        return passed + [failure] + (inspect_group(rest[1:]) if len(rest) > 1 else [])
                # Isolate the first unconfirmed unit, then resume batching.
                return passed + inspect_group(rest[:1]) + (inspect_group(rest[1:]) if len(rest) > 1 else [])
            src = group[0]
            label = pending[src][0]
            failures = []
            for line in proc.stdout.splitlines():
                if line.startswith('reject\t'):
                    _, pos, name, reason = line.split('\t', 3)
                    owner = rows[src][int(pos)-1][0] if 0 < int(pos) <= len(rows[src]) else "-"
                    failures.append((label, owner, name, reason))
            if not failures:
                failures.append((label, '-', '-', proc.stderr.strip() or "invalid checker result"))
            return [(label, None, failures, False)]
        except (OSError, UnicodeError, ValueError, subprocess.CalledProcessError) as exc:
            return [(pending[p][0], None, [(pending[p][0], '-', '-', str(exc))], False) for p in group]

    results, pending = [], {}
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        for path, record in zip(rows, pool.map(inspect, rows)):
            if record[3] is None:
                pending[path] = record
            else:
                results.append(record)
        groups = [group for preload in (True, False)
                  for group in batches([p for p in pending if (p.parent == build) == preload], jobs)]
        for entries in pool.map(inspect_group, groups):
            results.extend(entries)
    passed = {label: key for label, key, _, _ in results if key is not None}
    failures = [row for _, _, errors, _ in results for row in errors]
    reused = sum(cached for _, _, _, cached in results)
    report = directory / 'errors.tsv'
    save(report, ''.join('\t'.join(field.replace('\t', ' ').replace('\n', ' ') for field in row)
                         + '\n' for row in failures))
    if passed != old:
        save(cache, json.dumps(passed, sort_keys=True))
    print(f"Checked {len(rows)-reused} units, reused {reused}, {len(failures)} errors", flush=True)
    if failures:
        raise ValueError(f"ELN preflight failed (unit, source, symbol, reason): {report}")
    return passed


def compile_units(build, stage, jobs, env, tool=TOOL):
    """Compile only changed units. Nothing in stage is on the app's load path."""
    # Deep signing rewrites ELNs. Never compare a published app against
    # unsigned link hashes or overwrite a signed unit during a retry.
    for folder in ("preloaded", "lispect"):
        if not (stage / folder).resolve().is_relative_to(build.resolve()):
            raise ValueError("ELN staging must stay inside the build directory")
    directory = build / "preflight"
    report = directory / "errors.tsv"
    cache = directory / "compiled.json"
    boot = (build / "core/bootstrap-emacs").resolve()
    worker_env = dict(env, EMACSLOADPATH=str(build / 'lisp'))
    def bootstrap_id():
        st = boot.stat()
        return st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns

    # Offline fixtures can still report source errors without a bootstrap.
    if not boot.is_file():
        check(build, jobs, tool)
        raise ValueError(f"Missing bootstrap executable: {boot}")
    stamp = bootstrap_id()
    # Reject a mismatched bootstrap before translating or checking the tree.
    probe = [tool, "abi-profile", boot]
    marker = build / "strict.pending"
    if marker.is_file():
        probe.append(marker.read_text())
    response = subprocess.check_output(probe, text=True, env=worker_env)
    if not response.strip():
        raise ValueError("Missing bootstrap ABI profile")
    code = CheckedCode(response)
    checks = check(build, jobs, tool, code=code)
    profile = runpy.run_path(str(ROOT / 'tools/emacs-tree.py'))['identity'](tool, str(boot), response)
    target = sha256(json.dumps(profile, sort_keys=True).encode()).hexdigest()
    old = json.loads(cache.read_text()) if cache.is_file() else {}
    rows = code.rows
    for folder in ("preloaded", "lispect"):
        (stage / folder).mkdir(parents=True, exist_ok=True)

    pending, groups, results = {}, [], []
    for src in rows:
        label = str(src.relative_to(build))
        preload = src.parent == build
        key = [checks[label], target]
        result = stage / ('preloaded' if preload else 'lispect') / src.with_suffix('.eln').name
        if (result.is_file() and not result.is_symlink() and label in old and
                old[label] == [key, sha256(result.read_bytes()).hexdigest()]):
            results.append((label, old[label], None, True))
            code.blocks.pop(src, None)
        else:
            pending[src] = (label, key, result)
            if preload or src in code.blocks:
                groups.append([src])
    groups.extend(batches([p for p in pending if p.parent != build and p not in code.blocks], jobs, max_files=32))

    stopped = Event()
    completed_links = {}
    link_lock = Lock()

    def linked_unit(label, key, result, out):
        if not out.is_file() or out.is_symlink() or not out.stat().st_size:
            return label, None, "missing ELN", False
        digest = sha256(out.read_bytes()).hexdigest()
        out.replace(result)
        row = [key, digest]
        with link_lock:
            completed_links[label] = row
        return label, row, None, False

    def link_checked(src):
        label, key, result = pending[src]
        out = Path(scratch) / result.name
        # Match en-compile. Preloaded functions use -O3, lazy ones -O2.
        opt = "-O3" if src.parent == build else "-O2"
        command = ["clang", "-arch", "arm64", "-std=c11", "-dynamiclib",
                   "-fno-strict-aliasing", opt, "-mcpu=native",
                   "-Wl,-undefined,dynamic_lookup", "-x", "c", "-", "-o", out]
        linked = subprocess.run(command, env=worker_env, capture_output=True,
                                input=zlib.decompress(code.blocks.pop(src)))
        if linked.returncode:
            return label, None, linked.stderr.decode(errors="replace").strip() or "failed ELN", False
        return linked_unit(label, key, result, out)

    def compile_group(group):
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            command = [tool, 'eln-library-batch', '--profile-stdin']
            artifacts = []
            for src in group:
                label, key, result = pending[src]
                out = Path(tmp) / result.name
                program = program_path(build, src)
                if src.parent == build:
                    command = [tool, 'eln-preload', program, out, '--emacs=--profile-stdin',
                               '--inline=' + str(program_path(build, build / 'inline.el'))]
                else:
                    helper = src.with_suffix('.inline.el')
                    deps = '--inline=' + str(program_path(build, helper)) if helper.is_file() else src.parent
                    command.extend([program, out, deps])
                artifacts.append((label, key, result, program, out))
            proc = subprocess.run(command, env=worker_env, input=response, capture_output=True, text=True)
            # A failed linker may leave a partial output. Only trust the
            # contiguous prefix acknowledged by the compiler after linking.
            lines = proc.stdout.splitlines()
            completed = []
            for i, (label, key, result, program, out) in enumerate(artifacts):
                if proc.returncode and (i >= len(lines) or not lines[i].startswith(str(program) + '\t')):
                    failed = group[i:]
                    if len(failed) == 1:
                        completed.append((label, None, proc.stderr.strip() or "failed ELN", False))
                    else:
                        # Isolate failures without recompiling confirmed units.
                        completed.extend(attempt(failed[:1]))
                        completed.extend(attempt(failed[1:]))
                    break
                completed.append(linked_unit(label, key, result, out))
            if proc.returncode and all(not row[2] for row in completed) and len(lines) >= len(group):
                raise ValueError(proc.stderr.strip() or "failed ELN batch")
            return completed

    def attempt(group):
        if stopped.is_set():
            return []
        try:
            if group[0] in code.blocks:
                return [link_checked(group[0])]
            return compile_group(group)
        except (OSError, UnicodeError, ValueError, subprocess.CalledProcessError) as exc:
            return [(pending[src][0], None, str(exc), False) for src in group]

    # Start the largest jobs first. Unit basenames are unique across the
    # two namespaces, so all direct links can share one private directory.
    if groups:
        groups.sort(key=lambda g: len(code.blocks.get(g[0], b"")), reverse=True)
        with tempfile.TemporaryDirectory(dir=directory) as scratch, ThreadPoolExecutor(max_workers=jobs) as pool:
            try:
                for entries in pool.map(attempt, groups):
                    results.extend(entries)
            except KeyboardInterrupt:
                # map yields in submission order. Later links may already
                # have finished, including a prefix of an interrupted batch.
                stopped.set()
                pool.shutdown(wait=True, cancel_futures=True)
                if completed_links:
                    save(cache, json.dumps({**old, **completed_links}, sort_keys=True))
                raise
    passed = {label: key for label, key, _, _ in results if key}
    errors = [(label, err) for label, _, err, _ in results if err]
    reused = sum(cached for _, _, _, cached in results)
    if passed != old:
        save(cache, json.dumps(passed, sort_keys=True))
    save(report, ''.join(f"{label}\t-\t-\t" + reason.replace("\n", " ").replace("\t", " ") + "\n"
                         for label, reason in errors))
    print(f"Compiled {len(passed)-reused} units, reused {reused}, {len(errors)} errors", flush=True)
    if errors:
        raise ValueError(f"Native compilation failed: {report}")
    expected = {p.with_suffix('.eln').name for p in rows}
    actual = {p.name for p in stage.glob('*/*.eln')}
    if actual != expected:
        raise ValueError("Unexpected staged ELN set")
    # Refuse to publish a mix of old and new inputs after a concurrent edit.
    if bootstrap_id() != stamp:
        raise ValueError("Bootstrap executable changed during compilation")
    if code.programs:
        if not code.unchanged(build, tool):
            raise ValueError("Captured sources changed during compilation")
    elif check(build, jobs, tool) != checks:
        raise ValueError("Captured sources changed during compilation")


if __name__ == '__main__':
    import argparse
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("work", type=Path)
    cli.add_argument("jobs", type=int, nargs="?", default=6)
    a = cli.parse_args()
    try:
        check(a.work.resolve() / 'build', a.jobs)
    except (OSError, ValueError) as exc:
        cli.error(str(exc))
