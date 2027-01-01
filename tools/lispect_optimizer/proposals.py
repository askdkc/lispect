"""Bounded replay of untrusted, recorded suggestions. No model or shell access."""
import subprocess

from .selection import AXIS, SQUARES, TWO, WINDOW, Exhausted, encode, hashed, strict_json

FIELDS = {"schema", "region", "rule", "parameters", "requires", "retain"}
ROLES = {
    WINDOW: ({"index": "j", "upper": "i", "width": "w"},
             {"positive-width", "stable-inputs"}, {"same-document"}, "window"),
    TWO: ({"first": "b", "second": "c"}, {"checked-grid", "bounded-radii"},
          {"domain-guard", "overlap"}, "pair"),
    AXIS: ({"axis": "x"}, {"bounded-axis", "total-expression"},
           {"domain-guard", "row-mask"}, "axis"),
    SQUARES: ({"index": "i", "carry": "s"}, {"single-carry", "unit-step", "wrap-i64"},
              {"empty-seed", "width-guard"}, "exact-factors"),
}
STANDARD = {"lo": ["max", 0, ["-", "i", ["-", "w", 1]]], "hi": ["+", "i", 1]}


def read_responses(path):
    if not path.is_file() or path.stat().st_size > 16384:
        raise ValueError("oversize or absent proposal history")
    items = strict_json(path.read_bytes())
    if isinstance(items, dict):
        items = [items]
    if not isinstance(items, list) or not items or len(items) > 16:
        raise ValueError("expected a bounded proposal history")
    return items


def subset(items, allowed):
    if (not isinstance(items, list) or len(items) > 8 or any(type(v) is not str for v in items)
            or len(items) != len(set(items)) or not set(items) <= allowed):
        raise ValueError("unknown or duplicated condition")
    return set(items)


def expression(tree, left, depth=0):
    """Construct SMT only from typed fixed operators and roles, never from strings."""
    left[0] -= 1
    if depth > 8 or left[0] < 0:
        raise ValueError("expression budget")
    if type(tree) is int and -1 <= tree <= 1:
        return f"(_ bv{tree % (1 << 64)} 64)"
    if type(tree) is str and tree in ("i", "n", "w"):
        return {"i": "i", "n": "n", "w": "w"}[tree]
    if not isinstance(tree, list) or len(tree) != 3 or tree[0] not in ("+", "-", "min", "max"):
        raise ValueError("not a permitted integer expression")
    a, b = (expression(child, left, depth+1) for child in tree[1:])
    if tree[0] in ("+", "-"):
        op = "bvadd" if tree[0] == "+" else "bvsub"
        return f"({op} {a} {b})"
    op = "bvslt" if tree[0] == "min" else "bvsgt"
    return f"(ite ({op} {a} {b}) {a} {b})"


def evaluate(tree, values):
    if type(tree) is int:
        return tree
    if type(tree) is str:
        return values[tree]
    a, b = (evaluate(child, values) for child in tree[1:])
    z = {"+": a+b, "-": a-b, "min": min(a, b), "max": max(a, b)}[tree[0]]
    return (z+(1 << 63)) % (1 << 64) - (1 << 63)


def window(bounds, budget):
    if not isinstance(bounds, dict) or set(bounds) != {"lo", "hi"}:
        raise ValueError("invalid bound roles")
    left = [64]
    low, high = [expression(bounds[bound], left) for bound in ("lo", "hi")]
    if len(low)+len(high) > 16384:
        raise ValueError("expanded expression budget")
    # The checker supplies all declarations, the width and the goal.
    query = f"""(set-option :timeout 4000)
(set-logic QF_BV)
(define-sort W () (_ BitVec 64))
(declare-const i W) (declare-const n W) (declare-const w W)
(define-fun zero () W (_ bv0 64)) (define-fun one () W (_ bv1 64))
(define-fun back () W (bvsub w one))
(assert (and (bvsge i zero) (bvslt i n) (bvsgt w zero)))
(check-sat)
(assert (not (and (= {low} (ite (bvslt i back) zero (bvsub i back)))
                  (= {high} (bvadd i one)))))
(check-sat)
"""
    try:
        p = subprocess.run(["z3", "-in"], input=query, text=True, capture_output=True,
                           timeout=min(5, budget.remaining()))
    except (OSError, subprocess.TimeoutExpired):
        return {"status": "unknown"}
    audit = {"solver_input": hashed(query.encode())}
    if p.returncode or p.stderr or p.stdout not in ("sat\nsat\n", "sat\nunsat\n"):
        return dict(audit, status="unknown")
    if p.stdout == "sat\nunsat\n":
        return dict(audit, status="checked")
    for n in range(1, 10):
        for w in range(1, n+3):
            for i in range(n):
                values = dict(n=n, w=w, i=i)
                lo, hi = [evaluate(bounds[name], values) for name in ("lo", "hi")]
                # Compare the ordered sets without trusting the candidate's
                # extent or iterating an arbitrary proposed range.
                actual = (lo, hi)
                truth = [j for j in range(n) if j <= i and i-j < w]
                if actual != (truth[0], truth[-1]+1):
                    return dict(audit, status="counterexample", scope="integer-window",
                                example=values, expected=truth, proposed_bounds=actual)
    return dict(audit, status="proof_insufficient")


