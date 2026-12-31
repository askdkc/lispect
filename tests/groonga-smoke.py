"""Check the CMake launcher, emitted objects, loader and a disk-backed index."""
from collections import Counter
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile


def check_build(build, raw=False):
    launcher = Path(__file__).resolve().parents[1] / "tools/lispect-cc"
    commands = subprocess.check_output(["ninja", "-C", build, "-t", "commands"], text=True)
    outputs = {}
    for line in commands.splitlines():
        if str(launcher) not in line:
            continue
        argv = shlex.split(line)
        assert argv[0] == str(launcher) and "-c" in argv
        output = build / argv[argv.index("-o") + 1]
        assert output not in outputs
        assert ("-disable-llvm-passes" in argv) == raw
        if raw:
            assert "-disable-O0-optnone" in argv
        outputs[output] = [arg for arg in argv if arg.startswith("-O")][-1]
    counts = Counter()
    for entry in json.loads((build / "compile_commands.json").read_text()):
        src = Path(entry["file"])
        output = build / entry["output"]
        level = outputs.pop(output)
        assert level == ("-O0" if raw or src.name == "db_wal_recover.cpp" else "-O1"), src
        with output.open("rb") as obj:
            # Mach-O 64-bit magic, ARM64 CPU type and MH_OBJECT.
            header = obj.read(16)
            assert header[:8].hex() == "cffaedfe0c000001" and header[12:] == bytes([1, 0, 0, 0])
        counts[src.suffix, level] += 1
    expected = ({(".c", "-O0"): 191, (".cpp", "-O0"): 29} if raw else
                {(".c", "-O1"): 191, (".cpp", "-O1"): 28, (".cpp", "-O0"): 1})
    assert not outputs and counts == expected, counts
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
    build = Path(sys.argv[1]).resolve(strict=True)
    objects = check_build(build, raw=sys.argv[2:] == ["--raw"])
    with tempfile.TemporaryDirectory() as tmp:
        print(json.dumps(dict(arm64_objects=objects, **smoke(build, Path(tmp))),
                         indent=2, ensure_ascii=False))
