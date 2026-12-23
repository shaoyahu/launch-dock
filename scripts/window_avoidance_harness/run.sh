#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

if ioreg -n Root -d1 -a 2>/dev/null | grep -A1 'CGSSessionScreenIsLocked' | grep -q '<true/>'; then
  echo "屏幕处于锁定状态，请先解锁后再运行窗口避让 harness。" >&2
  exit 2
fi

python3 scripts/window_avoidance_harness/run.py
