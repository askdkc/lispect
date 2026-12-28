; Build a continuation graph from the checked Lispect heap program.
; A host fragment is a single test or action. Block zero resumes the
; enclosing function. The switch keeps every fragment live until the
; LLVM adapter connects the exact edges and removes the dispatch.
(defun flow-id ((graph node)) str
  (move graph (+ (pos graph) 1))
  (tag graph))

(defun flow-seq ((graph node) (ops node) (x node) (start i64) (exit0 str)) str
  (fold (i start (size x)) (next exit0)
    (flow-expr graph ops (at x (- (- (+ (size x) start) 1) i)) next)))

(defun flow-expr ((graph node) (ops node) (x node) (next str)) str
  (let ((op (head x)))
    (if (= op "progn") (flow-seq graph ops x 1 next)
      (let* ((id (flow-id graph)) (label (cat3 "case " id ": {\n")))
        (if (= op "funcall")
          (put graph (cat4 label (hp-call ops x "unit") "\nlp_flow_jump (lp_site, "
                          (cat next "); __builtin_unreachable ();\n}")))
          (let* ((test (hp-call ops (at x 1) "bool"))
                 (yes (cond ((= op "if") (flow-expr graph ops (at x 2) next))
                            ((= op "while") (flow-seq graph ops x 2 id))
                            ((= op "when") (flow-seq graph ops x 2 next))
                            ((= op "unless") next)
                            (else (error (cat "unknown heap branch " op)) "")))
                 (no (cond ((= op "if") (flow-expr graph ops (at x 3) next))
                           ((= op "unless") (flow-seq graph ops x 2 next))
                           (else next))))
            (put graph (cat4 label "lp_flow_branch (lp_site, " (cat4 yes ", " no ", (")
                             (cat test ")); __builtin_unreachable ();\n}")))))
        id))))

(defun flow-program ((d node) (ops node)) str
  (let* ((graph (node "0")) (entry (flow-seq graph ops d 4 "0")))
    (cat4 "{
enum { lp_site = __COUNTER__ };
switch (lp_flow_enter (lp_site, " entry ")) {
case 0: break;
" (cat (join graph "\n") "\n}\n}"))))

(defun flow-header () str
  "extern int lp_flow_enter (int, int);
extern void lp_flow_jump (int, int);
extern void lp_flow_branch (int, int, int, _Bool);
")
