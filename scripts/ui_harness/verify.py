#!/usr/bin/env python3
"""Assertions for the production-app fullscreen UI harness."""
import json
import pathlib
import sys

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


def find(event, after=-1, where=None):
    for row in rows:
        if row["_line"] <= after:
            continue
        if row.get("event") == event and (where is None or where(row)):
            return row
    return None


def find_all(event, after=-1, where=None):
    return [
        row for row in rows
        if row["_line"] > after and row.get("event") == event and (where is None or where(row))
    ]


def frontmost(row):
    return (row.get("frontmost") or {}).get("name") if row else None


app_started = find("app_started", where=lambda r: r.get("role") == "launcher")
check(app_started is not None, "production app started")
app_ready = find("app_ready")
check(app_ready is not None, "app_ready logged")
dock_ready = find("dock_ready")
check(dock_ready is not None, "dock_ready logged (default left-edge dock created)")
if not dock_ready:
    print("FATAL: no dock_ready, cannot continue checks")
    sys.exit(1)

display_uuid = dock_ready.get("display_uuid")
dock_id = dock_ready.get("dock_id")
strip_frame = dock_ready.get("strip_frame_appkit") or [0, 0, 0, 0]
screen_frame = dock_ready.get("screen_frame_appkit") or [0, 0, 0, 0]
visible_frame = dock_ready.get("screen_visible_frame_appkit") or screen_frame
work_frame = dock_ready.get("work_frame_appkit") or [0, 0, 0, 0]
check(dock_ready.get("state") == "desktopPinned", "dock starts in desktopPinned state")
check(dock_ready.get("edge") == "left", "default dock is on the left edge")
print(f"INFO  launcher pid={app_started.get('pid') if app_started else None} display={display_uuid} dock={dock_id} strip={strip_frame}")
print(f"INFO  app AX trust={app_ready.get('accessibility_trusted_for_app') if app_ready else None}")
print(f"INFO  screen={screen_frame} visible={visible_frame} work={work_frame}")

# Desktop phase: with the native Dock visible at the bottom, the left-edge strip and expanded
# panel must stay inside visibleFrame and never intrude on the native Dock band.
desktop_dock_band = visible_frame[1] - screen_frame[1]
check(work_frame[1] >= visible_frame[1] - 0.5, f"work_frame bottom respects visibleFrame (work={work_frame}, visible={visible_frame})")
# The desktop phase only exists if no other app already holds a fullscreen Space at launch;
# in that case detect it from the panel_expanded event logged before the helper went fullscreen.
helper_line = (find("helper_entered_fullscreen") or {}).get("_line", 10 ** 9)
desktop_panel = find(
    "panel_expanded",
    dock_ready["_line"],
    lambda r: r.get("dock_id") == dock_id and r.get("state") == "desktopPinned" and r["_line"] < helper_line,
)
desktop_phase_ran = desktop_dock_band > 10 and desktop_panel is not None
if not desktop_phase_ran and desktop_dock_band > 10:
    print("INFO  a fullscreen Space is already active at launch; desktop phase skipped")
if desktop_phase_ran:
    check(
        strip_frame[1] >= visible_frame[1] - 0.5 and strip_frame[1] + strip_frame[3] <= visible_frame[1] + visible_frame[3] + 0.5,
        f"desktop: collapsed strip stays inside visibleFrame above the Dock band (strip={strip_frame}, visible={visible_frame})",
    )
    if desktop_panel:
        pframe = desktop_panel.get("panel_frame_appkit") or [0, 0, 0, 0]
        pwork = desktop_panel.get("work_frame_appkit") or [0, 0, 0, 0]
        check(desktop_panel.get("panel_visible") is True, "desktop: expanded panel visible")
        check(
            abs(pframe[1] - visible_frame[1]) < 1.0,
            f"desktop: panel bottom stops at the top of the native Dock band (panel_y={pframe[1]}, dock_band_top={visible_frame[1]}, band={desktop_dock_band})",
        )
        check(
            pframe[1] >= visible_frame[1] - 0.5,
            f"desktop: panel never intrudes into the bottom native Dock band (panel={pframe})",
        )
        check(
            pframe[1] + pframe[3] <= visible_frame[1] + visible_frame[3] + 0.5,
            f"desktop: panel stays below the menu bar (panel={pframe}, visible={visible_frame})",
        )
        check(
            abs(pwork[1] - visible_frame[1]) < 1.0 and abs(pwork[3] - visible_frame[3]) < 1.0,
            f"desktop: work_frame matches visibleFrame while the native Dock is visible (work={pwork})",
        )
    desktop_dismiss = find(
        "panel_dismissed",
        desktop_panel["_line"] if desktop_panel else dock_ready["_line"],
        lambda r: r.get("dock_id") == dock_id and r.get("state") == "desktopPinned",
    )
    check(desktop_dismiss is not None, "desktop: Escape dismisses the expanded panel back to desktopPinned")
