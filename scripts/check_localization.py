#!/usr/bin/env python3
"""Localization hygiene gate.

1. No CJK characters left in app/Core Swift sources, except the two intentional files:
   - Sources/LaunchDockCore/Localization.swift (the catalog itself)
   - Sources/LaunchDockCore/FullscreenHeuristic.swift (system window owner names)
2. Every L10nKey case is referenced from app/Core source (no dead catalog entries).
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
SOURCES = ROOT / "Sources"
ALLOWED_CJK = {
    "Sources/LaunchDockCore/Localization.swift",
    "Sources/LaunchDockCore/FullscreenHeuristic.swift",
}
CJK_PATTERN = re.compile(
    "[\u3000-\u303f\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff00-\uffef]"
)

failures = []

swift_files = sorted(
    list((SOURCES / "LaunchDockApp").rglob("*.swift"))
    + list((SOURCES / "LaunchDockCore").rglob("*.swift"))
)

for path in swift_files:
    rel = path.relative_to(ROOT).as_posix()
    if rel in ALLOWED_CJK:
        continue
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        if CJK_PATTERN.search(line):
            failures.append(f"{rel}:{number}: hardcoded CJK text: {line.strip()}")

localization = SOURCES / "LaunchDockCore" / "Localization.swift"
localization_text = localization.read_text(encoding="utf-8")
key_block_match = re.search(
    r"public enum L10nKey\b.*?\n\}", localization_text, re.DOTALL
)
if not key_block_match:
    print("LOCALIZATION FAIL: L10nKey enum not found", file=sys.stderr)
    sys.exit(1)
keys = re.findall(r"\bcase\s+([A-Za-z0-9_]+)", key_block_match.group(0))
source_text = "\n".join(
    p.read_text(encoding="utf-8")
    for p in swift_files
    if p != localization
)
unused = [key for key in keys if not re.search(rf"\.{re.escape(key)}\b", source_text)]
for key in unused:
    failures.append(f"L10nKey .{key} is defined but never referenced in app/Core source")

if failures:
    print("LOCALIZATION FAIL:", file=sys.stderr)
    for failure in failures:
        print(f"  {failure}", file=sys.stderr)
    sys.exit(1)

print(
    f"localization gate passed: {len(swift_files)} Swift files, "
    f"{len(keys)} catalog keys, 0 hardcoded CJK strings outside the catalog"
)
