#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${LAUNCHDOCK_APP:-$ROOT/dist/LaunchDock.app}"
ART="$ROOT/artifacts/ui_harness"
HARNESS_BUILD="$ROOT/scripts/ui_harness/build"
LOG="$ART/app.log"
HLOG="$ART/harness.log"
WAIT="$ROOT/scripts/ui_harness/wait_event.py"

mkdir -p "$ART" "$HARNESS_BUILD"
rm -f "$ART"/*.png "$LOG" "$HLOG"
rm -rf "$ART/config"
mkdir -p "$ART/config"
# Seed a minimal config so LaunchDock does not show the first-run native Dock import
# prompt (legacy documents without the flag are treated as already offered).
printf '{"schemaVersion":1}\n' > "$ART/config/config.json"

if ioreg -n Root -d1 -a 2>/dev/null | grep -A1 'CGSSessionScreenIsLocked' | grep -q '<true/>'; then
  echo "屏幕处于锁定状态，请先解锁后再运行 UI harness。" >&2
  exit 2
fi

if [ ! -x "$ROOT/prototype/build/MouseTool" ] || [ ! -d "$ROOT/prototype/build/FullscreenTest.app" ]; then
  bash "$ROOT/prototype/build.sh" >/dev/null
fi
MOUSE="$ROOT/prototype/build/MouseTool"

swiftc -swift-version 5 -O "$ROOT/scripts/ui_harness/KeyboardTool.swift" \
  -o "$HARNESS_BUILD/KeyboardTool" -framework CoreGraphics -framework Foundation
KEYBOARD="$HARNESS_BUILD/KeyboardTool"

# First pinned tile (the Launchpad button) on a left-edge strip. Transient running apps join
# the strip, so its centre is no longer guaranteed to be the launcher.
launcher_cg() {
  python3 - "$LOG" "$DOCK_ID" "$H" <<'PY'
import json, sys
log, dock_id, H = sys.argv[1], sys.argv[2], float(sys.argv[3])
strip = None
for line in open(log):
    try:
        obj = json.loads(line)
    except Exception:
        continue
    if obj.get("dock_id") == dock_id and obj.get("event") in ("dock_ready", "layout_updated") and obj.get("strip_frame_appkit"):
        strip = obj["strip_frame_appkit"]
if strip is None:
    raise SystemExit("no strip frame in log")
x, y, w, h = map(float, strip)
# Left-edge VStack: launcher is first at the top; 12pt padding + 48pt icon / 2.
print(int(round(x + w / 2)), int(round(H - (y + h) + 12 + 24)))
PY
}

swiftc -swift-version 5 -O "$ROOT/scripts/ui_harness/AXPressTool.swift" \
  -o "$HARNESS_BUILD/AXPressTool" -framework AppKit -framework ApplicationServices -framework Foundation
AXPRESS="$HARNESS_BUILD/AXPressTool"

pkill -f "$APP/Contents/MacOS/LaunchDock" 2>/dev/null || true
pkill -f "$ROOT/prototype/build/FullscreenTest.app/Contents/MacOS/FullscreenTest" 2>/dev/null || true
sleep 0.5

APP_PID=""
HELPER_PID=""

cleanup() {
  set +e
  if [ -n "$HELPER_PID" ]; then kill "$HELPER_PID" 2>/dev/null; fi
  if [ -n "$APP_PID" ]; then kill "$APP_PID" 2>/dev/null; fi
  pkill -f "$APP/Contents/MacOS/LaunchDock" 2>/dev/null
  pkill -f "$ROOT/prototype/build/FullscreenTest.app/Contents/MacOS/FullscreenTest" 2>/dev/null
  sleep 0.8
  "$MOUSE" move 900 584 >/dev/null 2>&1 || true
}
trap cleanup EXIT

"$MOUSE" move 900 584 >/dev/null

# 1. Launch the production app with an isolated config directory.
open -n "$APP" --args --config-dir "$ART/config" --log "$LOG"
python3 "$WAIT" "$LOG" dock_ready 15 0 >/dev/null
python3 "$WAIT" "$LOG" app_ready 10 0 >/dev/null

read -r APP_PID W H DOCK_ID STRIP_X STRIP_Y STRIP_W STRIP_H DISPLAY_UUID < <(python3 - "$LOG" <<'PY'
import json, sys
pid = None
for line in open(sys.argv[1]):
    obj = json.loads(line)
    if obj.get("event") == "app_started":
        pid = obj.get("pid")
    if obj.get("event") == "dock_ready":
        frame = obj.get("screen_frame_appkit") or [0, 0, 1800, 1169]
        strip = obj.get("strip_frame_appkit")
        print(pid, int(round(frame[2])), int(round(frame[3])), obj.get("dock_id"), strip[0], strip[1], strip[2], strip[3], obj.get("display_uuid"))
        break
PY
)
echo "launcher pid=$APP_PID display=$DISPLAY_UUID screen=${W}x${H} strip=[$STRIP_X,$STRIP_Y,$STRIP_W,$STRIP_H]" | tee -a "$HLOG"

# 1b. Desktop phase (native Dock visible at the bottom and the dock starts pinned on the desktop):
#     the expanded panel must stop at the top of the native Dock band instead of intruding into it.
#     If another app already holds a fullscreen Space, the dock starts hidden; skip the desktop
#     phase and let the fullscreen flow below verify the panel instead.
if python3 - "$LOG" <<'PY'
import json, sys
rows = []
for line in open(sys.argv[1]):
    try:
        rows.append(json.loads(line))
    except Exception:
        pass
dock = next((o for o in rows if o.get("event") == "dock_ready"), None)
if dock is None:
    sys.exit(1)
frame = dock.get("screen_frame_appkit") or [0, 0, 1800, 1169]
vis = dock.get("screen_visible_frame_appkit") or frame
# If another app already holds a fullscreen Space, the dock immediately transitions to
# fullscreenHidden after dock_ready; there is no desktop phase to test.
entered_fullscreen = any(
    o.get("event") == "state_changed" and o.get("to") == "fullscreenHidden" for o in rows
)
ok = vis[1] - frame[1] > 10 and dock.get("state") == "desktopPinned" and not entered_fullscreen
sys.exit(0 if ok else 1)
PY
then
  BASE=$(wc -l < "$LOG" | tr -d ' ')
  read -r DESKTOP_CLICK_X DESKTOP_CLICK_Y < <(launcher_cg)
  "$MOUSE" click "$DESKTOP_CLICK_X" "$DESKTOP_CLICK_Y" >> "$HLOG"
  DESKTOP_PANEL_LINE=$(python3 "$WAIT" "$LOG" panel_expanded 5 "$BASE" "dock_id=$DOCK_ID")
  echo "desktop panel_expanded at line $DESKTOP_PANEL_LINE" | tee -a "$HLOG"
  python3 "$WAIT" "$LOG" panel_key_state 3 "$BASE" "dock_id=$DOCK_ID" >/dev/null
  sleep 0.45
  screencapture -x "$ART/00_desktop_expanded_above_dock.png"
  BASE=$(wc -l < "$LOG" | tr -d ' ')
  "$KEYBOARD" key 53 >> "$HLOG"
  python3 "$WAIT" "$LOG" panel_dismissed 4 "$BASE" "dock_id=$DOCK_ID" >/dev/null
  sleep 0.35
  "$MOUSE" move "$((W / 2))" "$((H / 2))" >> "$HLOG"
  echo "desktop panel dismissed; state back to desktopPinned" | tee -a "$HLOG"
fi

# 2. Launch the helper and wait until it enters a native full-screen Space.
BASE_HELPER=$(wc -l < "$LOG" | tr -d ' ')
open -n "$ROOT/prototype/build/FullscreenTest.app" --args --log "$LOG"
HELPER_LINE=$(python3 "$WAIT" "$LOG" helper_entered_fullscreen 25 "$BASE_HELPER")
HELPER_PID=$(python3 - "$LOG" "$HELPER_LINE" <<'PY'
import json, sys
lines = open(sys.argv[1]).read().splitlines()
print(json.loads(lines[int(sys.argv[2])])["pid"])
PY
)
echo "helper pid=$HELPER_PID entered native fullscreen at line $HELPER_LINE" | tee -a "$HLOG"

FS_STATE_LINE=$(python3 "$WAIT" "$LOG" state_changed 4 "$BASE_HELPER" "dock_id=$DOCK_ID" "to=fullscreenHidden")
echo "dock entered fullscreenHidden at line $FS_STATE_LINE" | tee -a "$HLOG"
sleep 0.7

# 3. Idle fullscreen with pointer in the centre.
"$MOUSE" move "$((W / 2))" "$((H / 2))" >> "$HLOG"
sleep 0.8
screencapture -x "$ART/01_fullscreen_idle.png"

# 4. Move the real pointer to the left edge -> strip revealed.
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$MOUSE" move 1 "$((H / 2))" >> "$HLOG"
STRIP_LINE=$(python3 "$WAIT" "$LOG" strip_shown 4 "$BASE" "dock_id=$DOCK_ID")
echo "strip_shown at line $STRIP_LINE" | tee -a "$HLOG"
sleep 0.45
screencapture -x "$ART/02_fullscreen_revealed_strip.png"

# 5. Click the launcher button (first tile at the top; the strip also holds transient running apps).
read -r CLICK_X CLICK_Y < <(launcher_cg)
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$MOUSE" click "$CLICK_X" "$CLICK_Y" >> "$HLOG"
PANEL_LINE=$(python3 "$WAIT" "$LOG" panel_expanded 4 "$BASE" "dock_id=$DOCK_ID")
echo "panel_expanded at line $PANEL_LINE (click CG $CLICK_X,$CLICK_Y)" | tee -a "$HLOG"

BASE=$(wc -l < "$LOG" | tr -d ' ')
KEY_LINE=$(python3 "$WAIT" "$LOG" panel_key_state 2 "$BASE" "dock_id=$DOCK_ID")
echo "panel_key_state at line $KEY_LINE" | tee -a "$HLOG"
sleep 0.3
screencapture -x "$ART/03_fullscreen_expanded_panel.png"

# 5b. Drag the first app tile onto the panel's bottom pin drop zone -> pinned to this Dock.
read -r PANEL_X PANEL_Y PANEL_W PANEL_H < <(python3 - "$LOG" "$PANEL_LINE" <<'PY'
import json, sys
lines = open(sys.argv[1]).read().splitlines()
for index in range(int(sys.argv[2]), len(lines)):
    obj = json.loads(lines[index])
    if obj.get("event") == "panel_expanded":
        print(*[int(round(v)) for v in obj.get("panel_frame_appkit")])
        break
PY
)
# First app tile center, computed with the same grid metrics as LaunchpadGridMetrics.swift
# (24/20pt padding, 46pt header, 46pt footer, 12pt section gaps, 96x82 tiles, 12/14pt gaps,
# 58pt icons; the grid is centered inside the available area).
# Docked shelf: 46pt tall, 20pt above the panel bottom -> center 43pt from the bottom.
read -r SRC_X SRC_Y < <(python3 - "$PANEL_X" "$PANEL_Y" "$PANEL_W" "$PANEL_H" "$H" <<'PY'
import sys
px, py, pw, ph, H = map(float, sys.argv[1:6])
hpad, vpad, header, footer, sec = 24, 20, 46, 46, 12
tw, th, cg, rg, icon = 96, 82, 12, 14, 58
cols = max(1, int((pw - 2 * hpad + cg) // (tw + cg)))
grid_h = max(0, ph - 2 * vpad - header - footer - 2 * sec)
rows = max(1, int((grid_h + rg) // (th + rg)))
used_h = rows * th + (rows - 1) * rg
off_y = max(0, (grid_h - used_h) / 2)
used_w = cols * tw + (cols - 1) * cg
off_x = max(0, (pw - 2 * hpad - used_w) / 2)
cx = hpad + off_x + tw / 2
cy = vpad + header + sec + off_y + icon / 2
print(int(round(px + cx)), int(round(H - (py + ph) + cy)))
PY
)
DST_X=$((PANEL_X + PANEL_W / 2))
DST_Y=$((H - PANEL_Y - 43))
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$MOUSE" drag "$SRC_X" "$SRC_Y" "$DST_X" "$DST_Y" >> "$HLOG"
PIN_LINE=$(python3 "$WAIT" "$LOG" pin_added 10 "$BASE" "dock_id=$DOCK_ID")
echo "pin_added at line $PIN_LINE (drag $SRC_X,$SRC_Y -> $DST_X,$DST_Y)" | tee -a "$HLOG"
sleep 0.45
screencapture -x "$ART/03b_pin_dragged.png"

# 5c. Drag one app tile onto another -> creates a folder (Launchpad merge), real mouse.
read -r FOLDER_A FOLDER_B F_X1 F_Y1 F_X2 F_Y2 < <(python3 - "$ART/config/config.json" "$PANEL_X" "$PANEL_Y" "$PANEL_W" "$PANEL_H" "$H" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1]))
px, py, pw, ph, H = map(float, sys.argv[2:7])
page = cfg["library"]["pages"][0]
apps = [(i, n["app"]["_0"]) for i, n in enumerate(page) if isinstance(n, dict) and "app" in n]
if len(apps) < 3:
    sys.exit(1)
(i1, a), (i2, b) = apps[1], apps[2]
hpad, vpad, header, footer, sec = 24, 20, 46, 46, 12
tw, th, cg, rg, icon = 96, 82, 12, 14, 58
cols = max(1, int((pw - 2 * hpad + cg) // (tw + cg)))
grid_h = max(0, ph - 2 * vpad - header - footer - 2 * sec)
rows = max(1, int((grid_h + rg) // (th + rg)))
used_h = rows * th + (rows - 1) * rg
off_y = max(0, (grid_h - used_h) / 2)
used_w = cols * tw + (cols - 1) * cg
off_x = max(0, (pw - 2 * hpad - used_w) / 2)
def center(idx):
    c, r = idx % cols, idx // cols
    x = px + hpad + off_x + c * (tw + cg) + tw / 2
    y = H - (py + ph) + vpad + header + sec + off_y + r * (th + rg) + icon / 2
    return int(round(x)), int(round(y))
x1, y1 = center(i1)
x2, y2 = center(i2)
print(a, b, x1, y1, x2, y2)
PY
)
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$MOUSE" drag "$F_X1" "$F_Y1" "$F_X2" "$F_Y2" >> "$HLOG"
FOLDER_LINE=$(python3 "$WAIT" "$LOG" library_folder_created 6 "$BASE" "app_id=$FOLDER_A" "target_app_id=$FOLDER_B")
echo "library_folder_created at line $FOLDER_LINE (drag $F_X1,$F_Y1 -> $F_X2,$F_Y2; $FOLDER_A onto $FOLDER_B)" | tee -a "$HLOG"
sleep 0.45
screencapture -x "$ART/03c_folder_created.png"

# 6. Type into the search field -> proves keyboard focus works without leaving fullscreen.
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$KEYBOARD" type "safari" >> "$HLOG"
SEARCH_LINE=$(python3 "$WAIT" "$LOG" search_query_changed 4 "$BASE" "query_length>=3")
echo "search_query_changed at line $SEARCH_LINE" | tee -a "$HLOG"
sleep 0.35
screencapture -x "$ART/04_search_typed.png"

# 6b. Press the dock shelf's "Add Spacer" button (default English UI) twice via Accessibility -> two repeatable spacers.
for i in 1 2; do
  BASE=$(wc -l < "$LOG" | tr -d ' ')
  "$AXPRESS" "$APP_PID" "Add Spacer" >> "$HLOG"
  python3 "$WAIT" "$LOG" pin_added 4 "$BASE" "dock_id=$DOCK_ID" "kind=separator" >/dev/null
done
echo "two dock separators added via Add Spacer" | tee -a "$HLOG"
sleep 0.35
screencapture -x "$ART/04b_separators_added.png"

# 7. Escape dismisses the panel and returns to fullscreenHidden.
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$KEYBOARD" key 53 >> "$HLOG"
DISMISS_LINE=$(python3 "$WAIT" "$LOG" panel_dismissed 4 "$BASE" "dock_id=$DOCK_ID")
echo "panel_dismissed at line $DISMISS_LINE" | tee -a "$HLOG"
sleep 0.45
screencapture -x "$ART/05_panel_dismissed.png"

# 7b. Reveal the strip again: the app pinned by dragging should now sit next to the launcher.
BASE=$(wc -l < "$LOG" | tr -d ' ')
"$MOUSE" move 1 "$((H / 2))" >> "$HLOG"
STRIP2_LINE=$(python3 "$WAIT" "$LOG" strip_shown 4 "$BASE" "dock_id=$DOCK_ID")
echo "strip_shown after pin at line $STRIP2_LINE" | tee -a "$HLOG"
sleep 0.45
screencapture -x "$ART/06_strip_with_pinned_app.png"
"$MOUSE" move "$((W / 2))" "$((H / 2))" >> "$HLOG"
sleep 0.8

# 8. Assertions.
python3 "$ROOT/scripts/ui_harness/verify.py" "$LOG" "$ART" | tee -a "$HLOG"
