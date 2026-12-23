#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
ART="$ROOT/artifacts"
LOG="$ART/proto.log"
HLOG="$ART/harness.log"
mkdir -p "$ART"
rm -f "$ART"/0*.png "$ART"/smoke_*.png "$LOG" "$HLOG"

pkill -f "$BUILD/LaunchDockPrototype.app/Contents/MacOS/LaunchDockPrototype" 2>/dev/null || true
pkill -f "$BUILD/FullscreenTest.app/Contents/MacOS/FullscreenTest" 2>/dev/null || true
sleep 0.5

LAUNCHER_PID=""
HELPER_PID=""

cleanup() {
  set +e
  if [ -n "$HELPER_PID" ]; then kill "$HELPER_PID" 2>/dev/null; fi
  if [ -n "$LAUNCHER_PID" ]; then kill "$LAUNCHER_PID" 2>/dev/null; fi
  # Also clean up instances that never reached the point where their PID was parsed.
  pkill -f "$BUILD/FullscreenTest.app/Contents/MacOS/FullscreenTest" 2>/dev/null
  pkill -f "$BUILD/LaunchDockPrototype.app/Contents/MacOS/LaunchDockPrototype" 2>/dev/null
  sleep 0.8
  "$BUILD/MouseTool" move 900 584 >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Keep the pointer away from the edge before starting.
"$BUILD/MouseTool" move 900 584 >/dev/null

# 1. Launch the edge-dock prototype.
open -n "$BUILD/LaunchDockPrototype.app" --args --edge left --log "$LOG"
python3 "$ROOT/wait_for_event.py" "$LOG" startup 5 0 >/dev/null
python3 "$ROOT/wait_for_event.py" "$LOG" trigger_visible 5 0 >/dev/null

read -r W H LAUNCHER_PID STRIP_X STRIP_Y STRIP_W STRIP_H < <(python3 - "$LOG" <<'PY'
import json, sys
for line in open(sys.argv[1]):
    obj = json.loads(line)
    if obj.get("event") == "startup":
        f = obj["primary_screen_frame_appkit"]
        s = obj["strip_frame_appkit"]
        print(int(round(f[2])), int(round(f[3])), obj["pid"], s[0], s[1], s[2], s[3])
        break
PY
)
echo "launcher pid=$LAUNCHER_PID primary=${W}x${H} strip=[$STRIP_X,$STRIP_Y,$STRIP_W,$STRIP_H]" | tee -a "$HLOG"

# 2. Launch the separate fullscreen test app and wait until it is genuinely fullscreen.
open -n "$BUILD/FullscreenTest.app" --args --log "$LOG"
FS_LINE=$(python3 "$ROOT/wait_for_event.py" "$LOG" helper_entered_fullscreen 25 0)
HELPER_PID=$(python3 - "$LOG" "$FS_LINE" <<'PY'
import json, sys
lines = open(sys.argv[1]).read().splitlines()
print(json.loads(lines[int(sys.argv[2])])["pid"])
PY
)
echo "helper pid=$HELPER_PID entered native fullscreen at log line $FS_LINE" | tee -a "$HLOG"

sleep 1.0

# 3. Idle fullscreen state with the pointer parked in the centre.
"$BUILD/MouseTool" move "$((W / 2))" "$((H / 2))" >> "$HLOG"
sleep 0.8
screencapture -x "$ART/01_fullscreen_idle.png"

# 4. Move the real pointer to the left screen edge; wait for the dock strip.
BASELINE=$(wc -l < "$LOG" | tr -d ' ')
"$BUILD/MouseTool" move 1 "$((H / 2))" >> "$HLOG"
REVEAL_LINE=$(python3 "$ROOT/wait_for_event.py" "$LOG" strip_shown 4 "$BASELINE")
echo "strip_shown at log line $REVEAL_LINE" | tee -a "$HLOG"
sleep 0.4
screencapture -x "$ART/02_fullscreen_revealed_strip.png"

# 5. Click inside the revealed strip (AppKit y -> CoreGraphics y).
read -r CLICK_X CLICK_Y < <(python3 - "$STRIP_X" "$STRIP_Y" "$STRIP_W" "$STRIP_H" "$H" <<'PY'
import sys
x, y, w, h, H = map(float, sys.argv[1:6])
print(int(round(x + w / 2)), int(round(H - (y + h / 2))))
PY
)
BASELINE2=$(wc -l < "$LOG" | tr -d ' ')
"$BUILD/MouseTool" click "$CLICK_X" "$CLICK_Y" >> "$HLOG"
EXPAND_LINE=$(python3 "$ROOT/wait_for_event.py" "$LOG" panel_expanded 4 "$BASELINE2")
echo "panel_expanded at log line $EXPAND_LINE (click at CG $CLICK_X,$CLICK_Y)" | tee -a "$HLOG"
sleep 0.6
screencapture -x "$ART/03_fullscreen_expanded_panel.png"

# 6. Assertions on the collected evidence.
python3 "$ROOT/verify_logs.py" "$LOG" "$ART" | tee -a "$HLOG"
