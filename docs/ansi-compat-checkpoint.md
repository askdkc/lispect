# ANSI Common Lisp compatibility

## 2026-12-27 JST

The target is all 21,951 cases from upstream doit.lsp, revision
941290a6151b1c0e5ede819739fe5f46d4b3d6b6. Use unmodified, private git
archives. The upstream entry point itself removes LOAD-PATHNAME.1 and
LOAD-TRUENAME.1 when invoked as a loaded file. Neither a bounded diagnostic
run nor an aggregate across images is a full result. During fixes run only
the affected function tests. Run the final full suite once after the fixes.

Run root: `target/compat/ansi-current.AjiIq8Ca`. The initial run began at
21:37 JST on `probe.nktalo30/first` (SHA-256 c49f13ffab9307dbcfa5fd4e2cac27dfa4b5c1c423a6a46b0ecd97d33f899eec)
with --build-root pointing at its private suite, --require-true and doit.lsp.
No evaluation limit override. The process is session 46633, with full.out,
full.err and status in the probe directory. Do not relaunch while ongoing.
It registered 21,951 cases. At 21:54 it had reached array bit operations.
The previous 18,113 figure is not the result of this run.

- Direct source groups now include the SBCL lambda list parser, CHECK-DESIGNATOR,
  DEFINE-MODIFY-MACRO, and WITH-CONDITION-RESTARTS. Confirmed nested condition
  visibility in the separate restart-owners unit, and native association in
  probe.Yq1L5enH. SBCL and Lispect both passed tests/cl-image/modify-macro.cl.
- probe.Yq1L5enH, fields.eA0Rtap5. All 29 selected arithmetic-error,
  unbound-slot, read-delimited-list and stream property cases passed. Compiler
  symbol metadata now uses a private table outside XC mode. Checked clean +
  and ARRAYP plists and the original division operands.
- probe.YXbOaVaD, setf.08xv2yC0. All 93 selected places, DEFSETF,
  DEFINE-SETF-EXPANDER, DEFINE-COMPILER-MACRO and MAKE-SYMBOL tests passed.
- probe.85hDrypG, classes.wUz6LbV8. 92/95 passed in DEFCLASS,
  CHANGE-CLASS and UPDATE-INSTANCE-FOR-DIFFERENT-CLASS. Three failures
  CHANGE-CLASS.ERROR.1, .2, .4 needed PROGRAM-ERROR.
- probe.R1cgudde, slots.vqNzEAs7. The three CHANGE-CLASS cases passed
  when retried individually. All 68 selected slot operation tests passed.
  Group sources and RT logs are kept beside the private copies in group.lsp,
  group.out and group.err. No other cases were repeated in that check.
- probe.Yzf78MDy, trace.JUQtuSMJ. 15/15 upstream TRACE and UNTRACE
  cases passed. STEP delivered step-form, step-values and step-finished
  conditions and returned both values in the focused check. These are
  entry/return notifications. Fine-grained stepping and all SBCL-specific
  tracing options are not verified.
- probe.uw7G0ZAK, platform.*. 36/36 environment function, home and
  file-author cases passed with native Darwin system and user lookups.
  Name inventory 534/544 functions, 67/67 accessors and 87/87 macros.
  describe.z7MUofn1 loaded the next direct-source overlay from inspect.cl
  and passed 21/21 ROOM, DESCRIBE and ENOUGH-NAMESTRING cases.
- At 22:02 JST the initial full run was in numbers. Its progress output
  is block buffered. File size may stay unchanged for minutes on heavy
  randomized bit-vector and number cases. No restart or duplicate full run.
  The private image builder runs the current generated ABI driver with the
  installed Lispect executable. No installation or changes to the suite.
- probe.frTDijdF. The unmodified ANSI inventory now resolves 544/544 function
  names, 67/67 accessor names and 87/87 macro names. This checks binding
  presence only. DISASSEMBLE decodes the retained ARM64 instruction words;
  unknown encodings are emitted as .word. For builtin runtime entries the
  compiled invocation adapter is identified separately. debug.VlWUzqUK
  passed 23/23 tests for INVOKE-DEBUGGER, INSPECT, DRIBBLE, DISASSEMBLE.
  The debugger and inspector expose basic terminal commands, not the full
  SBCL interactive tooling. Names inventory is in probe.frTDijdF/names.log.
- 22:07 JST. Initial baseline still in numbers. The output buffer holds
  598 failure messages to date. Do not reuse this count as a final result.
  A targeted package test found that a compiled WITH-PACKAGE-ITERATOR site
  captured the first cursor as a literal across repeated invocations.
  Switched both package and hash iteration to lexical cursor references.
  Installed a fresh implicit NIL block around DO-ALL-SYMBOLS. The next
  targeted check should include SXHASH.8, .17, .18, .19 with the latest
  ordinary-image zero normalization and zero-length NIL vector fix.
  The private XC numeric hash primitive is unchanged.
- probe.JNDqcErS, package.Ij8rgqdL. The exact 14 selected package,
  iterator and symbol cases all passed in 59.35s. Initial session 46633
  still running as of 22:07:43 JST. Do not duplicate it.
- probe.JturNVSR, hash.XyESHTSW. SXHASH.8, .17, .18, .19 all passed.
  The ordinary CL image now hashes signed zeros identically while retaining
  their sign in arithmetic. The upstream XC hash API is unchanged.
- probe.2qSl61eU, doc.*. The 11 targeted class and method documentation
  cases passed, including setters and compiler metadata. Next image adds
  MAKE-ARRAY keyword validation and registered-class SUBTYPEP resolution.
- Codex CLI 0.178.0 --cloud attempt failed at thread/start. No verified cloud
  task. The escalated retry was denied by automatic review because sending
  private code and uncommitted work to Codex Cloud required explicit approval.
  Await user's decision; do not bypass this restriction. Local tests continue.
