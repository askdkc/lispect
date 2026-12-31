#!/bin/sh
# Run against a local, unpacked release. Keep the source tree and installed
# Groonga untouched. All output goes into a disposable build directory.
set -eu
cd "$(dirname "$0")/.."
src=${GROONGA_SOURCE:?set GROONGA_SOURCE to the absolute path of Groonga 16.1.8}
test "$(cat "$src/base_version")" = 16.1.8
make -s target/arm64/lispect-unit
python3 -B tests/groonga-frontend.py "$src"
d=$(mktemp -d "${TMPDIR:-/tmp}/lispect-groonga.XXXXXXXX")
trap '/bin/rm -rf -- "$d"' EXIT
trap 'exit 1' HUP INT TERM
export CMAKE_POLICY_VERSION_MINIMUM=3.5
cat >"$d/wal.cmake" <<'CMAKE'
# Keep the conditional name construction intact for the checked frontend.
if(CMAKE_CURRENT_SOURCE_DIR STREQUAL CMAKE_SOURCE_DIR)
  cmake_language(DEFER CALL set_property SOURCE "${CMAKE_SOURCE_DIR}/lib/db_wal_recover.cpp"
                 DIRECTORY "${CMAKE_SOURCE_DIR}/lib" APPEND PROPERTY COMPILE_OPTIONS -O0)
endif()
CMAKE
export PKG_CONFIG_PATH=/opt/homebrew/opt/onigmo/lib/pkgconfig:/opt/homebrew/lib/pkgconfig
build_groonga() {
  build=$1
  shift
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
build_groonga "$d/groonga" -DCMAKE_PROJECT_INCLUDE="$d/wal.cmake" \
  -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
  -DCMAKE_C_FLAGS_RELEASE="-O1 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O1 -DNDEBUG"
python3 -B tests/groonga-smoke.py "$d/groonga"
if test -n "${KOJIMARU_DATA:-}"; then
  build_groonga "$d/reference" -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG"
  flags="-O0 -DNDEBUG -Xclang -disable-O0-optnone -Xclang -disable-llvm-passes"
  build_groonga "$d/raw" -DCMAKE_C_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
    -DCMAKE_CXX_COMPILER_LAUNCHER="$PWD/tools/lispect-cc" \
    -DCMAKE_C_FLAGS_RELEASE="$flags" -DCMAKE_CXX_FLAGS_RELEASE="$flags"
  python3 -B tests/groonga-smoke.py "$d/raw" --raw
  python3 -B bench/native/groonga-kojimaru.py "$KOJIMARU_DATA" "$d/reference" "$d/groonga" --raw "$d/raw"
fi
