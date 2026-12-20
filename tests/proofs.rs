//! The previous Rust verifier's proof corpus, run via the Lispect executable.
use std::io::Write;
use std::process::{Command, Stdio};

#[derive(Debug)]
struct Failure {
    message: String,
}
fn check(source: &str) -> Result<(), Failure> {
    let mut child = Command::new(concat!(env!("OUT_DIR"), "/lispectc"))
        .args(["verify", "-"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(source.as_bytes())
        .unwrap();
    let out = child.wait_with_output().unwrap();
    if out.status.success() {
        Ok(())
    } else {
        Err(Failure {
            message: String::from_utf8(out.stderr).unwrap(),
        })
    }
}
fn rejects(source: &str, code: &str) -> Failure {
    let err = check(source).expect_err("invalid proof must fail");
    assert!(err.message.contains(code), "{err:?}");
    err
}
#[test]
fn machine_arithmetic_and_overflow_witness() {
    check(
        "(assert (= (/ -9223372036854775808 -1) -9223372036854775808))
             (assert (= (rem -11 4) -3))
             (assert (= (shr -9 -63) -5))
             (assert (= (shl -1 127) -9223372036854775808))
             (defthm negate-twice ((n i64)) (= (- (- n)) n))",
    )
    .unwrap();
    let err = rejects("(defthm growth ((n i64)) (> (+ n 1) n))", "E_PROOF");
    assert!(err.message.contains("n=9223372036854775807"));
}

#[test]
fn wrapping_polynomial_identity() {
    check(
        "(defthm next-square ((i i64))
                 (= (* (+ i 1) (+ i 1))
                    (+ (* i i) (* 2 i) 1)))",
    )
    .unwrap();
}

#[test]
fn unsatisfiable_domains_and_scope_isolation() {
    rejects(
        "(defun impossible ((x i64)) i64 (requires (and (< x 0) (>= x 0))) x)",
        "E_CONTRADICTION",
    );
    rejects(
        "(defthm vacuous () (requires false) false)",
        "E_CONTRADICTION",
    );
    rejects(
        "(defthm valid ((x i64)) (requires (= x 0)) (= x 0))
             (defthm independent ((x i64)) (= x 0))",
        "E_PROOF",
    );
}

#[test]
fn conditional_safety_and_caller_obligations() {
    let safe = "(defun ratio ((d i64)) i64 (requires (/= d 0)) (/ 3 d))
                    (defun guarded ((d i64)) bool
                      (and (/= d 0) (= (ratio d) 0)))
                    (defthm guarded-zero ((d i64))
                      (or (= d 0) (= (/ 0 d) 0)))
                    (if (= (argc) 0) (print \"empty\") (print (ratio (argc))))";
    check(safe).unwrap();
    let err = rejects(&format!("{safe} (print (ratio 0))"), "E_PROOF");
    assert!(err.message.contains("precondition of ratio"));
    let err = rejects("(defun unsafe ((x i64)) i64 (rem 42 x))", "E_PROOF");
    assert!(err.message.contains("x=0"));
    rejects("(assert true) (assert false)", "E_PROOF");
}

#[test]
fn induction_requires_a_real_base_case() {
    let copy = "(defun copy ((n i64)) i64
                       (requires (>= n 0)) (ensures (= result n)) (decreases n)
                       (if (= n 0) 0 (+ 1 (copy (- n 1)))))
                    (defthm exact ((x i64)) (requires (>= x 0)) (= (copy x) x))";
    check(copy).unwrap();
    rejects(&copy.replace("(decreases n)", ""), "E_TERMINATION");
    rejects(&copy.replace("(copy (- n 1))", "(copy n)"), "E_PROOF");
    let err = rejects(&copy.replace("(= result n)", "false"), "E_PROOF");
    assert!(err.message.contains("n=0"));
    rejects(
        "(defun first () i64 (second)) (defun second () i64 (first))",
        "E_TERMINATION",
    );
}

#[test]
fn shadowing_does_not_change_parameter_bindings() {
    check(
        "(defun increment ((n i64)) i64
               (ensures (= result (+ n 1)))
               (let ((n (+ n 1))) n))
             (assert (= (increment 4) 5))",
    )
    .unwrap();
}

#[test]
fn fold_proves_the_initial_and_inductive_cases() {
    let count = "(defun count-up ((n i64)) i64
                        (requires (>= n 0)) (ensures (= result n))
                        (fold (i 0 n) (total 0)
                           (invariant (= i total))
                           (+ total 1)))";
    check(count).unwrap();
    let init = rejects(&count.replace("(total 0)", "(total 1)"), "E_PROOF");
    assert!(init.message.contains("initial fold invariant"));
    let step = rejects(&count.replace("(+ total 1)", "(+ total 2)"), "E_PROOF");
    assert!(step.message.contains("fold invariant preservation"));
    assert!(step.message.contains(".total="));
    // Without an invariant, the proof must allow any final accumulator.
    rejects(&count.replace("(invariant (= i total))", ""), "E_PROOF");
}

