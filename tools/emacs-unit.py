"""Compatibility entry point for older Lispect Emacs build scripts."""
from pathlib import Path
import runpy

_unit = runpy.run_path(str(Path(__file__).with_name("native-unit.py")))
if __name__ == "__main__":
    import sys
    _unit["translate"](*sys.argv[1:])
else:
    globals().update({k: v for k, v in _unit.items() if not k.startswith("__")})
