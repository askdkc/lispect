use std::fs;
use std::io::Write;
use std::path::PathBuf;
use std::process::{Command, Output, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};

const CLI: &str = env!("CARGO_BIN_EXE_lispect");
static NEXT: AtomicUsize = AtomicUsize::new(0);

struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        let dir = std::env::temp_dir().join(format!(
            "lispect test {} {}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&dir).unwrap();
        Self(dir)
    }
    fn binary(&self) -> String {
        self.0.join("app with spaces").to_str().unwrap().to_owned()
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}

fn run(args: &[&str], source: &str) -> Output {
    let mut p = Command::new(CLI)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    p.stdin
        .take()
        .unwrap()
        .write_all(source.as_bytes())
        .unwrap();
    p.wait_with_output().unwrap()
}

fn text(s: &[u8]) -> String {
    String::from_utf8(s.to_vec()).unwrap()
}
fn success(out: Output) -> String {
    assert!(out.status.success(), "{}", text(&out.stderr));
    text(&out.stdout)
}
fn failure(out: Output, message: &str) {
    assert_eq!(out.status.code(), Some(1), "{out:?}");
    assert!(text(&out.stderr).contains(message), "{out:?}");
}

fn compare(source: &str, args: &[&str], expected: &str) {
    let script = run(&[&["run", "-"][..], args].concat(), source);
    assert_eq!(success(script), expected);
    let temp = Temp::new();
    let exe = temp.binary();
    success(run(&["build", "-", "-o", &exe], source));
    let native = Command::new(&exe).args(args).output().unwrap();
    assert_eq!(success(native), expected);
}

#[test]
fn examples_run_both_ways() {
    for (source, expected) in [
        (
            include_str!("../examples/verified.lisp"),
            "42\n9223372036854775807\n",
        ),
        (include_str!("../examples/invariant.lisp"), "1000000\n"),
        (
            include_str!("../examples/lists.lisp"),
            "(2 3 5 7 11)\n(11 7 5 3 2)\n",
        ),
        (include_str!("../examples/fold.lisp"), "3628800\n"),
        (include_str!("../examples/macros.lisp"), "once\n42\n"),
    ] {
        success(run(&["verify", "-"], source));
        compare(source, &[], expected);
    }
    compare(
        include_str!("../examples/script.lisp"),
        &["2"],
        "2\n1\nGo!\n",
    );
}

#[test]
fn lexical_scope_reading_and_order() {
    compare(
        r#"
        ; parallel binding sees the outer x
        (let ((x 42)) (let ((x 1) (y x)) (print (list x y))))
        (let* ((x 1) (x (+ x 1)) (y x)) (print (list x y)))
        (defmacro bind-once (a b) `(let ((#:x ,a)) (+ #:x ,b)))
        (let ((x 40)) (print (bind-once 2 x)))
        (PRINT (first (progn (print "left") 3) (progn (print "right") 5)))
        (defun first ((a i64) (b i64)) i64 (cond ((< a b) a) (else b)))
        (print (and false (= 0 (/ 2 0))))
        (print (or true (endp (cdr nil))))
        (unless false (print "検証 \"quoted\" ??/ 100%"))
        (print (= "A" "a"))
        (print (progn))
        "#,
        &[],
        "(1 42)\n(2 2)\n42\nleft\nright\n3\nfalse\ntrue\n検証 \"quoted\" ??/ 100%\nfalse\n()\n",
    );
}

#[test]
fn machine_integer_edges_and_args() {
    compare("
        (print (argc))
        (let ((x (arg-int 0)))
          (print (+ x -1))
          (print (/ x -1))
          (print (rem x -1))
          (print (* x 2))
          (print (- x)))
        (print (shr -7 65))
        (print (shl 1 -1))
        (print (rem -7 2))
        (print (arg-int 1))",
        &["-9223372036854775808", "+123"],
        "2\n9223372036854775807\n-9223372036854775808\n0\n0\n-9223372036854775808\n-4\n-9223372036854775808\n-1\n123\n");
}

#[test]
fn recursion_and_list_storage() {
    compare(
        "
        (defun swap ((a i64) (b i64) (n i64)) i64
           (if (<= n 0) a (let ((k (- n 1))) (swap b a k))))
        (print (swap 1 2 100001))
        (defun do-n ((n i64)) unit (when (> n 0) (do-n (- n 1))))
        (do-n 2500)
        (let ((xs (fold (i 0 5000) (acc nil) (cons i acc))))
           (print (length xs)) (print (car (cdr xs))))",
        &[],
        "2\n5000\n4998\n",
    );
}

#[test]
fn runtime_failure_location_and_message_match_native() {
    let temp = Temp::new();
    for (src, message) in [
        ("(print (/ 5 0))", "division by zero"),
        ("(rem 4 0)", "remainder by zero"),
        ("(car nil)", "car of empty list"),
        ("(cdr nil)", "cdr of empty list"),
        ("(assert false)", "assertion failed"),
        (
            "(defun f () i64 (requires false) 1) (f)",
            "precondition failed",
        ),
        (
            "(defun f () i64 (ensures (= result 1)) 0) (f)",
            "postcondition failed",
        ),
        ("(arg-int 0)", "argument is not an i64"),
        ("(arg-int 1)", "argument index out of range"),
        (
            "(defun deep () i64 (+ 1 (deep))) (deep)",
            "call depth exceeded",
        ),
    ] {
        let arg = "9223372036854775808";
        let script = run(&["run", "-", arg], src);
        success(run(&["build", "-", "-o", &temp.binary()], src));
        let native = Command::new(temp.binary()).arg(arg).output().unwrap();
        assert_eq!(text(&script.stderr), text(&native.stderr), "{src}");
        failure(script, message);
        failure(native, message);
    }
}

#[test]
fn malformed_sources_fail_before_printing() {
    for (bad, code) in [
        ("(if false (+ true 1) 4)", "E_TYPE"),
        ("(defun f ((x i64)) bool x)", "E_TYPE"),
        ("(if 1 2 3)", "E_TYPE"),
        ("(print missing)", "E_NAME"),
        ("(+ 1 9223372036854775808)", "E_SYNTAX"),
        ("(defun print () i64 3)", "E_SYNTAX"),
        ("(defun f ((y i64) (y bool)) bool y)", "E_SYNTAX"),
        (
            "(defun f () i64 (ensures (= result 1)) (ensures true) 1)",
            "E_SYNTAX",
        ),
        ("(defun f () i64 (requires (= (/ 1 0) 0)) 1)", "E_EFFECT"),
        (
            "(defun noisy () bool (print 1) true) (defthm t () (noisy))",
            "E_EFFECT",
        ),
        (
            "(defmacro forever (a) `(forever ,a)) (forever 1)",
            "E_LIMIT",
        ),
        ("(defmacro broken (a) `(+ ,b ,a))", "E_SYNTAX"),
        ("(arg-int)", "E_ARITY"),
        ("(list 1 false)", "E_TYPE"),
        ("'(1 (+ 1 1))", "E_SYNTAX"),
        ("(fold (i 0 2) (a 0) false)", "E_TYPE"),
        ("(let ((a 1) (b a)) b)", "E_NAME"),
        ("(\"bad\")", "E_SYNTAX"),
        ("(print 5", "E_INCOMPLETE"),
        (")", "E_SYNTAX"),
    ] {
        let out = run(&["--json", "run", "-"], &format!("(print 42)\n{bad}"));
        assert!(out.stdout.is_empty(), "{bad}");
        assert!(text(&out.stderr).contains("\"line\":2"), "{bad}: {out:?}");
        failure(out, &format!("\"code\":\"{code}\""));
    }
}