#[test]
fn fold_checks_all_iterations_and_does_not_assume_nonempty_ranges() {
    check("(fold (i 1 1000) (a 0) (+ a (/ 1 i)))").unwrap();
    rejects("(fold (i -5 6) (a 0) (+ a (/ 1 i)))", "E_PROOF");
    check("(assert (= 9 (fold (i 8 3) (a 9) (invariant (> i 7)) (/ 1 0))))").unwrap();
    rejects(
        "(fold (i 8 3) (a 9) (invariant (> i 7)) a) (assert false)",
        "E_PROOF",
    );
    rejects(
        "(if false (fold (i 0 5) (a 0) (invariant false) a) 0) (assert false)",
        "E_PROOF",
    );
}

#[test]
fn equality_of_strings_and_distinct_literals() {
    check(r#"(defthm identical ((s str)) (= s s)) (assert (/= "a" "b"))"#).unwrap();
    let err = rejects(r#"(defthm never ((s str)) (/= s "a"))"#, "E_PROOF");
    assert!(err.message.contains(r#"s="a""#));
}

#[test]
fn recursion_and_fold_over_list_lengths() {
    check(
        "(defun size ((xs list)) i64
               (ensures (= result (length xs)))
               (decreases (length xs))
               (if (endp xs) 0 (+ 1 (size (cdr xs)))))
             (defun build ((n i64)) list
               (requires (>= n 0))
               (ensures (= (length result) n))
               (fold (i 0 n) (xs nil)
                 (invariant (= (length xs) i))
                 (cons i xs)))
             (defthm roundtrip ((n i64))
               (requires (>= n 0))
               (= (size (build n)) n))",
    )
    .unwrap();
}

#[test]
fn list_safety_and_abstraction() {
    let err = rejects("(defun first ((xs list)) i64 (car xs))", "E_PROOF");
    assert!(err.message.contains("length(xs)=0"));
    let err = rejects("(defun push ((xs list)) list (cons 1 xs))", "E_PROOF");
    assert!(err.message.contains("length(xs)=9223372036854775807"));
    rejects("(assert (= (car '(42)) 42))", "E_PROOF");
    rejects("(if false (cdr nil) nil) (assert false)", "E_PROOF");
    rejects(
        "(defthm vacuous ((xs list)) (requires (< (length xs) 0)) false)",
        "E_CONTRADICTION",
    );
}

#[test]
fn unsupported_forms_fail_even_when_unreachable() {
    rejects("(if false (arg-int 0) 0)", "E_UNSUPPORTED");
    rejects("(defun unused () i64 (arg-int 0))", "E_UNSUPPORTED");
}

#[test]
fn closure_capture_contract_and_shadowing() {
    check(include_str!("../examples/higher-order.lisp")).unwrap();
    check(
        r#"
        (defun make ((k i64)) (fn (i64) i64)
          (lambda ((x i64)) i64 (requires (= k x)) (ensures (= result k)) x))
        (defthm exact ((k i64)) (= (funcall (make k) k) k))
        (let* ((x 41) (f (lambda ((y i64)) i64 (+ x y))) (x 0))
          (assert (= (funcall f 1) 42)))
    "#,
    )
    .unwrap();
    rejects(
        "(lambda ((x i64)) i64 (ensures (> result x)) (+ x 1))",
        "E_PROOF",
    );
    rejects("(lambda ((x i64)) i64 (assert (> x 0)) x)", "E_PROOF");
    rejects(
        "(defun make ((k i64)) (fn (i64) i64)
               (lambda ((x i64)) i64 (requires (and (= k 1) (> x k))) x))",
        "E_CONTRADICTION",
    );
    rejects(
        "(defun make ((k i64)) (fn (i64) i64)
              (ensures (= (funcall result 0) k))
              (lambda ((x i64)) i64 (+ k 1)))",
        "E_PROOF",
    );
}

#[test]
fn callbacks_are_checked_on_their_actual_paths() {
    let program = "
      (defun inverse ((x i64)) i64 (requires (/= x 0)) (/ 1 x))
      (defun apply ((f (fn (i64) i64)) (x i64)) i64 (funcall f x))
      (defun guarded ((x i64)) i64
        (let ((f (if (= x 0) (lambda ((y i64)) i64 0) (function inverse))))
          (apply f x)))";
    check(program).unwrap();
    rejects(&program.replace("(= x 0)", "(/= x 0)"), "E_PROOF");
    rejects(
        &format!("{program} (apply (function inverse) 0)"),
        "E_PROOF",
    );
    rejects(
        "(defun noisy ((x i64)) i64 (print x) x)
             (defthm effect () (= (funcall (function noisy) 1) 1))",
        "E_EFFECT",
    );
}

#[test]
fn symbolic_higher_order_and_curried_callbacks() {
    check(
        "
      (defthm curry ((f (fn (i64) (fn (i64) bool))) (x i64))
        (let ((g (funcall f x))) (= (funcall g x) (funcall (funcall f x) x))))
      (defthm congruent ((h (fn ((fn (i64) i64)) bool)) (f (fn (i64) i64)))
        (= (funcall h f) (funcall h f)))",
    )
    .unwrap();
    let err = rejects(
        include_str!("../examples/rejected/callback.lisp"),
        "E_PROOF",
    );
    assert!(err.message.contains("callback"));
    rejects(
        "(defthm distinct ((f (fn () bool)) (g (fn () bool))) (= (funcall f) (funcall g)))",
        "E_PROOF",
    );
    rejects(
        "(defthm distinct ((h (fn ((fn () i64)) bool)))
             (= (funcall h (lambda () i64 0)) (funcall h (lambda () i64 1))))",
        "E_PROOF",
    );
    rejects(
        "(defthm unsafe ((h (fn ((fn (i64) i64)) i64)))
              (let ((f (lambda ((x i64)) i64 (requires (> x 0)) x)))
                (= (funcall h f) (funcall h f))))",
        "E_PROOF",
    );
}

