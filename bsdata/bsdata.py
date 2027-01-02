#!/usr/bin/env python3
"""Direct runner: python3 bsdata/bsdata.py ..."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from bsdata.cli import main

if __name__ == "__main__":
    raise SystemExit(main())