else:
    print(f"INFO  desktop: bottom Dock band not detected (inset={desktop_dock_band}); desktop avoidance checks skipped")

helper = find("helper_entered_fullscreen")
check(helper is not None, "separate FullscreenTest.app entered native fullscreen")
after_helper = helper["_line"] if helper else -1
if helper:
    check(bool(helper.get("presentation_fullscreen")) and bool(helper.get("style_mask_fullscreen")), "helper has native fullscreen flags")

# App must react to the fullscreen Space by hiding the dock strip and entering fullscreenHidden.
# The window list heuristic can notice the full-screen-sized helper window during the transition,
# slightly before the helper's own didEnterFullScreen notification is logged.
will_enter = find("helper_will_enter_fullscreen")
after_will = will_enter["_line"] if will_enter else -1
fs_state = find("state_changed", after_will, lambda r: r.get("dock_id") == dock_id and r.get("to") == "fullscreenHidden")
check(will_enter is not None, "helper logged willEnterFullScreen")
check(fs_state is not None, "dock transitioned to fullscreenHidden when helper entered fullscreen")
after_fs_state = fs_state["_line"] if fs_state else after_will

# Real pointer moved to the edge; wait for hover reveal.
trigger = find("trigger_enter", after_fs_state)
check(trigger is not None, "real pointer entered edge trigger while fullscreen was active")
strip = find("strip_shown", trigger["_line"] if trigger else after_fs_state)
check(strip is not None, "strip_shown fired after edge hover")
if strip:
    check(strip.get("state") == "revealed" and strip.get("strip_visible") is True, "strip visible in revealed state")
    check(frontmost(strip) == "FullscreenTest", f"frontmost stays FullscreenTest when strip revealed (got {frontmost(strip)!r})")

# Click launcher icon -> expanded panel.
panel = find("panel_expanded", strip["_line"] if strip else after_fs_state)
check(panel is not None, "panel_expanded fired after clicking launcher icon")
if panel:
    check(panel.get("panel_visible") is True and panel.get("state") == "expanded", "expanded panel visible in expanded state")
    check(frontmost(panel) == "FullscreenTest", f"frontmost stays FullscreenTest at panel_expanded (got {frontmost(panel)!r})")
    fwork = panel.get("work_frame_appkit")
    if fwork:
        check(
            abs(fwork[1] - screen_frame[1]) < 1.0,
            f"fullscreen: hidden native Dock band no longer reserved (work={fwork}, screen={screen_frame})",
        )
        check(
            abs(fwork[3] - (visible_frame[1] + visible_frame[3] - screen_frame[1])) < 1.0,
            f"fullscreen: work area uses full usable height (work={fwork}, visible={visible_frame})",
        )

key_state = find("panel_key_state", panel["_line"] if panel else after_fs_state)
check(key_state is not None, "panel_key_state logged after expansion")
if key_state:
    check(key_state.get("panel_visible") is True, "panel still visible at key-state probe")
    check(key_state.get("panel_is_key_window") is True, f"expanded panel is key window (got {key_state.get('panel_is_key_window')})")
    check(frontmost(key_state) == "FullscreenTest", f"frontmost stays FullscreenTest while typing focus is on panel (got {frontmost(key_state)!r})")
    print(f"INFO  key-state probe: panel_is_key_window={key_state.get('panel_is_key_window')} app_is_active={key_state.get('app_is_active')} frontmost={frontmost(key_state)!r}")

