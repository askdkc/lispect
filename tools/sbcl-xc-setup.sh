#!/bin/sh
# Operate only on the private pinned clone created by bootstrap-sbcl.
# The host owns its macros and translator closures. The target sources
# and SBCL's compilation unit, warning handlers and output checks stay intact.
set -eu
tree=$1
host=$tree/make-host-2.lisp
test "$(shasum -a 256 "$host" | cut -d' ' -f1)" = d354fa8d49b333a36317127a14731db53f7a2c6ada647defa09671e750ca1c28
out=$tree/tools-for-build/lispect-xc
mkdir "$out"
cp compiler/sbcl/arm64-host-macros.cl compiler/sbcl/arm64-translators.cl \
   compiler/sbcl/arm64-keyword-cycle.cl compiler/sbcl/arm64-recursive-fold.cl "$out/"
# The remaining inline edges require the older checkpoint's type caches.
awk '/^; The definitions below use the original WITH-CACHE/ {end=1; exit}
     {print} END {if (!end) exit 1}' compiler/sbcl/arm64-ir1-inline.cl > "$out/inline.cl"
# Use the host translator, CASE and lambda-list adaptations. The saved
# image's LOOP repair needs a different set of macros and cache metadata.
awk '/^; The early compiler/ {skip=1; start++}
     /^; The aux-binding path/ {skip=0; end++}
     !skip {sub("obj/lispect/arm64-keyword-cycle.cl", "tools-for-build/lispect-xc/arm64-keyword-cycle.cl"); print}
     END {if (start != 1 || end != 1) exit 1}' compiler/sbcl/arm64-read-adapter.cl > "$out/convert.cl"
cat > "$out/setup.cl" <<'CL'
(load "tools-for-build/lispect-xc/arm64-host-macros.cl")
(load "tools-for-build/lispect-xc/inline.cl")
(load "tools-for-build/lispect-xc/arm64-translators.cl")
(load "tools-for-build/lispect-xc/convert.cl")
(in-package "COMMON-LISP-USER")
(load "tools-for-build/lispect-xc/arm64-recursive-fold.cl")
(lispect-compile-recursive-fold 'sb-c::find-initial-dfo-aux)
(lispect-compile-postorder 'sb-c::find-dfo-aux)
CL
awk '$0 == "      (load \"src/cold/compile-cold-sbcl.lisp\")" {
       print "      (load \"tools-for-build/lispect-xc/setup.cl\")"; count++
     }
     {print} END {if (count != 1) exit 1}' "$host" > "$out/host.lisp"
mv "$out/host.lisp" "$host"
