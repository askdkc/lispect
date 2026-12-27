# Revising answers with ACL2 or Lean

Build with `make bootstrap`. Put `timeout` and either `acl2` (the default)
or `lean` on PATH. The proof commands were tested with ACL2 8.7 and Lean
4.19.0 with its standard library. No Mathlib project is needed. On macOS,
Homebrew offers ACL2 as `brew install acl2`. If your system lacks `timeout`,
Homebrew's `coreutils` provides it in `$(brew --prefix coreutils)/libexec/gnubin`.

## Use the current agent

The agent in your chat writes the draft and revisions. Lispect checks
formulas locally and returns a request for the next turn. This path uses
no model provider, subscription, API key or background service.

For Codex, install the [skill](../skills/lispect-reasoning/SKILL.md) once
from the repository or release directory. Make sure `lispect` is on PATH.

```sh
mkdir -p "${CODEX_HOME:-$HOME/.codex}/skills"
cp -R skills/lispect-reasoning "${CODEX_HOME:-$HOME/.codex}/skills/"
```

In a chat where the skill is available, try

> Use $lispect-reasoning to check whether x + 1 is greater than x for every integer x. Revise twice.

### Agent protocol

Any agent that can run commands can use the same protocol without the
skill. The CLI is stateless. The caller holds the conversation and advances
the round. A standalone shell cannot ask your running chat to write a reply.

1. Optionally pass the question as an argument. `lispect --json reasoning 'What is 2 + 2?'`
   returns `action: draft`, instructions for writing the draft, and the first
   command to run. If you already have a draft, go straight to step 2.
