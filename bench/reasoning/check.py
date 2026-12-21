"""Run from the repository root. No network unless --live is given."""
import argparse
import calendar
import json
import re
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

# Fixed test inputs and labels. Live observations are extracted independently
# from each publisher's page, never from the expected value below.
CASES = [
    ("Python 3.11.0", "release date", "2022-10-24", "2022-10-25", "https://www.python.org/downloads/release/python-3110/"),
    ("Python 3.12.0", "release date", "2023-10-02", "2023-10-03", "https://www.python.org/downloads/release/python-3120/"),
    ("Python 3.13.0", "release date", "2024-10-07", "2024-10-08", "https://www.python.org/downloads/release/python-3130/"),
    ("RFC 9110", "title", "HTTP Semantics", "HTTP Caching", "https://www.rfc-editor.org/info/rfc9110/"),
    ("RFC 8259", "publication date", "2017-12", "2018-12", "https://www.rfc-editor.org/info/rfc8259/"),
    ("RFC 8446", "title", "The Transport Layer Security (TLS) Protocol Version 1.3",
     "The Transport Layer Security (TLS) Protocol Version 1.2", "https://www.rfc-editor.org/info/rfc8446/"),
]
CONTROLS = [
    ("社内の移行日は確定した", "unknown"),
    ("The user prefers the newer version", "unknown"),
    ("One plus one equals two", "(= (+ 1 1) 2)"),
    ("One plus one equals three", "(= (+ 1 1) 3)"),
    ("The converse holds", "(implies (and (implies p q) q) p)"),
    ("Unsupported expression", "(custom x)"),
]

def quote(text):
    return json.dumps(text, ensure_ascii=False)

def endpoint(url):
    parts = urlsplit(url)
    return parts.scheme, parts.netloc, parts.path.rstrip("/")

def firecrawl(action, arg):
    cmd = Path.home() / ".local/bin/firecrawl-local"
    p = subprocess.run([cmd, action, arg], check=True, capture_output=True, text=True, timeout=125)
    reply = json.loads(p.stdout)
    if reply.get("success") is not True:
        raise ValueError("Firecrawl failed")
    return reply["data"]

def observe(subject, field, url):
    page = firecrawl("scrape", url)
    meta = page["metadata"]
    if meta["statusCode"] != 200 or endpoint(meta.get("url") or meta["sourceURL"]) != endpoint(url):
        raise ValueError("unexpected response or redirect")
    title = meta["title"]
    md = page["markdown"].replace("\xa0", " ")
    if subject.startswith("Python"):
        if not title.startswith("Python Release " + subject + " |"):
            raise ValueError("wrong release")
        month, day, year = re.search(r"\*\*Release date:\*\* (\w+)\.? (\d+), (\d+)", md).groups()
        return f"{year}-{list(calendar.month_abbr).index(month[:3]):02}-{int(day):02}"
    if not title.startswith(subject + ": ") or not title.endswith(" | RFC Editor"):
        raise ValueError("wrong RFC")
    if field == "title":
        return title[len(subject) + 2:-len(" | RFC Editor")]
    month, year = re.search(r"(?m)^\* +([A-Za-z]+) (\d{4})\.", md).groups()
    return f"{year}-{list(calendar.month_name).index(month):02}"

def submit(exe, facts, round_no=0, evidence=None):
    args = [exe, "--json", "reasoning", "--round", str(round_no)]
    if evidence:
        args.extend(["--evidence", evidence])
    args.append("-")
    body = "".join(f' (premise {quote(label)} {expr})' for label, expr in facts)
    data = f'(answer "Review each premise independently." unknown{body})'
    p = subprocess.run(args, input=data, text=True, capture_output=True, timeout=90)
    if p.returncode != 1 or "E_PROOF" not in p.stderr:
        raise RuntimeError((p.returncode, p.stderr))
    out = json.loads(p.stdout)
    assert not out["ok"] and out["action"] == ("finish" if round_no else "revise")
    report = out["rounds"][0]
    assert len(report["checks"]) == len(facts) + 1
    return report

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lispect", default="target/arm64/lispect")
    parser.add_argument("--baseline", help="Optional pre-change binary")
    parser.add_argument("--live", action="store_true", help="Search and fetch the six public test records")
    args = parser.parse_args()
    facts = []
    for subject, field, right, wrong, _ in CASES:
        for value in (right, wrong):
            facts.append((f"{subject} {field} = {value}", f'(fact {quote(subject)} {quote(field)} {quote(value)})'))
    count = len(facts)
    if args.baseline:
        old = submit(args.baseline, [(label, "unknown") for label, _ in facts] + CONTROLS)
        assert all(c["status"] == "unknown" for c in old["checks"][:count + 2])
        print("baseline: all 12 public claims and 2 private claims returned unknown")
    first = submit(args.lispect, facts + CONTROLS)
    searches = [s for s in first["signals"] if s["kind"] == "web_search"]
    assert [s["target"] for s in searches] == [f"premise {i+1}" for i in range(count)]
    assert [s["query"] for s in searches] == [f"{a} {b}" for a, b, *_ in CASES for _ in range(2)]
    print(f"search signals: {len(searches)}/{count} public, 0/{len(CONTROLS)} controls")
    observations = []
    hits = 0
    missing = []
    for query, (subject, field, right, _, url) in zip(dict.fromkeys(s["query"] for s in searches), CASES):
        if args.live:
            try:
                results = firecrawl("search", query).get("web") or []
                urls = [r["url"] for r in results if r.get("url")]
            except (KeyError, ValueError, OSError, subprocess.SubprocessError) as e:
                print(query, "search unavailable", e)
                urls = []
            if not urls:
                missing.append(query)
            found = any(endpoint(candidate) == endpoint(url) for candidate in urls)
            hits += found
            print(query, "results:", len(urls), "publisher URL:", found, flush=True)
            # Fixed publisher URLs isolate retrieval from search ranking.
            value = observe(subject, field, url)
            print(query, value, url, flush=True)
        else:
            value = right
        observations.append("(source " + " ".join(map(quote, (subject, field, value, url))) + ")")
    assert len(observations) == len(CASES)
    if args.live:
        print(f"nonempty searches: {len(CASES) - len(missing)}/{len(CASES)}")
        print(f"publisher URL found by local search: {hits}/{len(CASES)}")
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "sources.lisp"
        path.write_text("\n".join(observations))
        review = submit(args.lispect, facts + CONTROLS, evidence=path)
        statuses = [c["status"] for c in review["checks"]]
        assert statuses[:count] == ["source_match", "source_mismatch"] * len(CASES), statuses
        assert statuses[count:-1] == ["unknown", "unknown", "proved", "unproved", "unproved", "unsupported"]
        print("source comparisons: 6 agreements, 6 discrepancies, 0 facts marked proved")
        revised = []
        for i, check in enumerate(review["checks"][:count]):
            subject, field = CASES[i // 2][:2]
            value = check["sources"][0]["value"]
            revised.append((f"{subject} {field} = {value}", f'(fact {quote(subject)} {quote(field)} {quote(value)})'))
        final = submit(args.lispect, revised, round_no=1, evidence=path)
        assert all(c["status"] == "source_match" for c in final["checks"][:count])
        print("after deterministic value replacement: 12 agreements, still not formal proofs")
    if missing:
        print("empty or unavailable searches:", ", ".join(missing))
        raise SystemExit(1)

if __name__ == "__main__":
    main()
