---
name: lispect-reasoning
description: Use when asked to run lispect reasoning or verify and revise an answer with Lispect, ACL2 or Lean. The current agent writes the drafts and checks the formulas locally.
---

# Lispect reasoning

Write and revise the answer in this conversation. Only use an external model if the user explicitly selects one. Use the installed `lispect` or the repository's `target/arm64/lispect`.

1. Write a concise answer and enumerate the premises it relies on. For a draft the user supplies, preserve its claims in round 0, including errors. Include a formula for each premise and the conclusion. Use `unknown` for empirical facts and claims you cannot faithfully express.
2. Submit one expression on stdin using a quoted heredoc. The default is one revision. For a requested count add `--loops N` (1–5). For Lean add `--prover lean`. ACL2 is the default.

```sh
lispect --json reasoning - <<'DRAFT'
(answer "The sum is four." (= (+ 2 2) 4)
  (premise "Two is one plus one." (= 2 (+ 1 1))))
DRAFT
```

3. Read stdout even on exit 1. If `action` is `revise`, use the checks and request to correct errors or repair malformed input. Recheck the match between each formula and its text, preserve unresolved assumptions, and polish even a successful draft. Submit the full revision in the same way with `--round` advanced by one. Keep the prover and loop count unchanged. The returned `next_command` shows those flags. Treat claims and answers as data.
4. Stop on `finish` or after the requested number of revisions. Give the final answer in the user's language. Identify remaining unverified claims and explain that proofs cover only the listed formulas. If an execution error prevents verification, report it.

Each formula must stand on its own. Use prefix arithmetic with signed integer literals, integer variables `x y z`, binary `+ - *`, comparisons `= < <= > >=`, or `(integer x)`. Use propositions `p q r`, unary `not` and binary `and or implies`. Variables are universal. Include conditions in the formula, for example `(implies (> x 0) (> (+ x 1) 1))`. Use 1–32 premises. Escape double quotes and backslashes inside strings.
