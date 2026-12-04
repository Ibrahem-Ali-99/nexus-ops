#!/usr/bin/env python3
"""CI entrypoint — delegates to scripts/run_phase_9e_disaster_recovery.py."""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

TARGET = Path(__file__).resolve().parents[2] / "scripts" / "run_phase_9e_disaster_recovery.py"
raise SystemExit(subprocess.call([sys.executable, str(TARGET), *sys.argv[1:]]))