- The user explicitly approved sending the code and worktree context to
  Codex Cloud. codex exec --cloud started two independent jobs:
  6b310f23-c5b4-83ee-b7ac-48e5ce9fb11c (generic functions, session 58021)
  and 6b310f53-c5f8-83e8-9885-1660d16b0117 (condition restarts and ASSERT,
  session 54473). Review diffs before applying to this modified local tree.
  No push, PR or install authorized.
- probe.Qfp70kiL passed the eight selected ARRAY-AS-CLASS and MAKE-ARRAY
  error cases in arrays.VmQPCkF1. Follow-up work: align SUBTYPEP with the
  ordinary image's single character repertoire, keeping distinct XC types.
- probe.8D0XfSPS, charbase.CTQc6raJ. UPGRADED-ARRAY-ELEMENT-TYPE.2 and
  SUBTYPEP.EXTENDED-CHAR.1 through .3 passed (4/4). The ordinary image's
  BASE-CHAR is coextensive with CHARACTER. No XC target type change.
  At 22:17 the initial run still had PID 77388 consuming CPU, and a 1 s
  sample showed substantial collection work. The last buffered output
  was the start of numeric comparisons. Keep the initial run intact.
- Cloud conditions patch saved as conditions.patch and applied with local
  corrections for the restart-signal FASL representation and the reserved
  result name. probe.5Na8WVBL passed 15/17 selected initial ASSERT/RESTART-CASE
  failures, the existing restart-case.cl regression and a source-absent
  COMPILE-FILE/LOAD test in restart-load.kSwGUO1D returning 18. Corrected
  lexical :interactive callbacks. probe.F5NdDp27 passed the remaining
  RESTART-CASE.33 and .34 individually.
- Cloud generic-function diff retrieved by codex exec resume --cloud, saved
  as generic.patch, merged against 34c6bd9 in cloud-merge with local
  CHANGE-CLASS support retained. probe.AOiG1yV4 passed the cloud regression
  file and 25/28 individual initial DEFGENERIC/DEFMETHOD failures. Only
  DEFGENERIC.ERROR.5, DEFGENERIC.ERROR.6 and DEFGENERIC.2 remain to recheck.
- For the initial image, numeric.sample matched against the retained
  driver symbol map (symbols and fnames in probe.nktalo30) puts DL-MUL on
  148/157 sampled stacks. The sample spans 1 second. The private field ABI
  now uses base 10^9 work buffers for wide integer products. Compare
  tests/cl-image/multiply.cl without counting the startup or timing line.
  The pre-change 100 large products took 656398 microseconds.
  No changes to the active initial process or limits.
- 22:29 JST. User removed SBCL bootstrap and core work from the objective.
  The six dedicated process groups were checked against exact parent-child
  PID pairs, commands and working roots. 24 processes stopped via SIGSTOP
  (Ts+ 6 and T+ 18), preserving memory checkpoints. Disk snapshots, process
  lists and digests under target/sbcl-port/speed.UJ2kxIgD/run/paused.bBUjd58z.
  Do not resume these jobs. Initial ANSI PID 77388 was still R at 99.3%.
  Log reconstruction in progress/prefix.tsv confirms 8,576 PASS, 598 FAIL,
  9,174 observed and 12,777 unconfirmed including eight earlier missing
  markers. Last printed name is not necessarily the active case.
- probe.Lwwl1pDZ passed the remaining three DEFGENERIC cases after option
  validation and generic function documentation updates. Multiplying
  (2^1024-1) by (2^991+17) 100 times took 208,521us vs 656,398us previously
  (~3.15x). All 36 printed products matched SBCL. The initial full process
  still runs the old candidate and must not be counted as testing the fixes.
- 22:30 JST count correction. Eight completed names immediately followed
  by diagnostic text and one complete token before the incomplete tail
  were confirmed from the untouched RT transcript and registration order.
  progress/verified.tsv has 9,183 consecutive reported tests through
  =.ERROR.1, 8,585 passed, 598 failed, 12,768 not yet confirmed. This
  supersedes the conservative prefix count above; no inferred results.
- 22:37 JST. The initial run is through SIN.20 (9,599 confirmed,
  9,001 PASS, 598 FAIL, 12,352 unconfirmed). Isolated probe.b1cJU6tK
  ran 159 upstream method combination cases in 37.36s, 156 PASS.
  All three remaining failures reference an unbound X1 in :ARGUMENTS.
  Corrected the option head lookup and started those three names alone.
  No bootstrap jobs resumed.
- 22:39 JST. probe.ksBBPOId fixed .11.2/.11.3 (39.40s), then
  probe.ws0nWOhy passed .11.4 (33.61s). The generic function validates
  its own parameters; :ARGUMENTS can destructure an arbitrary &REST tail.
  All 159 combination names have now passed across focused runs.
  probe.cw6W0bHk passed 46/46 classArgs (36.80s) for generic readers
  and writers, inherited default initargs and captured lexical initforms.
  tests/cl-image/combination-accessors.cl passed on both Homebrew SBCL
  and probe.ws0nWOhy. git diff --check clean for these implementation files.
  Trig sample on original PID 77388 shows 95/155 stacks in dl-mul,
  48/155 in dl-log-floor. Original run still on old multiplication.
  Next unresolved areas include CLASS-REDEFINITION, MAKE-INSTANCES-OBSOLETE,
  and MAKE-LOAD-FORM. No new full run, no combined pass count.
- probe.F4bkJuN5. 10/10 selected upstream cases for CLASS-REDEFINITION,
  MAKE-INSTANCES-OBSOLETE, CLASS-0216.2 and CHANGE-CLASS passed in 33.36s.
  tests/cl-image/class-redefinition.cl independently passed on Lispect
  and Homebrew SBCL, including inherited layout invalidation and discarded values.
