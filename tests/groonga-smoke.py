"""Check the CMake launcher, emitted objects, loader and a disk-backed index."""
from collections import Counter
import argparse
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile


def check_build(build, mode, launcher=None):
    # The incremental builder calls this before touching any inputs.
    # The inventory checks must also be enforced by python -O.
    def require(ok, reason):
        if not ok:
            raise ValueError(f"invalid Groonga build at {build}: {reason}")

    build = build.resolve(strict=True)
    raw = mode == "--raw"
    profiled = mode == "--profiled"
    optimized = mode in ("--optimized", "--llvm", "--direct-pgo", "--profiled")
    launcher = launcher or Path(__file__).resolve().parents[1] / "tools/lispect-cc"
    require(launcher.is_absolute() and launcher.name == "lispect-cc"
            and launcher.is_file() and os.access(launcher, os.X_OK), "missing expected launcher")
    require((launcher.parent.parent / "target/arm64/lispect-unit").is_file(),
            "missing launcher-local compiler")
    commands = subprocess.check_output(["ninja", "-C", build, "-t", "commands"], text=True)
    outputs = {}
    for line in commands.splitlines():
        if str(launcher) not in line:
            continue
        argv = shlex.split(line)
        require(argv[0] == str(launcher) and "-c" in argv and "-o" in argv, "unexpected launcher")
        require(("--llvm" in argv) == (profiled or mode == "--llvm"), "backend mismatch")
        require(("-flto=thin" in argv) == profiled, "LTO mismatch")
        require(any(flag.startswith("-fprofile-use=") for flag in argv) ==
                (profiled or mode == "--direct-pgo"), "profile mismatch")
        output = (build / argv[argv.index("-o") + 1]).resolve(strict=True)
        require(build in output.parents and output not in outputs, f"unexpected object {output}")
        require(("-disable-llvm-passes" in argv) == raw, "optimization pipeline mismatch")
        if raw:
            require("-disable-O0-optnone" in argv, "unexpected optnone")
        levels = [arg for arg in argv if arg.startswith("-O")]
        require(levels, f"no optimization level for {output}")
        outputs[output] = levels[-1]
    counts = Counter()
    opt = "-O3" if optimized else "-O1"
    for entry in json.loads((build / "compile_commands.json").read_text()):
        src = Path(entry["file"])
        # macOS can spell the same temporary path /var/... or /private/var/...
        output = (build / entry["output"]).resolve(strict=True)
        level = outputs.pop(output, None)
        require(level == ("-O0" if raw or src.name == "db_wal_recover.cpp" else opt),
                f"missing object or unexpected flags for {src}")
        with output.open("rb") as obj:
            # Mach-O 64-bit magic, ARM64 CPU type and MH_OBJECT.
            header = obj.read(16)
            if profiled:
                require(header[:4].hex() == "dec0170b", "expected wrapped LLVM bitcode")
            else:
                require(header[:8].hex() == "cffaedfe0c000001" and header[12:] == bytes([1, 0, 0, 0]),
                        f"expected ARM64 MH_OBJECT at {output}")
        counts[src.suffix, level] += 1
    expected = ({(".c", "-O0"): 191, (".cpp", "-O0"): 29} if raw else
                {(".c", opt): 191, (".cpp", opt): 28, (".cpp", "-O0"): 1})
    require(not outputs and counts == expected, f"unexpected object inventory {counts}")
    return {f"{ext} {level}": count for (ext, level), count in sorted(counts.items())}


def smoke(build, home):
    exe = build / "src/groonga"
    env = dict(os.environ, HOME=str(home), GRN_PLUGINS_DIR=str(build / "plugins"),
               GRN_LOG_PATH=str(home / "log"), GRN_QUERY_LOG_PATH=str(home / "query"),
               LC_ALL="en_US.UTF-8", DYLD_PRINT_LIBRARIES="1")
    library = (build / "lib/libgroonga.dylib").resolve(strict=True)

    def run(args, commands=""):
        result = subprocess.run([exe, *args], cwd=home, env=env, input=commands,
                                text=True, capture_output=True, timeout=30, check=True)
        assert str(library) in result.stderr, "did not load the local libgroonga"
        if not commands:
            return result.stdout.splitlines()[0]
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        assert rows and all(r[0][0] == 0 for r in rows), rows
        return [r[1] for r in rows]

    version = run(["--version"])
    assert version.startswith("Groonga 16.1.8 ")
    created = run(["-n", "test"], """table_create Entries TABLE_HASH_KEY ShortText
column_create Entries body COLUMN_SCALAR Text
load --table Entries
[{"_key":"one","body":"Lispect で検索"},{"_key":"two","body":"Groonga テスト"}]
table_create Books TABLE_DAT_KEY ShortText
column_create Books body COLUMN_SCALAR Text
table_create Words TABLE_PAT_KEY ShortText --default_tokenizer TokenBigram --normalizer NormalizerAuto
column_create Words idx COLUMN_INDEX|WITH_POSITION Books body
load --table Books
[{"_key":"one","body":"Lispectで高速検索"},{"_key":"two","body":"東京で読書"},{"_key":"three","body":"全文検索テスト"}]
""")
    assert len(created) == 8 and created[2] == 2 and created[-1] == 3, created
    filtered, matched = run(["test"], """select Entries --filter '_key == "two"' --output_columns body
select Books --match_columns body --query 検索 --output_columns _key --sort_keys _key
""")
    assert filtered[0][2:] == [["Groonga テスト"]], filtered
    assert matched[0][2:] == [["one"], ["three"]], matched
    return dict(version=version, loaded=library.name, rows_loaded=created[2] + created[-1],
                reopened_filter=filtered[0][2:], reopened_fulltext=matched[0][2:])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("--launcher", type=Path)
    modes = parser.add_mutually_exclusive_group()
    for flag in ("--raw", "--optimized", "--direct-pgo", "--llvm", "--profiled"):
        modes.add_argument(flag, action="store_const", dest="mode", const=flag)
    args = parser.parse_args()
    build, mode = args.build.resolve(strict=True), args.mode or ""
    objects = check_build(build, mode, args.launcher)
    with tempfile.TemporaryDirectory() as tmp:
        key = "thinlto_objects" if mode == "--profiled" else "arm64_objects"
        print(json.dumps({key: objects, **smoke(build, Path(tmp))},
                         indent=2, ensure_ascii=False))