#[test]
fn proofs_block_execution_and_preserve_previous_artifact() {
    let temp = Temp::new();
    let exe = temp.binary();
    fs::write(&exe, b"previous").unwrap();
    let src = include_str!("../examples/rejected/overflow.lisp");
    let out = run(&["run", "-"], &format!("(print 42) {src}"));
    assert!(out.stdout.is_empty());
    failure(out, "x=9223372036854775807");
    failure(run(&["build", "-", "-o", &exe], src), "E_PROOF");
    let src = include_str!("../examples/rejected/contradiction.lisp");
    failure(
        run(&["build", "--verified", "-", "-o", &exe], src),
        "E_CONTRADICTION",
    );
    failure(run(&["build", "-", "-o", &exe], "(+ 1 nil)"), "E_TYPE");
    assert_eq!(fs::read(&exe).unwrap(), b"previous");
    fs::write(&exe, b"(print 1)").unwrap();
    failure(
        run(&["build", &exe, "-o", &exe], ""),
        "would overwrite source",
    );
    assert_eq!(fs::read(&exe).unwrap(), b"(print 1)");
}

#[test]
fn repl_rechecks_dependents_and_rolls_back_on_error() {
    let out = run(
        &["repl"],
        "
        (defun f ((x i64)) i64
          (+ x 1))
        (defun g () i64 (f 1))
        (g)
        (defun f () i64 0)
        (g)
        (defun f ((x i64)) i64 (+ x 10))
        (g)
        :quit\n",
    );
    assert!(text(&out.stderr).contains("E_ARITY"));
    assert_eq!(success(out), "2\n2\n11\n");
}

#[test]
fn parallel_reductions_preserve_seed_captures_and_lexical_scope() {
    let source = "
      (defun reduce ((n i64) (c i64) (inc bool)) i64
       (fold (i -100 n) (sum 43)
         (let ((x (if inc (+ i c) (- i c)))) (+ sum x))))
      (print (reduce (arg-int 0) 7 true))
      (print (reduce -200 4 false))
      (print (fold (i 0 800001) (a -1) (logxor i a)))
      (print (fold (i 1 4) (a 7) (* a i)))
      (print (fold (i 1 8) (a 6) (logand a i)))
      (print (fold (i 1 8) (a 8) (logior i a)))
      (print (fold (i 0 4) (a 1) (+ a a)))
      (print (fold (i 0 3) (a 1) (+ a (progn (print i) i))))";
    let temp = Temp::new();
    let c = success(run(&["emit-c", "--jobs", "3", "-"], source));
    assert_eq!(c.matches("static void *reduce").count(), 5);
    assert!(!success(run(&["emit-c", "-"], source)).contains("pthread"));
    success(run(
        &["build", "-", "--jobs", "3", "-o", &temp.binary()],
        source,
    ));
    let actual = success(Command::new(temp.binary()).arg("800003").output().unwrap());
    let sum = (800003_i64 - 100 - 1 + 14) * 800103 / 2 + 43;
    assert_eq!(
        actual,
        format!("{sum}\n43\n-800001\n42\n0\n15\n16\n0\n1\n2\n4\n")
    );
}