- probe.08IH3mH7 passed both MAKE-LOAD-FORM error tests. Standard object
  literals now use separate FASL creation and initialization dependencies.
  Cross-process cyclic restoration passed, but the original in-process
  cache bypassed reconstruction. probe.2fAPwl4z passed all 14 ORDER
  cases in 35.38s after sealing literal-bearing cache entries. Also passed
  tests/cl-image/fasl-standard-object.sh with repeated LOAD and a separate
  process. This cache fix covers persistent files with --build-root.
  No new all-suite run. PID 77388 confirmed active at 22:44 JST.
- probe.a6Er3N8l: all 201 initial CONDITION-* failures and 5/6 class
  name/lookup cases passed (34.99s). probe.rWrX0hXX passed 6/6 including
  (SETF CLASS-NAME), EQL specializers, ADD-METHOD, plus 44/44 symbols and
  macro function cases. Named condition report checked via PRINC-TO-STRING.
- probe.vuqKwH3v: targeted 44 remaining initial failures, 31 passed
  (36.03s) including SPECIAL bindings in DO/PROG and nested VALUES stores.
  probe.Jdr0SpNe: 12/12 retests passed (36.15s), including formatter
  condition designators, HANDLER-CASE local SPECIAL, RESTART type, structures,
  EQUAL and GET-SETF-EXPANSION. progress/focused.tsv is a cross-image
  retest index, not a full-suite result.
- 22:53 JST. probe.D4mdih94 passed COPY-TREE.2 (34.85s) after
  applying SX-TAIL-SELF to compiled file DEFUNs before partitioning.
  CHECK-CONS-COPY tail recursion no longer exhausts evaluation depth.
  All 598 initial failures in the observed 9,599-name prefix have a
  focused PASS recorded in progress/focused.tsv across changed images.
  No single image has yet passed that prefix or the full suite. Initial
  full.out remains 346891 bytes; session 46633, PID 77388. Do not restart.
  Next target: numerical throughput for upcoming verification, especially
  DL-LOG-FLOOR and CN-DYADIC on positive integer inputs; use focused
  float and trig checks. No new full run until fixes are ready.
- 22:56 JST. probe.rqcLkQTC passed tests/cl-image/float.cl, matched
  SBCL in all 175 precision/exponent boundary cases in rounding.cl and passed
  unmodified SIN.21–24 (4,000 random complex inputs, RT process 38.18s).
  100 pairs of single/double complex SIN calls measured 255,681us on
  probe.D4mdih94 and 171,887us on the candidate with identical decoded
  results (1.49x one sample, no inference about total suite speed).
  The long-running original still runs the old image. Use old cap-2000
  failures only as leads to select function-level probes, never as results.
- probe.OYbEEoBl: 396/396 targeted structure tests, including all 169
  reproduced failures and 227 related list/vector layout, copy and slot tests
  (37.62s). tests/cl-image/sequence-structures.cl passed in both systems.
  probe.DNswNSrv confirmed padding for specialized single-float arrays.
  SET-SYNTAX-FROM-CHAR unchanged suite 101/101 (35.94s).
- OPEN and composite stream probe 146/253, all 107 failures in OPEN.
  First binary and DIRECTORY adjustments fixed 26/63 retests (36.44s).
  Probe.G1mKxfAm matched signed/unsigned raw bytes on Darwin SBCL through 64 bits.
- probe.oZ4mICmZ: 191/193 OPEN tests (45.48s). Implemented shared
  :IO cursors, :overwrite, byte interval subtyping and wide binary I/O.
  probe.NXZO2TBO: OPEN.PROBE.21/.22 fixed, plus six related checks
  8/8 (34.66s). tests/cl-image/file-elements.sh matched SBCL file bytes
  and read-back values, including signed 100-bit generic big-endian lanes.
  Initial full run PID 77388 sampled at 23:06 JST still computing in
  CN-ROUND-REAL, DL-POW and CF-RANDOM. No change to the initial image.
- 23:11 JST. probe.NXZO2TBO fileOps 157/207 (68.19s).
  probe.g1Whsd38: 45/50 named cases passed after stream arity, bounds,
  type-error fields, broadcast FILE-LENGTH and SPECIAL fixes (33.23s).
  The other five needed the upstream RT::*SANDBOX-PATH* fixture.
  Upstream RT:DO-TESTS on streams/file-length.lsp passed 17/17 (41.12s).
  Named runner now binds *DEFAULT-PATHNAME-DEFAULTS* to RT::*SANDBOX-PATH*
  like RT:DO-TESTS. Recheck file-sensitive tests under that binding when
  revisiting. tests/cl-image/file-elements.sh with :IO position also passed.
  Next targeted groups from historical diagnostics: stream controls,
  printer arrays, subtypep-array and pathname operations. Session 46633
  still running original suite, last count unchanged. No full rerun.
- 23:17 JST. probe.jt63s2LR passed SUBTYPEP-ARRAY 49/49 (40.62s)
  and 70/70 MAKE-STRING-OUTPUT-STREAM, WITH-INPUT-FROM-STRING and
  PEEK-CHAR (39.13s). Prior streamCtl included another 40 unaffected
  cases. probe.U5u0NjvV passed 64/67 PRINT.ARRAY after implementing
  rank-aware output; remaining scalar arrays exposed NIL as an integer
  under radix 35. probe.TsAqarbE prints () for rank-zero dimensions
  and F0 for single floats with double default format.
- probe.TsAqarbE passed PRINT.ARRAY.0.8/.11/.12 and PRINT.VECTOR.RANDOM.4.
  probe.7il7wWMH passed PRINT.VECTOR.RANDOM.1 (49.24s), plus
  tests/cl-image/array-print-roundtrip.cl. All 106 selected array/vector
  names have a pass across these iterations. No aggregate suite claim.
