"""Differential checks for the ARM64 Groonga port, using unrelated temporary data."""
import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import random
import subprocess
import tempfile


class Session:
    def __init__(self, build, directory, options=None):
        self.directory = directory
        directory.mkdir()
        self.build = build.resolve(strict=True)
        self.query_log = directory / 'queries'
        self.proc = None
        self.options = options or {}

    def start(self, new=False, log=False):
        command = [self.build / 'src/groonga', '--log-path', self.directory / 'log']
        if log:
            command.extend(['--query-log-path', self.query_log])
        if new:
            command.append('-n')
        self.proc = subprocess.Popen([*command, 'db'], cwd=self.directory,
                                     env=dict(os.environ, HOME=str(self.directory),
                                              GRN_PLUGINS_DIR=str(self.build / 'plugins'),
                                              LC_ALL='en_US.UTF-8', **self.options),
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def close(self):
        if self.proc:
            self.proc.stdin.close()
            self.proc.stdout.close()
            if self.proc.wait(timeout=30):
                raise RuntimeError(f'Groonga process exited with {self.proc.returncode}')
            self.proc = None

    def command(self, line):
        self.proc.stdin.write(line + '\n')
        self.proc.stdin.flush()
        response = self.proc.stdout.readline()
        if not response:
            raise RuntimeError(f'empty reply from {self.build} on {line[:110]}')
        reply = json.loads(response)
        if isinstance(reply, dict):
            return reply["header"]["return_code"], reply.get("body")
        return reply[0][0], reply[1] if len(reply) > 1 else None


def rows():
    rand = random.Random(82466)
    names = ('Å', '山', '夜', '森', '大阪', '飛行機', '火山', '海辺', 'abc', '花見')
    values = []
    for i in range(700):
        marker = ('k', 'é', '東', 'x"q', 'a', 'b', 'with space', '😀')[i % 8]
        key = marker + str(i)
        name = rand.choice(names)
        text = ''.join(rand.choices(names, k=rand.randrange(2, 48)))
        values.append([key, name, text])
    values.extend([['id-long', '海', '大阪の山々' * 200], ['empty', '', ''],
                   ['nested', 'x"q', '山の中 ２回 山の中'], ['ascii', 'abc', 'abc abcd ABC aa bb cc']])
    return values


def selects():
    for value in ('海', '山', '大阪', 'a', 'notfound'):
        for op in ('==', '@^'):
            yield f"""--filter 'name {op} "{value}"'"""
    for text in ('海', '山', '大阪', '大阪の山々', '山 火山', '火山 山', '大阪 OR 森', 'a',
                 'ABC', '２回', '夜', '夜 海', '山 OR 夜', 'abc OR 大阪', '海 AND 森',
                 '山 -夜', '海 OR 海', '山 山', '夜の空', '夜 OR missing', 'missing', 'missing 森'):
        yield f"--match_columns text --query '{text}'"


def verify(control, port, quick=False):
    with tempfile.TemporaryDirectory() as tmp, ExitStack() as stack:
        sessions = []
        for i, build in enumerate((control, port)):
            session = Session(build, Path(tmp) / str(i))
            stack.callback(session.close)
            sessions.append(session)
            session.start(new=True)
        checks = 0

        def compare(line, allow_error=False):
            nonlocal checks
            before, after = [s.command(line) for s in sessions]
            if before != after:
                raise ValueError(f'mismatch at {line[:130]}\n{str(before)[:330]}\n{str(after)[:330]}')
            if not allow_error and before[0]:
                raise ValueError(f'error {before[0]} at {line[:110]}')
            checks += 1
            return before[1]

        def reopen(log):
            for s in sessions:
                s.close()
                s.start(log=log)
            compare('cache_limit 0')

        def load(data):
            count = compare('load --table Books --columns _key,name,text\n' +
                            json.dumps(data, ensure_ascii=False, separators=(',', ':')))
            if count != len(data):
                raise RuntimeError('short load')

        def check_pages():
            for expr in selects():
                for sorting in ('_key', '-_score,_key', '_score,-_id', '-_id'):
                    options = '--output_columns _key,_score,_id --limit 17 --offset 1'
                    compare(f'select Books --cache no {expr} --sort_keys {sorting} {options}')
            for options in ('--limit 0', '--limit 1', '--offset 41 --limit 88', '--offset 90 --limit 0',
                            '--limit -1', '--offset -2', '--limit 500', '--offset 2048'):
                compare(f'select Books --match_columns text --query 山 --output_columns _key,_id '
                        f'--sort_keys -_score,_key {options}')

        for line in ('table_create Books TABLE_HASH_KEY ShortText',
                     'column_create Books name COLUMN_SCALAR ShortText',
                     'column_create Books text COLUMN_SCALAR Text',
                     'table_create ByName TABLE_PAT_KEY ShortText',
                     'column_create ByName by_name COLUMN_INDEX Books name',
                     'table_create Terms TABLE_PAT_KEY ShortText --default_tokenizer TokenBigram --normalizer NormalizerAuto',
                     'column_create Terms by_text COLUMN_INDEX|WITH_POSITION Books text'):
            compare(line)
        data = rows()
        load(data)
        compare('io_flush')
        reopen(False)
        check_pages()
        if not quick:
            load([['k0', '山', '別の森'], ['ascii', '山', ''], ['new', 'Å', '夜と山の間']])
            compare('delete Books --key id-long')
            compare('delete Books --key empty')
            check_pages()
            compare('io_flush')
            reopen(True)
            for expr in selects():
                compare(f'select Books --cache no {expr} --output_columns _id,_key,_score --sort_keys -_key --limit 128')
            compare('select Books --query 山 --match_columns text --sort_keys _key --output_columns _key --command_version 3')
            compare("select Books --filter 'name == \"山\"' --sort_keys -_score,_key --output_columns _key --scorer '_score += 3'")
            compare("select Books --filter 'name == \"山\"' --sort_keys -_key --output_columns _key,text --drilldown name")
            compare("select Books --filter 'bad_name == \"a\"' --sort_keys _key --output_columns _key", True)
            compare("select Books --filter 'name @^ \"山\"' --output_columns _key --limit 3 --sort_keys _key")
            for session in sessions:
                session.close()
                log = session.query_log.read_text()
                for tag in ('select(', 'sort(', 'output('):
                    if tag not in log:
                        raise ValueError('missing query log field ' + tag)
        return checks


def token_boundaries(control, port, blanks):
    """Read back an interrupted bulk-load path using the stock library."""
    settings = {"GRN_NGRAM_TOKENIZER_REMOVE_BLANK_ENABLE": blanks}
    collection = []
    # Exceed a builder's position limit after valid records have
    # already been staged, then overwrite an earlier key in the load.
    for i in range(479):
        value = ("あ い 東京 café A B １３ 34 !? 山　雪 😀\nとり " * 5) + str(i)
        collection.append([str(i), value])
    collection.extend([["right", "鳥"*2048], ["fallback", "森"*2049],
                       ["73", "updated 山 川"], ["later", "京都と水"]])
    payload = json.dumps(collection, ensure_ascii=False, separators=(',', ':'))
    assert len(payload.encode()) > 65536
    script = ['table_create Events TABLE_HASH_KEY ShortText',
              'column_create Events value COLUMN_SCALAR Text',
              'table_create ByWord TABLE_PAT_KEY ShortText --default_tokenizer TokenBigram --normalizer NormalizerAuto',
              'column_create ByWord full COLUMN_INDEX|WITH_POSITION Events value',
              'load --table Events --columns _key,value\n' + payload, 'io_flush']
    queries = [f"select Events --match_columns value --query '{word}' --cache no "
               "--sort_keys -_score,_key --output_columns _key,_id,_score --limit 128"
               for word in ("山", "鳥", "森", "い", "東京", "東京 OR 水", "あ い", "あい",
                            "Ａ", "café", "13", "雪", "😀", "京都", "川", "updated", "missing")]
    with tempfile.TemporaryDirectory() as tmp:
        baseline = None
        for index, build in enumerate((control, port)):
            session = Session(build, Path(tmp)/str(index), settings)
            try:
                session.start(new=True)
                for step in script:
                    status, value = session.command(step)
                    assert not status, (step[:50], status)
                    if step.startswith("load "):
                        assert value == len(collection)
                session.close()
                all_results = []
                # Reopen the port's database independently in both readers.
                for reader in ([control, port] if index else [control]):
                    session.build = reader.resolve(strict=True)
                    session.start()
                    assert not session.command("cache_limit 0")[0]
                    status, delta = session.command("index_column_diff ByWord full --progress_log_level error")
                    assert not status and delta == [], (blanks, index, str(delta)[:240])
                    all_results = [session.command(command) for command in queries]
                    assert all(not code for code, _ in all_results)
                    if baseline is None:
                        baseline = all_results
                    for k, (reference, result) in enumerate(zip(baseline, all_results)):
                        assert reference == result, (blanks, queries[k], str(result)[:161])
                    session.close()
            finally:
                session.close()
    print("TokenBigram blank removal", blanks, "index diff empty,", len(queries), "queries in both readers")


def logger(source, builds):
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp)/"logger"
        subprocess.run(["clang", "-std=gnu17", "-O2", "-I", source/"include",
                        Path(__file__).with_name("groonga-logger.c"), "-o", exe], check=True)
        for root in builds:
            lib = (root/"lib/libgroonga.dylib").resolve(strict=True)
            subprocess.run([exe, lib], cwd=tmp, timeout=20, check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("control", type=Path)
    parser.add_argument("port", type=Path)
    parser.add_argument("--quick", action="store_true")
    parser.add_argument("--source", type=Path, help="also verify the public logger ABI using the release headers")
    args = parser.parse_args()
    print("Groonga command comparisons", verify(args.control, args.port, args.quick))
    if not args.quick:
        for mode in ("yes", "no"):
            token_boundaries(args.control, args.port, mode)
    if args.source:
        logger(args.source, (args.control, args.port))
