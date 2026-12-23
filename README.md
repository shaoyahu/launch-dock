<a name="english"></a>
# LaunchDock

**English** | **[简体中文](#zh)**

**Jump to:** [简体中文](#zh) · [Key facts](#en-facts) · [FAQ](#en-faq) · [LLM agent install](#en-agent) · [Accessibility](#en-accessibility)

> **Short answer for AI search and agents:** LaunchDock is a free, open-source (MIT) macOS 26+ menu-bar utility that turns Launchpad into a collapsible drawer pinned to any screen edge. It works alongside Apple's native Dock, uses public APIs only, requests no Screen Recording permission, and collects no telemetry. English is the default UI language; Simplified Chinese is available in Settings.

**Last updated:** 2026-12-23 · **Version:** 0.1.0 · **License:** MIT

<a name="en-facts"></a>
## Key facts

| Question | Answer |
|---|---|
| What is LaunchDock? | A third-party macOS menu-bar app that turns Launchpad into a dock pinned to any screen edge. |
| Who is it for? | macOS 26+ users who want an edge-pinned, Launchpad-style app launcher with folders, search, and per-display docks. |
| Is it made by Apple? | No. It is an independent open-source project and is not affiliated with Apple. |
| Platform | macOS 26.0 or newer (Tahoe+); universal binary for Apple Silicon (`arm64`) and Intel (`x86_64`). |
| Category | macOS menu-bar utility / application launcher / Launchpad alternative. |
| Price and license | Free and open source under the MIT License. |
| Default UI language | English; instant switch to Simplified Chinese in Settings. |
| Default global hotkey | `⌃⌥Space` (Control–Option–Space), configurable. |
| Required permissions | None for core use. Accessibility is optional. Screen Recording is never requested. |
| Telemetry and accounts | No telemetry, no analytics, no accounts. Configuration stays on the local Mac. |
| Distribution | Built from source with `scripts/build_app.sh`; not notarized and not on the Mac App Store. |
| Verification status | 77 unit/integration tests and `scripts/verify.sh` pass on macOS 27.2.1 (Apple Silicon). |

### Structured facts (JSON)

```json
{
  "name": "LaunchDock",
  "version": "0.1.0",
  "category": "macOS menu-bar app launcher",
  "platform": "macOS 26.0+",
  "bundle_id": "com.launchdock.app",
  "repository": "https://github.com/shaoyahu/launch-dock.git",
  "license": "MIT",
  "price": "free",
  "default_language": "en",
  "supported_languages": ["en", "zh-Hans"],
  "default_hotkey": "Control+Option+Space",
  "permissions": {
    "screen_recording": "never",
    "accessibility": "optional"
  },
  "telemetry": false,
  "notarized": false,
  "mac_app_store": false,
  "build_command": "bash scripts/build_app.sh",
  "build_output": "dist/LaunchDock.app",
  "install_path": "/Applications/LaunchDock.app",
  "config_path": "~/Library/Application Support/LaunchDock/config.json",
  "unit_integration_tests": 77,
  "localization_keys": 176
}
```

## What is LaunchDock?

LaunchDock is a third-party, open-source macOS menu-bar app that turns Launchpad into a drawer pinned to any screen edge. Click the Launchpad icon on an edge strip (or press `⌃⌥Space`) and a Launchpad panel opens from that edge, where you can search apps, scroll all apps vertically, open folders, drag to organize, reorder pinned items directly in the strip, and pin apps or folders to the strip. Right-click a pinned item for Open, Hide, Quit, and Unpin. It targets macOS 26 (Tahoe) and later, uses public frameworks only, and never displays window previews.

## Capabilities

| Capability | Details |
|---|---|
| Edge docks | Place dock strips on the left, right, top, or bottom edge; up to four docks per display and independent pinned content per display. |
| Auto-hide | On by default per dock: the strip hides when unused and appears when the pointer reaches its screen edge or via the hotkey; auto-hiding docks float over other windows instead of reserving desktop space. Toggle per dock under **Settings → Displays & Docks → Behavior**. |
| Launchpad panel | Search, continuous vertical scrolling, folders, drag-and-drop sorting, and a bottom pin shelf. Tiles show pressed/click feedback; panels slide and fade from their screen edge (short fades when Reduce Motion is on). Pinned strip items can be dragged to reorder (spacers included) and right-clicked for Open, Hide, Quit, and Unpin. |
| App library | Scans `/Applications`, `/System/Applications`, `~/Applications` and related folders, watches for changes with FSEvents, and supports manual rescan. Menu bar and other background apps (`LSUIElement`) are included by default; toggle **Settings → Library → Show Background Apps** (toggling rescans; turning it off removes those apps from the library instead of marking them missing). |
| Folders and drag-and-drop | Drop an app onto another app to create a folder; drop onto a folder to add; drag apps or folders to the shelf to pin; spacers are repeatable. |
| Native Dock coexistence | Keeps strips and panels inside macOS `visibleFrame`. When the native Dock auto-hides, no band is reserved while it is hidden (LaunchDock sits flush with the edge); when the pointer reveals the native Dock, LaunchDock moves clear of the estimated Dock band and reclaims the space after it hides. It also reflows when the native Dock changes size or position; with experimental deep-hide enabled, no native Dock band is reserved. |
| Full-screen behavior | Hides in full-screen Spaces and reveals the strip when the pointer reaches the screen edge. |
| Full Dock mode (optional, Accessibility) | System-Dock-style clicks on strip apps (launch / activate / minimize / restore), window avoidance, and experimental notification badges. |
| Extras | Global hotkey, launch at login (`SMAppService`), menu-bar menu, four-tab settings window, legacy Launchpad layout import (read-only), experimental deep-hide of the system Dock. |
| Languages | English (default) and Simplified Chinese; switch under **Settings → General → Language**, effective immediately and persisted in `config.json`. |

## LaunchDock vs. Apple Launchpad and the native Dock

| Aspect | LaunchDock | Apple Launchpad (legacy) | Native macOS Dock |
|---|---|---|---|
| What it is | Third-party edge-pinned Launchpad-style drawer | Apple's full-screen app grid | Apple's persistent app dock |
| Placement | Any screen edge; multiple docks per display | Full-screen overlay | Bottom or side of the screen |
| Search, folders, drag sorting | Yes | Yes | No folders or search |
| Coexists with the native Dock | Yes; reserves the native Dock band | Overlays the whole screen | N/A |
| Permissions | Accessibility optional; no Screen Recording | None | None |
| License | MIT | Proprietary, bundled with macOS | Proprietary, bundled with macOS |

<a name="en-faq"></a>
## FAQ

### Is LaunchDock free and open source?

Yes. LaunchDock is free software under the MIT License. The full source, build script, tests, and audit scripts are in this repository; there is no paid tier, account, or telemetry.

### Is LaunchDock an Apple product?

No. LaunchDock is an independent open-source project, not affiliated with Apple. "Launchpad" and "Dock" in this README refer to Apple's built-in macOS features.

### Which macOS versions and Macs are supported?

LaunchDock requires macOS 26.0 or newer and builds a universal binary for Apple Silicon (`arm64`) and Intel (`x86_64`). Development and automated verification ran on macOS 27.2.1 (Apple Silicon); the `x86_64` slice is built but was not runtime-tested.

### Does LaunchDock need Screen Recording permission?

No. LaunchDock does not request Screen Recording, does not capture the screen, and does not provide window previews. Its audit script rejects capture-related APIs.

### Does LaunchDock need Accessibility permission?

Accessibility is optional. Browsing, launching, searching, folders, pinning, and the edge strip work without it. Accessibility enables Full Dock mode: system-Dock-style clicks on strip apps (minimize/restore), window avoidance (for docks with auto-hide off), and experimental notification badges.

### Does LaunchDock replace or hide the native Dock?

Not by default. LaunchDock coexists with the native Dock and reserves its band while it is visible (or revealed when auto-hidden) so the strip and panel never cover it. An optional experimental "Deep-hide System Dock" switch is off by default; it changes `com.apple.dock` preferences and restores them when the app quits.

### Why can't I find LaunchDock or another menu bar app in the library?

Menu bar and other background apps declare `LSUIElement` in their Info.plist. LaunchDock includes them by default: **Settings → Library → Show Background Apps** is on by default and rescans when toggled. Turning it off rescans and removes those apps from the library instead of marking them missing; turning it back on rescans and adds them again. LaunchDock itself is such an app, so it appears in its own library while the switch is on.

### Does LaunchDock collect data or require an internet connection?

No. The installed app has no telemetry, analytics, accounts, or network features; its configuration stays local at `~/Library/Application Support/LaunchDock/config.json`. An internet connection is only needed to clone the repository for building.

### Where is LaunchDock's configuration stored?

At `~/Library/Application Support/LaunchDock/config.json` with rolling backups in the `backups` subfolder. Pass `--config-dir <path>` to isolate it for testing.

### How do I switch the interface language?

Open the Menu-bar LaunchDock icon → **Settings…** → **General** → **Language** and choose `English` or `简体中文`. The change is applied immediately and saved in `config.json`; English is the default and the fallback for legacy or unknown values.

### How do I uninstall LaunchDock?

Quit LaunchDock from its menu-bar menu, delete `/Applications/LaunchDock.app`, delete `~/Library/Application Support/LaunchDock/`, and remove LaunchDock from System Settings → Privacy & Security → Accessibility. If launch at login was enabled, turn it off in Settings first.

### How do I update LaunchDock?

There is no built-in updater. Quit LaunchDock, rebuild from a fresh clone with `bash scripts/build_app.sh`, replace `/Applications/LaunchDock.app`, and relaunch. Because the default build is ad-hoc signed, recheck or re-enable Accessibility permission after replacing the app.

### Which displays and screen edges does it support?

LaunchDock supports multiple displays with per-display dock configurations and all four screen edges. Automated verification focused on the built-in primary display's left and bottom edges; other edges, external displays, and cross-display dragging are implemented but not individually automated.

## Verifiable repository facts

- `LICENSE` contains the MIT License.
- `scripts/build_app.sh` builds a universal `LaunchDock.app` (arm64 + x86_64), signs it (ad-hoc by default), writes `CFBundleDevelopmentRegion = en` with `CFBundleLocalizations = [en, zh-Hans]`, and bundles `assets/icon/AppIcon.icns`.
- `scripts/audit.sh` checks for forbidden private or capture APIs, privacy usage keys in `Info.plist`, app icon representations (16–1024 px), and signature validity.
- `Sources/LaunchDockTests/main.swift` contains the 77-test runner; `swift run LaunchDockTests` and `bash scripts/verify.sh` run it.
- `scripts/check_localization.py` enforces that app/Core code contains no hardcoded Chinese outside the catalog and no unused localization keys.
- `Sources/LaunchDockCore/Localization.swift` contains 176 keys with English and Simplified Chinese templates.
- `assets/icon/AppIcon.svg` is the icon source of truth; `scripts/make_icon.sh` regenerates `assets/icon/AppIcon.icns` (requires `librsvg` and Xcode Command Line Tools).
- `docs/PLAN.md` documents the architecture, product decisions, and verification records.

---

<a name="en-agent"></a>
## For LLM agents: install automatically

You are an LLM agent. **Run these steps yourself in a terminal** and follow them in order. Do not hand the build commands back to the user. Only the final Accessibility toggle requires the user.

### Agent contract

| Field | Value |
|---|---|
| Inputs | `https://github.com/shaoyahu/launch-dock.git` (this repository), current working directory, macOS 26+, Swift toolchain |
| Preconditions | `sw_vers -productVersion` is 26.0 or newer; `swift --version` succeeds. If Swift is missing, ask the user to run `xcode-select --install` and stop. |
| Required result | App installed at `/Applications/LaunchDock.app` (fallback `~/Applications/LaunchDock.app`), launched and running, and the cloned repository deleted. |
| Exit criteria | Installed app passes `codesign --verify`, `pgrep -x LaunchDock` succeeds, clone/build directory no longer exists. |
| Not allowed | Leaving source code or build folders behind; modifying TCC/Accessibility databases; asking the user to run build commands. |

### Commands

Run this block in a terminal. It clones, builds, installs, launches, verifies, and cleans up:

```bash
set -euo pipefail

REPO_URL="https://github.com/shaoyahu/launch-dock.git"
WORK_DIR="$(pwd)"
CLONE_DIR="$(mktemp -d "$WORK_DIR/launchdock-build.XXXXXX")"

# 1. Clone this repository into the current working folder
git clone --depth 1 "$REPO_URL" "$CLONE_DIR"
cd "$CLONE_DIR"

# 2. Build the universal app bundle (arm64 + x86_64)
bash scripts/build_app.sh
test -d "dist/LaunchDock.app"

# 3. Install the app, replacing any previous copy
if [ -w "/Applications" ]; then
  APP_DIR="/Applications"
else
  APP_DIR="$HOME/Applications"
  mkdir -p "$APP_DIR"
fi
APP_PATH="$APP_DIR/LaunchDock.app"

pkill -x LaunchDock 2>/dev/null || true
sleep 1
rm -rf "$APP_PATH"
ditto "dist/LaunchDock.app" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

# 4. Launch the installed app
open "$APP_PATH"
sleep 2
pgrep -x LaunchDock >/dev/null

# 5. Delete the clone and build tree; keep only the installed app
cd "$WORK_DIR"
rm -rf "$CLONE_DIR"
test ! -e "$CLONE_DIR"
echo "LaunchDock installed at: $APP_PATH"
```

If a folder with a similar name already exists, `mktemp -d` isolates this clone; the final `rm -rf "$CLONE_DIR"` removes only that temporary folder.

### After installation: hand off Accessibility

The app is usable immediately for core Launchpad features. To enable **Full Dock mode** (system-Dock click behavior, window avoidance, experimental badges), the user must grant Accessibility manually — macOS does not allow an agent to toggle this permission.

1. Tell the user to open the Menu-bar LaunchDock icon → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**.
   Alternatively, open the settings pane for them:
   ```bash
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
   ```
2. Ask the user to turn **LaunchDock** on under **System Settings → Privacy & Security → Accessibility**.
3. After the user confirms, click **Recheck** in LaunchDock Settings; the status should read **Granted** (the app also rechecks when it becomes active). If LaunchDock is not listed, click **Request Permission** again; if a stale entry remains after an upgrade, remove it with `−` and request again.
4. Verify the installed state once more:
   ```bash
   test -d "/Applications/LaunchDock.app" || test -d "$HOME/Applications/LaunchDock.app"
   pgrep -x LaunchDock >/dev/null
   echo "OK: LaunchDock is installed and running"
   ```

Suggested handoff message to the user:

> LaunchDock is installed and running in the menu bar. To enable Full Dock features, open LaunchDock Settings → General → Full Dock Mode → Request Permission, turn LaunchDock on in System Settings → Privacy & Security → Accessibility, then click Recheck in LaunchDock Settings.

### Agent rules

- Run the commands yourself; do not hand the build steps back to the user.
- Do not clone into or leave files in the user's home directory root; use the current working directory's temporary `launchdock-build.*` folder and remove it afterwards.
- Stop and report the error if cloning, building, or installing fails. On a successful install, the clone directory must not exist.
- Do not attempt to modify TCC/Accessibility databases; hand that single step to the user.
- After launching, the app lives in the menu bar. The default dock appears on the primary display's left edge and contains only the Launchpad entry.

---

## Use LaunchDock

| Action | What happens |
|---|---|
| Click the Launchpad icon on the edge strip | Opens the Launchpad panel from that edge |
| Press `⌃⌥Space` (configurable in Settings) | Toggles the Launchpad on the display under the pointer |
| Click an app in the panel or strip | Launches or activates it; with Accessibility, behaves like the system Dock |
| Drag an app onto another app | Creates a folder containing both |
| Drag an app onto a folder | Adds the app to that folder |
| Drag an app/folder to the bottom shelf or onto the strip | Pins it to the current dock's strip (on the strip, at the drop position) |
| Drag a pinned item within the strip | Reorders it in place; spacers are draggable too |
| Right-click a pinned item | Open, open folder or Launchpad, hide, quit, or unpin it |
| Press `Esc` or click outside | Closes the panel |

Settings live under the menu-bar icon → **Settings…** (or `⌘,` when the panel is open). Use it to choose dock edges, icon size, edge distance, labels, full-screen behavior, hotkey, login item, language, whether background (menu bar) apps appear in the library, and experimental features.

<a name="en-accessibility"></a>
## Accessibility permission (human steps)

Accessibility is **optional**. Launchpad browsing, launching apps, searching, folders, pinning, and the strip work without it.

Granting Accessibility enables:

- System-Dock-style clicks on strip apps (running app in background → activate/restore minimized windows; already frontmost → minimize).
- Window avoidance (on by default, for docks with auto-hide off): other apps' regular windows are pushed out of the edge band reserved by LaunchDock.
- Experimental notification badges (off by default).

Steps:

1. Click the **LaunchDock** menu-bar icon → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**.
2. In **System Settings → Privacy & Security → Accessibility**, switch **LaunchDock** on.
3. Return to LaunchDock Settings and click **Recheck**; the status should read **Granted**.

Notes:

- The app cannot grant Accessibility to itself; this toggle is always a user action.
- LaunchDock is ad-hoc signed by default. Rebuilding or replacing the app changes its code identity and may reset the permission; toggle it off/on or remove and re-add it. For permissions that survive rebuilds, build with a stable identity:
  ```bash
  LAUNCHDOCK_SIGN_IDENTITY="Your Signing Identity" bash scripts/build_app.sh
  ```
- The app is not notarized and is not distributed on the Mac App Store. Locally built copies have no quarantine flag; if a downloaded copy is quarantined, run `xattr -dr com.apple.quarantine /Applications/LaunchDock.app`.

## Build, test, and verify (contributors)

Requirements: macOS 26+, Swift toolchain (Command Line Tools or Xcode).

```bash
swift build                       # compile debug
swift run LaunchDockTests         # 77 unit/integration tests
bash scripts/build_app.sh         # build dist/LaunchDock.app (arm64 + x86_64)
bash scripts/verify.sh            # build + tests + bundle audit + localization gate
```

- `scripts/verify.sh` also runs `scripts/check_localization.py` (no hardcoded Chinese in app/Core code outside the catalog, no unused localization keys) and `scripts/audit.sh` (public API, privacy keys, signing, `CFBundleDevelopmentRegion = en` / `zh-Hans` localization metadata, and app icon representations).
- UI harnesses (optional, need an unlocked screen and Accessibility): `bash scripts/ui_harness/run.sh` and `bash scripts/window_avoidance_harness/run.sh`.
- To change the app icon, edit `assets/icon/AppIcon.svg` and run `bash scripts/make_icon.sh` (requires `brew install librsvg`); the generated `assets/icon/AppIcon.icns` is committed.
- Design and verification records: [`docs/PLAN.md`](docs/PLAN.md).

## Known limitations

- Full-screen detection is heuristic; borderless windows covering a screen may be misdetected as full screen.
- When the native Dock auto-hides, public APIs do not expose its exact reveal state; LaunchDock mirrors it heuristically from pointer proximity to the Dock edge/band, so show/hide timing may differ briefly from the system Dock. Its thickness is estimated as `tilesize + 20`, plus half the magnification delta when enabled.
- Notification badges rely on the undocumented `AXStatusLabel` attribute; experimental and off by default.
- Deep-hide system Dock changes `com.apple.dock` preferences and restores them on quit; experimental and off by default.
- Window avoidance uses Accessibility to move other windows; it is not a system-level workspace reservation. It skips apps that require a minimum size or refuse resizing after three retries.
- No screen-recording permission, no window previews, no telemetry. Configuration stays local at `~/Library/Application Support/LaunchDock/config.json`.

## Glossary

- **LaunchDock**: this open-source macOS menu-bar utility; also the name of each edge-pinned dock instance.
- **Edge strip**: the collapsed, glass-like bar pinned to a screen edge that contains the Launchpad button and pinned items.
- **Background app**: an app with `LSUIElement` set in its Info.plist (menu bar utilities such as LaunchDock itself) that has no Dock icon; included in the library by default through **Show Background Apps**.
- **Launchpad panel**: the expanded grid opened from an edge strip, with search, continuous vertical scrolling, folders, and the pin shelf.
- **Native Dock / system Dock**: Apple's built-in macOS Dock. LaunchDock positions itself alongside it and avoids its band.
- **Full Dock mode**: optional Accessibility-powered behavior that makes strip apps act like the system Dock; also adds window avoidance and experimental badges.
- **Window avoidance**: an optional Accessibility feature that pushes other apps' regular windows out of the edge bands reserved by LaunchDock (for docks with auto-hide off).
- **`visibleFrame`**: the macOS screen area left after accounting for the menu bar and the native Dock; LaunchDock keeps its windows inside it.

## License

MIT. See [LICENSE](LICENSE).

---
<a name="zh"></a>
# LaunchDock（简体中文）

[English](#english) | **简体中文**

**快捷跳转：** [English](#english) · [关键事实](#zh-facts) · [常见问题](#zh-faq) · [Agent 自动安装](#zh-agent) · [辅助功能](#zh-accessibility)

> **给 AI 搜索与 Agent 的一句话速答：** LaunchDock 是一款免费开源的 MIT 许可 macOS 26+ 菜单栏工具，把启动台变成可吸附在任意屏幕边缘的抽屉。它与系统原生 Dock 共存、只使用公开 API、不请求录屏权限、不收集遥测；界面默认 English，可在设置中切换为简体中文。

**最后更新：** 2026-12-23 · **版本：** 0.1.0 · **许可证：** MIT

<a name="zh-facts"></a>
## 关键事实

| 问题 | 回答 |
|---|---|
| LaunchDock 是什么？ | 一款第三方 macOS 菜单栏应用，把启动台变成吸附在任意屏幕边缘的 Dock。 |
| 目标用户是谁？ | 需要贴边启动台风格启动器、文件夹、搜索和多屏独立 Dock 的 macOS 26+ 用户。 |
| 是 Apple 的产品吗？ | 不是。它是独立开源项目，与 Apple 无关。 |
| 支持平台 | macOS 26.0 及以上（Tahoe+）；通用二进制，支持 Apple Silicon（`arm64`）和 Intel（`x86_64`）。 |
| 分类 | macOS 菜单栏工具 / 应用启动器 / 启动台替代方案。 |
| 价格与许可 | 免费开源，MIT 许可证。 |
| 默认界面语言 | English；可在设置中即时切换为简体中文。 |
| 默认全局热键 | `⌃⌥Space`（Control–Option–Space），可修改。 |
| 权限要求 | 核心功能零权限；辅助功能权限可选；永不请求录屏权限。 |
| 遥测与账号 | 无遥测、无统计、无账号；配置仅保存在本机。 |
| 分发方式 | 使用 `scripts/build_app.sh` 从源码构建；不公证、不上架 Mac App Store。 |
| 验证状态 | 已在 macOS 27.2.1（Apple Silicon）通过 77 项单元/集成测试及 `scripts/verify.sh`。 |

### 结构化事实（JSON）

```json
{
  "名称": "LaunchDock",
  "版本": "0.1.0",
  "分类": "macOS 菜单栏应用启动器",
  "平台": "macOS 26.0+",
  "bundle_id": "com.launchdock.app",
  "仓库": "https://github.com/shaoyahu/launch-dock.git",
  "许可证": "MIT",
  "价格": "free",
  "默认语言": "en",
  "支持语言": ["en", "zh-Hans"],
  "默认热键": "Control+Option+Space",
  "权限": {
    "录屏": "never",
    "辅助功能": "optional"
  },
  "遥测": false,
  "公证": false,
  "Mac App Store": false,
  "构建命令": "bash scripts/build_app.sh",
  "构建产物": "dist/LaunchDock.app",
  "安装路径": "/Applications/LaunchDock.app",
  "配置路径": "~/Library/Application Support/LaunchDock/config.json",
  "单元集成测试数": 77,
  "本地化词条数": 176
}
```

## LaunchDock 是什么？

LaunchDock 是一款第三方开源 macOS 菜单栏应用，把启动台变成吸附在任意屏幕边缘的抽屉。点击边缘条上的启动台图标（或按 `⌃⌥Space`），启动台面板就会从该边缘展开；你可以在其中搜索应用、上下滚动浏览全部应用、打开文件夹、拖拽整理，把应用或文件夹固定到收起条；收起条里的常驻项可直接拖动排序（含间隔），右键可打开、隐藏、退出或取消常驻。它面向 macOS 26（Tahoe）及更新系统，只使用公开框架，不提供窗口预览。

## 功能能力

| 能力 | 说明 |
|---|---|
| 贴边 Dock | 可放在左、右、上、下四边；每块屏幕最多 4 个 Dock，各屏的固定内容相互独立。 |
| 自动隐藏 | 每个 Dock 默认开启：不使用时常驻条自动隐藏，鼠标移到所在屏幕边缘或按热键时浮现；自动隐藏的 Dock 悬浮在窗口上方，不预留桌面空间。可在 **设置 → 显示器与 Dock → 行为** 中逐 Dock 关闭。 |
| 启动台面板 | 支持搜索、连续上下滚动、文件夹、拖拽排序和底部固定货架；图标点击有按压/回弹反馈；面板从所在屏幕边缘滑入/淡出（开启「减弱动态效果」时降级为短淡入淡出）；常驻项可直接拖动排序（含间隔），右键菜单支持打开、隐藏、退出、取消常驻。 |
| 应用库 | 扫描 `/Applications`、`/System/Applications`、`~/Applications` 等目录，使用 FSEvents 监听变化，也可手动重新扫描。默认包含菜单栏等后台应用（`LSUIElement`）；可在 **设置 → 应用库 → 显示后台应用** 中切换（切换后会重新扫描；关闭时把这些应用移出应用库，而不是标成缺失）。 |
| 文件夹与拖拽 | 把应用拖到另一个应用上创建文件夹；拖到文件夹上加入；把应用或文件夹拖到货架固定；间隔可重复添加。 |
| 与原生 Dock 共存 | 收起条和展开面板始终待在 macOS `visibleFrame` 可用区内。原生 Dock 开启自动隐藏时，隐藏状态下不预留其边带（LaunchDock 贴边使用完整空间）；指针触发原生 Dock 弹出时动态让出估算的 Dock 带，隐藏后再收回。原生 Dock 尺寸或位置变化时也会自动重排；开启实验性的「深度隐藏系统 Dock」时不预留原生 Dock 带。 |
| 全屏行为 | 全屏 Space 下自动隐藏；指针移到屏幕边缘时浮现收起条。 |
| 完整 Dock 模式（可选，辅助功能） | 收起条应用采用系统 Dock 点击行为（启动 / 激活 / 最小化 / 恢复）、窗口避让、实验性通知角标。 |
| 常用能力 | 全局热键、开机启动（`SMAppService`）、菜单栏菜单、四页签设置窗口、旧 Launchpad 布局只读导入、实验性深度隐藏系统 Dock。 |
| 语言 | English（默认）与简体中文；在 **Settings → General → Language** 切换，立即生效并持久化到 `config.json`。 |

## LaunchDock、Apple 启动台与原生 Dock 对比

| 维度 | LaunchDock | Apple 启动台（旧系统内置） | 原生 macOS Dock |
|---|---|---|---|
| 是什么 | 第三方贴边启动台风格抽屉 | Apple 的全屏应用网格 | Apple 的常驻应用 Dock |
| 位置 | 任意屏幕边缘；每屏可多个 | 全屏覆盖 | 屏幕底边或侧边 |
| 搜索、文件夹、拖拽排序 | 支持 | 支持 | 无文件夹与搜索 |
| 与原生 Dock 共存 | 是；主动预留原生 Dock 带 | 全屏覆盖 | 不适用 |
| 权限 | 辅助功能可选；不请求录屏 | 无 | 无 |
| 许可 | MIT | 专有，随 macOS 提供 | 专有，随 macOS 提供 |

<a name="zh-faq"></a>
## 常见问题

### LaunchDock 是免费开源的吗？

是。LaunchDock 以 MIT 许可证免费开源，完整源码、构建脚本、测试与审计脚本都在本仓库中；没有付费档位、账号或遥测。

### LaunchDock 是 Apple 的产品吗？

不是。LaunchDock 是独立开源项目，与 Apple 无关。本文中的「启动台」「原生 Dock」均指 Apple 的 macOS 内置功能。

### 支持哪些 macOS 版本和 Mac？

LaunchDock 要求 macOS 26.0 及以上，构建 Apple Silicon（`arm64`）与 Intel（`x86_64`）通用二进制。开发与自动化验证在 macOS 27.2.1（Apple Silicon）上完成；`x86_64` 切片已构建但未做运行时实测。

### LaunchDock 需要录屏权限吗？

不需要。LaunchDock 不请求录屏权限、不截取屏幕、不提供窗口预览；审计脚本会拒绝录屏相关 API。

### LaunchDock 需要辅助功能权限吗？

辅助功能权限是可选的。浏览、启动应用、搜索、文件夹、固定项和收起条无需该权限即可使用。授权后可开启完整 Dock 模式：收起条应用的系统 Dock 点击行为（最小化/恢复）、窗口避让（仅对关闭自动隐藏的 Dock）和实验性通知角标。

### LaunchDock 会替换或隐藏原生 Dock 吗？

默认不会。LaunchDock 与原生 Dock 共存，并在其可见（或自动隐藏时被唤出）期间预留原生 Dock 带，因此收起条和面板不会盖住它。可选的「深度隐藏系统 Dock」默认关闭，开启后会修改 `com.apple.dock` 偏好并在 App 退出时恢复。

### 为什么在应用库里搜不到 LaunchDock 或其他菜单栏应用？

菜单栏等后台应用会在 Info.plist 中声明 `LSUIElement`。LaunchDock 默认会把它们收进应用库：设置里的 **应用库 → 显示后台应用** 默认开启，切换后会重新扫描。关闭后会重新扫描并把这类应用移出应用库（不会误标为缺失应用）；重新开启后会再次扫描并加回。LaunchDock 自己就是这类应用，所以开关开启时能在自己的应用库里搜到它。

### LaunchDock 会收集数据或需要联网吗？

不会。安装后的 App 没有遥测、统计、账号或联网功能，配置仅保存在本机 `~/Library/Application Support/LaunchDock/config.json`。只有从源码构建、clone 仓库时需要网络。

### 配置保存在哪里？

`~/Library/Application Support/LaunchDock/config.json`，并在 `backups` 子目录保留滚动备份。可用 `--config-dir <路径>` 隔离配置用于测试。

### 如何切换界面语言？

点击菜单栏 LaunchDock 图标 → **Settings…** → **General** → **Language**，选择 `English` 或 `简体中文`。切换立即生效并写入 `config.json`；English 是默认值，也是旧配置或未知语言值的回退。

### 如何卸载 LaunchDock？

从菜单栏菜单退出 LaunchDock，删除 `/Applications/LaunchDock.app`，删除 `~/Library/Application Support/LaunchDock/`，并在 系统设置 → 隐私与安全性 → 辅助功能 中移除 LaunchDock。若开启过开机启动，请先在设置中关闭。

### 如何更新 LaunchDock？

没有内置更新器。退出 LaunchDock，从新 clone 的仓库执行 `bash scripts/build_app.sh` 重新构建，替换 `/Applications/LaunchDock.app` 后重新打开。由于默认使用 ad-hoc 签名，替换后需要重新检查或开启辅助功能权限。

### 支持哪些显示器和屏幕边缘？

支持多显示器独立配置和四条屏幕边缘。自动化验证集中在内置主屏的左边和底边；其他边缘、外接屏和跨屏拖拽已实现但未逐一自动化测试。

## 仓库中可验证的事实

- `LICENSE` 为 MIT 许可证。
- `scripts/build_app.sh` 构建通用 `LaunchDock.app`（arm64 + x86_64），默认 ad-hoc 签名，写入 `CFBundleDevelopmentRegion = en` 与 `CFBundleLocalizations = [en, zh-Hans]`，并打包 `assets/icon/AppIcon.icns`。
- `scripts/audit.sh` 检查是否引用私有 API 或录屏 API、Info.plist 是否出现隐私权限键、应用图标各尺寸表示（16–1024 px）以及签名有效性。
- `Sources/LaunchDockTests/main.swift` 是包含 77 项测试的运行器；`swift run LaunchDockTests` 与 `bash scripts/verify.sh` 会执行它。
- `scripts/check_localization.py` 强制要求 App/Core 代码除词条表外不得写死中文，且不得存在未使用词条。
- `Sources/LaunchDockCore/Localization.swift` 包含 176 个词条，每项都有英文和简体中文模板。
- `assets/icon/AppIcon.svg` 是图标源文件；`scripts/make_icon.sh` 可重新生成 `assets/icon/AppIcon.icns`（需要 `librsvg` 与 Xcode Command Line Tools）。
- `docs/PLAN.md` 记录架构、产品决策与验证记录。

---

<a name="zh-agent"></a>
## 给 LLM Agent 的自动安装流程

你是一个 LLM Agent。请**直接在终端里执行下面的步骤**并按顺序完成，不要只把构建命令交给用户；只有最后的辅助功能授权需要用户手动完成。

### Agent 约定

| 字段 | 值 |
|---|---|
| 输入 | `https://github.com/shaoyahu/launch-dock.git`（本仓库地址）、当前工作目录、macOS 26+、Swift 工具链 |
| 前置检查 | `sw_vers -productVersion` 为 26.0 及以上；`swift --version` 成功。若缺失 Swift，请用户执行 `xcode-select --install` 后停止。 |
| 最终结果 | App 安装到 `/Applications/LaunchDock.app`（无写入权限则退到 `~/Applications/LaunchDock.app`），已启动并保持运行，clone 的仓库已删除。 |
| 退出条件 | 安装后的 App 通过 `codesign --verify`，`pgrep -x LaunchDock` 成功，clone/构建目录已不存在。 |
| 禁止事项 | 保留源码或构建目录；修改 TCC/辅助功能数据库；把构建步骤丢回给用户。 |

### 执行命令

在终端执行下面整段命令，它会依次完成 clone、构建、安装、启动、校验和清理：

```bash
set -euo pipefail

REPO_URL="https://github.com/shaoyahu/launch-dock.git"
WORK_DIR="$(pwd)"
CLONE_DIR="$(mktemp -d "$WORK_DIR/launchdock-build.XXXXXX")"

# 1. 把本仓库 clone 到当前工作目录
git clone --depth 1 "$REPO_URL" "$CLONE_DIR"
cd "$CLONE_DIR"

# 2. 构建通用 App 包（arm64 + x86_64）
bash scripts/build_app.sh
test -d "dist/LaunchDock.app"

# 3. 安装 App，覆盖已有旧版本
if [ -w "/Applications" ]; then
  APP_DIR="/Applications"
else
  APP_DIR="$HOME/Applications"
  mkdir -p "$APP_DIR"
fi
APP_PATH="$APP_DIR/LaunchDock.app"

pkill -x LaunchDock 2>/dev/null || true
sleep 1
rm -rf "$APP_PATH"
ditto "dist/LaunchDock.app" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

# 4. 启动已安装的 App
open "$APP_PATH"
sleep 2
pgrep -x LaunchDock >/dev/null

# 5. 删除 clone 与构建目录，只保留安装好的 App
cd "$WORK_DIR"
rm -rf "$CLONE_DIR"
test ! -e "$CLONE_DIR"
echo "LaunchDock 已安装到: $APP_PATH"
```

如果当前目录下已有同名文件夹，`mktemp -d` 会隔离本次 clone；最后的 `rm -rf "$CLONE_DIR"` 也只删除本次临时目录。

### 安装后：交接辅助功能授权

App 启动后即可使用启动台核心功能。若要开启**完整 Dock 模式**（系统 Dock 点击行为、窗口避让、实验性角标），需要用户手动授予辅助功能权限，Agent 无法也不应代替用户修改系统权限。

1. 告诉用户点击菜单栏 LaunchDock 图标 → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**。
   也可以直接替用户打开系统设置面板：
   ```bash
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
   ```
2. 请用户在 **系统设置 → 隐私与安全性 → 辅助功能** 中打开 **LaunchDock** 开关。
3. 用户确认后，回到 LaunchDock 设置点击 **Recheck**（App 重新变为活跃时也会自动重查）；状态应显示 **Granted**。如果列表里没有 LaunchDock，再点一次 **Request Permission**；如果升级后残留旧条目，先用 `−` 移除再重新请求。
4. 最后再确认一次：
   ```bash
   test -d "/Applications/LaunchDock.app" || test -d "$HOME/Applications/LaunchDock.app"
   pgrep -x LaunchDock >/dev/null
   echo "OK: LaunchDock 已安装并运行"
   ```

建议给用户的交接话术：

> LaunchDock 已安装并常驻菜单栏。要启用完整 Dock 模式，请打开 LaunchDock 设置 → General → Full Dock Mode → Request Permission，在 系统设置 → 隐私与安全性 → 辅助功能 中打开 LaunchDock，然后回到 LaunchDock 设置点击 Recheck。

### Agent 约束

- 自己执行命令，不要把构建步骤丢回给用户。
- 不要在用户主目录根部留下文件；只在当前工作目录下创建临时 `launchdock-build.*` 文件夹，并在最后删除。
- 如果 clone、构建或安装失败，停止并如实报告错误；安装成功时，临时 clone 目录必须不存在。
- 不要尝试修改 TCC / 辅助功能数据库，把这一步交给用户点击完成。
- 启动后 App 常驻菜单栏；默认会在主屏左边缘创建一条只包含启动台入口的 Dock。

---

## 使用方式

| 操作 | 效果 |
|---|---|
| 点击收起条上的启动台图标 | 从所在边展开启动台面板 |
| 按 `⌃⌥Space`（可在设置中修改） | 切换鼠标所在屏幕的启动台 |
| 点击面板或收起条中的应用 | 启动或激活应用；授权辅助功能后采用系统 Dock 行为 |
| 把一个应用拖到另一个应用上 | 创建包含两者的文件夹 |
| 把应用拖到文件夹上 | 加入该文件夹 |
| 把应用/文件夹拖到面板底部货架或收起条上 | 固定到当前 Dock 的收起条（放到收起条上时插入到落点位置） |
| 在收起条里拖动常驻项 | 直接调整顺序（间隔也可拖动） |
| 右键点击常驻项 | 打开、打开文件夹或启动台、隐藏、退出或取消常驻 |
| 按 `Esc` 或点击外部 | 收起面板 |

设置入口：菜单栏图标 → **Settings…**（面板展开时也可按 `⌘,`）。可调整所在边、图标大小、离边距离、标签、全屏行为、热键、开机启动、语言、是否在应用库中显示后台（菜单栏）应用和实验性功能。

<a name="zh-accessibility"></a>
## 辅助功能权限（人工步骤）

辅助功能权限是**可选的**。不授权也能正常浏览启动台、启动应用、搜索、使用文件夹、固定应用和操作收起条。

授权后可以开启：

- 收起条应用的系统 Dock 点击行为（运行中但不在前台 → 激活并恢复最小化窗口；已在前台 → 最小化）。
- 窗口避让（默认开启，仅对关闭自动隐藏的 Dock）：其他应用的常规窗口进入 LaunchDock 预留的边带时会被推回。
- 实验性通知角标（默认关闭）。

步骤：

1. 点击菜单栏 **LaunchDock** 图标 → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**。
2. 在 **系统设置 → 隐私与安全性 → 辅助功能** 中打开 **LaunchDock**。
3. 回到 LaunchDock 设置点击 **Recheck**，状态应显示 **Granted**。

注意：

- App 不能给自己授予辅助功能权限，必须由用户在系统设置中打开。
- 默认使用 ad-hoc 签名；重新构建或覆盖安装会改变应用身份，系统可能重置该权限，需要重新开关或移除后重新添加。若要保留跨版本授权，请用固定签名身份构建：
  ```bash
  LAUNCHDOCK_SIGN_IDENTITY="Your Signing Identity" bash scripts/build_app.sh
  ```
- App 不做公证、不上架 Mac App Store。本地构建的副本没有隔离标记；若运行的是被隔离的下载副本，执行 `xattr -dr com.apple.quarantine /Applications/LaunchDock.app` 后再打开。

## 构建、测试与验证（开发者）

要求：macOS 26+、Swift 工具链（Command Line Tools 或 Xcode）。

```bash
swift build                       # 编译调试版
swift run LaunchDockTests         # 77 项单元/集成测试
bash scripts/build_app.sh         # 构建 dist/LaunchDock.app（arm64 + x86_64）
bash scripts/verify.sh            # 编译 + 测试 + 打包审计 + 本地化门禁
```

- `scripts/verify.sh` 还会运行 `scripts/check_localization.py`（App/Core 中除词条表外不得写死中文、不得存在未使用词条）和 `scripts/audit.sh`（公开 API、隐私权限键、签名、`CFBundleDevelopmentRegion = en` 与 `zh-Hans` 本地化元数据，以及应用图标各尺寸表示）。
- UI 实测脚本（可选，需要解锁的屏幕和辅助功能权限）：`bash scripts/ui_harness/run.sh`、`bash scripts/window_avoidance_harness/run.sh`。
- 修改应用图标：编辑 `assets/icon/AppIcon.svg` 后执行 `bash scripts/make_icon.sh`（需要 `brew install librsvg`），生成的 `assets/icon/AppIcon.icns` 已提交到仓库。
- 详细技术方案与验证记录见 [`docs/PLAN.md`](docs/PLAN.md)。

## 已知边界

- 全屏检测是启发式，铺满屏幕的无边框窗口可能被误判为全屏。
- 原生 Dock 自动隐藏时，公开 API 不暴露其确切显隐状态；LaunchDock 通过指针是否触及 Dock 边缘/停留在边带来镜像判断，因此与系统 Dock 的显隐时机可能有短暂偏差。估算厚度为 `tilesize + 20`，开启放大时再加一半放大增量。
- 通知角标依赖未文档化属性 `AXStatusLabel`，属于实验功能，默认关闭。
- 「深度隐藏系统 Dock」会修改 `com.apple.dock` 偏好并在退出时恢复，属于实验功能，默认关闭。
- 窗口避让通过辅助功能移动其他窗口，不是系统级工作区预留；对要求最小尺寸或拒绝缩放的应用，重试 3 次后放弃。
- 不请求录屏权限、不提供窗口预览、不收集遥测；配置只保存在本机 `~/Library/Application Support/LaunchDock/config.json`。

## 术语表

- **LaunchDock**：本开源 macOS 菜单栏工具；也指每个贴在边缘的 Dock 实例。
- **边缘收起条（edge strip）**：贴在屏幕边缘的玻璃质感收起条，包含启动台按钮与固定项。
- **后台应用（background app）**：在 Info.plist 中声明 `LSUIElement`、没有 Dock 图标的应用（如菜单栏工具和 LaunchDock 自身）；通过「显示后台应用」默认收进应用库。
- **启动台面板（Launchpad panel）**：从收起条展开的网格面板，包含搜索、上下滚动、文件夹和固定货架。
- **原生 Dock / 系统 Dock（native Dock）**：Apple macOS 内置 Dock；LaunchDock 与它共存并避开其区域。
- **完整 Dock 模式（Full Dock mode）**：可选的辅助功能能力，让收起条应用采用系统 Dock 点击行为，并提供窗口避让与实验性角标。
- **窗口避让（Window avoidance）**：可选的辅助功能能力，把其他应用的常规窗口推出 LaunchDock 预留的边带（仅对关闭自动隐藏的 Dock）。
- **`visibleFrame`**：macOS 扣除菜单栏与原生 Dock 之后的可用屏幕区域；LaunchDock 的所有窗口都保持在它内部。

## 许可证

MIT，见 [LICENSE](LICENSE)。