- Initial 21:37 run session 46633 ended 23:20 after 6,185.39s.
  full.err: doit.lsp@0 error #<unsupported evaluation step limit>.
  Separate shell issue: zsh "status" read-only after command. Through
  INCF.11 the conservative verified count is 9,998 (9,389 passed, 609
  failed, 11,953 unconfirmed). INCF.12 printed without newline. It and
  .13 and .14 passed individually in 31.83s. No evaluation limit change.
  The original 598 failures already passed in targeted checks, 11 new
  failures in EXP, EXPT, GCD. Probe.GmnMWLxs passed 10/11, GCD needs
  SP-VALID. Path check 31/32 with only DIRECTORY.8 failing. New root
  helper process probes do not restart the entire suite.
- 23:26 JST. probe.EuILfiI2 passed GCD.ERROR.1 plus DIRECTORY.6/.7/.8
  (32.72s). Darwin arm64 READDIR implementation is in runtime/sbcl/objects.lisp.
  Tests/cl-image/float.cl and power-range.cl passed including trap restoration.
  EXP/EXPT signal complete underflow to zero by default, overridable via
  the existing floating-point masks. No global threshold increase.
  progress/focused.tsv now has all 609 initial failures retested successfully
  across isolated images. Initial verified total remains 9,998, not a full pass.
  mathFollow session 8864 is the next 188 names INCF.15 through PHASE.21,
  in original registration order. Its outputs are in mathFollow.jBG8nGO5.
- mathFollow 184/188 (92.41s). LOG.5–8 passed 4/4 on probe.ZQQ1Xr0P
  (51.98s) with upstream SBCL COMPLEX-LOG embedded in direct-number,
  Darwin libm LOG and a software CSSQS scaling adapter. Generation command
  uses tools/sbcl-direct.sh ... numeric 0. realGroup 81/87 (73.77s).
  Failures EVENP, ODDP and upgraded complex class/EQL types. bitGroup
  session 98899 in bitGroup.fRWZdJ6D is still running on probe.EuILfiI2.
  Its first 26 printed failures and the six realGroup failures selected
  on probe.UOp02uwU (fixNum session 62729) after SP-INTEGER-ARGS?,
  signed-zero IMAGPART, class designators, NIL input and BOOLE fixes.
  All of these are focused results, not a new invocation of doit.lsp.
- 23:31 JST fixNum passed 32/32 (34.43s). PID 13687 confirmed
  running the bitGroup image at 99.1% CPU after 4m22s. Collect session
  98899 and compare all failures to fixNum/group.lsp before more retests.
  Do not restart the stopped initial all-suite session. No changes to
  upstream tests, no step overrides. Remaining groups after numbers
  can be identified from registration.tsv and the focused reports.
- 23:40 JST. bitGroup ended 315/350 (410.54s); nine additional
  failures passed along with the first 14 string failures, 23/23 in
  bitStrFix (42.82s). charFns session 70272 still running. First three
  failures concern titlecase, adjusted SP-CODE-CASE to require membership
  of the actual reversible pair. LOGBITP now reads native payloads via
  runtime/sbcl/layout.lisp and passed tests/cl-image/logbit-storage.cl
  (SBCL too), 25,200 calls 1,459,931us -> 1,044,070us, same 23,520 set.
- seqStart 474/511, stringFns 483/509. seqRecheck on probe.E812o5mt
  passed 37 sequence failures + 12 remaining string cases + 4 map
  regressions, 53/53 in 54.76s. seqSearch 1155/1163, all eight failures
  SORT/STABLE-SORT argument validation. bench/compat/ansi-entries.cl
  exercises upstream RT::DO-ENTRY in order as independent top-level calls
  for the normal per-form budget; smoke test sortEntries on probe.voEODPjp
  68/68 (62.58s) with contiguous unique names. Do not alter RT or caps.
  seqSubst 951/989, seqRemove 217/225. seqReplace session 14013 ongoing.
- probe.1ykazyQU: seqSubstFix 38/38 (59.16s), including MERGE and
  CONCATENATE result types, titleCase 3/3 and nameChar 1/1. All 259
  character tests have focused passes across releases. seqReplace
  396/399 in ~455s, SUBSEQ missing arity. seqRemoveFix still failed all
  8 randomized cases; diagnostics on the unchanged upstream helper
  showed (COERCE 'EQ 'FUNCTION) and (COERCE '1+ 'FUNCTION) wrongly
  passed symbols into CI-PACK. Probe.X0ZFBAFy passed 35/35 COERCE cases
  after correction, 37.70s. randomRem session 36153 running.
- 23:49 JST. SUBSEQ.ERROR.1–3 passed (57.12s), randomRem passed
  all eight randomized cases in 268.41s after COERCE. Sequence groups
  511+1163+399+989+225=3287 have a pass each across iterations.
  typesRelations 284/297, typesSpecs 97/107, typesIdentity 114/139.
  Use LC_ALL=C awk or bytes when extracting failures, because printed
  CL strings can contain arbitrary bytes. probe.DRsYAm7M rechecks
  those exact 48 names in tyRecheck session 99610.
- probe.DRsYAm7M: tyRecheck 36/48, then probe.p9rUPXje tyHierarchy
  14/15 (11 remaining plus four regression checks). Built-in generic
  methods for standard protocol and standard type hierarchy implemented.
  A regression in NO-APPLICABLE-METHOD's rest argument checking was found
  and fixed on probe.X6IxpG4N: generic-lambda-lists.cl, class-redefinition.cl,
  combination-accessors.cl passed. TYPE-OF.1 still missed ATOM for arrays.
  Homebrew SBCL 2.6.11 also fails SUBTYPEP-COMPLEX.8 (refComplex/ref.out).
  probe.2Crr8zO1 handles specialized array type descriptions and compares
  explicit FLOAT/REAL bounds for distinct upgraded complex categories.
  This latter decision differs from SBCL's blanket upgrade before bounds
  comparison. typeFinalPair session 82486, restStruct session 33933 selects
  the remaining 950 names excluding structCases and typedStruct inputs.