#[test]
fn total_argument_reads_and_verified_parallel_build() {
    let src = include_str!("../examples/clamp.lisp");
    let dir = Temp::new();
    let exe = dir.binary();
    success(run(&["build", "--verified", "-", "-o", &exe], src));
    for (arg, want) in [
        ("140", "100\n"),
        ("-20", "0\n"),
        ("+39", "39\n"),
        ("", "42\n"),
        ("4.2", "42\n"),
        (" 50", "42\n"),
        ("-9223372036854775809", "42\n"),
    ] {
        assert_eq!(success(run(&["run", "-", arg], src)), want);
        assert_eq!(success(Command::new(&exe).arg(arg).output().unwrap()), want);
    }
    assert_eq!(success(Command::new(&exe).output().unwrap()), "42\n");
    success(run(&["verify", "-"], "(assert (= (arg-int-or -1 7) 7))"));
    failure(
        run(&["verify", "-"], "(assert (= (arg-int-or 0 7) 7))"),
        "E_PROOF",
    );
    failure(run(&["verify", "-"], "(arg-int-or 0 (/ 1 0))"), "E_PROOF");
    let mix = include_str!("../bench/mix.lisp");
    success(run(
        &["build", "--verified", "--jobs", "4", "-", "-o", &exe],
        mix,
    ));
    assert_eq!(
        success(Command::new(&exe).arg("10000000").output().unwrap()),
        "21474829453926644\n"
    );
}

#[test]
fn machine_interfaces_and_missing_dependencies() {
    let src = "(defun id ((x i64)) i64 (ensures (= result x)) x)";
    let summary = success(run(&["--json", "verify", "-"], src));
    assert_eq!(
        summary,
        "{\"ok\":true,\"functions\":1,\"theorems\":0,\"expressions\":0,\"obligations\":1}\n"
    );
    let desc = success(run(&["--json", "describe", "-"], src));
    assert!(desc.contains("\"signature\":\"(defun id ((x i64)) i64)\""));
    assert!(desc.contains("\"ensures\":true"));
    let dir = Temp::new();
    let exe = dir.binary();
    fs::write(&exe, b"previous").unwrap();
    for (file, code) in [
        ("examples/verified.lisp", "E_SOLVER"),
        ("examples/fold.lisp", "E_BUILD"),
    ] {
        let out = Command::new(CLI)
            .args(["build", file, "-o", &exe])
            .env("PATH", &dir.0)
            .output()
            .unwrap();
        failure(out, code);
        assert_eq!(fs::read(&exe).unwrap(), b"previous");
    }
}

#[test]
fn self_hosted_compiler_rebuilds_without_rust() {
    // Give the compiler only the source and the C runtime in another directory.
    let tmp = Temp::new();
    let dir = &tmp.0;
    let source = include_str!("../compiler/lispect.lisp");
    fs::write(dir.join("compiler.lisp"), source).unwrap();
    fs::write(dir.join("lispect.h"), include_str!("../compiler/lispect.h")).unwrap();
    let start = concat!(env!("OUT_DIR"), "/lispectc");
    let invoke = |exe: &str, args: &[&str]| {
        success(
            Command::new(exe)
                .args(args)
                .current_dir(dir)
                .env("LISPECT_RUNTIME_DIR", dir)
                .output()
                .unwrap(),
        )
    };
    let mut host = start.to_string();
    let original = invoke(start, &["emit-c", "compiler.lisp"]);
    for stage in ["next", "rebuilt"] {
        invoke(&host, &["build", "compiler.lisp", "-o", stage]);
        host = dir.join(stage).to_str().unwrap().into();
        assert_eq!(invoke(&host, &["emit-c", "compiler.lisp"]), original);
    }
    fs::write(
        dir.join("client.lisp"),
        include_str!("../examples/closures.lisp"),
    )
    .unwrap();
    invoke(&host, &["build", "client.lisp", "-o", "client"]);
    assert_eq!(invoke(dir.join("client").to_str().unwrap(), &[]), "42\n");
    // A source change must be reflected in the next executable.
    fs::write(
        dir.join("changed.lisp"),
        source.replace("\"typechecked\"", "\"new compiler\""),
    )
    .unwrap();
    invoke(&host, &["build", "changed.lisp", "-o", "changed"]);
    assert_eq!(
        invoke(
            dir.join("changed").to_str().unwrap(),
            &["check", "client.lisp"]
        ),
        "new compiler\n"
    );
}

#[test]
fn closures_capture_across_returns_shadowing_and_collection() {
    compare(include_str!("../examples/closures.lisp"), &[], "42\n");
    compare(
        r#"
        (defun add ((x i64) (y i64)) i64 (+ x y))
        (defun make ((x str)) (fn (str) (fn () str))
          (lambda ((y str)) (fn () str)
             (lambda () str (gc) (cat x y))))
        (let* ((x (cat "lex" "ical")) (f (make x)) (x "other")
               (g (funcall f (cat " " "scope"))))
          (gc) (print (funcall g)))
        (print (funcall (function add) 40 2))
        (let ((f (fold (i 0 10) (acc (lambda () i64 0))
                   (lambda () i64 (+ i (funcall acc))))))
          (gc) (print (funcall f)))
    "#,
        &[],
        "lexical scope\n42\n45\n",
    );
    let repl = run(
        &["repl"],
        "(defun id () (fn (i64) i64) (lambda ((x i64)) i64 x))\n(funcall (id) 8)\n:quit\n",
    );
    assert_eq!(success(repl), "8\n");
}

#[test]
fn tracing_gc_and_mutable_nodes() {
    compare(include_str!("../examples/collector.lisp"), &[], "41\n42\n");
    compare(
        r#"
        (let* ((n (node "root")) (a (node (cat "a" "b"))))
          (push! n a)
          (push! n n)
          (gc)
          (set-at! n 1 (node "xyz"))
          (gc)
          (print (join n ":"))
          (print (tag (at n 1))))
        (let ((xs (fold (i 0 60000) (acc nil) (cons i acc))))
          (gc) (print (car xs)) (print (length xs)))
        (gc)
        (print (gc-live))
    "#,
        &[],
        "ab:xyz\nxyz\n59999\n60000\n0\n",
    );
}

