#!/usr/bin/env python3
# probe.py - the single entry point of a probe package: python3 probe.py (or double-click START).
# Checks this computer and probe.ini, then offers the test stages in a menu. Python 3.9+, standard library only.
import os
import sys

if sys.version_info < (3, 9):
    print("This needs Python 3.9 or newer; this is Python %d.%d. Install a newer Python 3 and start again."
          % sys.version_info[:2])
    sys.exit(1)

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True   # nothing written next to the code (the package folder stays as unpacked)

from probe_lib.app import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
