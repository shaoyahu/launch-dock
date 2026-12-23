#!/usr/bin/env python3
"""Wait for a JSONL event to appear at or after start_line. Prints the 0-based line index."""
import json
import pathlib
import sys
import time

if len(sys.argv) < 4:
    print("usage: wait_for_event.py <log> <event> <timeout_seconds> [start_line]", file=sys.stderr)
    sys.exit(2)

log_path = pathlib.Path(sys.argv[1])
event_name = sys.argv[2]
timeout = float(sys.argv[3])
start_line = int(sys.argv[4]) if len(sys.argv) > 4 else 0

deadline = time.time() + timeout
while time.time() < deadline:
    if log_path.exists():
        lines = log_path.read_text(errors="replace").splitlines()
        for index in range(start_line, len(lines)):
            try:
                obj = json.loads(lines[index])
            except Exception:
                continue
            if obj.get("event") == event_name:
                print(index)
                sys.exit(0)
    time.sleep(0.05)

print(f"timeout waiting for event {event_name!r}", file=sys.stderr)
sys.exit(1)