- probe.2Crr8zO1 passed 950/950 remaining structure names (37.81s)
  plus TYPE-OF.1, .2, .3, .4. SUBTYPEP-COMPLEX.8 still returned NIL NIL
  where a concrete float endpoint witnesses failed containment. Added
  the corresponding numeric interval case. probe.IV0HTUZc runs complexRange
  session 78299, pathMore 75473 (remaining pathname files), fileMore
  30048 (all files except DIRECTORY), private build roots. No other
  ANSI sessions currently expected. Keep SBCL bootstrap sessions stopped.
- probe.IV0HTUZc passed SUBTYPEP-COMPLEX.8 (40.92s). First 543 new
  type entries were 495/543; all 48 failures have since passed retests.
  Across probes all 627 types-and-classes, 1,394 structures and 215
  pathnames now have passing observations. Homebrew SBCL 2.6.11 returned
  T T for (subtypep '(complex short-float) '(complex (float 0f0 1f0))),
  while Lispect uses the explicit bound for distinct component categories.
  pathMore passed 142/142. fileMore 62/77, 15 failures. Incorrect creation
  of a literal * directory broke FILE-AUTHOR and FILE-WRITE-DATE later in
  that same private archive. Use a fresh sandbox for the retest.
- probe.9SjG7upw exposed internal CP-SAVE-COMPILED calling CF-FILE
  without args, fixed source date arity and recovered on probe.LDLktY05
  SHA256 b35d8b659a1d6790b508e309c23b6c767443fe1be51264824d303d2131fd1f7c.
  New jobs fileFixed 95404 (15 exact cases), streamTail 69230 (28
  remaining files), printerData 75547 and printerLayout 6934 (non-format
  printer files excluding print-array and print-vector already tested).
  JS store keys streamMore, otherPrinter, formatFns, basicAux, printAux,
  rtRun, safeFails, seqFiles available. Remaining format files list needs
  verification against registration.tsv; sed may omit conditional forms.
- 2026-12-28 JST. fileFixed passed 14/15, remaining RENAME-FILE.5
  needs logical defaulted target as first value. streamTail 191/221.
  Four cases rely on upstream ENSURE-DIRECTORIES-EXIST.8 creating
  sandbox/scratch; run that test first in the same sandbox. Other failures
  concern I/O argument checks, terminal input, empty broadcast behavior
  and WITH-OUTPUT-TO-STRING fill targets. Updated these in cl-format.lisp,
  cl-files.lisp, cl-functions.lisp and sbcl/streams.lisp.
- probe.YDP3lGFS streamCheck 32/32 (39.33s) including RENAME-FILE.5
  and 30 remaining stream failures with upstream scratch prerequisite.
  printerLayout 256/300 in 207.95s, 44 failures (28 PPRINT-* and 16
  text printer/output cases). probe.zwoNPR7b writeFix session 79536 in
  progress. Updated dynamic WRITE dispatch, printer arity, stream
  destination checks, structure level, float markers. Added upstream
  SBCL OUTPUT-SYMBOL-CASE-DISPATCH to direct-printer via tools/sbcl-direct.sh
  printer 0.
- probe.zwoNPR7b writeFix 16/16 (113.72s); probe.VNGydsVa ppFix
  20/28 (42.71s). Remaining PPRINT-DISPATCH.1 identity, PPRINT-INDENT
  .4/.5/.6/.12/.16 real operands, PPRINT-LOGICAL-BLOCK .7/.8 text views.
  Corrected via shared SX-BUILTIN-FUNCTION, TRUNCATE per SBCL and
  CF-TEXT-VIEW. symbolPrint session 97377 (probe.VNGydsVa) and
  printerData 75547 (older probe.LDLktY05) confirmed running 00:07 JST.
  Avoid dumping full logs; LC_ALL=C grep -a and cut -c1-120 are important.
- 00:08 JST. probe.cJSveRaW ppReal 8/8 (45.05s), completing the
  44 previously failing printerLayout names across targeted runs. The
  remaining 1,706 FORMAT names are running via bench/compat/ansi-entries.cl:
  fmtBasic session 25563 (326), fmtReal 51264 (275), fmtLayout 85104
  (229), fmtControl 2863 (876). No rerunning entire ANSI. Future groups
  after printer are reader, system-construction, environment and misc.
  Only finish after a single complete 21,951 verified result.
- printerData finished 297/334 (668.73s). All 14 initial symbol
  failures have focused passes: symbolPrint 29/31 then symCaseLast
  2/2 (47.02s). Store key dataRemaining holds other 23 names.
  fmtControl 858/876 (82.50s) and fmtLayout 208/229 (61.51s).
  probe.MCTyWoDs fmtCallbacks 28/28 (47.75s) fixed 18 indirect control
  failures and 10 justification errors (rtFailNames helper returns
  case-preserving test symbols). Remaining 11 layout cases not in fmt28.
  defaultDouble session 16407 tests four PRINT.DOUBLE/LONG-FLOAT cases.
  fmtBasic 25563 and fmtReal 51264 require polling. Character output
  and empty NIL string printing fixes are in the next private image.
- 00:13 JST. defaultDouble passed 4/4 (70.95s), probe.NM4SUMUG
  charOutput passed 5/5 (38.84s). Remaining printerData failures are
  COPY-PPRINT-DISPATCH.1–4, PRINT.BACKQUOTE.RANDOM.* (9), PRINT.PATHNAME.1.
  fmtReal 241/275 (271.33s); failures include 8 ~F and missing ~E
  (SBCL src/code/target-format.lisp:652 plus CT-FIXED-*). fmtBasic
  session 25563 still pending (FORMAT.R.16 first issue). Watch with
  tools.write_stdin, scope retries to failed tests. JS store rtFailNames
  uses LC_ALL=C. Do not assume aggregate passes are one-suite verification.

