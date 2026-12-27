#!/bin/sh
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-xc-workers.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cat >group.cl <<'EOF'
(defpackage "SB-COLD" (:use "CL"))
(in-package "SB-COLD")
(defun start-worker (code)
  (let ((pid (posix-fork)))
    (if (zerop pid)
        (progn
          (when (handler-case (progn (posix-fork) t) (error () nil))
            (exit-subprocess 99))
          (with-open-file (out (format nil "~d.pid" (getpid)) :direction :output :if-exists :supersede)
            (format out "~d" code))
          (exit-subprocess code))
        pid)))
(let* ((a (start-worker 0)) (b (start-worker 13))
       (limit-hit (handler-case (progn (posix-fork) nil) (error () t)))
       (x (multiple-value-list (posix-wait)))
       (y (multiple-value-list (posix-wait))))
   (and (= (lispect-worker-limit) 2) limit-hit (/= a b)
        (member (list a 0) (list x y) :test #'equal)
        (member (list b (* 13 256)) (list x y) :test #'equal)
        (handler-case (progn (posix-wait) nil) (error () t))))
EOF
cat >unlink.cl <<'EOF'
(let* ((path "unlinked.out")
       (out (open path :direction :output :if-exists :supersede)))
  (write-line "buffer" out)
  (delete-file out)
  (assert (and (open-stream-p out) (not (probe-file path))))
  (with-open-file (replacement path :direction :output :if-exists :supersede)
    (write-line "replacement" replacement))
  (write-line "detached" out)
  (finish-output out)
  (close out)
  (with-open-file (in path) (string= "replacement" (read-line in))))
EOF
root=$(pwd -P)
"$image" --sbcl-source-host --build-root="$root" --xc-workers=2 \
    --retry-source=group.cl --require-true group.cl
test "$(ls -1 ./*.pid | wc -l)" -eq 2
grep -qx 0 ./*.pid
grep -qx 13 ./*.pid
"$image" --build-root="$root" --require-true unlink.cl
if "$image" --build-root="$root" --xc-workers=2 --eval=t >out 2>err; then exit 1; fi
grep -q -- '--xc-workers requires' err
echo 'XC workers passed PID, status, concurrency limit, source retry and Unix stream checks'
