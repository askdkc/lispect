"""Compare native Lispect executables with Go in an unrelated working directory."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
cli = Path(sys.argv[1]).resolve()
go = shutil.which("go") or root / "target/go/bin/go"
env = dict(os.environ, GOCACHE=str(root / "target/go-cache"), GOTOOLCHAIN="local",
           GO111MODULE="off", GOWORK="off", GOENV="off", GOFLAGS="")

with tempfile.TemporaryDirectory(prefix="Go test ") as tmp:
    work = Path(tmp)
    source = work / "hello.go"
    exe = work / "hello"
    command = [cli, "compile", "hello.go", "-o", "hello"]

    def compare(program, *args):
        source.write_text("package main\n" + program)
        subprocess.run(command, cwd=work, env=env, check=True)
        subprocess.run([go, "build", "-o", "reference", "hello.go"], cwd=work, env=env, check=True)
        def run(binary):
            result = subprocess.run([work / binary, *args], capture_output=True, check=True)
            return result.stdout, result.stderr
        assert run("hello") == run("reference")

    compare('import "fmt"\nfunc main() { fmt.Println("Hello, world!") }')
    assert subprocess.check_output([exe]) == b"Hello, world!\n"
    compare(r'''
import ( f "fmt"; "os" )
func twice(x int) int { return x * 2 }
func done() { println("done") }
func main() {
    const prefix = "Hello, "
    who := os.Args[1]
    var WHO = prefix + who
    f.Println(WHO, twice(21), len(os.Args), len(who), who == "世界")
    f.Print(1, 2, "!", 3, "\n")
    f.Printf("%s %d%% %t %v\n", who, 100, false, 42)
    done()
}
''', "世界")
    before = exe.read_bytes()
    for body, diagnostic in [
        ("println(", b"expected"),
        ('println("x" + 1)', b"mismatched types"),
        ("for {}", b"unsupported Go statement"),
        (r'println("a\x00b")', b"NUL"),
    ]:
        source.write_text("package main\nfunc main() {" + body + "}\n")
        result = subprocess.run(command, cwd=work, env=env, capture_output=True)
        assert result.returncode and diagnostic in result.stderr, result
        assert exe.read_bytes() == before
    result = subprocess.run([*command[:-1], source], cwd=work, env=env, capture_output=True)
    assert result.returncode and b"invalid executable output" in result.stderr, result
    assert not list(work.glob(".lispect-go-*"))
print("Go reference output, argument handling, type errors and failed rebuilds passed")
