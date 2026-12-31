#!/usr/bin/env python3
"""End-to-end verification for LaunchDock's Accessibility-based window avoidance.

The production LaunchDock is spawned directly (so it inherits the terminal's Accessibility
trust when available), configured with a bottom-edge Dock in an isolated config directory.
A disposable ordinary-window app (ResizeTest) is then driven with real mouse events:

  1. Real drag of the window's bottom edge downward into the LaunchDock band -> the window
     must be pushed back so its bottom rests exactly on the band boundary (top edge kept).
  2. Zoom/maximize to the screen's visibleFrame -> the window must be pushed back to the
     band boundary (bottom = band top, top = screen top, width = screen width).
  3. Real drag of the window's title bar downward into the LaunchDock band (a pure move) ->
     the window must stay where it was released and LaunchDock must not push it back,
     including after the periodic rescan.

Artifacts (logs, screenshots) are written to artifacts/window_avoidance/.
Exit codes: 0 PASS, 1 FAIL, 3 Accessibility permission required.
"""
import json
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import time
import uuid as uuidlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
BIN = ROOT / "dist" / "LaunchDock.app" / "Contents" / "MacOS" / "LaunchDock"
ART = ROOT / "artifacts" / "window_avoidance"
BUILD = ROOT / "prototype" / "build"
MOUSE = BUILD / "MouseTool"
ACTIVATE = BUILD / "ActivateTool"
SCREEN_TOOL = BUILD / "ScreenTool"
RESIZE_APP = BUILD / "ResizeTest.app"

FAILURES = []


def note(message, log_file):
    print(message, flush=True)
    log_file.write(message + "\n")
    log_file.flush()


def check(condition, message, log_file):
    if condition:
        note("PASS  " + message, log_file)
    else:
        note("FAIL  " + message, log_file)
        FAILURES.append(message)


def read_events(path):
    rows = []
    if path.exists():
        for line in path.read_text(errors="replace").splitlines():
            try:
                rows.append(json.loads(line))
            except Exception:
                pass
    return rows


def wait_event(path, event, timeout, start=0, predicate=None):
    deadline = time.time() + timeout
    while time.time() < deadline:
        rows = read_events(path)
        for index in range(start, len(rows)):
            obj = rows[index]
            if obj.get("event") == event and (predicate is None or predicate(obj)):
                return index, obj
        time.sleep(0.05)
    return None, None


def last_resized_frame(path):
    rows = [r for r in read_events(path) if r.get("event") in ("window_resized", "window_moved", "helper_started")]
    return rows[-1] if rows else None