#[test]
fn recursive_higher_order_calls_must_terminate() {
    let src = "
       (defun iterate ((f (fn (i64) i64)) (x i64) (n i64)) i64
         (requires (>= n 0)) (decreases n)
         (if (= n 0) x (iterate f (funcall f x) (- n 1))))";
    check(&format!(
        "{src} (iterate (lambda ((x i64)) i64 (+ x 1)) 0 10)"
    ))
    .unwrap();
    rejects(&src.replace("(- n 1)", "n"), "E_PROOF");
    rejects(
        &format!("{src} (iterate (lambda ((x i64)) i64 (requires (= x 1)) 2) 1 3)"),
        "E_PROOF",
    );
}

#[test]
fn heap_updates_follow_aliases_and_path_conditions() {
    check(include_str!("../examples/graphs.lisp")).unwrap();
    check(
        r#"
      (let ((a (node "x")) (b (node "b")))
        (if (= (argc) 0) (push! a b) (push! a a))
        (assert (= (size a) 1))
        (assert (= (same-node? (at a 0) b) (= (argc) 0))))
      (defthm aliases ((x node) (y node))
        (requires (< (size x) 9223372036854775807))
        (let ((n (size x)))
          (push! x y) (same-node? (at x n) y)))"#,
    )
    .unwrap();
    rejects(
        r#"(defun overwrite ((x node) (y node)) unit
      (ensures (= (tag x) "before"))
      (set-tag! x "before") (set-tag! y "after"))"#,
        "E_PROOF",
    );
    rejects(
        r#"(let ((a (node ""))) (if false (push! a a) (progn)) (at a 0))"#,
        "E_PROOF",
    );
    rejects(
        r#"(let ((a (node ""))) (push! a a) (set-at! a -1 a))"#,
        "E_PROOF",
    );
    rejects(
        r#"(let ((p (node "before")))
      (fold (i 0 2) (n 0) (set-tag! p "after") n)
      (assert (= (tag p) "before")))"#,
        "E_PROOF",
    );
}

