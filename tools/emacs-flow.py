"""Resolve Lispect block numbers against Clang's unoptimized Emacs ABI fragments."""
import re
import sys
from pathlib import Path

# Only symbolic registers can be removed without renumbering LLVM temporaries.
ENTER = re.compile(r"  (%[a-zA-Z.][\w.]*) = call i32 @lp_flow_enter\(i32 noundef (\d+), i32 noundef (\d+)\)")
CASE = re.compile(r"    i32 (\d+), label (%[\w.]+)")
EDGE = re.compile(r"  call void @lp_flow_(jump|branch)\(i32 noundef (\d+), i32 noundef (\d+)"
                  r"(?:, i32 noundef (\d+), i1 (?:noundef )?(?:zeroext )?(%[\w.]+|true|false))?\)")


def connect(text):
    sites = {}
    edges = 0
    result = []
    lines = iter(text.splitlines())
    for line in lines:
        if "@lp_flow_" not in line:
            result.append(line)
            continue
        if line.startswith("declare "):
            continue
        start = ENTER.fullmatch(line)
        if start:
            reg, site, entry = start.groups()
            if site in sites or not next(lines).startswith(f"  switch i32 {reg}, label "):
                raise ValueError(f"invalid dispatch {site}")
            blocks = sites[site] = {}
            for item in lines:
                if item == "  ]":
                    break
                case = CASE.fullmatch(item)
                if not case or case[1] in blocks:
                    raise ValueError(f"invalid block {item}")
                blocks[case[1]] = case[2]
            if "0" not in blocks:
                raise ValueError("missing continuation")
            result.append(f"  br label {blocks[entry]}")
            continue
        edge = EDGE.fullmatch(line)
        if not edge:
            raise ValueError(f"invalid edge {line}")
        terminator = next(lines)
        # UBSan lowers the marker's __builtin_unreachable into an
        # unconditional trip to its handler. Redirect only this edge.
        # Real sanitizer checks inside a host fragment remain intact.
        if terminator != "  unreachable" and not re.fullmatch(
                r"  br i1 false, label %cont\d*, label %handler\.builtin_unreachable\d*, "
                r"!prof !\d+, !nosanitize !\d+", terminator):
            raise ValueError(f"unexpected marker terminator {terminator}")
        op, site, yes, no, cond = edge.groups()
        blocks = sites[site]
        if op == "jump" and no is None:
            result.append(f"  br label {blocks[yes]}")
        elif op == "branch" and no is not None:
            result.append(f"  br i1 {cond}, label {blocks[yes]}, label {blocks[no]}")
        else:
            raise ValueError(f"invalid operands {line}")
        edges += 1
    if not sites or edges < len(sites):
        raise ValueError("missing Lispect control graph")
    print(f"Lispect heap: {len(sites)} sites, {edges} control transfers", file=sys.stderr)
    return "\n".join(result) + "\n"


PROTOTYPE = re.compile(r"^(declare|define) ((?:zeroext )?\w+) @(\w+)\(([^)]*)\)")


def signature(match):
    args = tuple(arg.split()[0] for arg in match[4].split(",") if arg.strip())
    return match[2], args


def merge(host, mark, abi):
    # Opaque LLVM pointers do not guarantee matching function signatures.
    # Check the pinned declarations before replacing them with definitions.
    exports = {}
    for line in abi.splitlines():
        match = PROTOTYPE.match(line)
        if match and match[1] == "define":
            exports[match[3]] = signature(match)
    lines = []
    seen = set()
    for line in connect(host).splitlines():
        match = PROTOTYPE.match(line)
        if match and match[3] in exports:
            if match[1] != "declare" or signature(match) != exports[match[3]]:
                raise ValueError(f"Emacs ABI mismatch for {match[3]}")
            seen.add(match[3])
        else:
            lines.append(line)
    required = {"mark_stack_empty_p", "mark_object", "mark_objects",
                "mark_stack_push_value", "mark_stack_push_values"}
    if required - seen:
        raise ValueError(f"missing Emacs declarations: {sorted(required - seen)}")
    at = next(i for i, line in enumerate(lines) if line.startswith("attributes #"))
    if "sanitize_address" in host:
        # Instrument the merged functions as well as the host.
        mark, abi = (re.sub(r"^(define [^\n]+) \{$", r"\1 sanitize_address {", text, flags=re.M)
                     for text in (mark, abi))
    lines[at:at] = [mark, abi]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    sys.stdout.write(merge(*(Path(path).read_text() for path in sys.argv[1:])))