def check(item, regions, offered, budget):
    if not isinstance(item, dict) or set(item) not in (FIELDS, FIELDS | {"bounds"}):
        raise ValueError("unexpected schema")
    if (type(item["schema"]) is not int or item["schema"] != 1 or
            not isinstance(item["rule"], str) or item["rule"] not in ROLES):
        raise ValueError("unknown protocol or rule")
    index = next((j for j in range(len(regions)) if item["region"] == "r"+str(j)), None)
    if index is None:
        raise ValueError("unbound region")
    source = regions[index]
    rule = item["rule"]
    roles, requires, retain, name = ROLES[rule]
    if rule == AXIS and source["rule"] == TWO:
        name = "axis-pair"
    if (not source["matched"] or source["arithmetic"] != "i64-wrap"
            or source.get("domain") != "signed-half-open" or source.get("order") != "ascending"
            or type(source.get("step")) is not int or source["step"] != 1 or name not in offered
            or (rule == SQUARES and (type(source.get("degree")) is not int or source["degree"] != 2
                                      or source.get("agreement") is not True))
            or not (source["rule"] == rule or
                    (rule == AXIS and source["rule"] in ("interval.projection", TWO)))):
        raise ValueError("rule does not match the compiler region")
    pre = subset(item["requires"], requires | {"nonpositive-width", "contiguous-ids"})
    retained = subset(item["retain"], retain)
    if {"positive-width", "nonpositive-width"} <= pre:
        return dict(status="inconsistent")
    if pre != requires:
        return dict(status="unproved_precondition")
    if rule == WINDOW and item["parameters"] == dict(roles, width="n"):
        return dict(status="counterexample", scope="width", example=dict(n=2, i=1, w=1, j=0))
    if item["parameters"] != roles:
        raise ValueError("unknown or swapped role")
    if retain != retained:
        if rule == WINDOW:
            return dict(status="counterexample", scope="document",
                        example=dict(ids=[0, 1, 0], i=2, w=3), expected=[0, 2])
        return dict(status="missing_observation")
    if rule == WINDOW:
        result = window(item.get("bounds", STANDARD), budget)
        if result["status"] != "checked":
            return result
    elif "bounds" in item:
        raise ValueError("unexpected bounds")
    else:
        result = {"status": "checked"}
    return dict(result, region=index, trial=name)


def replay(items, regions, offered, budget):
    # 'checked' permits only a trial. Only the compiler can authorize the
    # source transformation, and only the normal measurement gate can select it.
    outcome = dict(attempts=[], trial=None, region=None)
    seen = set()
    for item in items[:min(4, budget.iterations)]:
        try:
            raw = encode(item)
            budget.reserve("proposal", min(len(raw), 4096))
            fingerprint = hashed(raw)
            if len(raw) > 4096:
                result = {"status": "invalid"}
            elif fingerprint in seen:
                result = {"status": "duplicate"}
            else:
                seen.add(fingerprint)
                try:
                    result = check(item, regions, offered, budget)
                except (ValueError, TypeError, KeyError):
                    result = {"status": "invalid"}
            budget.remaining()
        except Exhausted:
            outcome["cutoff"] = "budget"
            break
        outcome["attempts"].append(dict(result, sha256=fingerprint))
        if result["status"] == "checked":
            outcome.update(trial=result["trial"], region=result["region"])
            break
    return outcome
