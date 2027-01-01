#!/bin/sh
# Run against a local, unpacked release. Keep the source tree and installed
# Groonga untouched. All output goes into a disposable build directory.
set -eu
cd "$(dirname "$0")/.."
src=${GROONGA_SOURCE:?set GROONGA_SOURCE to the absolute path of Groonga 16.1.8}
case "$src" in /*) ;; *) echo 'GROONGA_SOURCE must be absolute' >&2; exit 2 ;; esac
test "$(cat "$src/base_version")" = 16.1.8
report=${LISPECT_GROONGA_REPORT:-}
pair=${LISPECT_GROONGA_PAIR:-0}
before=${LISPECT_GROONGA_BEFORE:-}
reuse=${LISPECT_GROONGA_REUSE:-}
case "$pair" in 0|1) ;; *) echo 'Expected LISPECT_GROONGA_PAIR=0 or 1' >&2; exit 2 ;; esac
if test -n "$report$before" || test "$pair" = 1; then
  : "${GROONGA_BENCH_DATA:?search comparisons require a local corpus}"
fi
if test -n "${GROONGA_BENCH_DATA:-}"; then
  test -r "$GROONGA_BENCH_DATA/corpus.json"
fi
if test -n "$report"; then
  test -d "$(dirname "$report")" && test ! -e "$report" && test ! -L "$report" || {
    echo 'LISPECT_GROONGA_REPORT must be a new file in an existing directory' >&2; exit 2
  }
fi
if test -n "$before"; then
  test "$pair" = 0 || { echo 'Choose a pair or a previous checkout' >&2; exit 2; }
  test -n "$report" || { echo 'A/B requires LISPECT_GROONGA_REPORT' >&2; exit 2; }
  before=$(cd "$before" && pwd -P)
  test "$before" != "$(pwd -P)"
  test -x "$before/tools/lispect-cc" && test -x "$before/target/arm64/lispect-unit" || {
    echo 'Expected a separate checkout with its launcher and lispect-unit' >&2; exit 2
  }
fi
if test "${GROONGA_PROFILE:-0}" = 1; then
  test "$pair" = 0 && test -z "$before$reuse" || { echo 'PGO uses its own comparison set' >&2; exit 2; }
fi
measure() {
  if test -n "$report"; then set -- "$@" --report "$report"; fi
  python3 -B bench/native/groonga-search.py "$GROONGA_BENCH_DATA" "$d/reference" "$@"
}
if test -n "$reuse"; then
  # Never install a cleanup trap on a user-provided directory. Only the
  # temporary databases created by the benchmark runner are disposable.
  d=$(cd "$reuse" && pwd -P)
  test -n "$report" || { echo 'Reusing built trees requires a report' >&2; exit 2; }
else
  make -s target/arm64/lispect-unit >&2
  python3 -B tests/groonga-frontend.py "$src" >&2
  d=$(mktemp -d "${TMPDIR:-/tmp}/lispect-groonga.XXXXXXXX")
  d=$(cd "$d" && pwd -P)
  trap '/bin/rm -rf -- "$d"' EXIT
  trap 'exit 1' HUP INT TERM
fi
export CMAKE_POLICY_VERSION_MINIMUM=3.5
if test -z "$reuse"; then
cat >"$d/wal.cmake" <<'CMAKE'
# Keep the conditional name construction intact for the checked frontend.
if(CMAKE_CURRENT_SOURCE_DIR STREQUAL CMAKE_SOURCE_DIR)
  cmake_language(DEFER CALL set_property SOURCE "${CMAKE_SOURCE_DIR}/lib/db_wal_recover.cpp"
                 DIRECTORY "${CMAKE_SOURCE_DIR}/lib" APPEND PROPERTY COMPILE_OPTIONS -O0)
endif()
CMAKE
fi
export PKG_CONFIG_PATH=/opt/homebrew/opt/onigmo/lib/pkgconfig:/opt/homebrew/lib/pkgconfig
build_groonga() {
  build=$1
  shift
  if test -n "$reuse"; then
    test -x "$build/src/groonga"
    test -f "$build/lib/libgroonga.dylib"
    grep -Fxq "CMAKE_HOME_DIRECTORY:INTERNAL=$src" "$build/CMakeCache.txt"
    return
  fi
  cmake -G Ninja -S "$src" -B "$build" -DCMAKE_BUILD_TYPE=Release \
 -DCMAKE_INSTALL_PREFIX="$d/groonga-prefix" -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
 -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
 -DGRN_WITH_BFLOAT16=no -DGRN_WITH_SIMDJSON=no -DFETCHCONTENT_FULLY_DISCONNECTED=ON -DGRN_WITH_BASE64=no -DGRN_WITH_BUNDLED_ONIGMO=OFF \
 -DGRN_WITH_CURL=no -DGRN_WITH_FAISS=no -DGRN_WITH_H3=no -DGRN_WITH_KYTEA=no \
 -DGRN_WITH_LIBEDIT=system -DGRN_WITH_LLAMA_CPP=no -DGRN_WITH_LIBSTEMMER=no \
 -DGRN_WITH_LZ4=system -DGRN_WITH_MECAB=yes -DGRN_WITH_MESSAGE_PACK=system \
 -DGRN_WITH_XSIMD=no -DGRN_WITH_XXHASH=no -DGRN_WITH_ZEROMQ=no \
 -DGRN_WITH_ZLIB=yes -DGRN_WITH_ZSTD=system -DGroongalz4_FIND_QUIETLY=ON "$@"
  ninja -C "$build" -j "${JOBS:-6}"
}

# Profile the actual checked modules. The manual is independent of the
# dictionary corpus used for timing. Train Clang separately on the same
# commands so both the normal and profile-guided baselines are visible.
profile_build() {
  variant=$1
  shift
  flags="-O3 -DNDEBUG -fprofile-generate"
  export LLVM_PROFILE_FILE="$d/build-%m.profraw"
  build_groonga "$d/$variant-train" -DCMAKE_C_FLAGS_RELEASE="$flags" \
    -DCMAKE_CXX_FLAGS_RELEASE="$flags" "$@"
  mkdir "$d/$variant-counts"
  LLVM_PROFILE_FILE="$d/$variant-counts/%m.profraw" \
    python3 -B bench/native/groonga-train.py "$src" "$d/$variant-train"
  unset LLVM_PROFILE_FILE
  xcrun llvm-profdata merge -o "$d/$variant.profdata" "$d/$variant-counts/"*.profraw
  flags="-O3 -DNDEBUG -fprofile-use=\"$d/$variant.profdata\" -flto=thin"
  build_groonga "$d/$variant" -DCMAKE_C_FLAGS_RELEASE="$flags" \
    -DCMAKE_CXX_FLAGS_RELEASE="$flags" "$@"
}
if test "${GROONGA_PROFILE:-0}" = 1; then
  : "${GROONGA_BENCH_DATA:?set GROONGA_BENCH_DATA to the local dictionary corpus}"
  {
    build_groonga "$d/reference" -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG"
    build_groonga "$d/direct" -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
      -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
      -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG"
    build_groonga "$d/llvm" -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
      -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc;--llvm" \
      -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc;--llvm" \
      -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG"
    profile_build clang-pgo
    # Use the Clang training data at the frontend boundary, before
    # import and ARM64 code generation. Do not link LLVM bitcode here.
    flags="-O3 -DNDEBUG -fprofile-use=\"$d/clang-pgo.profdata\""
    build_groonga "$d/direct-pgo" -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
      -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
      -DCMAKE_C_FLAGS_RELEASE="$flags" -DCMAKE_CXX_FLAGS_RELEASE="$flags"
    profile_build lispect-pgo -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
      -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc;--llvm" \
      -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc;--llvm"
    python3 -B tests/groonga-smoke.py "$d/direct" --optimized
    python3 -B tests/groonga-smoke.py "$d/llvm" --llvm
    python3 -B tests/groonga-smoke.py "$d/direct-pgo" --direct-pgo
    python3 -B tests/groonga-smoke.py "$d/lispect-pgo" --profiled
  } >&2
  measure "$d/lispect-pgo" \
    --llvm "$d/llvm" --profiled "$d/direct" "$d/direct-pgo" "$d/clang-pgo" --rounds 48 --load-rounds 12
  exit 0
fi
build_groonga "$d/groonga" -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
  -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
  -DCMAKE_C_FLAGS_RELEASE="-O1 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O1 -DNDEBUG"
python3 -B tests/groonga-smoke.py "$d/groonga"
if test -n "${GROONGA_BENCH_DATA:-}"; then
  build_groonga "$d/reference" -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG"
  set -- "$d/groonga" --rounds 24
  if test -n "$before"; then
    build_groonga "$d/before" -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
      -DCMAKE_C_COMPILER_LAUNCHER="$before/tools/lispect-cc" \
      -DCMAKE_CXX_COMPILER_LAUNCHER="$before/tools/lispect-cc" \
      -DCMAKE_C_FLAGS_RELEASE="-O1 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O1 -DNDEBUG"
    python3 -B tests/groonga-smoke.py "$d/before" --launcher "$before/tools/lispect-cc"
    set -- "$@" --before "$d/before" --before-launcher "$before/tools/lispect-cc"
  elif test "$pair" = 0; then
    flags="-O0 -DNDEBUG -Xclang -disable-O0-optnone -Xclang -disable-llvm-passes"
    build_groonga "$d/raw" -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
      -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
      -DCMAKE_C_FLAGS_RELEASE="$flags" -DCMAKE_CXX_FLAGS_RELEASE="$flags"
    python3 -B tests/groonga-smoke.py "$d/raw" --raw
    set -- "$@" --raw "$d/raw"
  fi
  measure "$@"
fi
