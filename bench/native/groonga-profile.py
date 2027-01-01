"""Reproduce high-hit sorting and posting-list merges outside the timed run."""
import argparse
import json
from pathlib import Path
import re
import runpy
import subprocess
import tempfile
import time

runner = runpy.run_path(str(Path(__file__).with_name("groonga-search.py")))
Client, digest = runner["Client"], runner["digest"]


def minimal():
    # Many equal scores force the secondary ordering. Two frequent terms
    # exercise intersecting and disjoint postings as well as single terms.
    rows = [[f"doc-{i:05}", "題", "だい", "青い森" + (" 白い雲" if i % 3 else "")]
            for i in range(8191, -1, -1)]
    select = ("select Entries --cache no --output_columns _key,_score --limit 20 "
              "--sort_keys -_score,_key --match_columns body --query ")
    queries = {"fulltext": [select + "青い"],
               "combined": [select + "'青い 白い'", select + "'青い OR 白い'"]}
    return rows, json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode(), queries


def sample(client, commands, expected, seconds, report):
    with subprocess.Popen(["/usr/bin/sample", str(client.proc.pid), str(seconds), "1",
                           "-file", report], stdout=subprocess.DEVNULL,
                          stderr=subprocess.PIPE, text=True) as sampler:
        end = time.monotonic() + seconds + 10
        batches = 0
        try:
            while sampler.poll() is None:
                if time.monotonic() >= end:
                    raise TimeoutError("sampling timed out")
                if [client.command(cmd) for cmd in commands] != expected:
                    raise ValueError("unstable query result")
                batches += 1
        finally:
            if sampler.poll() is None:
                sampler.terminate()
        if sampler.returncode:
            raise RuntimeError(sampler.stderr.read()[:500])
    text = report.read_text()
    section = text.split("Sort by top of stack, same collapsed", 1)[1].split("Binary Images:", 1)[0]
    functions = re.findall(r"^ +(.+?) +\(in libgroonga[^)]+\)\s+(\d+)\s*$", section, re.M)
    if not functions or not batches:
        raise ValueError("no Groonga samples")
    # Never export raw call stacks, private paths or dictionary contents.
    return dict(batches=batches, commands=batches*len(commands), seconds=seconds,
                top_frames=[dict(function=f, samples=int(n)) for f, n in functions[:12]])


def profile(builds, data, seconds):
    if data:
        _, rows, payload = runner["corpus"](data)
        groups = runner["queries"](rows, runner["search_terms"](data))
    else:
        rows, payload, groups = minimal()
    result = dict(entries=len(rows), input_sha256=digest(payload), synthetic=not data,
                  counters=None, builds=[])
    expected = {}
    with tempfile.TemporaryDirectory() as tmp:
        for i, build in enumerate(builds):
            client = Client(build, Path(tmp) / str(i))
            client.create(payload, len(rows))
            measured = dict(library=client.binary, executable=client.executable)
            try:
                client.prepare()
                for name in ("fulltext", "combined"):
                    commands = groups[name]
                    replies = [client.command(cmd) for cmd in commands]
                    if replies != expected.setdefault(name, replies):
                        raise ValueError("different results for " + name)
                    hits = [response[0][0][0] for response in replies]
                    if not data:
                        if hits != ([8192] if name == "fulltext" else [5461, 8192]):
                            raise ValueError(f"unexpected {name} hit counts {hits}")
                        if name == "fulltext" and [r[0] for r in replies[0][0][2:]] != [
                                f"doc-{k:05}" for k in range(20)]:
                            raise ValueError("secondary key order changed")
                    summary = dict(hits=hits, reply_sha256=digest(json.dumps(replies).encode()))
                    if seconds:
                        summary.update(sample(client, commands, replies, seconds,
                                              client.home / (name + ".sample")))
                    measured[name] = summary
                client.check_inputs()
            finally:
                client.close()
            result["builds"].append(measured)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("builds", type=Path, nargs="+")
    parser.add_argument("--data", type=Path, help="use a local corpus instead of synthetic input")
    parser.add_argument("--sample", type=int, default=0, choices=range(0, 31), metavar="SECONDS")
    args = parser.parse_args()
    print(json.dumps(profile(args.builds, args.data, args.sample), indent=2, ensure_ascii=False))
