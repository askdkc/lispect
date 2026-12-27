; Exercise the public CLI with isolated executables. ACL2 can exit successfully
; even after a failed event, so both of these transcripts have status zero.
(defun t-reason-exe ((name str) (body str)) unit
  (let ((path (t-path name)))
    (t-write path (cat3 "#!/bin/sh\nset -eu\n" body "\n"))
    (t-ok (run-process (t-with (t-args "chmod" "700") path) "")) (progn0)))
(defun t-agent-input ((args str) (draft str)) node
  (let ((cmd (two "env" (node (cat "PATH=" (arg 1))) (node (arg 0)))))
    (each (t-command args) (lambda ((x node)) unit (push! cmd x)))
    (run-process cmd draft)))
(defun test-reason-facts () unit
  (t-section "search only for missing or conflicting public evidence")
  (let* ((draft "(answer \"Needs review\" unknown
           (premise \"Unverified date\" (fact \"Python 3.12.0\" \"release date\" \"2023-10-03\"))
           (premise \"Private\" unknown)
           (premise \"Bad sum\" (= (+ 2 2) 5))
           (premise \"Not a formula\" (bad x))
           (premise \"Confirmed sum\" (= (+ 2 2) 4)))")
         (r (t-agent-input "--json reasoning -" draft)) (out (get r 0))
         (file (t-path "sources with spaces")) (args (cat3 "--json reasoning --evidence " (repl-text (one "\"" (node file))) " -"))
         (source "(source \"Python 3.12.0\" \"release date\" \"2023-10-02\" \"https://example.org/version\")"))
    (t-fail r "E_PROOF")
    (t-has out "\"status\":\"missing_evidence\"")
    (t-has out "\"query\":\"Python 3.12.0 release date\"")
    (t-equal (decimal (t-count out "\"kind\":\"web_search\"")) "1")
    (t-equal (decimal (t-count out "\"kind\":\"needs_context\"")) "2")
    (t-has (get (t-agent-input "reasoning -" draft) 1) "web_search")
    (let ((open (t-replace draft "\"2023-10-03\"" "unknown")))
      (t-has (get (t-agent-input "--json reasoning -" open) 0) "Python 3.12.0 release date")
      (t-write file source)
      (t-has (get (t-agent-input args open) 0) "value_available"))
    (t-write file (t-replace source "3.12.0" "3.12.1"))
    (t-has (get (t-agent-input args draft) 0) "missing_evidence")
    (t-write file source)
    (let* ((wrong (get (t-agent-input args draft) 0))
           (fixed (t-agent-input args (t-replace draft "2023-10-03" "2023-10-02"))))
      (t-has wrong "source_mismatch")
      (t-has wrong "2023-10-02")
      (t-has wrong "https://example.org/version")
      (t-has (get fixed 0) "source_match")
      (assert (not (repl-contains (get fixed 0) "web_search"))))
    (let ((r (t-agent-input args "(answer \"Date\" (fact \"Python 3.12.0\" \"release date\" \"2023-10-02\")
                                       (premise \"Arithmetic\" (= (+ 2 2) 4)))")))
      (t-fail r "E_PROOF")
      (t-has (get r 0) "\"ok\":false")
      (t-has (get r 0) "\"signals\":[]"))
    (t-write file (cat3 source "\n" (t-replace source "10-02" "10-01")))
    (t-has (get (t-agent-input args draft) 0) "source_conflict")
    (t-write file (t-replace source "https://" "file://"))
    (t-fail (t-agent-input args draft) "E_EVIDENCE")
    (t-fail (t-agent-input "--json reasoning -" (t-replace draft "release date" "")) "E_RESPONSE")
    (progn0)))
(defun test-reason-agent () unit
  ; At this point the isolated PATH contains only timeout and ACL2.
  (t-section "existing agent receives the draft request and checks without a model")
  (let ((start (t-ok (t-isolated "--json reasoning 2+2?"))))
    (t-has start "\"action\":\"draft\"")
    (t-has start "2+2?")
    (t-has start "(premise ")
    (t-has start "lispect --json reasoning --prover acl2 --loops 1 --round 0 -"))
  (let* ((wrong "(answer \"five\" (= (+ 2 2) 5) (premise \"one plus one\" (= (+ 1 1) 2)))")
         (fixed "(answer \"four\" (= (+ 2 2) 4)\n (premise \"one plus one\" (= (+ 1 1) 2)))")
         (r (t-agent-input "--json reasoning -" wrong)) (out (get r 0)))
    (t-fail r "E_PROOF")
    (t-has out "\"action\":\"revise\"")
    (t-has out "\"name\":\"premise 1\",\"status\":\"proved\"")
    (t-has out "\"name\":\"conclusion\",\"status\":\"unproved\"")
    (t-has out "lispect --json reasoning --prover acl2 --loops 1 --round 1 -")
    (let ((final (t-ok (t-agent-input "--json reasoning --prover acl2 --loops 1 --round 1 -" fixed))))
      (t-has final "\"action\":\"finish\"")
      (t-has final "\"answer\":\"four\"")
      (t-has final "\"ok\":true")
      (assert (not (repl-contains final "next_command"))))
    (t-has (t-ok (t-agent-input "reasoning" fixed)) "lispect reasoning --prover acl2 --loops 1 --round 1 -")
    (t-equal (t-ok (t-agent-input "reasoning --round 1 -" fixed)) "four\n")
    (let ((failed (t-agent-input "--json reasoning --round 1 -" wrong)))
      (t-fail failed "E_PROOF")
      (t-has (get failed 0) "\"action\":\"finish\"")
      (t-has (get failed 0) "\"ok\":false"))
    (fold (i 0 6) (k 0)
      (let ((reply (t-ok (t-agent-input (cat3 "--json reasoning --loops 5 --round " (decimal i) " -") fixed))))
        (if (= i 5) (t-has reply "\"action\":\"finish\"")
          (t-has reply (cat3 "--loops 5 --round " (decimal (+ i 1)) " -")))) 0)
    (t-fail (t-agent-input "reasoning --round 2 -" fixed) "E_USAGE")
    (t-fail (t-agent-input "reasoning --round 0 --round 0 -" fixed) "E_USAGE")
    (t-fail (t-agent-input "reasoning --round 1 --model m -" fixed) "E_USAGE")
    (t-fail (t-agent-input "reasoning --loops 0 -" fixed) "E_USAGE")
    (t-fail (t-agent-input "reasoning --loops 6 -" fixed) "E_USAGE")
    (t-fail (t-agent-input "reasoning -" "") "E_USAGE")
    (let ((bad (t-agent-input "--json reasoning -" "(answer")))
      (t-fail bad "E_RESPONSE")
      (t-has (get bad 0) "\"action\":\"revise\"")
      (t-has (get bad 0) "\"status\":\"invalid\"")))
  (t-section "OpenCode is opt-in and uses the chosen provider")
  (t-reason-exe "opencode" "
    test \"$*\" = '--standalone run --agent plan --title Lispect reasoning --model provider/example'
    case $(/bin/cat) in
      *'Revision 1'*'conclusion [proved]'*) answer=reviewed ;;
      *) answer=draft ;;
    esac
    echo \"(answer \\\"$answer\\\" (= (+ 2 2) 4) (premise \\\"sum\\\" (= (+ 2 2) 4)))\"")
  (t-equal (t-ok (t-isolated "reasoning --opencode provider/example q")) "reviewed\n")
  (t-fail (t-isolated "reasoning --model m --opencode provider/example q") "E_USAGE")
  (progn0))
(defun test-reasoning () unit
  (t-section "reasoning checks every premise and rechecks each revision")
  (t-reason-exe "timeout" "shift; exec \"$@\"")
  (t-reason-exe "acl2" "
    read -r goal
    case $goal in
      *'(equal (+ 2 2) 5)'*) echo '******** FAILED ********' ;;
      *'(equal (+ 2 2) 4)'*|*'(equal (+ 1 1) 2)'*) echo 'Q.E.D.'; echo ' LISPECT-GOAL' ;;
      *) exit 2 ;;
    esac")
  (test-reason-facts)
  (test-reason-agent)
  (t-reason-exe "model" "
    input=$(/bin/cat)
    case $input in
      *'premise 1 [proved]'*'premise 2 [unproved]'*'conclusion [unproved]'*)
        echo '(answer \"four\" (= (+ 2 2) 4) (premise \"double\" (= (+ 1 1) 2)))' ;;
      *'2+2?'*) echo '(answer \"five\" (= (+ 2 2) 5) (premise \"double\" (= (+ 1 1) 2)) (premise \"sum\" (= (+ 2 2) 5)))' ;;
      *) exit 3 ;;
    esac")
  (let ((r (t-isolated "reasoning --model-command model 2+2?")))
    (t-equal (t-ok r) "four\n")
    (t-equal (decimal (t-count (get r 1) "acl2 round ")) "2")
    (t-has (get r 1) "premise 2 [unproved]")
    (t-has (get r 1) "conclusion [proved]"))
  (t-fail (t-isolated "reasoning --model-command model --prover lean 2+2?") "E_PROVER")
  (t-section "all five revisions, Lean, Ollama arguments and JSON")
  (t-reason-exe "lean" "
    test \"$1\" = --stdin
    case $(/bin/cat) in
      *'theorem lispectGoal'*'((x + (1 : Int)) > x)'*'#print axioms lispectGoal'*)
        echo \"'lispectGoal' depends on axioms: [propext]\" ;;
      *) exit 2 ;;
    esac")
  (t-reason-exe "ollama" "
    test \"$1 $2\" = 'run local:1'
    input=$(/bin/cat)
    case $input in
      *'Revision 5'*'premise 1 [proved]'*) answer=last ;;
      *'Revision '*) answer=updated ;;
      *) answer=first ;;
    esac
    echo \"(answer \\\"$answer\\\" (> (+ x 1) x) (premise \\\"sum\\\" (> (+ x 1) x)))\"")
  (let ((out (t-ok (t-isolated "--json reasoning --loops 5 --prover lean --model local:1 example"))))
    (t-has out "\"scope\":\"listed_formulas\"")
    (t-has out "\"task_completion_checked\":false")
    (t-equal (decimal (t-count out "\"round\":")) "6")
    (t-equal (decimal (t-count out "\"name\":\"conclusion\",\"status\":\"proved\"")) "6")
    (t-has out "\"round\":5,\"answer\":\"last\""))
  (each (read-all "0 6 -1 1.5 a 01") (lambda ((bad node)) unit
    (t-fail (t-isolated (cat "reasoning --model-command model example --loops " (tag bad))) "E_USAGE") (progn0)))
  (t-fail (t-isolated "reasoning --model m q --loops 1 --loops 1") "E_USAGE")
  (t-fail (t-isolated "reasoning --model m --prover fake q") "E_USAGE")
  (t-fail (t-isolated "reasoning --model m --model-command model q") "E_USAGE")
  (t-fail (t-isolated "reasoning --model-command missing q") "E_MODEL")
  (t-section "model failures retain completed rounds only")
  (let ((r (t-isolated "--json reasoning --model-command missing q")))
    (t-fail r "E_MODEL")
    (t-has (get r 0) "\"failed_round\":0")
    (t-has (get r 0) "\"rounds\":[]"))
  (t-reason-exe "model" "
    case $(/bin/cat) in
      *'Revision 1'*) echo partial-output; exit 124 ;;
      *) echo '(answer \"four\" (= (+ 2 2) 4) (premise \"sum\" (= (+ 2 2) 4)))' ;;
    esac")
  (let* ((r (t-isolated "--json reasoning --model-command model q")) (out (get r 0)))
    (t-fail r "E_MODEL")
    (t-has out "\"ok\":false")
    (t-has out "\"failed_round\":1")
    (t-has out "\"error\":\"E_MODEL: model failed, exit 124\"")
    (t-equal (decimal (t-count out "\"round\":")) "1")
    (t-has out "\"round\":0,\"answer\":\"four\",\"status\":\"proved\"")
    (assert (not (repl-contains out "partial-output"))))
  (t-reason-exe "model" "/bin/cat >/dev/null; printf '%65537s' x")
  (let ((r (t-isolated "--json reasoning --model-command model q")))
    (t-fail r "E_MODEL")
    (t-has (get r 0) "response exceeds 64 KiB")
    (t-has (get r 0) "\"rounds\":[]"))
  (t-section "malformed drafts, unsupported input and unverified revisions")
  (t-reason-exe "model" "
    case $(/bin/cat) in
      *'Invalid response.'*) echo '(answer \"fixed\" (= (+ 2 2) 4) (premise \"sum\" (= (+ 2 2) 4)))' ;;
      *) echo '(answer' ;;
    esac")
  (t-equal (t-ok (t-isolated "reasoning --model-command model q")) "fixed\n")
  (t-reason-exe "model" "echo '(answer \"four (4)\" (= (+ 2 2) 4) (premise \"sum\" (= (+ 2 2) 4))))'")
  (t-equal (t-ok (t-isolated "reasoning --model-command model q")) "four (4)\n")
  (t-reason-exe "model" "echo '(answer \"four\" (= (+ 2 2) 4) (premise \"sum\" (= (+ 2 2) 4))) (extra)'")
  (t-fail (t-isolated "reasoning --model-command model q") "E_MODEL")
  (t-reason-exe "model" "echo '(answer \"empty\" (= (+ 1 1) 2))'")
  (t-fail (t-isolated "reasoning --model-command model q") "E_MODEL")
  (t-reason-exe "model" "
    case $(/bin/cat) in
      *'Revision 1'*) echo '(answer \"changed\" (= (+ 2 2) 5) (premise \"fact\" unknown) (premise \"unsafe\" (skip-proofs p)) (premise \"types\" (= p p)))' ;;
      *) echo '(answer \"ok\" (= (+ 2 2) 4) (premise \"sum\" (= (+ 2 2) 4)))' ;;
    esac")
  (let ((r (t-isolated "reasoning --model-command model q")))
    (t-equal (get r 0) "changed\n")
    (t-has (t-fail r "E_PROOF") "premise 1 [unknown]")
    (t-has (get r 1) "premise 2 [unsupported]")
    (t-has (get r 1) "premise 3 [unsupported]")
    (t-has (get r 1) "conclusion [unproved]"))
  (t-reason-exe "lean" "echo \"'lispectGoal' depends on axioms: [sorryAx]\"")
  (t-fail (t-isolated "reasoning --prover lean --model local:1 q") "E_PROOF")
  (t-reason-exe "acl2" "exit 124")
  (t-fail (t-isolated "reasoning --model-command model q") "[timeout]")
  (progn0))