def main():
    if not BIN.exists():
        print("missing dist/LaunchDock.app; run scripts/build_app.sh first", flush=True)
        return 1
    if not (MOUSE.exists() and ACTIVATE.exists() and SCREEN_TOOL.exists() and RESIZE_APP.exists()):
        subprocess.run(["bash", str(ROOT / "prototype" / "build.sh")], check=True)

    shutil.rmtree(ART, ignore_errors=True)
    ART.mkdir(parents=True, exist_ok=True)
    cfg_dir = ART / "config"
    cfg_dir.mkdir(parents=True)
    log_file = open(ART / "harness.log", "w")

    subprocess.run(["pkill", "-f", str(BIN)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.run(["pkill", "-f", str(BUILD / "ResizeTest.app" / "Contents" / "MacOS" / "ResizeTest")],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(0.5)

    screen_line = subprocess.check_output([str(SCREEN_TOOL)], text=True).strip()
    uuid, frame_s, visible_s, name = screen_line.split("\t")
    fx, fy, fw, fh = [float(v) for v in frame_s.split(",")]
    vx, vy, vw, vh = [float(v) for v in visible_s.split(",")]
    H = fh
    top_inset = fh - (vy + vh)
    note(f"screen uuid={uuid} frame={frame_s} visible={visible_s} name={name}", log_file)

    dock_id = str(uuidlib.uuid4()).upper()
    config = {
        "schemaVersion": 1,
        "settings": {"windowAvoidanceEnabled": True},
        "library": {"apps": {}, "folders": {}, "pages": [[]]},
        "displays": {
            uuid: {
                "displayUUID": uuid,
                "displayName": name,
                "docks": [{
                    "id": dock_id,
                    "edge": "bottom",
                    "pinned": [{"launcher": {}}],
                    "appearance": {"iconSize": 48, "spacing": 10, "showLabels": False, "edgeMargin": 0},
                    "behavior": {
                        "hideInFullscreen": True,
                        "revealDelay": 0.08,
                        "hideDelay": 0.45,
                        "showRunningIndicators": True,
                        "showBadges": False
                    }
                }]
            }
        }
    }
    (cfg_dir / "config.json").write_text(json.dumps(config, ensure_ascii=False, indent=2))

    app_log = ART / "app.log"
    helper_log = ART / "helper.log"
    zoom_trigger = ART / "zoom_trigger"
    app_proc = subprocess.Popen(
        [str(BIN), "--config-dir", str(cfg_dir), "--log", str(app_log)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL
    )
    helper_pid = None
    try:
        _, ready = wait_event(app_log, "app_ready", 12)
        if ready is None:
            note("LaunchDock did not become ready", log_file)
            return 1
        if not ready.get("accessibility_trusted_for_app"):
            note("NEEDS_PERMISSION: LaunchDock is not Accessibility-trusted. Grant it in "
                 "System Settings -> Privacy & Security -> Accessibility, then rerun.", log_file)
            return 3
        note(f"LaunchDock ready pid={app_proc.pid} AX trusted (inherited from launcher)", log_file)

        _, dock = wait_event(app_log, "dock_ready", 6, predicate=lambda o: o.get("edge") == "bottom")
        if dock is None:
            note("no bottom dock_ready event", log_file)
            return 1
        strip = dock["strip_frame_appkit"]
        work = dock.get("work_frame_appkit") or dock.get("screen_visible_frame_appkit")
        band = strip[1] + strip[3]
        note(f"dock strip={strip} work={work} band_boundary={band}", log_file)

        _, started = wait_event(app_log, "window_avoidance_started", 6)
        if started is None:
            note("window_avoidance_started not logged", log_file)
            return 1
        note(f"window_avoidance_started displays={started.get('displays_with_bands')} bands={started.get('bands')}", log_file)

        # Launch the disposable ordinary window app.
        initial = (650.0, 350.0, 500.0, 350.0)
        subprocess.run([
            "open", "-n", str(RESIZE_APP), "--args",
            "--log", str(helper_log),
            "--frame", ",".join(str(v) for v in initial),
            "--zoom-trigger", str(zoom_trigger)
        ], check=True)
        base_start = len(read_events(helper_log))
        _, helper_started = wait_event(helper_log, "helper_started", 10, start=base_start)
        if helper_started is None:
            note("ResizeTest did not start", log_file)
            return 1
        helper_pid = int(helper_started["pid"])
        note(f"ResizeTest started pid={helper_pid} frame={helper_started.get('frame_appkit')}", log_file)

        # Bring the helper to the front so real mouse events hit its window.
        subprocess.run([str(ACTIVATE), str(helper_pid)], check=True, stdout=subprocess.DEVNULL)
        time.sleep(0.8)

        # --- 1. Real mouse drag of the bottom edge into the LaunchDock band -------------------
        start_x = initial[0] + initial[2] / 2
        start_y = H - initial[1] - 1  # CG coords: 1pt above the window's bottom border
        end_y = H - (band - 60)       # 60pt inside the reserved band
        base_drag = len(read_events(helper_log))
        note(f"drag bottom edge CG ({start_x:.0f},{start_y:.0f}) -> ({start_x:.0f},{end_y:.0f}); CG band top={H - band:.0f}", log_file)
        subprocess.run([str(MOUSE), "drag", f"{start_x:.0f}", f"{start_y:.0f}", f"{start_x:.0f}", f"{end_y:.0f}"],
                       check=True, stdout=subprocess.DEVNULL)
        time.sleep(1.2)

        drag_frames = [r["frame_appkit"] for r in read_events(helper_log)[base_drag:] if r.get("event") in ("window_resized", "window_moved") and r.get("frame_appkit")]
        attempted = any(f[1] < band - 2 for f in drag_frames)
        check(attempted, f"drag attempted to move the bottom edge into the band (saw minY < {band - 2}; frames={len(drag_frames)})", log_file)

        adjusted = [
            r for r in read_events(app_log)
            if r.get("event") == "window_avoidance_adjusted"
            and r.get("bundle_id") == "com.launchdock.resizetest"
            and r.get("reason") == "resized"
        ]
        check(len(adjusted) > 0, "LaunchDock logged window_avoidance_adjusted for ResizeTest during drag", log_file)
        if adjusted:
            actual = adjusted[-1].get("actual_frame_appkit") or []
            check(bool(actual) and actual[1] >= band - 1.0,
                  f"AX read-back bottom sits at/above band boundary (actual minY={actual[1] if actual else None}, band={band})", log_file)

        final = last_resized_frame(helper_log)
        final_frame = final.get("frame_appkit") if final else None
        check(final_frame is not None, "helper logged a settled frame after drag", log_file)
        if final_frame:
            min_y, height = final_frame[1], final_frame[3]
            top = min_y + height
            check(min_y >= band - 0.6, f"after drag bottom edge stays outside band (minY={min_y}, band={band})", log_file)
            check(abs(top - (initial[1] + initial[3])) <= 1.5,
                  f"after drag the top edge is preserved (top={top}, expected={initial[1] + initial[3]})", log_file)
            check(min_y <= band + 2.5, f"after drag window rests on the band boundary (minY={min_y})", log_file)
        subprocess.run(["screencapture", "-x", str(ART / "01_after_drag.png")], check=True)

        # --- 2. Zoom / maximize -------------------------------------------------------------
        base_zoom = len(read_events(helper_log))
        base_zoom_app = len(read_events(app_log))
        zoom_trigger.write_text("go")
        _, zoom_applied = wait_event(helper_log, "zoom_applied", 6, start=base_zoom)
        check(zoom_applied is not None, "ResizeTest applied zoom to visibleFrame", log_file)
        time.sleep(1.3)

        # Adjustments logged after zoom started — the window attempted visibleFrame from vy upward.
        all_adjust = [
            r for r in read_events(app_log)[base_zoom_app:]
            if r.get("event") == "window_avoidance_adjusted"
            and r.get("bundle_id") == "com.launchdock.resizetest"
        ]
        zoom_final = last_resized_frame(helper_log)
        zf = zoom_final.get("frame_appkit") if zoom_final else None
        note(f"zoom settled frame={zf}", log_file)
        check(all_adjust or (zf is not None and zf[1] >= band - 1), "LaunchDock corrected the zoomed window", log_file)
        check(zf is not None, "helper logged a frame after zoom", log_file)
        if zf:
            expected_min_y = band
            expected_top = vy + vh
            check(zf[1] >= band - 1.0, f"zoom: bottom stays outside band (minY={zf[1]}, band={band})", log_file)
            check(abs(zf[1] - expected_min_y) <= 2.0, f"zoom: bottom sits on band boundary (minY={zf[1]}, expected={expected_min_y})", log_file)
            check(abs((zf[1] + zf[3]) - expected_top) <= 2.0,
                  f"zoom: top stays at the screen top below menu bar (top={zf[1] + zf[3]}, expected={expected_top})", log_file)
            check(abs(zf[2] - vw) <= 2.0 and abs(zf[0] - vx) <= 2.0,
                  f"zoom: width fills the screen (frame={zf}, visibleFrame={visible_s})", log_file)
        subprocess.run(["screencapture", "-x", str(ART / "02_after_zoom.png")], check=True)

        # --- 3. Real mouse drag of the title bar downward into the band (pure move) ----------
        if zf is not None:
            title_x = zf[0] + zf[2] / 2
            title_cg_y = H - (zf[1] + zf[3] - 14)
            move_delta = 140
            move_cg_y = title_cg_y + move_delta
            base_move = len(read_events(helper_log))
            base_move_app = len(read_events(app_log))
            note(f"drag title bar CG ({title_x:.0f},{title_cg_y:.0f}) -> ({title_x:.0f},{move_cg_y:.0f})", log_file)
            subprocess.run([str(MOUSE), "drag", f"{title_x:.0f}", f"{title_cg_y:.0f}", f"{title_x:.0f}", f"{move_cg_y:.0f}"],
                           check=True, stdout=subprocess.DEVNULL)
            # Wait past the 1.5s fallback scan so a timer-driven push would show up.
            time.sleep(2.2)

            move_frames = [
                r["frame_appkit"] for r in read_events(helper_log)[base_move:]
                if r.get("event") in ("window_moved", "window_resized") and r.get("frame_appkit")
            ]
            in_band = any(f[1] < band - 10 for f in move_frames)
            check(in_band, f"title-bar drag moved the window into the band (saw minY < {band - 10}; frames={len(move_frames)})", log_file)

            settled = last_resized_frame(helper_log)
            mf = settled.get("frame_appkit") if settled else None
            check(mf is not None, "helper logged a settled frame after title-bar drag", log_file)
            if mf is not None:
                expected_min_y = zf[1] - move_delta
                check(mf[1] < band - 10, f"dragged window stays inside the band (minY={mf[1]}, band={band})", log_file)
                check(abs(mf[1] - expected_min_y) <= 12,
                      f"dragged window stays where it was released (minY={mf[1]}, expected~{expected_min_y})", log_file)
                check(abs(mf[3] - zf[3]) <= 1.5,
                      f"pure move keeps the window height (height={mf[3]}, before={zf[3]})", log_file)
            pushed = [
                r for r in read_events(app_log)[base_move_app:]
                if r.get("event") == "window_avoidance_adjusted"
                and r.get("bundle_id") == "com.launchdock.resizetest"
            ]
            check(len(pushed) == 0, f"LaunchDock did not push the dragged window back (adjustments={len(pushed)})", log_file)
            subprocess.run(["screencapture", "-x", str(ART / "03_after_move_drag.png")], check=True)

        check(app_proc.poll() is None, "LaunchDock still running at the end", log_file)
    finally:
        if helper_pid:
            try:
                os.kill(helper_pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        if app_proc.poll() is None:
            app_proc.terminate()
            try:
                app_proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                app_proc.kill()
        subprocess.run(["pkill", "-f", str(BUILD / "ResizeTest.app" / "Contents" / "MacOS" / "ResizeTest")],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        log_file.close()

    if FAILURES:
        print(f"RESULT: FAIL ({len(FAILURES)} checks failed)", flush=True)
        return 1
    print("RESULT: PASS - AX window avoidance keeps resized windows outside the LaunchDock band and leaves dragged windows in place", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
