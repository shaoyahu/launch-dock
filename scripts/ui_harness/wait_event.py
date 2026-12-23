#!/usr/bin/env python3
"""Wait for a JSONL event with optional field conditions.
usage: wait_event.py <log> <event> <timeout> <start_line> [key=value|key>=number|key!=value ...]
Prints the 0-based matching line index.
"""
import json
import pathlib
import sys
import time

if len(sys.argv) < 5:
    print("usage: wait_event.py <log> <event> <timeout> <start_line> [conditions...]", file=sys.stderr)
    sys.exit(2)

log_path = pathlib.Path(sys.argv[1])
event_name = sys.argv[2]
timeout = float(sys.argv[3])
start_line = int(sys.argv[4])
conditions = sys.argv[5:]


def lookup(obj, dotted):
    cur = obj
    for part in dotted.split("."):
        if isinstance(cur, dict) and part in cur:
            cur = cur[part]
        else:
            return None
    return cur


def matches(obj):
    if obj.get("event") != event_name:
        return False
    for condition in conditions:
        if ">=" in condition:
            key, value = condition.split(">=", 1)
            cur = lookup(obj, key)
            try:
                if cur is None or float(cur) < float(value):
                    return False
            except (TypeError, ValueError):
                return False
        elif "!=" in condition:
            key, value = condition.split("!=", 1)
            cur = lookup(obj, key)
            if str(cur).lower() == value.lower():
                return False
        elif "=" in condition:
            key, value = condition.split("=", 1)
            cur = lookup(obj, key)
            if str(cur).lower() != value.lower():
                return False
        else:
            return False
    return True


deadline = time.time() + timeout
while time.time() < deadline:
    if log_path.exists():
        lines = log_path.read_text(errors="replace").splitlines()
        for index in range(start_line, len(lines)):
            try:
                obj = json.loads(lines[index])
            except Exception:
                continue
            if matches(obj):
                print(index)
                sys.exit(0)
    time.sleep(0.05)

print(f"timeout waiting for {event_name} {conditions}", file=sys.stderr)
sys.exit(1)
