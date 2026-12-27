#!/bin/sh
# Use a fresh directory for file I/O, including the SBCL reference.
set -eu
image=$1
case "$image" in /*) ;; *) image="$PWD/$image" ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-file-elements.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cat > check.cl <<'EOF'
(dolist (spec '(((signed-byte 100) -633825300114114700748351602688 0 633825300114114700748351602687) ((unsigned-byte 9) 0 255 256 511)
                ((signed-byte 17) -65536 -1 0 65535)
                ((unsigned-byte 64) 0 9223372036854775808 18446744073709551615)
                ((signed-byte 64) -9223372036854775808 -1 0 9223372036854775807)))
  (with-open-file (out "words.bin" :direction :output :element-type (first spec) :if-exists :supersede)
    (dolist (x (rest spec)) (write-byte x out)))
  (with-open-file (in "words.bin" :element-type '(unsigned-byte 8))
    (format t "~S~%" (loop for x = (read-byte in nil) while x collect x)))
  (with-open-file (in "words.bin" :element-type (first spec))
    (assert (equal (rest spec) (loop for x = (read-byte in nil) while x collect x)))))
(with-open-file (s "shared.bin" :direction :io :element-type '(unsigned-byte 16)
                              :if-exists :supersede)
  (write-byte 300 s)
  (write-byte 511 s)
  (file-position s :start)
  (assert (= 300 (read-byte s)))
  (write-byte 678 s)
  (assert (= 2 (file-position s)))
  (file-position s 1)
  (assert (= 678 (read-byte s))))
t
EOF
sbcl --noinform --disable-debugger --script check.cl > sbcl.out
"$image" --build-root="$PWD" --require-true check.cl > lispect.out
# Ignore the pretty printer's line breaks while preserving byte boundaries.
for engine in sbcl lispect; do
  tr -s '[:space:]' ' ' < "$engine.out" > "$engine.bytes"
done
cmp sbcl.bytes lispect.bytes
