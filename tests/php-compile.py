"""Compare native PHP translations with PHP CLI and exercise failed builds."""
from pathlib import Path
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="PHP test ") as tmp:
    work = Path(tmp)
    source = work / "hello.php"
    exe = work / "hello"
    command = [cli, "compile", source.name, "-o", exe.name]

    def compare(program, *cases):
        source.write_text(program)
        subprocess.run(command, cwd=work, check=True)
        for args in cases:
            expected = subprocess.check_output(["php", "-n", source, *args])
            actual = subprocess.check_output([exe, *args], env={"PATH": "/nonexistent"})
            assert expected == actual, (expected, actual)

    compare(r'<?php echo "Hello, world!\n";', [])
    assert subprocess.check_output([exe]) == b"Hello, world!\n"
    compare(r'''<?php
// The default is chosen at runtime.
$name = $argv[1] ?? 'world';
echo "Hello, {$name}! $argc", PHP_EOL;
print('Bytes: ' . strlen($name) . PHP_EOL);
''', [], ["世界"], ['Quotes " \\ $ and spaces'])
    compare(r'''<h1><?= "Hi $argv[1]!" ?></h1>
<?php
$n = 2;
$N = $n + 5 * 8;
$n = ($n + 1) * 3;
echo 'It\'s ', $N, " / $n \" \$ \\", PHP_EOL;
?>
''', ["Lispect"])

    before = exe.read_bytes()
    for text in [
        '<?php echo "incomplete"',
        '<?php echo $missing;',
        '<?php file_put_contents("side-effect", "ran");',
        '<?php echo "partial"; if (true) echo "more";',
    ]:
        source.write_text(text)
        result = subprocess.run(command, cwd=work, capture_output=True)
        assert result.returncode and b"hello.php:" in result.stderr, result
        assert exe.read_bytes() == before
    result = subprocess.run([*command[:-1], source], cwd=work, capture_output=True)
    assert result.returncode and b"invalid executable output" in result.stderr, result
    assert set(work.iterdir()) == {source, exe}
print("PHP reference output, runtime arguments, non-execution and failed rebuilds passed")