### 2026-12-28 00:23 JST — FORMAT and readable output

- Previous fmtBasic finished 312/326. All 14 radix failures now passed in
  exBase using probe.4Q42AHPl (35.16s). exFixed passed 29/32 (48.79s).
  Fixed remaining narrow fractional fields and non-graphic character names,
  unified PRIN1 and ~E using shortest decimal digits. probe.HQGcEC1R
  roundFix 6/6 (54.77s), expPrint 2/2 (236.65s, 2,000 randomized
  exponent checks). Covers all 34 initial fmtReal failures across probes.
- probe.a0A3zPYI fillFix 11/11 (36.69s), copyNow 4/4 (36.80s).
  Honor *PRINT-PRETTY* in ~_, ~I and section tabs and insert fill
  breaks inside parsed nested directives. COPY-PPRINT-DISPATCH already
  passed on the newer image, no further changes to dispatch required.
- probe.UIfAyap7 path-components, float, logical-paths passed. Added
  type-without-name handling based on target-pathname.lisp and a readable
  cons encoding for reader comma templates using existing BQ-KIND/BQ-EXPR.
  Retain legacy SBCL structures and FASL support. bqPath and readerCore
  targeted runs launched. No new whole-suite result.
- ReaderCore initially 164/186 in 217.43s, readerSyntax 351/386
  in 194.33s. Fixed WITH-STANDARD-IO-SYNTAX bindings (SBCL stream.lisp),
  reader argument validation, routed READ-FROM-STRING through the same
  CR-STREAM-OBJECT as READ for condition stream payloads. probe.J5S3VMtf
  readFix 22/22 (39.70s), syntaxFix 28/33 (40.12s). Also restored ~5F
  on 12345 (pprint-format-fixed expected output), tabs and logical match.
- probe.DFw2jy9h adds invalid constituent and dot checks from reader.lisp.
  Manual escaped dots, dotted pair and escaped Backspace passed.
  dotCtrl 67482, sysCL 82207, miscCL 13586. bqPath 50061 includes 500
  randomly generated templates in PRINT.BACKQUOTE.RANDOM.14. Retain
  results in target/compat/ansi-current.AjiIq8Ca under each .path.

- dotCtrl 7/7 (40.89s), completing 673 reader cases across probes.
  bqPath 16/16 (517.25s). system-construction has 77 registrations
  INCLUDING LOAD-PATHNAME.1 and LOAD-TRUENAME.1: 75 applicable.
  system75 51/75, miscCL 739/740. probe.DoNT2P39 misc580 1/1 after
  complex union upgrade; integer-boundary %FLONUM-TO-DIGITS handles
  maximum finite values in DESCRIBE. envCL passed 21/23 APROPOS group,
  then aborted on float overflow. envTail passed 178/187 on DoNT2P39.
- probe.cpLtTFzg sysFix 24/24 (31.89s), envFix 32/32 (33.85s).
  Stream LOAD, keywords, print/verbose, file errors, compilation warning
  values, custom output filenames, SBCL direct TIME and ED. The third
  argument of SBCL's APROPOS and APROPOS-LIST now lives in LISPECT-XC-PRINT;
  check tests/cl-image/symbol-search.cl legacy nonstandard CL-USER calls.
  Native fasl-persistence.sh passed. First final registration attempt
  final.5dczlTTd failed before tests (33.83s). objTrace isolated byte
  4928 objects/call-next-method.lsp: non-keyword DECLARE. Added repeatable
  DEFGENERIC declaration handling with PO-PROCESS and scoped policy.
  No formal ANSI total yet. JS fullFinalCmd and audit for verification.
- genericDecl probe.c9477Ygl passed DEFGENERIC.26/.35 and
  CALL-NEXT-METHOD.ERROR.1/.2 (4/4, 29.08s). Native FASL persistence
  passed. probe.5GJhWoDp separates CL-USER's SBCL extensions via
  SHADOWING-IMPORT from ANSI CL:APROPOS and CL:APROPOS-LIST. Verified
  symbol-search.cl, both strict CL arities, and fresh-process LOAD of
  custom.out compiled functions. SHA-256 3b8d6fd604ca9d20ef16adf359bcf2be2c26f0c028ff9f2bc9007572302eb64d.
  00:42:00 JST full run final.wMoyVrFV session 59649. Archive pinned
  941290a6151b1c0e5ede819739fe5f46d4b3d6b6, original DOIT setup,
  bench/compat/ansi-entries.cl. Verify via load("audit") and exit status.
- Session 59649 registered all 21,951 and passed 8,145 of the first
  8,148 with correct names and order as of 00:47 JST. The 3 failures
  CLASS-0309.1 CLASS-0310.1 ENSURE-GENERIC-FUNCTION.12 all passed in
  objectDelta on new probe.GJUo94Be (33.72s) plus class-redefinition.cl.
  SBCL std-class.lisp ENSURE-CLASS requires proper CLASS-NAME before
  reusing a layout. Propagate :DOCUMENTATION via CG-FUNCTION-DOC-WRITE.
  The ongoing run stays on 5GJhWoDp. Do not count delta as single-run.
- Session 59649 at 01:35 JST 17,974 executed / 17,943 pass / 31 fail.
  probe.5y5BRs9x cplMeta 3/3 (33.08s) including BUILT-IN-CLASS-CPL:
  share metaclass selection in TYPEP, TYPE-OF, CLASS-OF. probe.CH6lkB1G
  seqDirDelta 27/27 (33.89s), covering ENSURE-DIRECTORIES-EXIST.9
  plus 26 WRITE-SEQUENCE failures. Preserve string designator identity
  and pass only element and stream to WRITE-CHAR. First 31 full-run
  failures now pass scoped regressions. Keep session running.
