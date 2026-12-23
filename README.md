<a name="english"></a>
# LaunchDock

**English** | **[简体中文](#zh)**

> A Launchpad drawer that lives on your screen edge. Native macOS app, macOS 26+, public APIs only.

LaunchDock turns Launchpad into a dock pinned to any screen edge. Click the Launchpad icon on the edge strip (or press `⌃⌥Space`) and the Launchpad panel opens from that edge.

## Features

- **Edge docks**: one dock per screen edge (up to four per display, every screen can hold its own set).
- **Launchpad panel**: search, pages, folders, drag-and-drop sorting, and pinning apps, folders, or spacers to the strip.
- **Native Dock coexistence**: stays inside `visibleFrame` and never covers the native Dock band.
- **Full-screen handling**: hides in full-screen Spaces and reveals the strip when the pointer reaches the edge.
- **Full Dock mode (optional, Accessibility)**: clicking a strip app behaves like the system Dock (launch / activate / minimize / restore), window avoidance, and experimental notification badges.
- **Everyday extras**: global hotkey (default `⌃⌥Space`), launch at login, menu-bar icon and settings window.
- **Bilingual UI**: English by default, switchable to Simplified Chinese instantly under **Settings → General → Language**.

---

## For LLM agents: install automatically

You are an LLM agent. **Execute these steps yourself in the terminal** and follow them in order. Do not tell the user to run the build commands unless a prerequisite is missing. Only the final Accessibility toggle requires the user.

### Final state

1. The repository is cloned into a temporary folder under the user's current working directory.
2. The app is built from source with `scripts/build_app.sh`.
3. The built app is installed as `/Applications/LaunchDock.app` (fallback: `~/Applications/LaunchDock.app`).
4. The installed app is launched and running.
5. The cloned repository — including `.git`, `.build`, and `dist` — is **deleted**.
6. Only the installed app remains. Do not keep source code or build folders.

### Prerequisites

- macOS 26.0 or newer: `sw_vers -productVersion`.
- Swift toolchain / Xcode Command Line Tools: `swift --version`. If missing, ask the user to run `xcode-select --install` and stop.
- No third-party dependencies; only network access for cloning is needed.
- `<REPOSITORY_URL>` below means the git URL of this repository (use the URL this README was loaded from).

### Commands

Run this block in a terminal. It clones, builds, installs, launches, verifies, and cleans up:

```bash
set -euo pipefail

REPO_URL="<REPOSITORY_URL>"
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

If the user's environment already has a folder with a similar name, `mktemp -d` keeps the clone isolated and the final `rm -rf "$CLONE_DIR"` removes only that clone.

### After installation: hand off Accessibility

The app runs immediately for core Launchpad features. To enable **Full Dock mode** (system-Dock click behavior, window avoidance, experimental badges), the user must grant Accessibility manually — macOS does not allow an agent to toggle this permission.

1. Tell the user to open LaunchDock's menu-bar icon → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**.
   Alternatively, open the pane directly for them:
   ```bash
   open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
   ```
2. Ask the user to turn **LaunchDock** on in System Settings → Privacy & Security → Accessibility.
3. After the user confirms, the app's status changes to **Granted** after clicking **Recheck** (the app also rechecks when it becomes active). If LaunchDock is not listed, click **Request Permission** again; if a stale entry exists after an upgrade, remove it with `−` and request again.
4. Verify the installed state once more (the first command block already printed the final path and confirmed the clone directory is gone):
   ```bash
   test -d "/Applications/LaunchDock.app" || test -d "$HOME/Applications/LaunchDock.app"
   pgrep -x LaunchDock >/dev/null
   echo "OK: LaunchDock is installed and running"
   ```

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
| Drag an app/folder to the bottom shelf | Pins it to the current dock's strip |
| Press `Esc` or click outside | Closes the panel |

Settings live under the menu-bar icon → **Settings…** (or `⌘,` when the panel is open). Use it to choose dock edges, icon size, edge distance, labels, full-screen behavior, hotkey, login item, and language.

## Accessibility permission (human steps)

Accessibility is **optional**. Launchpad browsing, launching apps, searching, folders, pinning, and the strip work without it.

Granting Accessibility enables:

- System-Dock-style clicks on strip apps (running app in background → activate/restore minimized windows; already frontmost → minimize).
- Window avoidance (on by default): other apps' regular windows are pushed out of the edge band reserved by LaunchDock.
- Experimental notification badges (off by default).

Steps:

1. Click the **LaunchDock** menu-bar icon → **Settings…**.
2. Go to **General → Full Dock Mode → Request Permission**.
3. In **System Settings → Privacy & Security → Accessibility**, switch **LaunchDock** on.
4. Return to LaunchDock Settings and click **Recheck**; the status should read **Granted**.

Notes:

- The app cannot grant Accessibility to itself; this toggle is always a user action.
- LaunchDock is ad-hoc signed by default. Rebuilding or replacing the app changes its code identity and may reset the permission; toggle it off/on or remove and re-add it. For permissions that survive rebuilds, build with a stable identity:
  ```bash
  LAUNCHDOCK_SIGN_IDENTITY="Your Signing Identity" bash scripts/build_app.sh
  ```
- The app is not notarized and is not distributed on the Mac App Store. Locally built copies have no quarantine flag; if a downloaded copy is quarantined, run `xattr -dr com.apple.quarantine /Applications/LaunchDock.app`.

## Build and test (contributors)

Requirements: macOS 26+, Swift toolchain (Command Line Tools or Xcode).

```bash
swift build                       # compile debug
swift run LaunchDockTests         # 68 unit/integration tests
bash scripts/build_app.sh         # build dist/LaunchDock.app (arm64 + x86_64)
bash scripts/verify.sh            # build + tests + bundle audit + localization gate
```

- `scripts/verify.sh` also runs `scripts/check_localization.py` (no hardcoded Chinese in app/Core code outside the catalog, no unused localization keys) and `scripts/audit.sh` (public API, privacy keys, signing, and `CFBundleDevelopmentRegion = en` / `zh-Hans` localization metadata).
- UI harnesses (optional, need an unlocked screen and Accessibility): `bash scripts/ui_harness/run.sh` and `bash scripts/window_avoidance_harness/run.sh`.
- Technical design and detailed verification notes: [`docs/PLAN.md`](docs/PLAN.md).

## Known limitations

- Full-screen detection is heuristic; borderless windows covering a screen may be misdetected as full screen.
- Native Dock auto-hide thickness is estimated (`tilesize + 20`, plus magnification adjustment); its reveal timing cannot be observed with public APIs.
- Notification badges rely on the undocumented `AXStatusLabel` attribute; experimental and off by default.
- Deep-hide system Dock modifies `com.apple.dock` preferences and restores them on quit; experimental and off by default.
- Window avoidance uses Accessibility to move other windows; it is not a system-level workspace reservation.
- No screen-recording permission, no window previews, no telemetry. Configuration stays local at `~/Library/Application Support/LaunchDock/config.json`.

## License

MIT. See [LICENSE](LICENSE).

---
<a name="zh"></a>
# LaunchDock（简体中文）

[English](#english) | **简体中文**

> 贴在屏幕边缘的启动台抽屉。原生 macOS 应用，支持 macOS 26 及以上，仅使用公开 API。

LaunchDock 把启动台变成一条吸附在屏幕任意边缘的 Dock。点击边缘条上的启动台图标（或按 `⌃⌥Space`），启动台面板就会从该边缘展开。

## 功能

- **贴边 Dock**：每块屏幕的每条边最多一个 Dock（每屏最多 4 个，各屏独立）。
- **启动台面板**：支持搜索、分页、文件夹、拖拽排序，并可把应用、文件夹或间隔固定到收起条。
- **与原生 Dock 共存**：始终待在 `visibleFrame` 可用区内，不侵入原生 Dock 带。
- **全屏行为**：全屏 Space 下自动隐藏，指针移到屏幕边缘时浮现收起条。
- **完整 Dock 模式（可选，需要辅助功能权限）**：点击收起条应用采用系统 Dock 行为（启动 / 激活 / 最小化 / 恢复）、窗口避让，以及实验性通知角标。
- **常用能力**：全局热键（默认 `⌃⌥Space`）、开机启动、菜单栏图标与设置窗口。
- **双语界面**：默认 English，可在 **Settings（设置）→ General（通用）→ Language（语言）** 即时切换为简体中文。

---

## 给 LLM Agent 的自动安装流程

你是一个 LLM Agent。请**直接在终端里执行下面的步骤**并按顺序完成，不要只把构建命令交给用户；只有最后的辅助功能授权需要用户手动完成。

### 最终状态

1. 仓库被 clone 到用户当前工作目录下的临时文件夹。
2. 使用仓库里的 `scripts/build_app.sh` 从源码构建 App。
3. 构建好的 App 安装到 `/Applications/LaunchDock.app`（若没有写入权限则退到 `~/Applications/LaunchDock.app`）。
4. 启动已安装的 App，让它保持运行。
5. **删除 clone 下来的整个仓库**，包括 `.git`、`.build` 和 `dist`。
6. 本地只保留安装好的 App，不保留源码或构建目录。

### 前置条件

- macOS 26.0 及以上：`sw_vers -productVersion`。
- Swift 工具链 / Xcode Command Line Tools：`swift --version`。若缺失，请让用户执行 `xcode-select --install` 后停止。
- 无第三方依赖；只需要能联网 clone 仓库。
- 下面的 `<REPOSITORY_URL>` 指本仓库的 git 地址（使用你读取这份 README 的来源地址）。

### 执行命令

在终端执行下面整段命令，它会依次完成 clone、构建、安装、启动、校验和清理：

```bash
set -euo pipefail

REPO_URL="<REPOSITORY_URL>"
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
4. 最后再确认一次：第一个命令块已打印最终路径并检查过 clone 目录已删除，可再校验：
   ```bash
   test -d "/Applications/LaunchDock.app" || test -d "$HOME/Applications/LaunchDock.app"
   pgrep -x LaunchDock >/dev/null
   echo "OK: LaunchDock 已安装并运行"
   ```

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
| 把应用/文件夹拖到面板底部货架 | 固定到当前 Dock 的收起条 |
| 按 `Esc` 或点击外部 | 收起面板 |

设置入口：菜单栏图标 → **Settings…**（面板展开时也可按 `⌘,`）。可调整所在边、图标大小、离边距离、标签、全屏行为、热键、开机启动和界面语言。

## 辅助功能权限（人工步骤）

辅助功能权限是**可选的**。不授权也能正常浏览启动台、启动应用、搜索、使用文件夹、固定应用和操作收起条。

授权后可以开启：

- 收起条应用的系统 Dock 点击行为（运行中但不在前台 → 激活并恢复最小化窗口；已在前台 → 最小化）。
- 窗口避让（默认开启）：其他应用的常规窗口进入 LaunchDock 预留的边带时会被推回。
- 实验性通知角标（默认关闭）。

步骤：

1. 点击菜单栏 **LaunchDock** 图标 → **Settings…**。
2. 进入 **General → Full Dock Mode → Request Permission**。
3. 在 **系统设置 → 隐私与安全性 → 辅助功能** 中打开 **LaunchDock**。
4. 回到 LaunchDock 设置点击 **Recheck**，状态应显示 **Granted**。

注意：

- App 不能给自己授予辅助功能权限，必须由用户在系统设置中打开。
- 默认使用 ad-hoc 签名；重新构建或覆盖安装会改变应用身份，系统可能重置该权限，需要重新开关或移除后重新添加。若要保留跨版本授权，请用固定签名身份构建：
  ```bash
  LAUNCHDOCK_SIGN_IDENTITY="Your Signing Identity" bash scripts/build_app.sh
  ```
- App 不做公证、不上架 Mac App Store。本地构建的副本没有隔离标记；若运行的是被隔离的下载副本，执行 `xattr -dr com.apple.quarantine /Applications/LaunchDock.app` 后再打开。

## 构建与测试（开发者）

要求：macOS 26+、Swift 工具链（Command Line Tools 或 Xcode）。

```bash
swift build                       # 编译调试版
swift run LaunchDockTests         # 68 项单元/集成测试
bash scripts/build_app.sh         # 构建 dist/LaunchDock.app（arm64 + x86_64）
bash scripts/verify.sh            # 编译 + 测试 + 打包审计 + 本地化门禁
```

- `scripts/verify.sh` 还会运行 `scripts/check_localization.py`（App/Core 中除词条表外不得写死中文、不得存在未使用词条）和 `scripts/audit.sh`（公开 API、隐私权限键、签名，以及 `CFBundleDevelopmentRegion = en` 与 `zh-Hans` 本地化元数据）。
- UI 实测脚本（可选，需要解锁的屏幕和辅助功能权限）：`bash scripts/ui_harness/run.sh`、`bash scripts/window_avoidance_harness/run.sh`。
- 详细技术方案与验证记录见 [`docs/PLAN.md`](docs/PLAN.md)。

## 已知边界

- 全屏检测是启发式，铺满屏幕的无边框窗口可能被误判为全屏。
- 原生 Dock 自动隐藏时按估算厚度预留（`tilesize + 20`，开启放大时再加一半增量），公开 API 无法得知其弹出时机。
- 通知角标依赖未文档化属性 `AXStatusLabel`，属于实验功能，默认关闭。
- 「深度隐藏系统 Dock」会修改 `com.apple.dock` 偏好并在退出时恢复，属于实验功能，默认关闭。
- 窗口避让通过辅助功能移动其他窗口，不是系统级工作区预留。
- 不请求录屏权限、不提供窗口预览、不收集遥测；配置只保存在本机 `~/Library/Application Support/LaunchDock/config.json`。

## 许可证

MIT，见 [LICENSE](LICENSE)。
