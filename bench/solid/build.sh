#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out="$PWD/target/solid"
mkdir -p "$out"
compiler=${LISPECT:-target/selfhost/lispect}
for j in 1 4; do
    "$compiler" emit-c --no-interval --jobs "$j" bench/solid/volume.lisp > "$out/v$j.c"
    if [ "$j" = 4 ]; then grep -q 'dispatch(reduce' "$out/v$j.c"; fi
    clang -std=c11 -O3 -march=native -Icompiler -I"$out" -DSOURCE="\"v$j.c\"" -DPROGRAM_MAIN="program_main$j" -DENTRY="lispect$j" -c bench/solid/wrapper.c -o "$out/v$j.o"
    "$compiler" build --no-interval --jobs "$j" bench/solid/volume.lisp -o "$out/model$j"
    "$compiler" emit-c --jobs "$j" bench/solid/volume.lisp > "$out/auto$j.c"
    grep -q 'w_root20(' "$out/auto$j.c"
    clang -std=c11 -O3 -march=native -Icompiler -I"$out" -DSOURCE="\"auto$j.c\"" -DPROGRAM_MAIN="auto_main$j" -DENTRY="automatic$j" -c bench/solid/wrapper.c -o "$out/auto$j.o"
done
"$compiler" emit-metal-host bench/solid/volume.lisp > "$out/automatic.inc"
for name in voxel column; do
    "$compiler" emit-metal-host "bench/solid/$name.lisp" > "$out/$name.inc"
done
for name in transform tail; do
    "$compiler" emit-metal-host "examples/$name.metal.lisp" > "$out/$name.inc"
done
clang++ -Icompiler -I"$out" -std=c++17 -O3 -march=native -fobjc-arc -framework Foundation -framework Metal bench/solid/bench.mm "$out/v1.o" "$out/v4.o" "$out/auto1.o" "$out/auto4.o" -o "$out/benchmark"
