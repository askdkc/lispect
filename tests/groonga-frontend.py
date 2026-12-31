"""Exercise an unmodified Groonga 16.1.8 translation unit with a reduced include surface."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).resolve()
compiler = Path("target/arm64/lispect-unit").resolve()


def declaration(header, pattern):
    match = re.search(pattern, (source / header).read_text(), re.M)
    if not match:
        raise ValueError(f"missing declaration in {header}")
    return match.group(0) + "\n"


with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp)
    # Use the release's definitions for the opaque context, ID type,
    # constants and one imported function. Do not copy any function body
    # into these headers or count this as compiling all Groonga headers.
    (d / "grn.h").write_text(
        "#include <stdbool.h>\n#include <stdint.h>\n"
        + declaration("include/groonga/groonga.h", r"^typedef struct _grn_ctx grn_ctx;")
        + declaration("include/groonga/groonga.h", r"^typedef uint32_t grn_id;")
        + declaration("include/groonga/groonga.h", r"^#define GRN_ID_NIL .*")
        + declaration("include/groonga/type.h", r"bool\s+grn_type_id_is_builtin\([^;]+\);"))
    (d / "grn_db.h").write_text(declaration("lib/grn_db.h", r"^#define GRN_N_RESERVED_TYPES .*"))
    (d / "id.c").write_bytes((source / "lib/id.c").read_bytes())
    subprocess.run([compiler, "--compile-c", d, d / "id.c", "--no-clang", "-c"],
                   env={"PATH": "/nonexistent"}, check=True)
    obj = d / "id.o"
    (d / "program").rename(obj)
    # Exercise delegation to the external function with a deterministic
    # test double. Clang builds only the caller.
    (d / "check.c").write_text("""#include "grn.h"
#include "grn_db.h"
bool grn_id_is_builtin(grn_ctx *, grn_id);
bool grn_id_is_builtin_type(grn_ctx *, grn_id);
bool grn_id_maybe_table(grn_ctx *, grn_id);
bool grn_type_id_is_builtin(grn_ctx *ctx, grn_id n) {return n == 17;}
int main(void) {
  for (unsigned i = 0; i <= 65536; ++i) {
    if (grn_id_is_builtin(0,i) != (i != GRN_ID_NIL && i < GRN_N_RESERVED_TYPES)) return 1;
    if (grn_id_is_builtin_type(0,i) != (i == 17)) return 2;
    if (grn_id_maybe_table(0,i) != (i >= GRN_N_RESERVED_TYPES)) return 3;
  }
  return 0;
}
""")
    subprocess.run(["clang", "-O2", d / "check.c", obj, "-o", d / "check"], check=True)
    subprocess.run([d / "check"], check=True, timeout=15)
print("Groonga id.c, reduced headers, Lispect source frontend, 65,537 IDs passed")
