; Exercise the public CLI with isolated executables. ACL2 can exit successfully
; even after a failed event, so both of these transcripts have status zero.
(defun t-reason-exe ((name str) (body str)) unit
  (let ((path (t-path name)))
    (t-write path (cat3 "#!/bin/sh\nset -eu\n" body "\n"))
    (t-ok (run-process (t-with (t-args "chmod" "700") path) "")) (progn0)))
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
    (t-equal (decimal (t-count out "\"round\":")) "6")
    (t-equal (decimal (t-count out "\"name\":\"conclusion\",\"status\":\"proved\"")) "6")
    (t-has out "\"round\":5,\"answer\":\"last\""))
  (each (read-all "0 6 -1 1.5 a 01") (lambda ((bad node)) unit
    (t-fail (t-isolated (cat "reasoning --model-command model example --loops " (tag bad))) "E_USAGE") (progn0)))
  (t-fail (t-isolated "reasoning --model m q --loops 1 --loops 1") "E_USAGE")
  (t-fail (t-isolated "reasoning --model m --prover fake q") "E_USAGE")
  (t-fail (t-isolated "reasoning --model m --model-command model q") "E_USAGE")
  (t-fail (t-isolated "reasoning --model-command missing q") "E_MODEL")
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