#[test]
fn while_requires_induction_termination_and_safe_guards() {
    let program = include_str!("../examples/while.lisp");
    check(program).unwrap();
    rejects(&program.replace("(push! xs xs)", "(progn)"), "E_PROOF");
    rejects(
        &program.replace("(decreases (- n (size xs)))", "(decreases (size xs))"),
        "E_PROOF",
    );
    rejects(
        &program.replace("(invariant (<= (size xs) n))", "(invariant false)"),
        "E_PROOF",
    );
    rejects(
        &program.replace("(push! xs xs)", "(push! xs xs) (push! xs xs)"),
        "E_PROOF",
    );
    rejects("(while true (progn))", "E_TERMINATION");
    rejects(
        r#"(let ((x (node "")))
      (while (progn (push! x x) false) (invariant true) (decreases 1) 0))"#,
        "E_EFFECT",
    );
    check(
        r#"(let ((x (node "0")))
      (while (< (integer (tag x)) 10)
         (invariant (and (integer? (tag x)) (>= (integer (tag x)) 0) (<= (integer (tag x)) 10)))
         (decreases (- 10 (integer (tag x))))
         (set-tag! x (decimal (+ 1 (integer (tag x))))))
      (assert (= (integer (tag x)) 10)))"#,
    )
    .unwrap();
    rejects(
        "(while false (invariant true) (decreases 0) (assert false)) (assert false)",
        "E_PROOF",
    );
}

#[test]
fn io_is_symbolic_and_cannot_fabricate_success() {
    check(include_str!("../examples/compiler-io.lisp")).unwrap();
    check(
        r#"(read-file "/this-file-is-never-opened-by-verification")
             (z3-query "not a valid query")
             (native-run "not valid C" 0)"#,
    )
    .unwrap();
    rejects(
        r#"(assert (= (read-file "no-file") "claimed contents"))"#,
        "E_PROOF",
    );
    rejects(r#"(native-build "code" "source" "source")"#, "E_PROOF");
    rejects(r#"(native-run "code" (+ 1 (argc)))"#, "E_PROOF");
    rejects("(arg 0)", "E_PROOF");
    rejects(
        r#"(defun output () unit (emits "AB") (write "B") (write "A"))"#,
        "E_PROOF",
    );
    rejects(
        r#"(defun output ((b bool)) unit (emits "yes") (when b (write "yes")))"#,
        "E_PROOF",
    );
    rejects(
        r#"(defthm effect () (= (read-file "foo") "x"))"#,
        "E_EFFECT",
    );
    rejects(r#"(assert (= (slice "abc" 0 4) "abc"))"#, "E_PROOF");
    check(
        r#"(assert (= (byte-at "hello" 1) 101))
             (assert (= (slice (cat "abc" "de") 1 4) "bcd"))
             (defthm roundtrip ((x i64)) (= (integer (decimal x)) x))"#,
    )
    .unwrap();
}