- 02:04:30 JST final.wMoyVrFV completed. 21,951 unique names in order,
  21,920 pass / 31 fail / 0 unrun, elapsed 4,950.31s. All 31 scoped
  retries green. Saved firstComplete.path. Re-generated CL_IMAGE source
  stream via compiler/sbcl/driver.lisp --image and cmp matched
  probe.CH6lkB1G/cl-image.lisp. Final combined verification started
  final.XtK0MCtc session 6313, SHA-256
  620adc921d5e91ece4ca6fa509c365491fe39971e4dec9f10f3f2351cbb39388.
  Use load("audit") against final.path. No change to RT or upstream tests.
- final.XtK0MCtc stopped before any tests when the registration
  assertion caught 21,952. inventory.yuv59KJS diff: DEFGENERIC.30.
  SBCL 2.6.11 comparison confirmed STANDARD-GENERIC-FUNCTION's
  metaclass is SB-MOP:FUNCALLABLE-STANDARD-CLASS, a sibling of
  STANDARD-CLASS. The new primitive classification also exposed
  DEFCLASS.ERROR.23 and .24 (metaChecks 7/9). Implemented distinct
  metaclasses and VALIDATE-SUPERCLASS checks. metaVerified 14/14
  (30.11s) and class-redefinition.cl passed on probe.M8OUY69C.
  Full verification session 76226 final.tJHY4wEa SHA-256
  affd46066468093326a2f01962daf22cf023bbd87564c796b5f65405759576d6.
  Check via await eval(load("checkPass"))(76226). No exclusions added.
- final.tJHY4wEa completed 21,949/21,951 (4,921.00s; exact names/order),
  failures ALL-STANDARD-CLASSES-ARE-SUBTYPES-OF-STANDARD-OBJECT and .2.
  Probe C2stHed2 uses CONDITION-CLASS and recognizes METHOD-COMBINATION
  as a STANDARD-OBJECT subtype. SBCL 2.6.11 comparison for four classes
  matched. classRelations 7/7 (35.18s). CL_IMAGE source cmp matched.
  03:32 JST final.7E4KeSxe verification running session 27575,
  probe.C2stHed2 SHA-256 608dacda2fbc2868e4f8eb65e92e7e7c4f95317113cf5c6818ea8a91054b9aac.

### 2026-12-28 04:53:51 JST — verified 21,951/21,951

- Darwin ARM64, one Lispect CL image probe.C2stHed2, isolated run
  target/compat/ansi-current.AjiIq8Ca/final.7E4KeSxe. Elapsed 4915.19s,
  exit 0, ANSI-RESULT 21951 21951 0. The final source stream generated
  by compiler/sbcl/driver.lisp --image matched the tested image input.
- Pinned ansi-test 941290a6151b1c0e5ede819739fe5f46d4b3d6b6, original
  DOIT.LSP setup and its two load-context removals, then
  bench/compat/ansi-entries.cl invoking RT::DO-ENTRY per top-level form.
  Audited every ordinal and name against registration.tsv (21,953 minus
  LOAD-PATHNAME.1 and LOAD-TRUENAME.1). No duplicates, mismatches,
  failures or unrun cases. No step-limit override. Two warnings about
  SET-SYNTAX-FROM-CHAR-TRAIT-X-NEWLINE and COMPILE-FILE-TEST-CONDITION.2A.
- full.out SHA-256 4a2601f829d6a60c6655136d43b995a7fc0ae1367bf8fcdc4e8b71ff408eb0a1.
  This verifies the fixed suite, not every possible program or extension.

### 2026-12-28 — live ARM64 reduction optimization

- Profile and benchmark artifacts in target/cl-opt.wAfdNmd5. The
  installed 608dacda baseline is unchanged. Probe gIcz2G5a/first
  SHA-256 02757755450367f6ec63cf006ae37038341f6ff073458bc1fc124c774049588d.
  CL_IMAGE and driver source comparisons matched. Runtime scalar entries
  use checked i64 input/output, dynamic call sites hoist guards, and
  both COMPILE and LOAD retain the normal compiled path on guard failure.
- Execution only, 9 medians, unchanged compare.cl control (1308.93x vs
  SBCL but original FIXNUM declaration too narrow for the new batch
  size). Capping calibration at 65,536 in safe.cl on both engines
  gives 1195.24x geometric mean. Alternating inputs vary9.cl 386.29x.
  These rates include reduced operation counts from compiler optimizations.
  91 varied reference outputs matched SBCL. Small-heap native-reductions.cl
  and cross-process FASL persistence passed. tests/cl-image/native.cl
  failed on both baseline and candidate at signed zero SXHASH, byte
  72761. Assertion contradicts upstream SXHASH.17 and was not changed.
- ANSI final.AfzWFqWB started 06:26:19 JST, session 99678. Use
  load("optAudit") and load("optWatch") to inspect this run only.

### 2026-12-28 — seven additional profiling iterations and Lispect self-host

- Same installed baseline as above. round0 is the previous optimized
  candidate, which remains on session 99678. Each round used 65,536
  calls per batch on the same nine inputs. All 91 reference results,
  native-reductions.cl, and all batch checksums matched. Measured
  medians and separate macOS sample records in target/cl-opt.wAfdNmd5.
- 1 numeric-only root frames, 2 inline checked division/remainder,
  3 hoist code mapping checks from pure loops, 4 allocate scalar trees
  in registers, 5 keep Unicode projection prefixes, 6 lower choices
  and shared local values to registers, 7 rotate the recurrence pair
  and unroll the repeated-call back edge. Disassembly confirmed four
  BLR calls in the main loop and one per remainder. No memoized outputs.
