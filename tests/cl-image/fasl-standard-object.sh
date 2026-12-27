#!/bin/sh
# Check cross-process identity and circular initialization with no shared heap.
set -eu
image=$1
case "$image" in /*) ;; *) image="$PWD/$image" ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-object.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cat >model.lsp <<'EOF'
(defclass link () ((next :accessor link-next)))
(defmethod make-load-form ((obj link) &optional env)
  (make-load-form-saving-slots obj :environment env))
EOF
cat >literal.lsp <<'EOF'
(defparameter *link* #.(let ((a (make-instance 'link)) (b (make-instance 'link))) (setf (link-next a) b (link-next b) a) a))
EOF
cat >write.lsp <<'EOF'
(load "model.lsp")
(compile-file "literal.lsp" :output-file "literal.fasl")
(load "literal.fasl")
(defvar *original* *link*)
(load "literal.fasl")
(assert (not (eq *original* *link*)))
(assert (eq *link* (link-next (link-next *link*))))
t
EOF
cat >read.lsp <<'EOF'
(load "model.lsp")
(load "literal.fasl")
(assert (not (eq *link* (link-next *link*))))
(assert (eq *link* (link-next (link-next *link*))))
t
EOF
"$image" --build-root="$PWD" --require-true write.lsp
"$image" --build-root="$PWD" --require-true read.lsp
