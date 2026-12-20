use std::io::Write;
use std::process::{Command, Stdio};

fn repl(input: &str) -> (String, String) {
    let mut child = Command::new(env!("CARGO_BIN_EXE_lispect"))
        .arg("repl")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(input.as_bytes())
        .unwrap();
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success(), "{out:?}");
    (
        String::from_utf8(out.stdout).unwrap(),
        String::from_utf8(out.stderr).unwrap(),
    )
}

#[test]
fn infers_recursive_and_partial_signatures() {
    let (out, err) = repl(
        "
(defun fact (n)
  (if (= n 0) 1 (* n (fact (- n 1)))))
(defun positive (x) (> x 0))
(defun first-plus ((xs list) n) (+ (car xs) n))
(defun neg ((b bool)) (not b))
:describe
(fact 5)
(positive (first-plus '(3) -2))
(neg true)
",
    );
    assert_eq!(err, "");
    assert_eq!(out, "(defun fact ((n i64)) i64)\n(defun positive ((x i64)) bool)\n(defun first-plus ((xs list) (n i64)) i64)\n(defun neg ((b bool)) bool)\n120\ntrue\nfalse\n");
}

#[test]
fn generic_calls_are_independent_and_evaluate_arguments_once() {
    let (out, err) = repl(
        r#"
(defun identity (x) x)
:describe
(defun choose (b x y) (if b (identity x) (identity y)))
(identity 42) (identity "abc") (identity true) (identity '(1 2))
(let ((n (identity 4))) (choose true (identity n) 0))
(choose false "no" "yes")
(identity (progn (print 99) 5))
(choose true 1 false)
(identity "ok")
"#,
    );
    assert!(err.contains("E_TYPE"), "{err}");
    assert_eq!(
        out,
        "(defun identity ((x ?1)) ?1)\n42\nabc\ntrue\n(1 2)\n4\nyes\n99\n5\nok\n"
    );
}

#[test]
fn failed_redefinitions_roll_back_and_reset_clears_templates() {
    let (out, err) = repl(
        r#"
(defun double (x) (* 2 x))
(defun use-double () (double 21))
(defun double (x) (not x))
(use-double)
(defun double (x) (+ x true))
(print "must not run") (double false)
(double 4)
:reset
(double 4)
"#,
    );
    assert_eq!(out, "42\n8\n");
    assert_eq!(err.matches("E_TYPE").count(), 3, "{err}");
    assert!(err.contains("E_NAME"), "{err}");
}

#[test]
fn inference_works_with_macros_contracts_and_the_hosted_compiler() {
    let (out, err) = repl(
        r#"
(defmacro inc (x) `(+ ,x 1))
(defun next (x) (ensures (= result (+ x 1))) (inc x))
(next 41)
:verify
(defun greet (s) (cat "hi " s))
(greet "Lispect")
"#,
    );
    assert_eq!(err, "");
    assert!(
        out.starts_with("42\nverified ") && out.ends_with("hi Lispect\n"),
        "{out}"
    );
}

#[test]
fn eval_still_requires_annotations() {
    let out = Command::new(env!("CARGO_BIN_EXE_lispect"))
        .args(["eval", "(defun identity (x) x) (identity 42)"])
        .output()
        .unwrap();
    assert!(!out.status.success());
    assert!(String::from_utf8(out.stderr).unwrap().contains("E_SYNTAX"));
}