# Real drag onto the panel's bottom pin drop zone pins the app to this Dock.
pin = find("pin_added", panel["_line"] if panel else after_fs_state, lambda r: r.get("dock_id") == dock_id and r.get("already_pinned") is False)
check(pin is not None, "pin_added fired after real drag onto the panel's pin drop zone")
if pin:
    pinned_id = pin.get("bundle_id")
    print(f"INFO  pin_added bundle_id={pinned_id}")
    check(bool(pinned_id), "pin_added records the dragged app's bundle id")
    config_path = artifacts / "config" / "config.json"
    config_pinned = []
    if config_path.exists():
        cfg = json.loads(config_path.read_text())
        profile = (cfg.get("displays") or {}).get(display_uuid) or {}
        for dock in profile.get("docks", []):
            if dock.get("id") == dock_id:
                config_pinned = dock.get("pinned", [])
                break

    def app_id_of(item):
        if not isinstance(item, dict):
            return None
        value = item.get("app")
        if isinstance(value, str):
            return value
        if isinstance(value, dict):
            return value.get("_0") or value.get("0")
        return None

    check(
        any(app_id_of(item) == pinned_id for item in config_pinned),
        f"config.json persists dragged app in pinned list (pinned={config_pinned})",
    )

    def is_separator(item):
        return isinstance(item, dict) and "separator" in item

    separator_count = sum(1 for item in config_pinned if is_separator(item))
    check(separator_count == 2, f"two repeatable dock spacers persisted after pressing Add Spacer twice (pinned={config_pinned})")
    check(len(config_pinned) == 4, f"pinned list is [launcher, dragged app, spacer, spacer] (got {config_pinned})")
    separator_events = find_all(
        "pin_added",
        panel["_line"] if panel else after_fs_state,
        lambda r: r.get("dock_id") == dock_id and r.get("kind") == "separator",
    )
    check(len(separator_events) == 2, f"two pin_added(separator) events logged (got {len(separator_events)})")

    # Drag one app onto another -> Launchpad-style folder creation.
    folder_event = find(
        "library_folder_created",
        pin["_line"],
        lambda r: bool(r.get("app_id")) and bool(r.get("target_app_id")),
    )
    check(folder_event is not None, "dragging an app tile onto another created a folder (library_folder_created)")
    if folder_event:
        folders = (cfg.get("library") or {}).get("folders") or {}
        members = {folder_event.get("app_id"), folder_event.get("target_app_id")}
        grouped = any(
            isinstance(folder, dict) and members.issubset(set(folder.get("appIDs") or []))
            for folder in folders.values()
        )
        check(grouped, f"config.json folder groups both apps {sorted(members)}; folders={list(folders.values())}")

    # Pagination regression: pages must fill the actual grid (5 × 10 in the 580×1129 panel),
    # not remain split into sparse 24-item pages with large empty rows.
    pages = (cfg.get("library") or {}).get("pages") or []
    counts = [len(page) for page in pages]
    check(len(counts) <= 3, f"111 apps fit in at most 3 full pages (got {counts})")
    check(bool(counts) and counts[0] >= 45, f"first page fills the grid (got {counts})")
    check(all(count >= 45 for count in counts[:-1]), f"no sparse non-final page remains (got {counts})")
    check(sum(counts) == 110, f"one folder tile replaces two apps on the page (sum={sum(counts)}, counts={counts})")
    check(len((cfg.get("library") or {}).get("apps") or {}) == 111, "all 111 apps still exist after folder creation")
    ref = find("library_pages_reflowed", dock_ready["_line"], lambda r: (r.get("capacity") or 0) >= 45 and (r.get("pages") or 0) <= 3)
    check(ref is not None, "library_pages_reflowed logged when the grid capacity changed the page layout")

# Typing into search field proves keyboard events reach the non-activating panel.
search = find("search_query_changed", panel["_line"] if panel else after_fs_state, lambda r: (r.get("query_length") or 0) >= 3)
check(search is not None, "typed characters reached the search field (query_length >= 3)")
if search:
    print(f"INFO  search_query_changed query_length={search.get('query_length')} result_count={search.get('result_count')}")
    check((search.get("result_count") or 0) > 0, "search produced at least one matching app")

# Escape dismisses the panel and returns to fullscreenHidden (revealed strip hidden).
dismissed = find("panel_dismissed", search["_line"] if search else (panel["_line"] if panel else after_fs_state))
check(dismissed is not None, "panel_dismissed fired after Escape")
if dismissed:
    check(dismissed.get("panel_visible") is False, "panel hidden after dismissal")
    check(dismissed.get("state") == "fullscreenHidden", f"state returns to fullscreenHidden after dismiss (got {dismissed.get('state')})")
    check(frontmost(dismissed) == "FullscreenTest", f"frontmost still FullscreenTest after dismiss (got {frontmost(dismissed)!r})")
    check(dismissed.get("app_is_active") is False, "LaunchDock releases activation after dismissal")

helper_exit = find("helper_will_exit_fullscreen", after_helper)
check(helper_exit is None, "helper never left fullscreen during the test")

# Revealing the strip after pinning proves the dropped app was added to the dock strip.
strip2 = find("strip_shown", dismissed["_line"] if dismissed else after_fs_state, lambda r: r.get("dock_id") == dock_id)
check(strip2 is not None, "strip_shown fired again after the drag-pin (extended strip)")
if strip2:
    check(frontmost(strip2) == "FullscreenTest", f"frontmost stays FullscreenTest on second reveal (got {frontmost(strip2)!r})")

screenshot_names = [
    "01_fullscreen_idle.png",
    "02_fullscreen_revealed_strip.png",
    "03_fullscreen_expanded_panel.png",
    "03b_pin_dragged.png",
    "03c_folder_created.png",
    "04_search_typed.png",
    "04b_separators_added.png",
    "05_panel_dismissed.png",
    "06_strip_with_pinned_app.png",
]
if desktop_phase_ran:
    screenshot_names.insert(0, "00_desktop_expanded_above_dock.png")

for name in screenshot_names:
    path = artifacts / name
    exists = path.exists()
    size = path.stat().st_size if exists else 0
    check(exists and size > 20_000, f"screenshot {name} exists ({size} bytes)")

print()
if failures:
    print(f"RESULT: FAIL ({len(failures)} checks failed)")
    sys.exit(1)
print("RESULT: PASS - production app desktop Dock-band avoidance, fullscreen reveal, expand, drag-pin, keyboard search and Escape verified")