2. Submit one complete [answer expression](#response-format) on stdin.
   Round 0 is the initial draft. Use `--loops N` for 1–5 revisions, default 1.
   You can omit the dash when piping a draft.

```sh
lispect --json reasoning - <<'DRAFT'
(answer "Five." (= (+ 2 2) 5)
  (premise "Doubling two gives five." (= (* 2 2) 5)))
DRAFT
```

3. Read stdout even on exit 1. The example fails both checks. For
   `action: revise`, read `request` and `rounds[0].checks`. Repair the
   answer or qualify unsupported assumptions. Even when `ok` is true,
   review relevance, missing premises and translation errors. Submit the
   complete revision to `next_command`, which preserves the prover and
   revision count and advances `--round` by one.

```sh
lispect --json reasoning --prover acl2 --loops 1 --round 1 - <<'REVISION'
(answer "Four." (= (+ 2 2) 4)
  (premise "Doubling two gives four." (= (* 2 2) 4)))
REVISION
```

4. Stop when `action` is `finish`. The example now has `ok: true`.
   Report any remaining unverified claims. The CLI rejects a round above
   the selected limit. It does not store submissions or attest that the
   caller ran earlier rounds.

In plain mode, checks go to stderr and revision requests go to stdout.
The final turn prints the answer. JSON mode returns one round per submission.
`ok` indicates whether the submitted formulas passed. Only `finish`
signals the last turn. A malformed submission produces `E_RESPONSE`.
Missing executables and usage errors can stop a turn before any report.

## Detect missing information

An agent can mark a public factual claim in place of a formula. The
subject and field identify what to look up. Include relevant scope such as
a version, effective date, jurisdiction or time zone. Leave the last value
as the symbol `unknown` if no candidate value is known.

```lisp
(answer "Python 3.12.0 was released on October 3, 2023."
  (fact "Python 3.12.0" "release date" "2023-10-03")
  (premise "Check the release date." (fact "Python 3.12.0" "release date" unknown)))
```

Submit the expression on stdin. For each unresolved public fact,
`rounds[0].signals` supplies a `web_search` suggestion. Both checks above
produce the same query. A caller can deduplicate it before searching.

```json
{"kind":"web_search","target":"conclusion","reason":"missing_evidence","query":"Python 3.12.0 release date"}
```

Lispect never browses by itself in agent mode. The agent reviews the query
for privacy, finds a primary source, checks its scope, and records the
observed value separately. For example, the [Python release page](https://www.python.org/downloads/release/python-3120/)
gives this observation for a file named `sources.lisp`.

```lisp
(source "Python 3.12.0" "release date" "2023-10-02" "https://www.python.org/downloads/release/python-3120/")
```

Run `lispect --json reasoning --evidence sources.lisp -` on the **original**
draft to see the discrepancy. This compares the same round again. After
revising, pass the file again with `--round 1`. Paths never appear in
`next_command`. Evidence files apply only to agent submissions. Optional
model runners can emit signals, but do not read evidence files.

| Check status | Signal and handling |
| --- | --- |
| `missing_evidence` | `web_search` for the subject and field, excluding the proposed value |
| `source_conflict` | `web_search` to resolve disagreeing observations. All observations are retained |
| `value_available` | Use the observed value to fill the missing field after review |
| `source_mismatch` | Review the discrepancy against the original source |
| `source_match` | The supplied strings agree |
| `unknown` | `needs_context` with no query. Use this for private or underspecified claims |

Proof failures, timeouts and unsupported operators do not trigger searches.
Each evidence field must be a nonempty single-line string of up to 512
bytes. Evidence files may contain multiple source forms up to 64 KiB total.
Lispect compares strings exactly, so use the same units, time zone and
date format on both sides. It checks the HTTPS prefix and **does not
authenticate the publisher or verify the page contents**. A source match
cannot produce `proved`. Drafts containing empirical claims retain
`ok: false` and exit 1, even when the observations agree.

## Optional model providers

If you want Lispect to run the whole loop in one command, explicitly
select one of these options. Only these modes send the question, previous
response and verification feedback to an external program. Use `-` in place
of the question to read it from stdin.

```sh
lispect reasoning --model qwen3:1.7b 'What is 2 + 2?'
lispect reasoning --opencode PROVIDER/MODEL --loops 2 'What is 2 + 2?'
lispect reasoning --model-command /path/to/adapter 'What is 2 + 2?'
```

- `--model NAME` runs `ollama run NAME --hidethinking`. Choose a model
  available to your Ollama instance.
- `--opencode PROVIDER/MODEL` runs OpenCode in standalone mode with its
  plan agent and a fixed title. Replace the placeholder with a model
  available through your OpenCode configuration or subscription. The CLI
  uses your provider credentials and permissions. Usage may count against
  your plan. Run it only in a trusted working directory.
- `--model-command EXE` runs a trusted executable directly without arguments.
  Read a UTF-8 prompt from stdin and write only the response to stdout.
  Send diagnostics to stderr and exit with status 0 on success.

Lispect checks the draft, sends each round's results back for revision and
checks the final response. There are N+1 program invocations. These options
manage rounds automatically and cannot be combined with `--round`.
JSON mode includes all rounds and `ok` reflects the final round.

If the model command fails or its response exceeds 64 KiB, the CLI exits
with status 1. Read JSON from stdout even on failure. It includes `ok: false`,
the zero-based `failed_round`, an `error` message and all completed `rounds`.
For example, if the first revision times out, `failed_round` is 1 and
`rounds[0]` still contains the draft and its checks. The failed command's
partial output is excluded. Diagnostics also go to stderr.

Small models can switch languages, produce an unbalanced expression or
omit the premise list. Lispect tolerates one extra closing parenthesis
at the end of an otherwise valid expression. If the last round reports
`E_MODEL` for invalid syntax, inspect its `error` field in
JSON mode. A larger revision budget gives the model more attempts to
correct the format. A model that consistently follows the format is
preferable for unattended use.

## Response format

Return a single S-expression with the answer text, a conclusion formula
and one or more premises. For example, a model might initially return

```lisp
(answer "The sum is five." (= (+ 2 2) 5)
  (premise "One plus one is two." (= (+ 1 1) 2))
  (premise "Doubling two gives five." (= (* 2 2) 5)))
```

The first premise passes. The second premise and the conclusion are
unproved. A revision can replace the incorrect statements and formulas.

```lisp
(answer "Two plus two is four." (= (+ 2 2) 4)
  (premise "One plus one is two." (= (+ 1 1) 2))
  (premise "Doubling two gives four." (= (* 2 2) 4)))
```

Write formulas in prefix notation. Each formula is checked as a standalone
theorem. To express a conditional claim, include its hypotheses inside
`implies`. For example, `(implies (> x 0) (> (+ x 1) 1))` holds for all
integers x. The prover never assumes another model claim is true.

| Input | Meaning |
| --- | --- |
| `x y z` | Universally quantified mathematical integers |
| `p q r` | Universally quantified propositions |
| `+ - *` | Binary arithmetic with unbounded results and signed 64-bit literals |
| `= < <= > >=` | Compare two integer expressions |
| `integer` or `integerp` | Integer membership of a single integer expression |
| `and or implies`, `not` | Binary connectives and unary negation |
| `unknown` | A whole claim that cannot be formalized, such as an empirical observation |

Lispect constructs each theorem from the allowed operators and typed terms.
Model text never becomes an executable proof script. Responses are limited to
64 KiB and 1–32 premises. A malformed reply gets format feedback if revisions
remain. Each model invocation has a 300-second timeout and each proof has 30 seconds.

## Interpret the result

Plain mode writes the final answer to stdout and the checks to stderr.
For a submission with `--json`, stdout contains one object with `prover`, `scope`, `ok` and
`rounds`. Each round includes its number, answer, status and an array of
checks. Each check identifies the premise or conclusion, claim, formula and
status. An invalid response has an error message and an empty checks array.

| Check status | Interpretation |
| --- | --- |
| `proved` | The selected prover accepted this formula |
| `unproved` | No proof was obtained. This alone does not establish falsity |
| `timeout` | The proof exceeded the time limit |
| `unsupported` | The expression or its types fall outside the language |
| `unknown` | The model could not formalize the claim |

For a checked draft, `ok: true` requires every listed formula to pass.
An unverified submission gives exit status 1 and an `E_PROOF` diagnostic on stderr.
A valid final answer is printed even when some claims are unverified. An invalid final response, unavailable
executable or failed model call also gives a nonzero exit. Check the exit
status before using the answer in an automated workflow.

**Review the natural language separately.** The model can omit a premise,
answer the wrong question or submit a weaker formula. For example,
`(integer 1)` can be proved even when the associated text says “1 is
positive”. The formula for that claim is `(> 1 0)`. Review the claims next
to their formulas, especially when a revision changes an assumption.