- Shared ARM64 changes now benefit ordinary Lispect builds. The
  translation validator still receives the full C witness. Standalone
  dialect code no longer references compiler-only numeric helpers.
  Validated regenerated C from both compiler generations before updating
  tests/translation.sha256. make test, test-arm64 and stress-gc-arm64
  passed with isolated target generic/runtime.FA5Z7CTx/lispect, sha256
  d9c972de0e2f61d6531748f737b36823b2c74ede899f1e87a43260ab077427fb.
- Combined image probe.Zz299Gzh/first SHA-256
  a10f5e956e8d01500d191b2f2550c122a89426164fd4e6b5f42f3559fb3ddfc0.
  Combined ANSI run final.l9S6Rza0, session 7853, load("combinedWatch").
  Session 29534 measures original and new standalone executables,
  followed by matched and alternating CL performance. Neither installed
  binary has been changed.

### 2026-12-28 — further seven rounds in the Lispect compiler and runtime

- target/cl-opt.wAfdNmd5/generic/pass0..pass7 retain builds and CPU
  samples for the original compiler source on each optimized compiler.
  Changes: mark leaf objects directly, inline validated triple wrappers,
  extend stack frames to nonallocating string readers, cache octal escapes,
  lower frame exit and constants, shorten root clears, then specialize
  frame setup with the original error path. Both compiler generations,
  bundled seed, independent translation validation, make test,
  test-arm64, stress-gc-arm64 and the runtime semantics checks passed.
  C witness digest 3099f24d9fa988c94869ee937260dd55236cd4da9b822d1aea87d28a402abe40.
- Generic runtime.Fzawsxsx/lispect SHA-256
  4120300bf1511ebcc9cc61a0e019b639c8aa78ce4ccb30f0c369feeb6f1871cf.
  Original compiler source builds in median 1.310s vs 1.739s before
  this round and 2.614s at task start. 9 medians after warm-up.
- probe.PfVqYLEh/first SHA-256
  0ca112606f00ddee8655736bace0235c07c03fe67084c973063e451d715fc9b0.
  Cross-process FASL, compiler slot checks, native reductions under
  GC stress and 91 reference comparisons passed. Session 5101 is
  final.M4fa1RVC. Inspect via load("latestWatch") and load("latestAudit").
  The two in-flight earlier candidates are 99678 optWatch and 7853
  combinedWatch. Session 27554 completed all matched comparisons.
- Final measurements and limitations: target/cl-opt.wAfdNmd5/comparison/README.md
  and final-comparison.zip. At 65,536 actual calls/trial the 9 specialized
  kernels were 27,213x vs SBCL, 21.86x vs before the CL rounds, 1.17x
  vs immediately before the last seven. With alternating inputs, 777x,
  2.32x and 1.11x respectively. 500x additional gain NOT reached.
  No installation, commit or push in this optimization task.

### 2026-12-28 08:35 JST — integrated verification complete

- final.M4fa1RVC exited 0 after 4,679.97s. ANSI-RESULT 21951 21951 0.
  Zero name or order mismatches against registration.tsv, no skipped
  entries. Full log SHA-256 f02a43825446db1a1efe5fc3b7bd1ef023467bb4a878c30e1a3b1c3327b654d5.
  Both earlier runs completed without failures (6,180.62s / 5,298.48s).
  Regenerated CL image input and bootstrap driver match byte-for-byte.
  Rebuilding compiler/lispect.lisp produced an identical ARM64 executable.
  make test, test-arm64, stress-gc-arm64, independent translation,
  semantics and FASL persistence passed. The separate pre-existing
  signed-zero assertion in tests/cl-image/native.cl remains contradictory
  to ANSI SXHASH.17. No upstream tests changed.

### 9関数の実行速度の勝率

SBCL 2.6.11 と最適化候補 0ca112606f00 を比較。固定入力と2値交互の記録を再集計し、さらに vary9.cl の入力を (- n (mod (* 17 j) 19)) に変更して各512呼び出しで測定した。各条件で9回の中央値を比較すると、3条件とも9/9で候補が高速。計243組の合計値が一致した。19値の最小速度比は bench-fields の135.44倍。追加計測のローカル記録は target/cl-opt.wAfdNmd5/wins.Vup3tZBx/ にある。これらは式の簡約が適用される同じ9関数であり、一般のCLプログラムの勝率は未測定。

### 2026-12-28 — general CL performance checkpoint

The initial 12 workloads in bench/sbcl/general.cl all lost to SBCL.
Profiles base.sample and second.sample in target/cl-opt.wAfdNmd5/general
showed text operations, argument frames and heap management. Lowered
bounded scalar loops and nonescaping collections in iteration.lisp.
Only accept an integral result after checking ranges, bindings and
operator dependencies. The alternating-argument path validates the
actual input costs before running the batch. A 256-call probe won 11
cases. Harmonic remains on the generic floating-point path. The two
native regression files passed on df666b35. This candidate has not
yet undergone the final ANSI run.

### 2026-12-28 — seven further runtime passes

- Installed 18a0da5 passed all 21,951 entries with matching names and
  order in 3,414.73 seconds. Its harmonic run used four calls per trial.
- 6829aa8 was installed after the third pass. The new driver now runs
  256 calls for every case on both systems, nine rotated trials. Results
  in target/repeat.jXZVvLjX use p1/long and p2 through p7/log (pN is
  a path file). All 108 checksums match SBCL 2.6.11 in each pass.
- First lower a range-checked binary64 progression, then project the
  primary in higher-order additions. Direct calls retain the remainder.
  Next retain scalar state in registers, emit integer MADD and CSINC,
  and compose constant and periodic masked affine maps. MADD alone
  showed only a small difference. Multiplication modulo a power of two
  allows composition without relying on floating-point reassociation.
- After adding a guard for atomic assignments, candidate 2fe27ead passed
  native-double, native-iteration, native-reductions and float. Check
  the final ANSI result separately from the timing comparisons.