#[test]
fn hosted_checks_fail_closed() {
    let temp = Temp::new();
    let exe = temp.binary();
    fs::write(&exe, "original").unwrap();
    for (code, message) in [
        ("(funcall (lambda ((a bool)) bool a) 0)", "expected bool"),
        ("(lambda () str 42)", "expected str"),
        ("(funcall (lambda () i64 0) 1)", "wrong arity"),
        ("(funcall 7)", "requires a closure"),
        (
            "(defun f () (fn (i64) str) (lambda ((x str)) str x))",
            "expected (fn",
        ),
        ("(node 1)", "expected str"),
        ("(gc) (defthm bad () false)", "E_PROOF"),
        (
            "(defun f () i64 (requires (= (gc-live) 1)) 1)",
            "invalid contract operator",
        ),
    ] {
        failure(run(&["build", "-", "-o", &exe], code), message);
        assert_eq!(fs::read_to_string(&exe).unwrap(), "original");
    }
    failure(
        run(&["build", "--verified", "-", "-o", &exe], "(gc-live)"),
        "E_UNSUPPORTED",
    );
    success(run(&["verify", "-"], "(lambda () bool true)"));
    failure(
        run(&["verify", "-"], "(lambda ((x i64)) i64 (/ 10 x))"),
        "E_PROOF",
    );
    failure(run(&["run", "-"], r#"(at (node "x") -1)"#), "node index");
    failure(run(&["run", "-"], "(slice \"a\" -1 0)"), "invalid slice");
    failure(
        run(
            &["run", "--hosted", "-"],
            "(defun f () i64 (ensures false) 1) (f)",
        ),
        "ensures failed",
    );
}

#[test]
fn hosted_common_lisp_forms_and_arguments() {
    for (source, want) in [
        (include_str!("../examples/macros.lisp"), "once\n42\n"),
        (include_str!("../examples/fold.lisp"), "3628800\n"),
        (
            include_str!("../examples/lists.lisp"),
            "(2 3 5 7 11)\n(11 7 5 3 2)\n",
        ),
        (include_str!("../examples/script.lisp"), "3\n2\n1\nGo!\n"),
        (include_str!("../bench/mix.lisp"), "6442926247013990\n"),
    ] {
        let args = if source.contains("checksum") {
            vec!["3000000"]
        } else {
            vec![]
        };
        let out = success(run(
            &[&["run", "--hosted", "-"][..], &args].concat(),
            source,
        ));
        assert_eq!(out, want);
    }
}

#[test]
fn verified_higher_order_builds_are_gated_and_parallel_safe() {
    let tmp = Temp::new();
    let exe = tmp.binary();
    let src = "
      (defun factory ((base i64)) (fn (i64) i64)
        (lambda ((n i64)) i64
          (fold (i 0 n) (sum 7) (+ sum (+ base i)))))
      (print (funcall (factory 2) 1000000))";
    let generated = success(run(&["emit-c", "--jobs", "4", "-"], src));
    assert!(generated.contains("dispatch(reduce"));
    success(run(
        &["build", "--verified", "--jobs", "4", "-", "-o", &exe],
        src,
    ));
    assert_eq!(
        success(Command::new(&exe).output().unwrap()),
        "500001500007\n"
    );
    let before = fs::read(&exe).unwrap();
    let bad = include_str!("../examples/rejected/callback.lisp");
    failure(run(&["build", "-", "-o", &exe], bad), "E_PROOF");
    assert_eq!(fs::read(&exe).unwrap(), before);
    let bad_run = run(&["run", "-"], &format!("(print 99) {bad}"));
    assert!(bad_run.stdout.is_empty());
    failure(bad_run, "E_PROOF");
    for step in [
        "(+ a a)",
        "(+ a (/ 1 i))",
        "(+ a (funcall f i))",
        "(+ a (progn (print i) i))",
        "(let ((a i)) (+ a 1))",
    ] {
        let input = format!("(let ((f (lambda ((i i64)) i64 i))) (fold (i 1 20) (a 0) {step}))");
        let c = success(run(&["emit-c", "--jobs", "4", "-"], &input));
        assert!(!c.contains("dispatch(reduce"), "{step}");
    }
}

#[test]
fn verification_rejects_inconclusive_solver_and_preserves_program() {
    use std::os::unix::fs::PermissionsExt;
    let tmp = Temp::new();
    let solver = tmp.0.join("z3");
    fs::write(&solver, "#!/bin/sh\nprintf 'unknown\\n'\n").unwrap();
    fs::set_permissions(&solver, fs::Permissions::from_mode(0o700)).unwrap();
    fs::write(tmp.binary(), "prior").unwrap();
    let out = Command::new(CLI)
        .env("PATH", &tmp.0)
        .args([
            "build",
            "--verified",
            "examples/higher-order.lisp",
            "-o",
            &tmp.binary(),
        ])
        .output()
        .unwrap();
    failure(out, "E_SOLVER");
    assert_eq!(fs::read(tmp.binary()).unwrap(), b"prior");
}

#[test]
fn sequential_translation_checker_rejects_corruption() {
    let tmp = Temp::new();
    let validate = tmp.binary();
    success(run(
        &[
            "build",
            "--hosted",
            "proof/translation.lisp",
            "-o",
            &validate,
        ],
        "",
    ));
    let src = "compiler/lispect.lisp";
    let target = tmp.0.join("actual.c");
    let generated = success(
        Command::new(concat!(env!("OUT_DIR"), "/lispectc"))
            .args(["emit-c", src])
            .output()
            .unwrap(),
    );
    assert_eq!(generated, include_str!("../bootstrap/seed.c"));
    let verify = || {
        Command::new(&validate)
            .arg(src)
            .arg(&target)
            .output()
            .unwrap()
    };
    fs::write(&target, &generated).unwrap();
    assert!(success(verify()).contains("translation checked"));
    for (from, to) in [
        ("p_cat(a[1],a[2])", "p_cat(a[2],a[1])"),
        ("p_push(", "p_set("),
        ("if(!", "if("),
        ("p_z3(", "p_read("),
        ("p_build(", "p_run("),
        ("=closure(lambda", "=closure(wrong"),
        ("++", "--"),
        ("{V *s=enter(1);", "{V *s=enter(0);"),
        ("{V s[", "{V s[9"),
        ("return leave(s,s[0]);", "return leave(s,s[1]);"),
    ] {
        let changed = generated.replacen(from, to, 1);
        assert_ne!(changed, generated, "mutation missing {from}");
        fs::write(&target, changed).unwrap();
        failure(verify(), "E_TRANSLATION");
    }
    fs::write(&target, format!("{generated}p_print(a[0]);\n")).unwrap();
    failure(verify(), "E_TRANSLATION");
}

#[test]
fn verified_effects_execute_only_after_the_proof() {
    for (src, expected) in [
        (include_str!("../examples/graphs.lisp"), ""),
        (include_str!("../examples/while.lisp"), "42\n"),
        (
            include_str!("../examples/compiler-io.lisp"),
            "return result;\n",
        ),
    ] {
        assert_eq!(success(run(&["run", "--verified", "-"], src)), expected);
    }
    let tmp = Temp::new();
    let path = tmp.binary();
    fs::write(&path, b"earlier").unwrap();
    let bad = r#"(write "too early") (let ((x (node ""))) (at x 0))"#;
    let out = run(&["run", "--verified", "-"], bad);
    assert!(out.stdout.is_empty());
    failure(out, "E_PROOF");
    failure(
        run(&["build", "--verified", "-", "-o", &path], bad),
        "E_PROOF",
    );
    assert_eq!(fs::read(path).unwrap(), b"earlier");
}

#[test]
fn parent_output_precedes_child_when_stdout_is_a_pipe() {
    let src = r##"(write "parent>")
        (native-run "#include <stdio.h>\nint main(void){puts(\"child\");return 0;}" 0)
        (print "end")"##;
    compare(src, &[], "parent>child\nend\n");
}

#[test]
fn validator_checks_workers_contracts_and_arbitrary_closures() {
    let tmp = Temp::new();
    let tool = tmp.binary();
    success(run(
        &["build", "--hosted", "proof/translation.lisp", "-o", &tool],
        "",
    ));
    let src = tmp.0.join("input.lisp");
    let dst = tmp.0.join("output.c");
    let validate = || {
        Command::new(&tool)
            .arg(&src)
            .arg(&dst)
            .arg("4")
            .output()
            .unwrap()
    };
    let program = r#"
      (defmacro within (v) `(let ((#:t ,v)) (+ #:t 3)))
      (defun add ((x i64) (y i64)) i64
        (ensures (= result (+ x y))) (+ x y))
      (defun use ((op (fn (i64 i64) i64))) i64 (funcall op 20 22))
      (print (use (function add)))
      (print (use (lambda ((x i64) (y i64)) i64 (+ x y))))
      (print (within (car '(1 2))))
      (print (let ((n 3)) (fold (i -4 1000000) (a 7) (logxor a (+ n i)))))
    "#;
    fs::write(&src, program).unwrap();
    // The standalone checker validates the include-bearing source, before
    // the optional Rust host substitutes its bundled runtime header.
    let c = success(
        Command::new(concat!(env!("OUT_DIR"), "/lispectc"))
            .args(["emit-c", "--jobs", "4"])
            .arg(&src)
            .output()
            .unwrap(),
    );
    fs::write(&dst, &c).unwrap();
    assert!(success(validate()).contains("1 workers"));
    for (before, after) in [
        ("V sum=num(0)", "V sum=num(1)"),
        ("start+=stride", "start+=stride+1"),
        ("p_xor(", "p_add("),
        ("if(!", "if("),
        ("p_car(", "p_cdr("),
        ("task->env[0]", "task->env[1]"),
        ("Task tasks[4]", "Task tasks[3]"),
        (".o->code(", ".o->items("),
    ] {
        let changed = c.replacen(before, after, 1);
        assert_ne!(changed, c, "missing mutation {before}");
        fs::write(&dst, changed).unwrap();
        failure(validate(), "E_TRANSLATION");
    }
}

#[test]
fn defective_emitter_cannot_publish_its_output() {
    // Preserve the validator and change only the producer's add template.
    let tmp = Temp::new();
    let compiler = tmp.binary();
    let original = include_str!("../compiler/lispect.lisp");
    let mutant = original.replacen(
        r#"(if mul "p_mul(" "p_add(")"#,
        r#"(if mul "p_mul(" "p_sub(")"#,
        1,
    );
    assert_ne!(mutant, original);
    success(run(&["build", "--hosted", "-", "-o", &compiler], &mutant));
    let src = tmp.0.join("input.lisp");
    let out = tmp.0.join("output");
    fs::write(&src, "(print (+ 3 5))").unwrap();
    fs::write(&out, b"prior").unwrap();
    failure(
        Command::new(compiler)
            .arg("build")
            .arg(src)
            .arg("-o")
            .arg(&out)
            .output()
            .unwrap(),
        "E_TRANSLATION",
    );
    assert_eq!(fs::read(out).unwrap(), b"prior");
}

#[test]
fn runtime_and_rule_mutations_do_not_pass() {
    let tmp = Temp::new();
    let proof = tmp.binary();
    success(run(
        &["build", "--hosted", "proof/semantics.lisp", "-o", &proof],
        "",
    ));
    let header = tmp.0.join("runtime.h");
    let original = include_str!("../compiler/lispect.h");
    let check = || Command::new(&proof).arg(&header).output().unwrap();
    fs::write(&header, original).unwrap();
    assert!(success(check()).contains("runtime interface checks passed"));
    for (from, to, msg) in [
        ("(uint64_t)a.n + b.n", "(uint64_t)a.n - b.n", "runtime/add"),
        ("shade(o->label);", "shade(num(0));", "assertion failed"),
        (
            "    publish_stdout();\n    pid_t pid = fork();",
            "    pid_t pid = fork();",
            "assertion failed",
        ),
    ] {
        let changed = original.replacen(from, to, 1);
        assert_ne!(changed, original);
        fs::write(&header, changed).unwrap();
        failure(check(), msg);
    }
    let source = include_str!("../proof/semantics.lisp");
    for (from, to, msg) in [
        ("(or (marked i) (edge x i))", "(marked i)", "gc/scan"),
        (
            "(ite (= i count) hi",
            "(ite (= i count) (+ hi 1)",
            "partition/positive",
        ),
        (
            "(+ sent buf len) 0 status",
            "(+ sent len) 0 status",
            "unbounded/control",
        ),
    ] {
        let changed = source.replacen(from, to, 1);
        assert_ne!(changed, source);
        failure(
            run(&["run", "--hosted", "-", "compiler/lispect.h"], &changed),
            msg,
        );
    }
}

#[test]
fn translation_handles_contextual_else_and_noncanonical_integers() {
    let source = "(defun use ((else bool)) i64 (cond (else 1) (else 2)))
                  (print (use false)) (print -09223372036854775808)";
    assert_eq!(
        success(run(&["run", "--hosted", "-"], source)),
        "2\n-9223372036854775808\n"
    );
}

#[test]
fn metal_proofs_cover_both_launch_paths_and_the_column_model() {
    for file in ["bench/solid/voxel.lisp", "bench/solid/column.lisp"] {
        let summary = success(run(&["--json", "verify", file], ""));
        assert!(summary.contains("\"kernels\":1,\"backend\":\"metal\""));
        let msl = success(run(&["emit-metal", file], ""));
        assert!(msl.contains("simd_sum(contribution)"));
        assert!(!msl.contains("if(tid<uint(count))"));
        assert_eq!(
            msl,
            success(
                Command::new(concat!(env!("OUT_DIR"), "/lispectc"))
                    .args(["emit-metal", file])
                    .output()
                    .unwrap()
            )
        );
    }
    let tail = success(run(&["emit-metal", "examples/tail.metal.lisp"], ""));
    assert!(tail.contains("if(tid<uint(count))"));
    assert!(tail.contains("if(!lane && tid<uint(count))"));
    let proof = success(run(&["run", "proof/metal.lisp"], ""));
    assert_eq!(
        proof
            .lines()
            .filter(|line| line.starts_with("proved "))
            .count(),
        7
    );
}

#[test]
fn metal_types_and_safe_index_permutations() {
    let msl = success(run(&["emit-metal", "examples/transform.metal.lisp"], ""));
    assert!(msl.contains("device const float3x3* in1"));
    assert!(msl.contains("device float3 *out"));
    let reverse = "(defkernel reverse ((n i32 1 4096) (a (buffer i32))) (map i32)
          (grid n) (load a (- (- count 1) gid)))";
    success(run(&["verify", "-"], reverse));
    let normal = "(defkernel normal ((n i32 1 100) (a (buffer float3))) (map float)
          (grid n) (let* ((v (load a gid)) (w (float3 1.0 2.0 3.5)))
                      (dot (cross w v) v)))";
    let msl = success(run(&["emit-metal", "-"], normal));
    assert!(msl.contains("cross(") && msl.contains("dot("));
    let matrices = "(defkernel normal ((n i32 1 100) (a (buffer float4x4))) (map float4)
          (grid n) (lane (transpose (load a gid)) 2))";
    assert!(success(run(&["emit-metal", "-"], matrices)).contains("transpose("));
}

#[test]
fn metal_integer_lanes_bounded_minimum_and_wide_sum() {
    let kernel = "(defkernel nearest ((n i32 1 4096) (points (buffer int2)))
        (map i32) (grid n) (ensures (>= result 0))
        (min-over (i n) (logand (lane (load points i) 1) 32767)))";
    let msl = success(run(&["emit-metal", "-"], kernel));
    assert!(msl.contains("device const int2* in0") && msl.contains("for(int v"));
    for (from, to, reason) in [
        ("(i n)", "(i 0)", "E_PROOF"),
        ("(i n)", "(i 4097)", "E_PROOF"),
        ("points i", "points (+ i 1)", "buffer index"),
        ("points i) 1", "points i) 2", "component out of range"),
        ("(>= result 0)", "(= result 0)", "postcondition failed"),
        ("(i n)", "(i (min-over (j 1) 1))", "nested min-over"),
    ] {
        failure(run(&["verify", "-"], &kernel.replace(from, to)), reason);
    }
    let sum = "(defkernel rgba ((p (buffer int4))) (sum i32) (grid 1)
               (logand (lane (load p gid) 3) 4194303))";
    assert!(success(run(&["emit-metal", "-"], sum)).contains("device const int4*"));
    failure(
        run(&["verify", "-"], &sum.replace("4194303", "4194304")),
        "sum contribution",
    );
}

#[test]
fn metal_rejects_bad_addresses_races_overflow_and_unproved_claims() {
    let dir = Temp::new();
    let exe = dir.binary();
    fs::write(&exe, b"old").unwrap();
    for (expr, reason) in [
        ("(load data (+ gid 1))", "buffer index out of range"),
        ("(load data -1)", "buffer index out of range"),
        ("(load data (load data gid))", "buffer index out of range"),
        ("(store data gid 1)", "E_TYPE"),
        ("(+ (load data gid) 1)", "overflow"),
        ("(shl gid 32)", "unsafe shift"),
        ("(isqrt (- gid 1))", "isqrt domain"),
        ("(ensures (= result 0)) gid", "postcondition failed"),
        ("(lane (float2 1.0 0.0) 2)", "component out of range"),
    ] {
        let source = format!(
            "(defkernel test ((n i32 1 4096) (data (buffer i32))) (map i32) (grid n) {expr})"
        );
        failure(run(&["emit-metal", "-"], &source), reason);
        failure(run(&["build", "-", "-o", &exe], &source), reason);
        assert_eq!(fs::read(&exe).unwrap(), b"old");
    }
    for (src, reason) in [
        (
            "(defkernel test () (sum i32) (grid 1) -1)",
            "sum contribution",
        ),
        (
            "(defkernel test ((x i32 0 10)) (map i32) (grid x) 1)",
            "grid must be",
        ),
        (
            "(defkernel test ((x i32 3 2)) (map i32) (grid x) 1)",
            "E_PROOF",
        ),
        (
            "(defkernel test ((x (buffer float3x3)) (y (buffer float2)))
           (map float3) (grid 1) (* (load x 0) (load y 0)))",
            "E_TYPE",
        ),
        (
            "(defkernel test () (map float3) (grid 1) (float3 1.0 0.5 1))",
            "E_TYPE",
        ),
        (
            "(defkernel test () (map i32) (grid 1) (arg-int 0))",
            "E_TYPE",
        ),
    ] {
        failure(run(&["verify", "-"], src), reason);
    }
}

#[cfg(target_os = "macos")]
#[test]
fn native_metal_host_checks_arguments_before_opening_a_device() {
    let dir = Temp::new();
    let exe = dir.binary();
    success(run(
        &["build", "--verified", "bench/solid/voxel.lisp", "-o", &exe],
        "",
    ));
    failure(
        Command::new(&exe)
            .args(["10", "224", "56"])
            .output()
            .unwrap(),
        "outside verified range",
    );
    success(run(
        &["build", "examples/transform.metal.lisp", "-o", &exe],
        "",
    ));
    failure(
        Command::new(&exe)
            .args(["2", "Cargo.toml", "Cargo.toml"])
            .output()
            .unwrap(),
        "expects 24 bytes",
    );
}

#[test]
fn inferred_intervals_are_proved_and_can_be_replayed() {
    for src in [
        include_str!("../bench/solid/volume.lisp"),
        include_str!("../examples/ring.lisp"),
    ] {
        let script = success(run(&["emit-proof", "-"], src));
        assert!(script.contains("source shifts, masks"));
        let mut p = Command::new("z3")
            .arg("-in")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        p.stdin
            .take()
            .unwrap()
            .write_all(script.as_bytes())
            .unwrap();
        assert_eq!(
            success(p.wait_with_output().unwrap()),
            "sat\nunsat\n".repeat(9)
        );
        let kernel = success(run(&["emit-kernel", "-"], src));
        assert!(kernel.contains("(isqrt "));
        assert_eq!(
            success(run(&["emit-metal", "-"], src)),
            success(run(&["emit-metal", "-"], &kernel))
        );
        let opt = success(run(&["optimize", "-"], src));
        assert!(opt.contains("(root20 "));
        assert!(success(run(&["emit-c", "-"], src)).contains("w_root20("));
        assert!(
            !success(run(&["emit-c", "--no-interval", "-"], src)).contains("static void *reduce1(")
        );
    }
}

#[test]
fn interval_guards_and_fallback_match_untransformed_programs() {
    let dir = Temp::new();
    let baseline = dir.0.join("original");
    let fast = dir.binary();
    let volume = include_str!("../bench/solid/volume.lisp");
    let other = volume
        .replace("volume", "tunnel")
        .replace("bits", "temp0")
        .replace("occupied", "n")
        .replace("radius", "sideparam")
        .replace("(+ x 3)", "(- x 14)")
        .replace("(- y 5)", "(+ y 7)")
        .replace("(+ z 7)", "(- z 9)")
        .replace("(* 3 temp0)", "(* temp0 3)");
    for src in [volume, &other, include_str!("../examples/ring.lisp")] {
        success(run(&["build", "--jobs", "4", "-", "-o", &fast], src));
        success(run(
            &[
                "build",
                "--no-interval",
                "-",
                "-o",
                baseline.to_str().unwrap(),
            ],
            src,
        ));
        for args in [
            ["1", "0", "0"],
            ["3", "2", "4"],
            ["6", "28", "7"],
            ["6", "256", "0"],
            ["7", "-60", "-10"],
            ["5", "1024", "10"],
            ["0", "7", "1"],
            ["4", "9223372036854775807", "1"],
        ] {
            assert_eq!(
                success(Command::new(&fast).args(args).output().unwrap()),
                success(Command::new(&baseline).args(args).output().unwrap()),
                "{args:?}"
            );
        }
    }
    success(run(&["build", "-", "-o", &fast], volume));
    assert_eq!(
        success(
            Command::new(fast)
                .args(["9", "224", "56"])
                .output()
                .unwrap()
        ),
        "36046920\n"
    );
}

#[test]
fn interval_projection_handles_other_shapes_and_refuses_bad_candidates() {
    let stripe = "(defun stripe ((n i64) (width i64)) i64
        (fold (p 0 (shl 1 (+ n n))) (total 0)
          (let* ((y (shr p n)) (offset (- y width)))
            (+ total (if (< (* offset offset) 16) 1 0)))))
        (print (stripe 5 10))";
    assert!(success(run(&["optimize", "-"], stripe)).contains("root20"));
    assert_eq!(success(run(&["run", "-"], stripe)), "224\n");
    failure(run(&["emit-metal", "-"], stripe), "E_UNSUPPORTED");
    for bad in [
        stripe.replace("(* offset offset)", "(* offset y)"),
        stripe.replace("(- y width)", "(- y 2147483647)"),
        stripe.replace("(- y width)", "(progn (print p) (- y width))"),
        stripe.replace("(total 0)", "(total 5)"),
        stripe.replace("(+ total", "(- total"),
        stripe.replace("(shr p n)", "(shr p 3)"),
        stripe.replace("16) 1 0", "16) 0 1"),
        stripe.replace("(- y width)", "(- y total)"),
    ] {
        failure(run(&["optimize", "-"], &bad), "E_UNSUPPORTED");
        assert_eq!(
            success(run(&["emit-c", "-"], &bad)),
            success(run(&["emit-c", "--no-interval", "-"], &bad))
        );
    }
}

#[test]
fn interval_solver_failure_keeps_original_and_blocks_explicit_exports() {
    let cli = concat!(env!("OUT_DIR"), "/lispectc");
    let src = "bench/solid/volume.lisp";
    let tmp = Temp::new();
    let call = |op: &str| {
        Command::new(cli)
            .args([op, src])
            .env("PATH", &tmp.0)
            .output()
            .unwrap()
    };
    let baseline = success(
        Command::new(cli)
            .args(["emit-c", "--no-interval", src])
            .output()
            .unwrap(),
    );
    assert_eq!(success(call("emit-c")), baseline);
    failure(call("emit-metal-host"), "E_PROOF");
    use std::os::unix::fs::PermissionsExt;
    let solver = tmp.0.join("z3");
    fs::write(&solver, "#!/bin/sh\nprintf 'sat\\nunknown\\n'\n").unwrap();
    fs::set_permissions(solver, fs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(success(call("emit-c")), baseline);
    failure(call("optimize"), "E_PROOF");
}

#[test]
fn a_wrong_interval_formula_is_rejected_even_if_it_typechecks() {
    let source = include_str!("../compiler/lispect.lisp");
    let bad = source.replacen("(iv-minus full removed)", "(iv-plus full removed)", 1);
    assert_ne!(source, bad);
    let tmp = Temp::new();
    success(run(&["build", "--hosted", "-", "-o", &tmp.binary()], &bad));
    let invoke = |op: &str| {
        Command::new(tmp.binary())
            .args([op, "bench/solid/volume.lisp"])
            .output()
            .unwrap()
    };
    failure(invoke("optimize"), "E_PROOF");
    assert!(!success(invoke("emit-c")).contains("w_root20("));
}

#[test]
fn shared_leaves_have_checked_stack_frames_and_python_abi() {
    let source = "(defun add-one ((x i64)) i64 (requires (>= x 0)) (+ x 1))
                  (defun mix ((x i64) (y i64)) i64 (+ x y))
                  (defun negative ((x i64)) bool (< x 0))";
    let layout = "(sum mix (u32 2 1) (u16 1 0)) (any negative (i64 1 0)) (sum add-one (i64 1 0))";
    let tmp = Temp::new();
    let src = tmp.0.join("functions.lisp");
    fs::write(&src, source).unwrap();
    for cli in [CLI, concat!(env!("OUT_DIR"), "/lispectc")] {
        let lib = tmp.binary();
        success(
            Command::new(cli)
                .args(["build", "--shared", "--jobs", "3", "--batch", layout])
                .arg(&src)
                .args(["-o", &lib])
                .output()
                .unwrap(),
        );
        success(
            Command::new("python3")
                .args(["tests/shared.py", &lib])
                .output()
                .unwrap(),
        );
    }
    let code = success(run(&["emit-c", "--hosted", "-"], source));
    assert!(code.contains("static V f0(V self,V *a){V s["));
    let managed = "(defun graph ((x node)) i64 (size x))";
    assert!(success(run(&["emit-c", "--hosted", "-"], managed))
        .contains("static V f0(V self,V *a){V *s=enter("));
    let exe = tmp.binary();
    fs::write(&exe, "prior").unwrap();
    for (bad, message) in [
        (managed, "bounded numeric leaf"),
        (
            "(defun alloc () i64 (progn (gc) 0))",
            "bounded numeric leaf",
        ),
        ("(defun div ((x i64)) i64 (/ 1 x))", "bounded numeric leaf"),
        ("(defun f () i64 0) (print 1)", "scripts cannot be exported"),
        ("(defun f () i64 (ensures (= result 1)) 0)", "E_PROOF"),
        (
            "(defun a-b () i64 0) (defun a_b () i64 0)",
            "duplicate export",
        ),
    ] {
        failure(run(&["build", "--shared", "-", "-o", &exe], bad), message);
        assert_eq!(fs::read(&exe).unwrap(), b"prior");
    }
    failure(
        run(
            &[
                "emit-c",
                "--shared",
                "--batch",
                "(sum mix (u32 2 0 2))",
                "-",
            ],
            source,
        ),
        "out of range",
    );
}
