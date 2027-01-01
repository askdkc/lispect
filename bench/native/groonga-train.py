"""Collect an independent IR profile using only Groonga's Japanese manual."""
import argparse
from collections import Counter
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import runpy
import tempfile

benchmark = runpy.run_path(str(Path(__file__).with_name("groonga-search.py")))


class Paragraphs(HTMLParser):
    def __init__(self):
        super().__init__()
        self.in_paragraph = False
        self.parts = []

    def handle_starttag(self, tag, attrs):
        if tag == "p":
            self.in_paragraph = True

    def handle_endtag(self, tag):
        if tag == "p":
            self.parts.append("\n")
            self.in_paragraph = False

    def handle_data(self, data):
        if self.in_paragraph:
            self.parts.append(data)


def corpus(manual):
    rows = []
    terms = Counter()
    for path in sorted(manual.rglob("*.html")):
        text = Paragraphs()
        text.feed(path.read_text(encoding="utf-8"))
        for line in "".join(text.parts).splitlines():
            sentence = " ".join(line.split())
            words = re.findall(r"[A-Za-z]{3,}|[一-鿿]{2,}", sentence)
            if words and 12 <= len(sentence) <= 1500:
                terms.update(words)
                rows.append([str(len(rows)), words[0], words[-1], sentence])
    if not rows:
        raise ValueError(f"No training paragraphs in {manual}")
    return rows, terms


def train(source, build):
    rows, terms = corpus(source / "doc/locale/ja/html")
    payload = json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode()
    queries = benchmark["queries"](rows)
    base = "select Entries --cache no --output_columns _key --limit 20 --sort_keys -_score,_key --match_columns body --query "
    popular = [word for word, _ in terms.most_common(60) if word.lower() not in ("the", "are", "and")][:24]
    queries["fulltext"] = [base + word for word in popular]
    queries["combined"] = [base + f"'{x} OR {y}'" for x, y in zip(popular[::2], popular[1::2])]
    with tempfile.TemporaryDirectory() as tmp:
        client = benchmark["Client"](build, Path(tmp) / "train")
        client.create(payload, len(rows))
        client.prepare()
        try:
            for _ in range(30):
                for commands in queries.values():
                    for command in commands:
                        client.command(command)
        finally:
            client.close()
    print(f"Trained on {len(rows)} paragraphs, SHA-256 {benchmark['digest'](payload)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("build", type=Path)
    args = parser.parse_args()
    train(args.source, args.build)
