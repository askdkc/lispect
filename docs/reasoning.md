# Revising answers with ACL2 or Lean

Build with `make bootstrap`. Put `timeout` and either `acl2` (the default)
or `lean` on PATH. The proof commands were tested with ACL2 8.7 and Lean
4.19.0 with its standard library. No Mathlib project is needed. On macOS,
Homebrew offers ACL2 as `brew install acl2`. If your system lacks `timeout`,
Homebrew's `coreutils` provides it in `$(brew --prefix coreutils)/libexec/gnubin`.

## Run a revision

For Ollama, start the service, choose a model and make it available locally.
Lispect invokes `ollama run NAME --hidethinking`. The model must be able to
follow the [response format](#response-format).

```sh
ollama pull qwen3:1.7b
target/arm64/lispect reasoning --model qwen3:1.7b 'What is 2 + 2?'
printf '%s\n' 'Is x + 1 greater than x for every integer x?' |
  target/arm64/lispect --json reasoning --model qwen3:1.7b --prover lean --loops 2 -
```

For another model, use `--model-command /path/to/adapter`. Lispect launches
that executable directly, without arguments. The adapter reads one UTF-8
prompt from standard input, writes one response to standard output and
exits with status 0. Keep diagnostics on standard error. Configure credentials
and service options inside your adapter. Use a trusted executable and check
which service it sends data to. Each revision includes the original question,
previous response and verification results.

Small models can switch languages, produce an unbalanced expression or
omit the premise list. Lispect tolerates one extra closing parenthesis
at the end of an otherwise valid expression. If the last round reports
`E_MODEL` for invalid syntax, inspect its `error` field in
JSON mode. A larger revision budget gives the model more attempts to
correct the format. A model that consistently follows the format is
preferable for unattended use.

Round 0 is the draft. Lispect checks each premise and the conclusion separately.
The model receives the individual results and a request to correct failures,
review omissions and check the match between each claim and formula. It also
revises drafts whose formulas all passed. Each revision gets a fresh check,
including the final one. With `--loops N` there are N revisions and N+1 model
calls. N defaults to 1 and may range from 1 through 5.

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
With `--json`, stdout contains one object with `prover`, `scope`, `ok` and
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

Exit status 0 and `ok: true` require every listed formula in the final
round to pass. An unverified final answer is still printed, with exit status
1 and an `E_PROOF` diagnostic on stderr. An invalid final response, unavailable
executable or failed model call also gives a nonzero exit. Check the exit
status before using the answer in an automated workflow.

**Review the natural language separately.** The model can omit a premise,
answer the wrong question or submit a weaker formula. For example,
`(integer 1)` can be proved even when the associated text says “1 is
positive”. The formula for that claim is `(> 1 0)`. Review the claims next
to their formulas, especially when a revision changes an assumption.
