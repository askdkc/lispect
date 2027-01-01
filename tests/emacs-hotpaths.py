"""Exercise the exact bridge instructions without an installed editor."""
from pathlib import Path
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def compare_port_assembly(core, unit, env, code, folder):
    decode = runpy.run_path(str(Path(__file__).with_name("emacs-asm.py")))["text"]
    ports = ROOT / "ports"
    sources = [p.read_bytes() for p in sorted(ports.glob("*/*.s"))]
    for op, filename in (("assembly", "core.lisp"), ("posix-assembly", "posix.lisp")):
        sources.append(subprocess.check_output(
            [core, op, ports/"emacs-31.1.90"/filename], env=env))
    sources.append(code.encode())
    words = relocations = 0
    for index, source in enumerate(sources):
        direct, apple = folder/f"port{index}.o", folder/f"apple{index}.o"
        subprocess.run([unit, "--asm", "-", direct], input=source, env=env, check=True)
        subprocess.run(["clang", "-arch", "arm64", "-x", "assembler", "-c", "-", "-o", apple],
                       input=source, check=True)
        insns, refs = decode(direct)
        assert (insns, refs) == decode(apple), index
        words += len(insns)
        relocations += len(refs)
    print(f"{len(sources)} ports, {words} instructions and {relocations} relocations matched")


def main():
    core, unit = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
    env = {"PATH": "/nonexistent"}
    code = subprocess.check_output([core, "emacs-base", "-"], input="", text=True, env=env)
    begin = code.index(".private_extern _lp_gc_drain")
    end = code.index(".private_extern _lp_mem_z", begin)
    bridge = code[begin:end]
    fold = bridge[bridge.index(".private_extern _lp_fold_words"):]
    # The production loop reads one pending_signals byte at every poll.
    # Use a second, instrumented copy to inject the first pending byte at
    # each possible point. Keep the original entry for the endpoint tests.
    poll = "ldrb w12,[x0]"
    assert fold.count(poll) == 9
    instrumented = (fold.replace("_lp_fold_words", "_lp_fold_stop")
                    .replace("Lfold", "Lstop").replace(poll, poll + "\nadd x0,x0,#1"))
    with TemporaryDirectory(prefix="lispect-bridge-") as tmp:
        compare_port_assembly(core, unit, env, code, Path(tmp))
        obj = Path(tmp)/"bridge.o"
        exe = Path(tmp)/"bridge"
        subprocess.run([unit, "--asm", "-", obj], text=True, env=env, check=True,
                       input=".text\n" + bridge + "\n" + instrumented)
        subprocess.run(["clang", "-std=gnu17", "-O2", "-Wall", "-Wextra", "-Werror",
                        Path(__file__).with_suffix(".c"), obj, "-o", exe], check=True)
        subprocess.run([exe], check=True, timeout=10)


if __name__ == "__main__":
    main()
