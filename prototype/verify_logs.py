#!/usr/bin/env python3
"""Assertions for the fullscreen edge-reveal / expand prototype run."""
import json
import pathlib
import sys

if len(sys.argv) < 3:
    print("usage: verify_logs.py <log> <artifacts_dir>", file=sys.stderr)
    sys.exit(2)

log_path = pathlib.Path(sys.argv[1])
artifacts = pathlib.Path(sys.argv[2])

rows = []
for index, line in enumerate(log_path.read_text(errors="replace").splitlines()):
    if not line.strip():
        continue
    try:
        obj = json.loads(line)
    except Exception:
        continue
    obj["_line"] = index
    rows.append(obj)

failures = []


def check(condition, message):
    print(("PASS  " if condition else "FAIL  ") + message)
    if not condition:
        failures.append(message)


def find(event, after=-1, predicate=None):
    for row in rows:
        if row["_line"] <= after:
            continue
        if row.get("event") == event and (predicate is None or predicate(row)):
            return row
    return None


def frontmost_name(row):
    return (row.get("frontmost") or {}).get("name") if row else None


startup = next((row for row in rows if row.get("event") == "startup"), None)
check(startup is not None, "startup event exists")
check(startup is not None and startup.get("role") == "launcher", "startup role = launcher")
if startup:
    print(f"INFO  prototype AX trust = {startup.get('ax_trusted_for_prototype')}")
    check(
        startup.get("ax_trusted_for_prototype") is False,
        f"prototype process itself is not Accessibility-trusted (got {startup.get('ax_trusted_for_prototype')})",
    )
    print(f"INFO  primary screen frame (AppKit points) = {startup.get('primary_screen_frame_appkit')}")
    print(f"INFO  trigger frame = {startup.get('trigger_frame_appkit')}, strip frame = {startup.get('strip_frame_appkit')}, expanded frame = {startup.get('expanded_frame_appkit')}")
    print(f"INFO  window levels = {startup.get('window_levels')}")

trigger_visible = find("trigger_visible")
check(trigger_visible is not None and trigger_visible.get("trigger_visible") is True, "edge trigger panel visible at launch")

fs = find("helper_entered_fullscreen")
check(fs is not None, "separate FullscreenTest app entered native fullscreen")
after_fs = fs["_line"] if fs else -1
toggle = find("helper_toggle_requested")
if toggle:
    space_change = find("space_changed", toggle["_line"], lambda row: fs is not None and row["_line"] < fs["_line"])
    check(space_change is not None, "macOS reported a Space change between toggleFullScreen() and didEnterFullScreen")
if fs:
    window_frame = fs.get("window_frame_appkit") or [0, 0, 0, 0]
    screen_frame = fs.get("screen_frame_appkit") or [0, 0, 1, 1]
    presentation_raw = int(fs.get("presentation_options_raw") or "0")
    native_flags = bool(fs.get("presentation_fullscreen")) and bool(fs.get("style_mask_fullscreen")) and bool(presentation_raw & (1 << 10))
    check(native_flags, "native full-screen flags are set (NSWindow.styleMask.fullScreen + NSApp.presentationOptions.fullScreen)")
    check(
        abs(window_frame[2] - screen_frame[2]) < 2 and window_frame[3] >= screen_frame[3] * 0.95,
        f"helper covers the full-width native full-screen Space (window={window_frame}, screen={screen_frame}, top safe-area gap={screen_frame[3] - window_frame[3]:.1f}pt)",
    )
    check(frontmost_name(fs) == "FullscreenTest", f"helper is frontmost after entering fullscreen (got {frontmost_name(fs)!r})")
    print(f"INFO  helper presentation_options_raw={presentation_raw} (fullScreen bit 1024), window_frame={window_frame}, screen_frame={screen_frame}")

te = find("trigger_enter", after_fs)
check(te is not None, "real pointer entered edge trigger after fullscreen was active")

strip = find("strip_shown", te["_line"] if te else after_fs)
check(strip is not None, "strip_shown fired after pointer crossed the edge trigger")
if strip:
    check(strip.get("state") == "revealed" and strip.get("strip_visible") is True, "strip visible, state = revealed")
    check(frontmost_name(strip) == "FullscreenTest", f"frontmost stays FullscreenTest at strip_shown (got {frontmost_name(strip)!r})")
    print(f"INFO  strip shown at line {strip['_line']}, pointer_cg={strip.get('pointer_cg')}")

strip_line = strip["_line"] if strip else after_fs
panel = find("panel_expanded", strip_line)
check(panel is not None, "panel_expanded fired after clicking the revealed strip")
if panel:
    check(panel.get("state") == "expanded" and panel.get("panel_visible") is True, "expanded panel visible, state = expanded")
    check(frontmost_name(panel) == "FullscreenTest", f"frontmost stays FullscreenTest at panel_expanded (got {frontmost_name(panel)!r})")
    if startup:
        screen = startup["primary_screen_frame_appkit"]
        expected_width = min(580.0, screen[2] * 0.55)
        expected_height = screen[3]
        pf = panel.get("panel_frame_appkit") or [0, 0, 0, 0]
        check(
            abs(pf[0]) < 0.5
            and abs(pf[1]) < 0.5
            and abs(pf[2] - expected_width) < 1.0
            and abs(pf[3] - expected_height) < 1.0,
            f"expanded panel hugs left edge full height (got {pf}, expected [0, 0, {expected_width:.1f}, {expected_height:.1f}])",
        )
    print(f"INFO  panel expanded at line {panel['_line']}")
    windows = panel.get("windows") or []
    print("INFO  on-screen windows at panel_expanded (front-to-back):")
    for item in windows[:8]:
        print(f"        owner={item.get('owner')!r} layer={item.get('layer')} bounds_cg={item.get('bounds_cg')} onscreen={item.get('onscreen')}")

left_fullscreen = find("helper_will_exit_fullscreen", after_fs)
check(left_fullscreen is None, "helper never left fullscreen during reveal/expand")

for name in ["01_fullscreen_idle.png", "02_fullscreen_revealed_strip.png", "03_fullscreen_expanded_panel.png"]:
    path = artifacts / name
    exists = path.exists()
    size = path.stat().st_size if exists else 0
    check(exists and size > 20_000, f"screenshot {name} exists and is non-trivial ({size} bytes)")

print()
if failures:
    print(f"RESULT: FAIL ({len(failures)} checks failed)")
    sys.exit(1)

print("RESULT: PASS - fullscreen edge reveal and click-to-expand verified")
