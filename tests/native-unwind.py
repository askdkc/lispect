"""Check the saved registers through Darwin's real compact unwinder."""
from pathlib import Path
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory


def unwind_frames():
    functions = ['declare i64 @inspect()']
    for count in (1, 3, 5, 7, 9):
        for pairs in range(5):
            # Keep all loaded vectors live until their respective stores. The
            # first 13 fit the volatile bank. Every two more need one D pair.
            lines = [f'define i64 @frame_{count}_{pairs}(ptr %p, ptr %dst) {{', 'entry:']
            for i in range(count):
                lines.append(f'  %a{i} = load volatile i64, ptr %p, align 8')
            for i in range(13 + 2*pairs):
                lines.append(f'  %b{i} = getelementptr i8, ptr %p, i64 {16*i}')
                lines.append(f'  %v{i} = load <16 x i8>, ptr %b{i}, align 1')
            for i in range(13 + 2*pairs):
                lines.append(f'  %q{i} = getelementptr i8, ptr %dst, i64 {16*i}')
                lines.append(f'  store <16 x i8> %v{i}, ptr %q{i}, align 1')
            # Keep integers across a call, with multiple uses in another block.
            lines += ['  br label %call', 'call:', '  %r0 = call i64 @inspect()', '  br label %sum', 'sum:']
            for i in range(count*7):
                lines.append(f'  %r{i+1} = add i64 %r{i}, %a{i%count}')
            lines += [f'  ret i64 %r{count*7}', '}']
            functions.extend(lines)
    return '\n'.join(functions) + '\n'


def main():
    harness = runpy.run_path(str(Path(__file__).with_name("native-neon.py")))
    with TemporaryDirectory(prefix="lispect-unwind-") as tmp:
        folder = Path(tmp)
        obj, exe = folder / "frames.o", folder / "check"
        result = harness["assemble"](unwind_frames(), obj)
        assert result.returncode == 0, result.stderr
        # Exercise every combination of X pairs and D pairs.
        asm = subprocess.check_output(["otool", "-tv", obj], text=True)
        for i, count in enumerate((1, 3, 5, 7, 9)):
            for pairs in range(5):
                body = asm.split(f"_frame_{count}_{pairs}:\n", 1)[1].split("\n_", 1)[0]
                assert body.count("stp\tx") == i + 2
                assert body.count("stp\td") == pairs
        subprocess.run(["clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-Werror",
                        Path(__file__).with_suffix(".cpp"), obj, "-o", exe], check=True)
        subprocess.run([exe], check=True, timeout=10)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("expected lispect-unit")
    main()
