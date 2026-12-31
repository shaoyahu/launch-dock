# LaunchDock 技术与实施方案（v1）

> 版本：v0.1 评审稿 · 2026-12-23
> 标记约定：**【已定】** 用户已拍板或已实测；**【提议】** 我建议的默认值，可改；**【待验】** 需 spike 或实测确认后才能写进承诺。

---

## 0. 摘要

### 0.1 结论

方案可行。真正的风险不在"贴边 Dock + 启动台面板"本身（这部分是常规 AppKit/SwiftUI 工程，原型已验证核心链路），而在 4 个**检测类**能力上：键盘焦点、全屏检测、原生 Dock 让位、角标读取。它们都不是硬阻断，但每一个都必须先有"判定方法 + 失败回退"，否则会变成偶发失灵或错位。

### 0.2 已有证据

**原型实测（macOS 27.2.1，主屏左边缘，真实鼠标事件）**

- 独立 App `FullscreenTest` 进入原生全屏 Space（`NSWindow.styleMask.fullScreen` 与 `NSApp.presentationOptions.fullScreen` 均为真，期间收到 `activeSpaceDidChangeNotification`）。
- 真实指针进入 4pt 边缘触发条 → 收起条浮现（约 90ms）→ 真实点击 → 580×1169 贴边面板展开；全程前台仍是 `FullscreenTest`，未退出全屏。
- 原型进程 `AXIsProcessTrusted() == false`；`otool -L` 与 `nm -u` 未见 CGS / SkyLight / SLS / MultitouchSupport 等私有框架或符号。
- 主屏 `safeAreaInsets.top = 38pt`，与全屏窗口顶部 39pt 缺口吻合（缺口来自刘海安全区）；外接屏 `safeAreaInsets` 全 0。

**SDK 核查（本次用探针文件实际编译，typecheck 通过）**

| API | 位置 | 结论 |
|---|---|---|
| `NSPanel(.nonactivatingPanel)`、`becomesKeyOnlyIfNeeded`、`isFloatingPanel` | AppKit `NSPanel.h` | 公开 |
| `collectionBehavior`：`canJoinAllSpaces` / `fullScreenAuxiliary` / `stationary` / `ignoresCycle` | AppKit `NSWindow.h` | 公开（Managed·Transient·Stationary 三选一；FullScreenPrimary·Auxiliary·None 三选一；ParticipatesInCycle·IgnoresCycle 二选一） |
| `NSScreen.safeAreaInsets`（12.0+）、`visibleFrame`、`localizedName`、`deviceDescription[NSScreenNumber]` | AppKit `NSScreen.h` | 公开 |
| `CGDisplayCreateUUIDFromDisplayID` | **ColorSync** `ColorSyncDevice.h`（10.4+） | 公开；Swift 侧返回 `Unmanaged<CFUUID>`，需 `takeRetainedValue()` |
| `NSApplication.didChangeScreenParametersNotification` | AppKit | 公开（**不存在** `NSScreen.screensDidChangeNotification` 这个成员） |
| `CGWindowListCopyWindowInfo` + `kCGWindowBounds` / `Layer` / `OwnerPID` / `IsOnscreen` / `Name` | CoreGraphics `CGWindow.h` | 公开（无录屏权限时窗口标题可能缺失，方案不依赖标题） |
| `NSWorkspace.openApplication(at:configuration:)`、`icon(forFile:)`、`runningApplications`、启动/退出/隐藏/激活通知 | AppKit | 公开；`activate(options: [.activateIgnoringOtherApps])` 自 macOS 14 弃用，改用 `activate(options: [])` |
| `AXUIElementCreateApplication`、`AXUIElementCopy/SetAttributeValue`、`kAXWindowsAttribute`、`kAXMinimizedAttribute`、`kAXTitleAttribute`、`AXIsProcessTrustedWithOptions`、`AXObserverCreate` | HIServices `AX*.h` | 公开 |
| `kAXStatusLabelAttribute`（角标） | — | **本机 SDK 头文件中不存在该常量**；只能以字符串 `"AXStatusLabel"` 查询，属未文档化属性名，见 §7.5、§12 |
| `SMAppService.mainApp` | ServiceManagement | 公开 |
| `RegisterEventHotKey` | Carbon HIToolbox `CarbonEventsCore.h` | 公开 |
| SQLite3（只读） | 系统库 | 公开 |

**未覆盖**：右/上/下边缘、外接屏全屏、macOS 26、键盘输入、Esc/点击外部收起、移出自动隐藏、原生 Dock 让位、全屏检测、跨屏拖放。

### 0.3 关键待验项（详见 §12）

| # | 事项 | 一句话 |
|---|---|---|
| 1 | 可成为 key 的非激活面板在全屏 Space 上能否收键盘且不抢前台 | 决定搜索框能否成立 |
| 2 | 全屏检测（窗口铺满 ≠ 原生全屏） | 决定"全屏时隐藏"是否可靠 |
| 3 | 原生 Dock 让位（自动隐藏时公开 API 看不到弹出时机） | 决定同边共存策略 |
| 4 | 角标 `AXStatusLabel` 可用性与 Apple App 覆盖度 | 角标已定保留为默认关闭的实验开关，此项只影响覆盖度说明 |
| 5 | 固定自签证书能否让辅助功能授权跨版本延续 | 决定升级体验 |
| 6 | 旧 Launchpad 库 schema | 决定导入能否做 |

---

## 1. 目标与范围

### 1.1 定位

屏幕边缘常驻的启动台抽屉：收起时是一条贴边的 Dock；点"启动台"入口或按热键后，从所在边展开启动台大面板，可分页浏览、使用文件夹、搜索过滤、拖拽整理；全屏时自动隐藏，鼠标移到对应屏幕边缘时浮现。

### 1.2 v1 做

全局应用库（扫描 + 文件夹/分页）、旧 Launchpad 布局导入、每屏固定不同 App/文件夹、每屏多个 Dock（每边最多一个）、从所在边展开贴边面板、拖拽整理、搜索过滤、运行中指示、最小化/恢复（辅助功能）、镜像原生最小化窗口（辅助功能，逐 Dock 开关）、角标（辅助功能，实验开关）、全屏隐藏 + 边缘浮现、与原生 Dock 共存并避让 Dock 带（任何边不侵入；同边时 LaunchDock 在原生 Dock 靠屏幕中心一侧，间距 8pt；1 秒内跟随 Dock 尺寸/位置变化整体退开；全屏 Space 恢复整屏高度）、窗口避让（辅助功能，可选：在桌面 Space 为每个 Dock 预留整条边带，其他应用的常规窗口缩放/最大化进入边带时被推回带外；手动拖动进入边带的窗口停在原地）、可选深度隐藏原生 Dock、全局热键、开机启动、菜单栏与设置。

### 1.3 v1 不做

窗口预览与任何录屏权限、四指/五指手势（私有 API）、按 Space 切换内容（需私有 CGS）、系统级桌面工作区预留（无公开 API；仅以辅助功能实现窗口避让，见 §7.5）、组件/Shelf/系统监控、CLI/TUI、热角、经典全屏启动台、卸载器、右键菜单、内置更新器、使用统计。

### 1.4 已冻结的产品口径【已定】

| 议题 | 决定 |
|---|---|
| 窗口预览 | 不做，永不请求录屏权限 |
| 辅助功能权限 | 按需申请；启动器核心零权限；拒绝时优雅降级 |
| 原生 Dock 同边 | 允许同时出现；LaunchDock 位于原生 Dock 靠屏幕中心一侧，间距 8pt；底边在上、顶边在下、左边在右、右边在左 |
| 原生 Dock 自动隐藏且同边 | 隐藏时不预留（贴边）；观测到原生 Dock 真正显示（Dock 条窗口 `isOnscreen=true`）后才上移并预留估算厚度；观测不可用时保持上次确认状态、不凭指针接触预判；另在设置中提供"离边距离"可调 |
| 运行中 App 点击行为 | 采用系统 Dock 行为：点击前台 App 最小化其窗口，再点恢复 |
| 镜像最小化窗口 | 只做镜像，不改最小化落点（公开 API 无法改别人的黄键去向）：窗口仍最小化到原生 Dock；`showMinimizedWindows` 按 Dock 独立开关（默认关闭，需辅助功能），开启的 Dock 在常驻项后显示「App 图标 + 窗口标题」镜像项，点击恢复该窗口并激活其应用；无实时缩略图（不请求录屏） |
| 角标 | 保留在 v1，作为默认关闭的实验开关 |
| 数据 | 全局唯一应用库；每屏可固定不同 App 与文件夹；复制 Dock 只复制配置 |
| 形态 | 每屏允许多个 Dock，每边最多一个（每屏最多 4 个） |
| 展开 | 从所在边展开贴边大面板，不切桌面、不挤压其他窗口 |
| 界面语言 | 默认跟随系统首选语言（中文系→简体中文，否则 English）；设置中可选 跟随系统 / English / 简体中文，选择存配置并即时切换 |
| 分发 | MIT、开源、免费；不公证、不上架；README 提供移除隔离命令；发布用固定自签证书（DR 跨构建稳定；TCC 端到端待实机手动验证） |
| 私有 API | 不使用 |

---

## 2. 技术选型

| 项 | 选择 | 理由 | 备选 |
|---|---|---|---|
| 语言与工具链 | Swift 6（swift-tools 6.x），Xcode 26 或 CLT；最低 macOS 14.0 | 兼容 macOS 14（Sonoma）及以上；Liquid Glass 仅 26+ 启用，旧系统回退普通材质 | — |
| 工程形态 | SwiftPM `Package.swift` 为唯一源码真相 + `scripts/build_app.sh` 组装 `.app` | 无 `.xcodeproj` 合并冲突、CI 友好、同类开源项目已有先例 | Xcode 工程（预览方便，但冲突多） |
| 窗口层 | AppKit：`NSPanel` + `NSTrackingArea` + `NSHostingView` | 贴边、非激活、跨 Space、层级控制只有 AppKit 能精确做到 | 纯 SwiftUI 窗口（层级与触发区控制不足） |
| 内容层 | SwiftUI（网格、文件夹、设置） | 开发效率高 | 拖拽重排不足时改用 `NSCollectionView`（§12-8） |
| 持久化 | JSON 文件（原子写 + 版本迁移 + 备份） | 可 diff、可手改、迁移显式、体量小 | SwiftData/CoreData（迁移黑盒、文件不可读） |
| 图标 | `NSWorkspace.icon(forFile:)` + 自建 LRU 缓存 | 公开 API、免权限 | — |
| 热键 | Carbon `RegisterEventHotKey` | 免权限 | `CGEventTap`（需权限） |
| 登录项 | `SMAppService.mainApp` | 公开、13.0+ | — |
| 旧布局导入 | 系统 SQLite3 只读 | 无需第三方库 | — |
| 第三方依赖 | 原则上零依赖 | 便于审计私有 API 与许可 | 确需引入时只允许 MIT/Apache-2.0，并列入 LICENSE 附注 |

### 2.1 硬约束

- 不链接、不调用私有框架与私有符号；门禁：`otool -L` + `nm -u` 扫描 + 源码中禁止 `import` 私有框架名。
- 不使用未在公开头文件声明的 API。**唯一登记的例外**：角标读取使用字符串属性名 `"AXStatusLabel"`（AX 框架公开，该属性名未文档化）——【已定】保留在 v1，作为默认关闭的实验开关（§14-Q1）。
- 不请求录屏、输入监控、自动化（Apple Events）、完全磁盘访问权限；`Info.plist` 不得出现对应用途描述键（门禁检查）。
- 不启用 App Sandbox（商店外分发；沙盒会阻断任意路径启动与旧库读取）。
- 不修改用户系统 Dock 偏好作为默认行为；仅在用户显式开启"深度隐藏原生 Dock"时写入并在退出时恢复。

---

## 3. 总体架构

```mermaid
graph TD
  App[LaunchDockApp 入口 / 菜单栏 / 设置] --> Coord[DockCoordinator]
  App --> HK[HotkeyManager]
  App --> Login[LoginItemManager]
  App --> Store[ConfigStore]
  Coord --> DM[DisplayManager]
  Coord --> FS[FullscreenObserver]
  Coord --> ND[NativeDockObserver]
  Coord --> DI["DockInstance × N（每屏每边一个）"]
  DI --> Trig[EdgeTriggerPanel 触发条]
  DI --> Strip[DockStripPanel 收起条]
  DI --> Panel[LaunchpadPanel 展开面板]
  DI --> Run[RunningAppsMonitor]
  DI --> AX[AccessibilityServices 按需]
  Panel --> Lib[AppLibrary + 图标缓存]
  Lib --> Import[LaunchpadImporter]
  Store --> Files[(config.json + backups)]
```

### 3.1 模块职责

| 模块 | 职责 | 关键公开 API | 线程 |
|---|---|---|---|
| `LaunchDockApp` | 生命周期、状态栏图标、设置窗口、菜单 | `NSStatusItem`、`NSApplication` | 主线程 |
| `DockCoordinator` | 按配置与屏幕创建/销毁/更新 `DockInstance`；全局唯一展开；响应屏幕变化 | — | 主线程 |
| `DisplayManager` | 枚举屏幕、UUID 映射、镜像/重连/冲突处理 | `NSScreen`、`CGDisplayCreateUUIDFromDisplayID`、`didChangeScreenParametersNotification` | 主线程 |
| `FullscreenObserver` | 每屏"是否被全屏占用"的启发式判定 | `CGWindowListCopyWindowInfo`、`activeSpaceDidChangeNotification` | 后台采样 + 主线程应用 |
| `NativeDockObserver` | 原生 Dock 所在边与占位厚度 | `NSScreen.visibleFrame`、`UserDefaults.persistentDomain(forName:)` | 主线程 |
| `DockInstance` | 单个 Dock 的状态机与三块面板、几何计算（含安全区与原生 Dock 偏移） | `NSPanel`、`NSTrackingArea`、`NSHostingView` | 主线程 |
| `AppLibrary` | 扫描、索引、文件夹/分页模型、缺失应用、图标缓存 | `FileManager`、`Bundle`、`NSWorkspace.icon(forFile:)` | 后台扫描，主线程发布 |
| `LaunchpadImporter` | 只读导入旧布局 | SQLite3 | 后台 |
| `RunningAppsMonitor` | 运行态与指示点 | `NSWorkspace.runningApplications` 及通知 | 主线程 |
| `AccessibilityServices` | 权限检测、最小化/恢复、角标镜像（懒启动、可撤销） | `AXUIElement*`、`AXIsProcessTrusted*` | 后台队列 |
| `ConfigStore` | 读写、迁移、备份、损坏恢复 | `FileManager.replaceItemAt` | 串行队列 |
| `HotkeyManager` / `LoginItemManager` | 全局热键 / 开机启动 | `RegisterEventHotKey` / `SMAppService` | 主线程 |

### 3.2 依赖方向

UI 层依赖 Core 层；Core 层不依赖 UI。`AccessibilityServices` 与 `FullscreenObserver` 走协议，便于单测注入替身。所有几何计算与状态机转移写成纯函数（注入时钟与屏幕几何），便于单元测试与变异测试。

---

## 4. 数据模型与持久化

### 4.1 实体（Swift 伪代码）

```swift
struct AppItem: Codable {            // 唯一键：bundleID
    let bundleID: String
    var name: String                 // CFBundleDisplayName → CFBundleName → 文件名
    var path: String
    var isSystem: Bool
    var isMissing: Bool              // 扫描不到时置位，保留引用
}

struct Folder: Codable, Identifiable {
    let id: UUID
    var name: String
    var appIDs: [String]             // 有序，元素为 bundleID
}

enum LibraryNode: Codable { case app(String); case folder(UUID) }

struct AppLibrary: Codable {
    var apps: [String: AppItem]
    var folders: [UUID: Folder]
    var pages: [[LibraryNode]]       // 顺序即位置
    var hidden: Set<String>          // 用户隐藏的应用
}

enum Edge: String, Codable { case left, right, bottom, top }

enum PinnedItem: Codable { case app(String); case folder(UUID); case launcher; case separator }

struct DockConfig: Codable, Identifiable {
    let id: UUID
    var edge: Edge                   // 同一 DisplayProfile 内唯一
    var pinned: [PinnedItem]
    var appearance: Appearance       // 图标尺寸、间距、圆角、主题、标签、离边距离
    var behavior: Behavior           // 全屏隐藏、边缘触发延时、自动隐藏、指示点、角标
}

struct DisplayProfile: Codable {
    var displayUUID: String
    var displayName: String
    var docks: [DockConfig]          // 每边最多一个
}

struct GlobalSettings: Codable {
    var hotkeys: Hotkeys
    var launchAtLogin: Bool
    var showMenuBarIcon: Bool
    var fullscreenMode: FullscreenMode   // auto / alwaysPinned / edgeOnly
    var nativeDockPolicy: NativeDockPolicy
    var launchpadImport: ImportState
    var language: LanguagePreference     // system（默认）/ en / zh-Hans
}

struct ConfigDocument: Codable {
    var schemaVersion: Int
    var settings: GlobalSettings
    var library: AppLibrary
    var displays: [String: DisplayProfile]
}
```

### 4.2 引用完整性

- 应用以 `bundleID` 为唯一键，不用路径；同 bundleID 多副本时保留用户选定路径。
- **应用缺失**（卸载或扫描不到）：库项标记 `isMissing`，图标位显示占位并提供"重新定位 / 移除"；引用它的文件夹与 Dock 固定项**保留引用**（不静默删除，重装后自动恢复）。【提议】
- **删除文件夹**：库页面与所有 Dock 固定项中的该文件夹引用一并移除，操作前二次确认。
- **复制 Dock 到目标屏目标边**：目标边已有 Dock 时弹确认"覆盖 / 取消"，不静默覆盖。【提议】
- **UUID 冲突**（两块屏 EDID 完全相同）：为后来者生成带后缀的实例键并在 UI 标注"无法可靠区分"；配置先到先得，不自动合并。【待验】
- **镜像屏**：镜像期间只在主屏保留 Dock，副屏不显示；解除镜像后按 UUID 恢复。【提议】

### 4.3 持久化

- 路径：`~/Library/Application Support/LaunchDock/config.json`；备份 `backups/config-<时间戳>.json`，保留最近 10 份。
- 写入：临时文件 + `FileManager.replaceItemAt` 原子替换；失败保留旧文件并在 UI 提示。
- 迁移：`schemaVersion` + 逐级迁移函数；未知字段宽容解码不丢数据。
- 损坏恢复：解析失败时把原文件改名为 `config.corrupt-<时间戳>.json`，回退默认配置并提示。
- 不存图标二进制，不存任何使用统计。

---

## 5. 显示器与多屏

- 枚举 `NSScreen.screens` → `deviceDescription[NSScreenNumber]` → `CGDirectDisplayID` → `CGDisplayCreateUUIDFromDisplayID`（ColorSync，公开）得到稳定 UUID；**不持久化** `CGDirectDisplayID`。
- 变化事件：`NSApplication.didChangeScreenParametersNotification`；锁屏/唤醒用 `NSWorkspace.sessionDidBecomeActiveNotification` 强制重排。
- 重连：按 UUID 找回 `DisplayProfile`；UUID 找不到时**不按名称或分辨率猜测**，提示"新屏幕"由用户决定。
- 每屏最多 4 个 Dock（每边一个）。几何：左/右为全高（避开顶部菜单栏与安全区）；上边位于菜单栏下方；下边贴底；原生 Dock 同边时向屏幕中心偏移 8pt。
- 【待验】同型号双屏 UUID 是否稳定区分；镜像、DisplayLink、扩展坞、唤醒后的表现（§12-7、§12-10）。

---

## 6. 交互状态机

```mermaid
stateDiagram-v2
    [*] --> desktopPinned
    desktopPinned --> fullscreenHidden: 该屏检测到全屏
    fullscreenHidden --> desktopPinned: 全屏结束
    fullscreenHidden --> revealed: 指针进入触发条（全屏快速节奏：无延迟；桌面自动隐藏仍 80ms）
    revealed --> fullscreenHidden: 指针离开触发条与收起条（全屏快速节奏：延时 120ms；桌面自动隐藏仍 450ms）
    desktopPinned --> expanded: 点击"启动台"入口 / 热键
    revealed --> expanded: 点击"启动台"入口 / 热键
    expanded --> desktopPinned: Esc / 点击外部 / 启动应用 / 切 Space（桌面态）
    expanded --> fullscreenHidden: 同上（全屏态）
```

### 6.1 状态定义

| 状态 | 收起条 | 触发条 | 展开面板 |
|---|---|---|---|
| `desktopPinned`（桌面常驻） | 显示 | 不需要 | 隐藏 |
| `fullscreenHidden`（全屏隐藏） | 隐藏 | 显示（4pt） | 隐藏 |
| `revealed`（全屏下浮现） | 显示 | 显示 | 隐藏 |
| `expanded`（面板展开） | 隐藏 | 显示 | 显示 |

### 6.2 规则

- 收起条上的 App 图标采用系统 Dock 行为【已定】：未运行 → 启动；运行中但不在前台 → 激活；已在前台 → 最小化其窗口，再次单击恢复。"启动台"入口：单击 = 展开面板。
- 最小化/恢复需要辅助功能权限；未授权时"已在前台"的单击退化为无操作，不弹窗。
- 每个 Dock 有"离边距离"设置（【提议】默认 0pt = 贴边，范围 0–40pt）；同边有原生 Dock 时，实际偏移 = 原生 Dock 厚度 + 8pt 间距 + 离边距离。
- 全局同一时间只允许一个 `expanded`；展开另一个 Dock 时自动收起当前面板。【提议】
- 收起条件：Esc、点击面板外、启动应用、切换 Space、该屏进入全屏。拖拽进行中不收起；拖拽取消（Esc）回到展开前状态且布局不变。
- 计时默认值【提议】：触发延时 80ms、隐藏延时 450ms、展开/收起动画 180ms、触发条宽 4pt、收起条图标 48pt、面板宽（左右）`min(580, 55% 屏宽)`、面板高（上下）`min(440, 55% 屏高)`。

### 6.3 键盘与焦点（原型未覆盖，必须先验）

搜索框需要键盘输入，因此展开面板必须是**可成为 key 的非激活面板**（`nonactivatingPanel` + `canBecomeKey = true`），做到"能收键盘、不激活 LaunchDock、不把全屏 App 挤出前台"。原型的 `canBecomeKey = false` 只用于验证浮现与展开，产品版必须改。

【待验】在原生全屏 Space 上：键盘事件是否送达该面板；面板成为 key 后全屏 App 是否仍为 frontmost、是否退出全屏；Esc 是否可收到。验收与回退见 §12-1。

---

## 7. 关键子系统

### 7.1 应用库扫描

- 目录：`/Applications`、`/System/Applications`、`/Applications/Utilities`、`~/Applications`、`/System/Library/CoreServices/Applications`；【提议】允许用户添加自定义来源。
- 过滤：仅 `.app` 且 `Bundle` 可解析、`CFBundleIdentifier` 非空；跳过内嵌 Helper；`LSUIElement` 后台应用默认进库（设置「显示后台应用」默认开启；关闭后重新扫描并把这些应用移出库，不记为缺失）。
- 触发：启动时、用户手动重新扫描、目录变化（FSEvents，公开 API）、兜底低频重扫（【提议】6 小时）。
- 性能：扫描与图标解码在后台队列；图标按尺寸分桶 LRU 缓存（【提议】每桶上限 256 张）；主线程只做 UI。
- 增量：按 bundleID 集合比对，新增/移除分别处理；仅在路径或版本变化时刷新已有项。

### 7.2 旧 Launchpad 布局导入（spike 先行）

- 数据源：`/private$(getconf DARWIN_USER_DIR)com.apple.dock.launchpad/db/db`，只读打开（`SQLITE_OPEN_READONLY`）。
- 方法：先 dump `sqlite_master` 确认表结构，再映射为页面、应用、文件夹、文件夹内应用与顺序。
- 【待验】schema 是否随系统版本变化；升级到 26/27 后旧库是否仍存在；全新安装的机器没有旧库。
- 回退：schema 不识别或读取失败 → 跳过导入，用扫描结果按名称生成默认库，并提示"未能导入旧布局"。
- 语义：一次性、只读、可重复；再次导入会覆盖当前库布局，需二次确认。【提议】

### 7.3 原生 Dock 让位（spike 先行）

- 目标：同屏同边同时出现时，LaunchDock 在原生 Dock 靠屏幕中心一侧，间距 8pt。
- 判定方法（仅公开 API）：
  1. `NSScreen.visibleFrame` 与 `frame` 的差值 → 该屏被系统 Dock / 菜单栏占用的边距（原生 Dock **常显**时精确）。
  2. `UserDefaults.standard.persistentDomain(forName: "com.apple.dock")` 读取 `autohide`、`orientation`、`tilesize` → 估算自动隐藏时的厚度与所在边。
- 策略【已定，2026-12-24 更新】：同屏同边时按「观测到的原生 Dock 真实显隐」预留厚度，不凭指针接触预判。
  - 常显：厚度取 `visibleFrame` 精确值。
  - 自动隐藏：`NativeDockMonitor` 用公开窗口列表 `CGWindowListCopyWindowInfo([.optionAll])` 查找 Dock 进程（`com.apple.dock`）的 layer-20 全屏条窗口，以 `kCGWindowIsOnscreen` 为准：隐藏时该标志为 `false`（Dock 条窗口仍在列表中），原生 Dock 真正开始弹出（指针触底边后约 300ms）才翻 `true`。只有翻 `true` 后 LaunchDock 才上移并预留估算厚度（`tilesize + 20`，开启放大时再加一半放大增量）；原生 Dock 滑出隐藏后标志回 `false`，LaunchDock 收回。
  - 纯逻辑：`NativeDockWindowProbe.revealed(windows:dockPID:screen:)` 判定真实可见；`NativeDockRevealPolicy.resolve(observed:currentRevealed:atEdge:pointerInBand:)` 规定：观测可用时以观测为准；观测不可用时**不凭指针触边触发上移**（保持隐藏），已确认显示的状态仅在指针停留边带内维持、离开后经 0.35s 宽限释放。
  - 实测（macOS 27.2.1，Dock pid 51812 探针）：隐藏时 `onscreen=false`；指针移到内置屏底边后 150ms 仍为 `false`，300ms 变 `true`（Dock AXList y 1169→1121→1098），指针离开约 400ms 后回 `false`。Dock 进程重启后隐藏/显示时 `isOnscreen` 仍随真实显隐翻转。
  - 实际偏移 = 原生 Dock 厚度 + 8pt 间距 + 该 Dock 的"离边距离"设置（默认 0pt，范围 0–40pt）。
- 限制（必须写进 UI 与文档）：
  - 只对主屏（现有单 Dock 让位范围）做观测；跨屏自动隐藏 Dock 仍按既有几何处理。
  - 指针靠近/触到边缘但原生 Dock 没有真正弹出时（Dock 进程短暂异常、只是掠过边缘、用户没打算触发）LaunchDock 不上移——这正是「等待原生 dock 出现再让位」的语义。
  - 放大效果会改变实际厚度，估算偏小；【待验】。
  - 原生 Dock 在另一块屏时本屏 `visibleFrame` 不受影响，判定自然正确。
- 回退：观测拿不到 Dock 条窗口（无匹配窗口/查询失败）→ 保持上次确认的显隐；未确认过则维持贴边不预留。

### 7.4 全屏检测（启发式，spike 先行）

- 需求：该屏有全屏应用时隐藏收起条（只留触发条）；桌面时常驻。
- 方法：`CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements])` 中，layer 为 0、owner 不是 Dock / WindowServer / 本 App、bounds 覆盖该屏 `frame`（宽高差 < 2pt）的窗口 → 几何候选；`activeSpaceDidChangeNotification` 触发重算。
- AX 核验（2026-12-24 追加，需辅助功能授权）：对几何候选窗口所属 regular 应用读 AX 窗口，用公开 `kAXFullScreenButtonAttribute` 按钮的 `kAXSubroleAttribute` 判定：`AXFullScreenButton` = 普通或铺满缩放状态（false，剔除该窗口），`AXZoomButton` = 原生全屏 Space（true，保留）；读取按钮子角色前先用窗口 AX position/size 与 CG bounds 逐窗口匹配（容差 6pt），只剔除所有匹配 verdict 均为 false 的窗口。纯逻辑为 `FullscreenButtonSignal.isNativeFullscreen(subrole:)`、`FullscreenWindowVerdict`、`FullscreenHeuristic.verifyingNativeFullscreen(windows:verdicts:displays:)`。实测（macOS 27.2.1）：自建 AppKit 测试窗口与系统 TextEdit 在普通/铺满（CG `[0,40,1800,1129]`）时绿色按钮子角色为 `AXFullScreenButton`，进入原生全屏（CG `[0,39,1800,1130]`）后变为 `AXZoomButton`，退出恢复；用户正在铺满的 Dia 窗口同为 `AXFullScreenButton`。因此在原生 Dock 自动隐藏时，双击窗口边缘铺满不再被误判为全屏——LaunchDock 保持显示，窗口避让继续把窗口压回边带外、留出收起条位置。
- AX 陈旧信号纠正（2026-12-25 追加）：Dia 在真正原生全屏 Space 中仍上报 `AXFullScreenButton`（窗口 CG `[0,39,1800,1130]`，AX frame 同为 39pt 顶边距），旧逻辑会把它误剔除导致收起条常显在全屏内容上。`verifyingNativeFullscreen` 现在在该窗口覆盖进菜单栏预留带（内建刘海屏 `topGap 39 < 40 - 0.5`）或无刘海屏直达屏幕物理顶边（`topGap <= 1`）时忽略陈旧的 `false` 判定；仅停在 `visibleFrame` 顶部的铺满/缩放窗口（`topGap == 40`）仍被剔除。实测 Dia 原生全屏：修复前 `LaunchDockStrip on=true`，修复后 `LaunchDockStrip on=false`，底边悬停仅唤出 LaunchDock，`NativeDockMonitor.revealed=false`、截图中无原生 Dock。
- 全屏进入的陈旧悬停（2026-12-25 追加）：若进入全屏时指针正停在 4pt 触发条内（例如从底边收起条刚点完应用），`showTrigger` 把触发窗排到指针下方会立即产生一次 tracking-area `mouseEntered`，旧逻辑在全屏 0 延迟下马上又把收起条唤出。`EdgeTriggerGate` 在触发条显示前记录指针是否已在其中：已在则抑制唤出直到收到一次真实 `mouseExited`，离开后再移入恢复正常唤出。实测 FullscreenTest 全屏时指针停在底边：`strip_shown` 不发生，移开后 `trigger_reveal_rearmed`，再次移入才 `trigger_enter → revealed`。
- 限制：未授权辅助功能或窗口读不到绿色按钮子角色时仍退回纯几何——自动隐藏 Dock 时铺满窗口仍会被误判（已知限制）；无边框全屏游戏等没有标准绿色按钮的窗口走几何回退（仍能隐藏 LaunchDock）；多窗口平铺仍可能误判。不承诺 100% 准确。
- 回退：设置提供三档 `fullscreenMode`：`auto`（启发式）/ `alwaysPinned`（始终常驻）/ `edgeOnly`（始终只留触发条，最安全）；判定异常时默认 `edgeOnly`。
- Space 切换零闪烁（2026-12-25 追加）：可见面板（收起条 / 展开面板 / 放大覆盖层 / 名称气泡）改用 `.moveToActiveSpace + .fullScreenAuxiliary`，只有不可见的 4pt 触发条保留 `.canJoinAllSpaces + .fullScreenAuxiliary`；配置为全屏常驻的 Dock（`alwaysPinned`，或 `auto` 且该 Dock `hideInFullscreen=false`）仍跨所有 Space。原因是实测 macOS 27 上 `.canJoinAllSpaces` 窗口（无论 NSWindow/NSPanel、是否加 `.fullScreenAuxiliary` 或 `.fullScreenNone`）都会跟到全屏 Space，而 `.moveToActiveSpace` 不会跟、只在被 `orderFrontRegardless()` 调用时移入当前 Space。`FullscreenMonitor` 在 `activeSpaceDidChangeNotification` 时递增 generation 丢弃旧扫描并立刻重扫；扫描完成回主线程后先 `onChange`（全屏集合变化）再 `onSpaceSettled`（Space 切换完成后），`DockCoordinator` 让每个 `DockInstance.spaceDidSettle()` 派发 `.spaceSwitched`（收起 revealed/expanded 瞬态，桌面 → 桌面也生效）并对自己可见的面板 `orderFrontRegardless()` 重新贴到新 Space。`FullscreenScanPolicy` 规定周期 0.5s 扫描不得把某屏从全屏集合移除（退出全屏动画期间绿色按钮子角色提前翻转会让扫描瞬态返回非全屏，若立即应用会提前 `orderFront` 到尚未退出的全屏 Space）；移除要等 Space 切换后的那次扫描，或 1.5s 兜底 `.forced` 重扫。

### 7.5 完整 Dock 模式（辅助功能按需）

- 权限检测 `AXIsProcessTrusted()`；引导 `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])`；一键打开"隐私与安全性 → 辅助功能"设置面板。
- **最小化 / 恢复**【已定】：采用系统 Dock 行为。目标 App 的 `kAXWindowsAttribute` → 窗口元素 → 读/写 `kAXMinimizedAttribute`；单击前台 App 时最小化其窗口，再次单击时激活并取消最小化。未授权时该单击退化为无操作；不支持 AX 的窗口（部分非 Cocoa 应用）跳过。
- **镜像最小化窗口**【已定】：针对「点应用黄键最小化后，能不能缩到 LaunchDock」——结论是公开 API 不能把别人的最小化落点改到第三方进程（窗口服务器把最小化状态交给系统 Dock 托管，私有 CGS/SLS 在禁列且注入不可行）。可落地的方案是**镜像**：`MinimizedWindowMonitor` 观察可最小化应用（regular 应用 + 持有 layer-0 窗口的 accessory `.app` 包；helper/XPC 进程排除），在应用级 AXObserver 上监听 `AXWindowMiniaturized` / `AXWindowDeminiaturized`，读 `kAXWindowsAttribute` + `kAXMinimizedAttribute` + `kAXTitleAttribute`，发布 `MinimizedWindowEntry`（稳定 ID 由 `MinimizedWindowTracker` 按 AX 元素 `CFEqual` 匹配，不按标题/序号，避免同名窗口关闭或重排后错位恢复；标题把换行/制表符归一化为空格，空标题回退应用名）。AX 每次读取约 30–50ms，故稳态不做每秒全量扫描：1.5s 轻量发现定时器只用 `CGWindowListCopyWindowInfo`（layer 0、≥40pt、含最小化后的离屏窗口）找新窗口归属，10 个 tick（15s）才做一次全量安全重读；AX 读取和恢复都在私有串行队列上并设 0.4s/1.5s 超时。镜像项按 Dock 独立开关 `DockBehavior.showMinimizedWindows`（默认 false；`accessibilityTrusted == false` 时设置页芯片置灰并提示授权），显示在该 Dock 收起条常驻项之后的细分隔线后（`DockStripCalculator` 用与文件夹标签相同的 4pt 间距 / 13pt 行高 / +18pt 宽度计入长度；无实时窗口缩略图，因为不申请录屏）；点击镜像项把 `kAXMinimizedAttribute` 置 false 并 `activate` 对应 `NSRunningApplication`（乐观移除磁贴、25ms 后重读确认），恢复 `minimized_window_restore_requested` / `minimized_window_restored` / `minimized_window_restore_failed`，列表变化记录 `minimized_windows_changed(count)`。原生 Dock 自己的最小化条目仍在（除非系统设置开「最小化窗口到应用图标」或深度隐藏开启）。
- **角标镜像**【已定保留】：读取系统 Dock 进程的 AX 树（`AXUIElementCreateApplication(dockPID)` → `kAXChildrenAttribute` → 子角色 `AXApplicationDockItem` → 属性 `AXStatusLabel`）。
  - **风险**：`AXStatusLabel` 不在本机 SDK 的公开常量中，属未文档化属性名（AX 框架本身公开）；系统升级可能改变 Dock 的 AX 树而静默失效；第三方资料称 Apple 系 App 角标读不到（【待验】）。
  - 处置：默认**关闭**的实验开关；读不到就不显示；不影响其他功能；覆盖度实测见 §12-4。
- **运行中指示**：`NSWorkspace.runningApplications` + 启动/退出/隐藏/取消隐藏通知，无需权限。
- **窗口避让（桌面空间预留的公开 API 近似）**【已定沿用】：macOS 没有第三方修改屏幕可用区（`visibleFrame`）的公开 API；改为在桌面 Space 通过辅助功能把其他应用的常规窗口挡在 LaunchDock 保留的边带之外，需授权，未授权自动不生效；设置项 `windowAvoidanceEnabled` 默认开启，可关闭。
  - 边带：`SpaceReservationBuilder.band(edge:layout:)` 取折叠收起条的外侧边界（左=strip.maxX、右=strip.minX、底=strip.maxY、顶=strip.minY）；每条边带从物理屏幕边缘到该边界，覆盖整条屏幕边（同边为原生 Dock 厚度 + 8pt 间距 + 收起条厚度；跨边如左侧 Dock 为收起条右沿）；全屏 Space 不计算边带。
  - 规划：Core 的 `WindowAvoidancePlanner.adjustedFrame(windowFrame:bands:displayBounds:limits:)` 为纯函数，AppKit 坐标；单边缩放/最大化保持对侧边缘并收缩进入边带的一侧；收缩会小于最小尺寸（默认 120×80）时整体推出；对边同时存在时收进剩余区间，不可满足时稳定贴住下界；偏差 <0.5pt 不产生写入；不再接收 `previousFrame`——纯移动（尺寸不变、仅位置变化）由引擎识别为手动摆放并在进入规划前豁免，规划器只约束调用方交来的帧（缩放/最大化/首次见到或边带变化后的静态违规帧）。
  - 引擎：`WindowAvoidanceEngine` 按窗口 key 记录上次观测帧/在途帧/拒绝记录/**停放豁免 `userPlaced`**；每窗口同一时刻只发一次 AX 写入，读回确认（容差 1.5pt）；读回不符重试，连续 3 次或读回与写入前相同则标记拒绝并停止追着同一应用改窗口；边带变化（`updateDisplays`）只清空在途/拒绝记录（保留上次帧与 `userPlaced`）。纯移动（`previousFrame` 存在、宽高变化均 <0.75pt、位置变化 ≥0.5pt）且**上一帧合规、当前帧进入（违反）边带、并有真实拖动会话匹配该窗口**（`WindowAvoidanceWindowState.isUserDragging`：`WindowAvoidanceService` 用 `NSEvent.addGlobalMonitorForEvents([.leftMouseDown, .leftMouseDragged])` 维护全局拖动会话 `DragSessionTracker`，每次左键拖动记录前台应用 pid + `CGEvent.location` + 时间戳（0.8s 宽限期 `WindowDragSession.activeDuration`），`leftMouseDown` 清掉上一次的窗口锁；Core 纯函数 `WindowDragSession.isDragging` 判定同 pid + 未过期，再由会话的 `lockedKey` 判定：尚未锁定时按指针在窗口 CG 帧内 ±2pt 匹配，`process` 在首次匹配的 AX 回调上把会话锁定到该窗口的 `TrackedWindow.key`，之后只认这个 key，同应用的重叠兄弟窗口不会按矩形同时匹配；AX 回调（moved/resized）与定时/重排/应用启动扫描在构建每个窗口状态时都按同一会话（含锁）判定，AX 回调迟到或 1.5s 扫描先到都共享该状态，不与松手竞速）→ 记入 `userPlaced`、更新 `lastFrames`、不产生调整（不推回边带）；已停放窗口同帧重扫、继续被拖入带内或边带变厚时保持停放（`userPlaced` + 同尺寸 + 当前仍违规 → 直接跳过）；窗口尺寸再次变化（缩放/最大化/拖边改尺寸，哪怕只改宽高之一）或窗口回到合规位（拖出边带或边带缩小）→ 清除 `userPlaced`（尺寸变化后按边带重新约束两轴；回到合规后若边带再变厚会重新纠偏）；不满足「上一帧合规」或没有拖动会话匹配的同尺寸位移（应用自行移入边带、AX 写入部分生效后应用恢复原帧）不记为停放，仍交给规划器与拒绝重试逻辑；从未被拖动的窗口（无 `userPlaced`）在边带变化或拒绝清空后仍照旧纠偏。
  - AX 服务：App 层 `WindowAvoidanceService` 在私有串行队列上工作；只观察普通激活策略（`NSWorkspace.runningApplications`，排除自身 PID）的应用，经 `AXObserverCreate` 监听应用级 `AXWindowCreated`/`AXFocusedWindowChanged` 与窗口级 `AXWindowMoved`/`AXWindowResized`，窗口须为 `AXWindow` 且子角色为标准窗口（`AXStandardWindow` 或缺省）、未最小化；坐标转换 `AppKit y = 主屏高度 - CG maxY`；写入只设 `AXSize`/`AXPosition`，读回后才算完成；每 1.5s 兜底扫描 + 应用启动/退出通知重排；窗口超过 3 次调整失败记为 `window_avoidance_rejected`。触发日志：`window_avoidance_started` / `window_avoidance_stopped` / `window_avoidance_adjusted` / `window_avoidance_rejected`。
  - 边界：不是系统级预留（不改变系统事件流、其他工具/应用可能再次改动窗口）；仅标准窗口，面板/弹窗/全屏 Space/自绘非标准窗口不处理；有最小尺寸限制的应用可能拒绝缩窄后仅被整体推离；全屏启发式误判会临时停用该屏边带；关闭开关不还原已移动窗口；开启瞬间会把当前落入边带的窗口一次性推出（如贴左的全宽窗口）；手动拖动进入边带的窗口被记为停放（`userPlaced`）不推回，后续同尺寸扫描也保持落点；它的尺寸再次变化后清除停放并重新避让（即使只改了宽，只要底边仍压在边带内也会被拉回）；从未被拖动的窗口在边带变化后仍会被纠偏。
- **权限撤销**：每次调用前检查；被撤销时功能置灰并提示，不崩溃、不反复弹窗；升级后授权失效时提示"移除旧条目后重新添加"。

### 7.6 热键 / 菜单栏 / 设置 / 登录项

- 热键：Carbon `RegisterEventHotKey`；【提议】默认"展开/收起当前屏启动台"；注册失败（被占用）在设置中提示并允许重设。
- 菜单栏：`NSStatusItem`，`accessory` 激活策略（无 Dock 图标）；菜单含设置、重新扫描、导入旧布局、显示/隐藏全部 Dock、退出。
- 设置：SwiftUI 常规窗口，页签为通用、显示器与 Dock、外观、快捷键、权限、导入、关于。
- 登录项：`SMAppService.mainApp.register()`；状态为"需用户批准"时提示。

### 7.7 拖放

- 库内重排、拖到文件夹建组、拖出文件夹、拖到 Dock 固定项、从 Finder 拖入应用。
- 跨屏拖放与拖到 Finder（提供文件 URL）需要实测；【待验】。
- 取消（Esc）或失败时布局不变，不留半成品。
- 承载方式：先试 SwiftUI 网格；不足则改 `NSCollectionView`（§12-8）。

---

## 8. 权限矩阵

| 能力 | 权限 | 说明 |
|---|---|---|
| 贴边常驻、展开/收起、文件夹、应用库、拖拽、热键、开机启动、旧布局导入 | 无 | 公开 API |
| 扫描 / 启动 / 激活 / 隐藏 App、运行中指示 | 无 | 非沙盒分发 |
| 最小化 / 恢复窗口 | 辅助功能（按需） | macOS 27 中名为"设备控制与数据访问" |
| 通知角标 | 辅助功能（按需） | 依赖未文档化属性名 `AXStatusLabel`；Apple App 覆盖度【待验】；默认关闭 |
| 窗口预览 / 录屏 | **永不请求** | v1 不做窗口预览 |
| 输入监控 / 自动化 / 完全磁盘访问 | 不需要 | — |

辅助功能权限是系统级"全有或全无"，无法只授权角标或只授权最小化。策略：启动器核心零权限；首次开启相关功能时引导授权；拒绝时置灰并解释。

---

## 9. 实施里程碑

粗估为单人工作量，仅用于排期参考。

| 里程碑 | 范围 | 依赖 | 验收标准 | 粗估 |
|---|---|---|---|---|
| **M0 工程骨架** | SwiftPM 包、`.app` 打包脚本、门禁脚本、目录结构、LICENSE | — | `scripts/verify.sh` 全绿；产出可启动的菜单栏 App | 1–2 天 |
| **M1 数据层** | 模型、`ConfigStore`（原子写/迁移/备份/损坏恢复）、引用完整性规则 | M0 | 单元测试覆盖迁移与损坏恢复；变异测试通过 | 2–3 天 |
| **M2 应用库** | 扫描、索引、图标缓存、缺失应用、增量更新；旧库 schema 调研（只读 dump） | M1 | 300 个应用扫描 < 2s；卸载后显示占位且引用保留 | 3–4 天 |
| **M3 单 Dock 贴边与状态机** | 左边缘 → 四边缘；触发条/收起条/展开面板；桌面常驻与边缘触发；**键盘焦点 spike** | M1 | 原型 harness 扩展到四边缘并全部 PASS；键盘焦点结论落地 | 4–6 天 |
| **M4 启动台面板内容** | 网格、分页、文件夹、搜索、拖拽整理 | M2、M3 | 拖拽重排/建文件夹/拖出/搜索可用；取消拖拽不改布局 | 5–8 天 |
| **M5 多屏与多 Dock** | UUID 映射、每边一个、复制配置、拔插恢复、镜像与冲突处理 | M3 | 双屏拔插后配置回到原屏；复制到已占用边有确认 | 3–5 天 |
| **M6 全屏与原生 Dock 协同** | 全屏检测（三档开关）、原生 Dock 让位、可选深度隐藏 | M3、M5 | 全屏判定与真值一致率达标；同边不重叠 | 3–5 天 |
| **M7 完整 Dock 模式** | 运行指示、最小化/恢复、角标实验开关、权限引导与撤销处理 | M3 | 未授权时全部功能可用且无弹窗骚扰；授权后最小化/恢复可用 | 3–5 天 |
| **M8 旧布局导入** | 导入器（只读）、覆盖确认、失败回退 | M2 | 升级机可导入页面/文件夹/顺序；失败时回退默认库 | 2–4 天 |
| **M9 设置与入口** | 设置窗口、菜单栏、全局热键、开机启动 | M3–M8 | 设置项即时生效并持久化；热键冲突有提示 | 2–3 天 |
| **M10 发布准备** | 通用二进制、固定自签证书签名、README 与安装命令、回归门禁、截图 | 全部 | 干净机器按 README 安装可用；门禁全绿 | 2–3 天 |

合计约 30–48 人日（粗估）。

---

## 10. 测试策略

- **单元测试（Swift Testing）**：模型与引用完整性、迁移、几何计算（安全区、原生 Dock 偏移）、状态机（注入时钟）、UUID 映射、搜索匹配、全屏判定与 Dock 让位的纯函数。
- **集成测试**：`ConfigStore` 原子写与损坏恢复；扫描器对临时目录；导入器对 fixture 数据库。
- **UI 实测（沿用原型 harness）**：真实指针 + 真实全屏 + 截图 + JSONL 日志断言；每条断言都能被变异（删事件、改前台、改几何）弄红，防止假绿。
- **门禁 `scripts/verify.sh`**：构建、单元测试、私有符号扫描（`otool -L` / `nm -u`）、禁止的 `import` 与字符串扫描、`Info.plist` 权限键扫描、文档计数。
- **变异测试**：对状态机、全屏判定、Dock 让位、门禁脚本做"改回 bug 必须变红"。
- **手工验收清单**：双屏、拔插、镜像、锁屏、休眠唤醒、系统升级后回归。

---

## 11. 性能与稳定性预算【提议】

| 指标 | 目标 |
|---|---|
| 冷启动到首个 Dock 可见（100 个应用） | < 1.5s |
| 扫描 300 个应用（后台） | < 2s |
| 面板展开动画 | 60fps（ProMotion 120fps 尽力） |
| 常驻内存 / 图标缓存 | < 150MB / ≤ 64MB |
| 屏幕变化、拔插后重排 | < 500ms |
| 全屏切换响应 | < 300ms |
| 发布前浸泡（多屏 + 全屏 + 拔插 + 休眠） | 48 小时无崩溃 |

---

## 12. 风险与待验证清单

| # | 风险 | 影响 | 验证方法 | 验收 | 回退 |
|---|---|---|---|---|---|
| 1 | 可 key 的非激活面板在全屏 Space 收不到键盘或抢前台 | 搜索不可用 / 全屏被打断 | spike：在全屏 helper 上方展开可 key 面板，注入键盘事件 | 全屏 App 仍为 frontmost 且未退全屏；搜索可输入；Esc 可收起 | 搜索改为"点击后激活"，或用独立小窗口承载 |
| 2 | 全屏检测误判 | 误隐藏或遮挡全屏内容 | 用原型 helper 的原生全屏标志作真值，对比 `CGWindowList` 判定 | 样本（Safari/Chrome/QuickTime/预览/VS Code 全屏 + 最大化窗口）一致率 ≥ 95% | 三档开关，异常时默认 `edgeOnly` |
| 3 | 原生 Dock 让位 | 重叠或空隙 | 常显 / 自动隐藏 / 放大三种场景实测 | 常显时间距 8pt 不重叠；自动隐藏时按预留厚度不重叠（原生 Dock 隐藏期间允许留空隙）；"离边距离"设置生效 | 不预留、贴边 + 设置提示 |
| 4 | 角标 `AXStatusLabel` | 读不到或系统升级失效 | 10 个常见 App 实测 | 第三方 App 角标准确；Apple App 读不到则文档说明 | 已定保留为默认关闭的实验开关；读不到不显示 |
| 5 | 辅助功能授权跨版本延续 | 每次升级重新授权 | 用同一张自签证书签两个构建，升级后读 `AXIsProcessTrusted()` | 仍为 true | README 写"升级后重新授权"步骤 |
| 6 | 旧 Launchpad 库 schema | 导入失败 | dump schema + 造 fixture | 26/27 升级机可导入页面/文件夹/顺序 | 跳过导入，生成默认库 |
| 7 | 显示器 UUID 冲突 / 镜像 / DisplayLink | 配置套错屏 | 同型号双屏拔插、镜像切换、扩展坞 | UUID 稳定；冲突有提示；不自动套用 | 不自动套用 + 提示 |
| 8 | SwiftUI 网格拖拽不足 | 重排或跨屏拖放不可靠 | 原型对比 `NSCollectionView` | 重排、建文件夹、跨屏拖放均可用 | 改用 `NSCollectionView` |
| 9 | 展开面板在个别全屏 App 上不显示 | 个别 App 失效 | 5 类 App 实测 `fullScreenAuxiliary` | 全部可显示 | 记录已知例外并提供"始终置顶"开关 |
| 10 | 锁屏 / 唤醒后层级或位置异常 | Dock 消失或错位 | 锁屏、睡眠、唤醒后重排 | 500ms 内恢复 | 监听 `sessionDidBecomeActive` 强制重排 |
| 11 | FSEvents 监听应用目录 | 权限或性能问题 | 实测新装与卸载 | 5s 内反映 | 定时低频重扫 |
| 12 | 系统大版本升级破坏 | 需回归 | 每次大版本重跑 harness | 通过 | 降级开关 + 已知例外清单 |

---

## 13. 分发与签名

- **构建**：`scripts/build_app.sh` 产出 `dist/LaunchDock.app`（arm64 + x86_64 通用二进制）；`Info.plist` 设 `LSUIElement=true`，不含 `NSScreenCaptureUsageDescription`、`NSAppleEventsUsageDescription` 等权限用途键。
- **签名**：默认使用固定自签证书 `LaunchDock Signing`（`scripts/setup_signing.sh` 在仓库外 `~/.config/launchdock/signing/` 创建专用 keychain + 10 年证书，已存在时保留且拒绝覆盖）。Designated requirement 固定为 `identifier "com.launchdock.app" and certificate leaf = H"<证书哈希>"`，因此 TCC 授权跨重新构建/更新可匹配；私钥/密码文件不入库，需离线备份，重新生成证书等同更换身份，所有用户需重新授权。`scripts/audit.sh` 与 `scripts/release.sh` 拒绝 ad-hoc（cdhash）或非证书签名；`LAUNCHDOCK_SIGN_IDENTITY=-` 仅用于显式一次性构建。TCC 端到端（授权一次 → 更新 → `AXIsProcessTrusted()` 仍为 true）仍需在真实签名包上手动验证。
- **安装**：README 提供 `xattr -dr com.apple.quarantine /Applications/LaunchDock.app`，附 SHA-256 校验值；旧版 ad-hoc 构建切换到固定签名版本时需移除旧条目并重新授权一次。
- **升级**：内置 Sparkle 更新（见验证记录）；固定签名身份保留辅助功能授权。
- **CI**：GitHub Actions 跑构建、单元测试与私有符号扫描；Release 产物由维护者本地固定签名后上传。

---

## 14. 决策记录

| # | 问题 | 决定 | 日期 |
|---|---|---|---|
| Q1 | 角标是否留在 v1（依赖未文档化属性名 `AXStatusLabel`） | 保留为默认关闭的实验开关；读不到不显示，不影响其他功能 | 2026-12-23 |
| Q2 | 原生 Dock 自动隐藏且与 LaunchDock 同边 | 始终预留估算厚度；另在设置中提供"离边距离"可调 | 2026-12-23 |
| Q3 | 运行中 App 的点击行为 | 采用系统 Dock 行为：点击前台 App 最小化其窗口，再点恢复 | 2026-12-23 |
| Q4 | 能否把应用黄键的最小化落点改到 LaunchDock | 公开 API 做不到；只做镜像：每 Dock 独立开关（默认关），镜像原生最小化窗口到收起条并点击恢复，无实时缩略图 | 2026-12-24 |
| Q5 | 设置中修改一个 Dock 的所在边是否重排 Dock 卡片 | 否：`ConfigValidator.normalized` 不再按边排序，保留存储顺序（即 Dock 卡片顺序），改边只更新该 Dock 的 `edge` | 2026-12-24 |
| Q6 | 原生 Dock 自动隐藏时 LaunchDock 何时上移让位 | 观测到 Dock 条窗口 `isOnscreen=true`（原生 Dock 真正显示）后才上移；观测不可用时保持上次确认状态，绝不凭指针触边预判 | 2026-12-24 |
| Q7 | 双击窗口边缘铺满是否算全屏隐藏 | 不算：辅助功能可用时用公开绿色按钮 AX 子角色核验——`AXFullScreenButton` 剔除、仅 `AXZoomButton` 视为原生全屏 Space；未授权辅助功能时保留几何回退 | 2026-12-24 |
| Q8 | 默认界面语言是否固定 English | 否：新配置默认 `system`（跟随 macOS 首选语言：中文系→简体中文，其余→English），设置中可显式选 System / English / 简体中文；旧配置里显式 `en` / `zh-Hans` 保留，缺失或未知值按 `system` 处理 | 2026-12-24 |

后续新增决策追加到本表，不改写历史行。

---

## 附录 A 目录结构

```
LaunchDock/
├── LICENSE                      # MIT
├── README.md                    # 安装（含 xattr）、使用、构建
├── docs/PLAN.md                 # 本文件
├── Package.swift
├── Sources/
│   ├── LaunchDockApp/           # 入口、菜单栏、设置
│   ├── LaunchDockCore/          # 模型、配置、应用库、显示器、检测、权限
│   └── LaunchDockUI/            # 触发条、收起条、展开面板、设置视图
├── Tests/LaunchDockTests/
├── scripts/
│   ├── build_app.sh             # 组装并签名 .app
│   ├── verify.sh                # 门禁
│   └── ui_harness/              # 真实指针 + 全屏实测
└── prototype/                   # 本次最小原型（构建、日志与截图为本地产物，不入库）
```

## 附录 B 复现原型验证

需保持屏幕解锁；脚本使用真实鼠标事件并临时进入一次全屏，约 10 秒后自动清理进程。

```bash
cd LaunchDock
bash prototype/build.sh
caffeinate -d -u -t 90 bash prototype/run_validation.sh
```

## 附录 C 术语

- **收起条**：贴边常驻的图标条（桌面态可见）。
- **触发条**：屏幕边缘 4pt 宽的不可见区域，全屏隐藏时用于唤出收起条。
- **展开面板**：从所在边展开的启动台大面板。
- **原生 Dock**：macOS 系统 Dock。
- **spike**：为验证单一技术风险而做的短周期试验，先于正式实现。

---

## 附录 D 实施记录（2026-12-23）

### D.1 已落地

- 工程：SwiftPM（`LaunchDockCore`、`LaunchDockApp/LaunchDock`、`LaunchDockTests`）；`scripts/build_app.sh` 产出通用二进制（arm64 + x86_64）的 `dist/LaunchDock.app`；`scripts/audit.sh`、`scripts/verify.sh`、`scripts/ui_harness/`。
- 数据层：`ConfigDocument`（含自定义 Codable，解决 `[UUID: AppFolder]` 被编码为数组的问题）、`ConfigStore`（原子替换、10 份备份轮转、损坏隔离、未来 schema 保护、schema 0→1 迁移）、`ConfigValidator`。
- 应用库：`AppScanner`、`LibraryOps`（合并/缺失应用保留引用/文件夹创建移出解散/顶层排序/跨页移动/归一化）、`LibrarySearch`、`LaunchpadImporter`（按真实 schema：ROOTPAGE → page(type3) → app(type4/5) 或 folder(type2)+groups+容器页(type3)）。
- 几何与状态机：`DockLayoutCalculator`（四边、菜单栏避让、以 `visibleFrame` 为可用区；原生 Dock 带无论在底/左/右还是与 LaunchDock 同边/跨边一律不侵入，自动隐藏时按估算带预留；同边 8pt 间距、每 Dock 离边距离；真正的全屏 Space 忽略已隐藏的 Dock 带、恢复整屏可用高度；输出 `workFrame` 便于日志与验收）、`DockStateMachine`（desktopPinned / fullscreenHidden / revealed / expanded 及取消后超时边界）、`NativeDockCalculator`、`NativeDockReveal` / `NativeDockRevealPolicy` / `NativeDockWindowProbe`（自动隐藏 Dock 的真实显隐观测与决策：Dock layer-20 条窗口 `isOnscreen` 为准；观测不可用不凭指针预判）、`FullscreenButtonSignal` / `FullscreenWindowVerdict`、`FullscreenHeuristic`（regular 激活策略应用白名单 + 几何阈值；`verifyingNativeFullscreen` 按公开 AX 绿色按钮子角色剔除铺满缩放窗口；排除 accessory 后台 helper）。
- 窗口避让：`WindowSpaceReservation.swift`（`ReservedBand`、`SpaceReservationBuilder`、`WindowAvoidancePlanner` 纯几何、`WindowAvoidanceEngine` 状态机/退避/读回确认）；App 层 `WindowAvoidanceService.swift`（AXObserver、窗口资格过滤、坐标转换、写入与读回、兜底扫描），由 `DockCoordinator` 在每次布局重排后推送边带；`GlobalSettings.windowAvoidanceEnabled` 默认开启；设置页「完整 Dock 模式」增加开关。
- 桌面交互补全：`LibraryNodeTile` 拖拽悬停高亮（应用→应用显示 `＋`、→文件夹显示 `↓`，放大 1.06 与背景高亮）；`AppModel.handleLibraryDrop` 合并区扩大到横向 15%–85%（两端 15% 仍为重排），并记录 `library_folder_created` / `library_folder_app_added`；`AppModel.addPin` 允许重复 `.separator`，新增 `addSeparator`、`pinFolderToDock` 与 `pin_added(kind=separator|folder|app)`；`LaunchpadPanelView` 底部改为 `dockShelf`（左：`显示器名 · 边`；中：本 dock 常驻图标/间隔；右：`＋间隔`；货架是应用/文件夹投放目标，只影响当前 dock）；`LaunchpadGridMetrics.footerHeight` 改为 70（页码 16 + 间距 8 + 货架 46）；设置页「添加固定项 → 间隔」同步改名。
- 桌面界面与分页（本轮重设计）：`PanelViews.swift` 改为 Liquid Glass 风格（`glassEffect(.regular, in:)`，旧系统 `.regularMaterial`）：玻璃药丸收起条 + 彩色九宫格 Launchpad 图标；面板为半透明玻璃（`panelShape` 贴边圆角），标题「启动台」+ 胶囊搜索框 + 齿轮设置入口（`⌘,`，回调 `AppModel.onOpenSettings`）+ 紧凑页码点 + 底部固定胶囊；`LaunchpadGridMetrics` 与 `LibraryOps.reflowPages` 按实际网格容量重排分页（`AppLibrary.pageCapacity` 24→45；`ConfigValidator.normalized` 不再按固定容量硬切页）。
- 深度隐藏引擎：`DeepDockHiderEngine`（Core，依赖注入命令与备份读写）——备份失败/损坏阻止启用且不覆盖原备份、偏好写入失败回滚、恢复失败保留备份并保持待重试、`defaults delete` 仅容忍键不存在的非零退出（按本机 CLI 实测同时识别 `Could not find key` 与旧版 `does not exist` 文案）、重启 Dock 失败回滚；App 层 `DeepDockHider` 仅封装真实 `defaults`/`killall` 与日志。
- 界面语言：`LanguagePreference`（`system` / `en` / `zh-Hans`，默认 `system`）与 `SystemLanguage.resolve(preferredLanguages:)`（按 macOS 首选语言顺序取第一个受支持语言：任何 `zh*` → 简体中文，任何 `en*` → English，全不支持 → English）；`GlobalSettings.language` 存偏好，`AppModel` 在启动/提交时解析为具体 `AppLanguage` 设置 `L10n.language`，扫描、导入与应用显示名更新均使用解析后的语言；设置页 `LanguageChips` 显示「跟随系统 / English / 简体中文」三芯片（`systemLanguage` 词条），`AppModel.setLanguage` 记录 `language` 与 `resolved_language` 日志并持久化。已有配置的 `en` / `zh-Hans` 保持显式覆盖；缺失或未知值解码为 `system`。
- 最小化窗口镜像：`MinimizedWindows.swift`（Core：`MinimizedWindowCandidate<Element>` / `MinimizedWindowEntry` / `MinimizedWindowTracker<Element>` 稳定 ID 追踪与标题归一化）；`MinimizedWindowMonitor.swift`（App：AXObserver 应用级最小化/恢复通知、`CGWindowListCopyWindowInfo` 发现、15s 安全重扫、私有串行队列、恢复写 `kAXMinimizedAttribute=false`）；`AppModel.minimizedWindows` 发布后经 `onMinimizedWindowsChanged` 通知 `DockCoordinator` 重算含 `mirroredWindowCount` 的布局；`DockStripView` 在常驻项后渲染细分隔线 + `MinimizedWindowTileView`（应用图标 + 小窗口角标 + 单行标题，无实时缩略图）；设置页每个 Dock 的 Behavior 增加 `Minimized Windows` 芯片（`ChipFlowLayout` 自动换行），`DockBehavior.showMinimizedWindows` 默认 false；Dock 卡片顺序改为保留配置数组顺序（`ConfigValidator.normalized` 移除按边排序），改边不再重排其它 Dock 设置卡片。
- App 层：`AppDelegate`（菜单栏、显示器/唤醒观察、热键、登录项、深度隐藏失败状态提示与重试）、`AppModel`（状态与配置变更、扫描、导入、启动/激活/最小化意图、FSEvents 目录监听、`pin_added` 日志）、`DockCoordinator`（1 秒轮询原生 Dock 偏好与 `NSScreen.visibleFrame` 并重排，Dock 尺寸/位置/放大选项变化后整体退开；重复显示 UUID 去重；热键优先鼠标所在屏且含启动台的 Dock）、`DockInstance`（三面板 NSPanel、全局/本地点击与 Esc 监听、展开时成为 key 的非激活面板、日志）、`DockStripView` / `LaunchpadPanelView`（底部固定投放区「把应用拖到这里，固定到收起条」）/ `FolderOverlayView`（SwiftUI，`@StateObject` 本地状态；角标按各 Dock `showBadges` 开关）、`SettingsView`（通用 / 显示器与 Dock / 应用库 / 关于；热键预设 `⌃⌥Space`、`⌘⌥Space`、`⌃⌥L`、`⌘⌥L`；已改版为自绘侧边栏 + 卡片布局：暖纸 `#F6F2E9` / 墨色 `#171A1F` / 朱红 `#B93A20`（AA 5.1:1）、衬线标题与超大页码、点阵纸纹、硬偏移阴影、自绘开关/分段/快捷键芯片/滑块刻度尺，隐藏式标题栏，移除解释性说明）、`AccessibilityService`（最小化/恢复、实验性 `AXStatusLabel` 角标）。
- 权限口径：不请求录屏、输入监控、自动化、完全磁盘访问；辅助功能仅在开启完整 Dock 模式功能时按需提示；应用使用固定自签证书签名（非 Apple 开发者 ID）、不公证、不上架，README 提供移除隔离命令与从旧 ad-hoc 构建切换时的一次性重新授权步骤。

### D.2 实测通过

> 注：下文引用的 `artifacts/...` 截图与日志均为本机实测产物，已由 `.gitignore` 排除、不随仓库分发。

- `swift run LaunchDockTests`：88 项测试全部通过（含本轮新增 4 项：`config.minimizedWindowMirroringDefaultsOffAndPersistsPerDock`、`config.normalizationPreservesDockOrderWhenAnEdgeChanges`、`minimizedWindows.trackerKeepsWindowIdentityAcrossTitleCollisions`、`geometry.mirroredMinimizedWindowsExtendStripOnEveryEdge`），`scripts/verify.sh` 全 7 步通过，本地化门禁 180 个词条、33 个 Swift 文件 0 越界中文。
- 本轮变异测试（全部 exit 1，随后还原全绿）：把 `ConfigValidator` 的按边排序加回去（`normalizationPreservesDockOrder…` 失败）、把 `showMinimizedWindows` 旧配置默认值改成 true（默认关闭测试失败）、`DockStripCalculator` 忽略 `mirroredWindowCount`（度量测试期望 173 得 72）、`MinimizedWindowTracker` 改按标题匹配替代元素身份（同名窗口重排后 ID 错位）、跳过标题归一化（`Plan\nQ3\tReview` 未折叠）。
- 镜像最小化窗口端到端实测（macOS 27.2.1，调试构建直接启动继承辅助功能信任，隔离配置 `left` Dock `showMinimizedWindows=true`、`right` Dock `false`）：启动后 0.86s 发布首个镜像列表（拾取系统里已有的最小化窗口，`minimized_window_mirror_started` → `minimized_windows_changed count=1`）；用独立目标进程最小化 `Mirror Test Window`，AXObserver 约 10ms 内刷新为 `count=2`，左侧收起条从 `[0,511.5,94,173]` 扩为 `[0,474,94,248]`，右侧未开启镜像的 Dock 保持 `[1724,562,76,72]` 不变；悬停左边缘浮现后 AX 树含「启动台 / 微信开发者工具 corridor-minigame / target_bin Mirror Test Window」三个按钮，截图 `artifacts/mirrored_minimized/02_strip_mirrored.png`；对镜像按钮 `AXPress` 后目标窗口 `kAXMinimizedAttribute` 从 true 变 false、日志 `minimized_window_restore_requested` → `minimized_windows_changed count=1` → `minimized_window_restored`。
- 设置页实测（`--show-settings`，隔离英文配置，截图 `artifacts/mirrored_minimized/01_settings_docks.png`）：DOCK 01 / DOCK 02 各有一套 Behavior 芯片，新增 `Minimized Windows` 在 6 个芯片时自动换到第二行（不溢出卡片），DOCK 01 为开启态（深色）、无障碍树可读；在设置窗口按 `Bottom` 把 DOCK 01 的 Edge 从 Left 改为 Bottom 后，AX 树仍为 `DOCK 01 Bottom Dock` / `DOCK 02 Right Dock`，持久化配置顺序 `[bottom, right]` 与 ID 顺序不变。
- 本轮（原生 Dock 真值 + 全屏误判修复）`swift run LaunchDockTests`：92 项测试全部通过（新增 4 项：`geometry.nativeDockRevealPolicyWaitsForRealObservation`、`geometry.nativeDockWindowProbeUsesRealOnscreenState`、`fullscreenHeuristic.zoomedFillWindowIsVetoedByGreenButtonSignal`、`fullscreenHeuristic.greenButtonSubroleSignal`）；`scripts/verify.sh` 全 7 步通过。
- 本轮变异测试（全部 exit 1，随后还原全绿）：策略改成指针触边即 revealed（`expected Optional(false), got Optional(true)`）、窗口探针忽略 `isOnscreen`（隐藏仍返回 true）、跳过 AX verdict 过滤（铺满窗口未剔除）、绿色按钮子角色恒返回 nil（`AXZoomButton` 未判为全屏）。
- 原生 Dock 真实显隐探针：见 §7.3 实测；另在隔离调试实例中验证「快速掠过边缘 120ms 后停在边带内」不会触发 `native_dock_visibility_changed`，收起条保持在物理底边（`strip_frame_appkit` y=0）。
- 铺满窗口 vs 原生全屏端到端（macOS 27.2.1 调试构建直接启动继承辅助功能信任，隔离配置 bottom Dock）：
  - 禁用窗口避让：测试窗口设为 `[0,40,1800,1129]`（AX 绿色按钮 `AXFullScreenButton`），等待 >1.5s 无内置屏 `fullscreen_state_changed`，状态保持 `desktopPinned`（修复前纯几何必然命中全屏）。
  - 开启窗口避让：同样设为铺满 → `window_avoidance_adjusted` 把窗口压回 `[0,40,1800,1053]`（底边止于 CG y=1093，留出底部 76pt 收起条位置），内置屏仍未被判全屏。
  - 点击绿色按钮进入原生全屏（AX 子角色变 `AXZoomButton`，CG `[0,39,1800,1130]`）→ `fullscreen_state_changed` 含内置屏、状态切至 `fullscreenHidden`；再次点击退出后内置屏从全屏集合移除并回到 `desktopPinned`。
- 深度隐藏引擎变异测试：忽略损坏备份、恢复失败仍删备份、容忍任意 `delete` 失败、只认旧版 `does not exist` 文案、决策忽略待恢复备份五类变异均被测试捕获（exit 1）。Dock 带避让变异测试：忽略 `visibleFrame`、只预留同边 Dock 带、忽略自动隐藏估算三类变异均被测试捕获（exit 1）。窗口避让变异测试：去掉纯移动语义、忽略最小尺寸回退、边带取近侧、去掉拒绝退避四类变异均被测试捕获（exit 1），还原后全绿。
- `scripts/audit.sh`：真实应用通过；注入私有框架引用、注入 `NSScreenCaptureUsageDescription` 均被拦截（退出码 1）。
- 生产 App UI harness（`scripts/ui_harness/run.sh`，重设计后重跑通过）：桌面态（原生 Dock 常显；启动时若已有其他全屏 Space 自动跳过桌面阶段）点击默认收起条展开玻璃面板 → 收起条与面板均在 `visibleFrame` 可用区内，面板底部精确停在 Dock 带顶边（`y=67`、`work=[0,67,1800,1062]`）→ Esc 回 `desktopPinned`（截图 `00_desktop_expanded_above_dock.png`）；随后全屏 Space 下左边缘浮现 → `work` 扩为 `[0,0,1800,1129]` → 点击展开玻璃面板，按 5×10 网格重排为 50/50/11 三页 → 真实鼠标把首个应用（微信读书）拖到面板底部固定区（`pin_added`、`config.json` 持久化）→ 键盘输入 `safari`（1 个结果）→ Esc 收起 → 再次唤出收起条；全屏测试 App 未退出全屏、前台不被抢。随后 AXPress 两次「添加间隔」（`pin_added` kind=separator ×2）持久化 `[启动台, 微信读书, 间隔, 间隔]`；再真实拖拽「活动监视器」到「AirPort 实用工具」创建文件夹（`library_folder_created`，配置 `folders` 含两应用，页面计数 `[49,50,11]`、总应用仍 111）；校验器断言这些状态与 `library_pages_reflowed` 事件（截图 `03c_folder_created.png`、`04b_separators_added.png`）。
- 窗口避让 harness（`scripts/window_avoidance_harness/run.sh`）：底部 Dock（收起条 `[670,75,460,76]`，边带边界 151pt）。启动生产 `LaunchDock`（直接执行可执行文件，继承终端辅助功能信任，`accessibility_trusted_for_app=true`，`window_avoidance_started displays=1 bands=1`）与 `ResizeTest` 普通窗口 App（`[650,350,500,350]`）：真实鼠标从窗口下边缘 `(900,818)` 拖到 `(900,1078)`（进入边带 60pt），日志显示窗口尝试越过边界（出现 43 个 resize 帧）后由 `window_avoidance_adjusted` 压回 `[650,151,500,549]`，最终窗口底边 151、上沿保持 700；触发缩放后窗口被压为 `[0,151,1800,978]`（顶边保持菜单栏下沿 1129、宽度铺满 1800）；截图 `artifacts/window_avoidance/01_after_drag.png`、`02_after_zoom.png`。
- 桌面实际查看：玻璃收起条与展开面板截图 `artifacts/desktop_redesign/00_desktop_strip.png`、`01_desktop_panel.png`、`02_panel_window.png`；面板右上齿轮（AXPress）可打开设置（`settings_opened`），`⌘,` 快捷键同样可打开；分页自检：111 应用桌面 3 页 45/45/21、全屏 3 页 50/50/11。
- 首次启动桌面态：隔离配置启动最终构建，主屏左边缘显示默认收起条，菜单栏应用无 Dock 图标（`artifacts/first_run/first_run_desktop.png`；重设计前旧截图，仅作历史证据）。
- 设置窗口改版：`--show-settings` 冒烟通过并逐页查看窗口级截图——整屏首次打开 `artifacts/settings_redesign/00_opening_fullscreen.png`、通用 `01_general.png`、显示器与 Dock `02_docks.png`、应用库 `03_library.png`、关于 `04_about.png`、复制 Dock 弹层 `05_copy_sheet.png`；四个页签渲染、侧边栏高亮/悬浮/自定义焦点环、卡片对齐、按钮等高、滑块刻度尺、窗口圆角与交通灯位置均正常。辅助功能 `AXPress` 实测：显示全部 LaunchDock 开关写入 false→true、热键芯片 `⌘⌥Space` 写入 modifiers 2304 再切回 6144、离边距离滑块 AXIncrement/Decrement 写入 0→1→0、复制 Dock 弹层打开并按「取消」关闭、AX 树含「复制到…/删除此 Dock/上移/下移/移除」无障碍名称；设置窗口用 `screencapture -l` 单独抓取（并在启动时另抓一张整屏），验证期间不移动用户鼠标。
- 收起条点击反馈（本轮）：放大浮层绘制放大磁贴时基础层图标隐藏，原逐磁贴 `@StateObject` 的按压脉冲画在被隐藏的基础层上看不见，而浮层副本没有手势/状态，表现为点击收起条应用无反馈。新增 `StripTapFeedbackModel` + `StripTileTapFeedbackModifier`（`Sources/LaunchDockApp/StripTapFeedback.swift`，按 `pin-<index>` / `window-<id>` 共享 `pulsingKey`，按下缩小至 0.80、透明度 0.58 并保持 0.16s 后弹簧回弹），由 `DockInstance` 持有并同时传给交互收起条与放大浮层；浮层副本虽然 `allowsHitTesting(false)`，仍观察同一模型渲染同一按压反馈。60fps 录屏实测点击「备忘录」：按压保持帧图标明显缩小变暗，松开后经 8 帧回弹恢复；点击仍立即触发应用动作（`dock_icon_clicked`）。
- 本轮（点击反馈 / 全屏判定 / 边缘抑制）`swift run LaunchDockTests` 140 项全过（新增 `stateMachine.edgeTriggerSuppressesStaleHoverUntilPointerExits`、`fullscreenHeuristic.staleGreenButtonOnRealFullscreenWindowStillHides`）；变异测试 3 类全部被捕获（`coversMenuBarBand` 两个分支恒返回 false → `139 passed, 1 failed`；`topGap <= 1` 改成 `<= 9999` 无条件保留 → `138 passed, 2 failed`；`EdgeTriggerGate.allowsEntry` 恒为 true → `139 passed, 1 failed`），逐项还原后复跑 140 项全绿。
- 本轮：`DockInstance` 触发条接入 `EdgeTriggerGate`（`triggerShown(pointerInside:)` 进入 `showTrigger`/初始隐藏态，`mouseExited` 清除抑制）；`FullscreenMonitor` 调 `verifyingNativeFullscreen(windows:verdicts:displays:)`。真实 Dia 全屏（macOS 27.3.1，直接启动 `/Applications/LaunchDock.app` 继承辅助功能信任）：修复前收起条保持 `on=true` 盖在全屏上；修复后全屏进入 → `fullscreen_state_changed`、`state_changed desktopPinned → fullscreenHidden`、`strip_hidden`，底边悬停只显示 LaunchDock 收起条（截图底部仅一条），原生 Dock 保持 `NativeDockMonitor.revealed=false`，移开指针后 `hide_timeout → fullscreenHidden → strip_hidden`。全屏进入时指针停在底边的 FullscreenTest 场景：进入后 `LaunchDockStrip on=false`，移开再移入才唤出。
- 底边 Dock + 离边距离 12pt：`edge_offset=87 = 67 + 8 + 12`，截图中位于原生 Dock 上方（`artifacts/native_dock_offset/desktop_bottom_dock.png`）。
- 通用二进制：`lipo -archs` 显示 `x86_64 arm64`。
- 外观尺寸设置（本轮）：`DockAppearance` 新增 `stripHeight`（收起条厚度/高度，默认 76，范围 64...160）、`panelWidth`（左/右面板宽，默认 580，范围 280...900）、`panelHeight`（上/下面板高，默认 440，范围 180...900）、`panelIconSize`（面板网格图标，默认 58，范围 28...96）、`panelSpacing`（面板网格间距，默认 12，范围 0...40）；收起条 `spacing` 首次接入设置页（范围 0...32）。旧配置缺字段时回退默认值，默认视觉与原 76pt 条厚、580pt 面板宽、440pt 面板高、5×9 网格完全一致。`DockStripCalculator` 的厚度取 `max(内容所需厚度, stripHeight)`，图标/标签需要更多空间时仍会自动撑开；`DockLayoutCalculator` 直接采用配置的面板宽/高（取消原 55% 屏占比上限），但仍夹在 `workFrame` 内并保留 20pt 边距。`LaunchpadGridMetrics.metrics(for:iconSize:spacing:)` 生成实例级 `tileWidth/tileHeight/columnSpacing/rowSpacing`（`tileWidth=max(96, icon+38)`、`tileHeight=icon+24`、`rowSpacing=columnSpacing+2`），`LibraryGridGeometry`、搜索/文件夹/主网格与拖拽覆盖层全部改用实例度量；设置页「显示器与 Dock」每个 Dock 卡片新增「收起条」（高度、图标大小、图标间距）和「启动台面板」（随所在边显示面板宽度或高度、图标大小、图标间距）两组滑块。
- 本轮 `swift run LaunchDockTests`：97 项全部通过（新增 3 项：`config.dockAppearanceSizeDefaultsClampAndDecodeLegacy`、`geometry.customStripHeightAndPanelSizeApplyPerDock`、`launchpad.gridMetricsHonorCustomIconSizeAndSpacing`）；`scripts/verify.sh` 全 7 步通过；本地化门禁 186 个词条、36 个 Swift 文件 0 越界中文。变异测试（全部 exit 1，随后还原全绿）：收起条忽略 `stripHeight`（期望 112 得 76）、布局忽略 per-dock 面板宽高（期望 680 得 580）、网格忽略自定义图标大小（期望 80 得 58）、`LibraryGridGeometry` 回退静态间距（期望 20 得 12）、`DockAppearance` 去掉高度夹紧（期望 160 得 999）。
- 外观尺寸设置实机验证（隔离配置 `--show-settings`，英文与中文界面均查看）：Dock 卡片渲染「收起条 / 启动台面板」两组滑块（英文 Dock Strip / Launchpad Panel；高度 76pt、图标 48pt、间距 10pt；面板宽 580pt、图标 58pt、间距 12pt），AX 树 7 个滑块范围/默认值正确；AXIncrement 把高度调到 96、图标间距 20、面板宽 680、面板图标 70、面板间距 20 后 `config.json` 落盘且 `layout_updated` 的 `strip_frame_appkit` 宽由 76→96、`panel_frame_appkit` 宽由 580→680；展开面板截图确认 5 列、更大图标与间距生效。

- 本轮界面语言默认跟随系统：`swift run LaunchDockTests` 当前工作区 99 项测试全部通过（本次新增/改写 2 项：`localization.systemLanguageResolutionFollowsPreferredOrder` 覆盖 zh-Hans/en 顺序、zh-Hant→简体、zh_CN、跳过不支持语言、空列表与显式覆盖、System 词条本地化；`localization.defaultFollowsSystemAndConfigPersistsLanguage` 覆盖新配置/旧配置缺省/未知值的 `system` 默认、显式 `en`/`zh-Hans` 兼容与 `system` 持久化）；本机 `Locale.preferredLanguages = ["zh-Hans-CN"]` 解析为简体中文；本地化门禁 187 个词条、37 个 Swift 文件 0 越界中文。
- 本轮语言变异测试（随后还原）：把 `SystemLanguage.resolve` 的 `zh` 分支删掉（中文系统回退英文，测试失败）、把 `GlobalSettings` 默认值改回 `.english` 与把未知值回退改成 `.english`（默认跟随系统测试失败）——均 exit 1。

- 文件夹名称编辑与自定义图标（本轮）：`AppFolder` 新增可选 `icon: FolderIcon?`（`nil` 保持默认应用缩略图；旧配置缺字段按 `nil` 解码，损坏的 `icon` 载荷不拖垮整份配置）；新增 `Sources/LaunchDockCore/FolderIcons.swift`（`.symbol` / `.emoji` 两种 `FolderIcon`、`sanitized()` 清洗、101 个 SF Symbols + 82 个 Emoji 的静态目录、10 种配色 `FolderIconCatalog.colors` 与颜色名本地化 key）；`LibraryOps.setFolderIcon` 仅在接受后值变化时返回 true、拒绝不可渲染的图标，`renameFolder` 改为去空白且同名不改动，`LibraryOps.normalize` 清洗已有文件夹图标；`ConfigValidator.normalized` 经 `normalize` 覆盖。`AppModel.renameFolder` 改走 `mutateConfigIfChanged` 并记录 `folder_renamed`（name_length，不记名称原文），新增 `setFolderIcon` 记录 `folder_icon_changed`（kind，不含图标值）。文件夹详情页 `FolderOverlayView` 头部改为「返回 + 28pt 图标预览 + 标题（双击或铅笔进入原地编辑：回车/失焦提交、Esc 取消、空名回退）+ 调色盘按钮 + 解散」；`ViewThatFits` 在窄面板（如 280pt）或长名称时退化为「仅 chevron 返回、隐藏预览」紧凑头部并保持各按钮不折行。调色盘打开面板内卡片 `FolderIconPickerCard`（`Sources/LaunchDockApp/FolderIconPicker.swift`）：分段「图标/表情」、按当前图标类型同步页签、自动滚动到已选符号/Emoji、`LazyVGrid` 5 列、图标页含 10 色色板（点击即改当前 symbol 颜色）、「默认」恢复缩略图、右上关闭；点选即时生效（`FolderIconView` 改为 `@ObservedObject model` 订阅配置，修复页头/货架图标在模型变更后不刷新的问题），点卡片外遮罩或 Esc 关闭选择卡；`FolderIconView` 自定义图标渲染为配色圆角方块+白色符号或白底 Emoji，运行时用 `NSImage(systemSymbolName:)` 过滤系统不存在的符号。`DockShelf` 货架项、`SettingsView` 固定项行与文件夹行改用 `FolderIconView` 统一显示。`AppModel.panelEscapeInterceptor` 与 `DockInstance.escapeKeyMonitor` 先让瞬态编辑器（重命名输入框、图标选择卡）消费 Esc，再收起整块面板。新增本地化词条 15 个（renameFolder/changeFolderIcon/folderIconSymbols/folderIconEmoji/folderIconDefault/colorRed…colorGray），总计 210 条。
- 本轮测试与验证：`swift run LaunchDockTests` 126 项全过（新增 `folderIcons.catalogAndSanitize`、`library.renameAndSetFolderIcon`、`config.folderIconPersistsAndDecodesLegacy`）；变异测试 5 类全部被捕获（rename 允许空名、setFolderIcon 同值仍报变更、sanitize 放行未知符号、解码忽略 icon、normalize 跳过图标清洗；各 exit 1，还原后全绿）。隔离配置（`--config-dir`，中文界面）真机验证：点击收起条启动台入口 → 打开「文件夹 1」→ 铅笔进入编辑并用 AX 设值 + AXConfirm（以及 System Events 真实回车）提交写入 `folder_renamed`/`config.json`；真实 Esc 取消编辑且面板保持展开；点击调色盘打开 5×2 色板卡片 → 选 `star.fill` + 紫色即时刷新页头/货架/收起条 → 选「表情」页 `🚀` 即时刷新 → 「默认」恢复 2×2 缩略图；关闭/返回后网格磁贴显示自定义图标；重启 App 后收起条与网格仍为已保存图标。窄面板（`panelWidth=280`）验证选择卡完整放入、网格保持 2 列；截图存于本地临时目录（未入库）。未复验：改成 `ViewThatFits` 紧凑头部后在 280pt 下的最终视觉截图因屏幕锁定未再采集（已编译通过）；英文界面文案未逐项截图。
- Space 切换闪烁修复（本轮）：`swift run LaunchDockTests` 138 项全过（新增 `stateMachine.spaceSwitchCollapsesTransientSurfacesAndKeepsRestingPhases`、`fullscreenHeuristic.periodicScanHoldsTransientFullscreenExitUntilSpaceSettles`）；变异测试 4 类全部被测试捕获（`.spaceSwitched` 的 `.expanded` 分支不收起、`.revealed` 分支不收起、`FullscreenScanPolicy` 周期扫描直接采用扫描结果不保留全屏集合、把周期保留逻辑错用到 `.forced` 兜底重扫（守卫改成 `reason != .spaceChange`），过滤运行均为 `0 passed, 1 failed`，随后还原全绿）。窗口行为探针实测（macOS 27.3.1，独立 /tmp 探针，5ms 窗口列表采样）：`.canJoinAllSpaces` 的 NSPanel / 加 `.fullScreenAuxiliary` / 加 `.fullScreenNone` / 普通 NSWindow 全部会出现在全屏 Space；`.moveToActiveSpace`（含 `.fullScreenAuxiliary`）的 NSPanel 不跟入全屏 Space，但 `orderFrontRegardless()` 可在约 10–40ms 内把它移入当前桌面或全屏 Space；桌面间切换时 `orderFrontRegardless()` 约 20ms 把面板带回新桌面。隔离配置 LaunchDock 实测（left Dock，`autoHide=false`，直接启动继承辅助功能信任）：① FullscreenTest 进入原生全屏 Space 时，5ms 监视显示可见收起条在全屏 Space 激活后没有任何 `strip onscreen` 采样（修复前旧行为是随全屏 Space 出现后再隐藏）；② 全屏 Space 左边缘真实指针浮现：`state_changed fullscreenHidden → revealed`、`strip_shown`、`frontmost=FullscreenTest`，收起条被移入全屏 Space 并在指针移开后 `strip_hidden`，全屏 App 保持前台；③ 退出全屏动画期间 0.5s 周期扫描的瞬态「非全屏」误判在修复前已复现（`fullscreen_state_changed []` 比 `space_changed` 早约 0.9s，提前 `strip_shown` 把收起条显示在仍在当前的全屏 Space 上）；修复后用最终构建复测「全屏 → 桌面」（04:58:50 样例）：`fullscreen_state_changed []` / `strip_shown`（50.505–50.506）与监视的 `space_changed`（50.503）同一时刻，无提前误判；全屏 App 仍在过渡动画期间没有任何 `strip onscreen` 采样，桌面 Space 生效后约 31ms 收起条 onscreen。桌面 → 桌面切换的 LaunchDock 级端到端未单独采集（受本机并行全屏测试持续占用空间切换），由 `.moveToActiveSpace + orderFrontRegardless` 探针时序（约 20ms）与 `.spaceSwitched` 状态机单测覆盖。

### D.3 未验证 / 已知缺口

- 辅助功能相关运行时：镜像最小化窗口已通过直接启动继承信任完成真实 AX 实测（最小化 → 镜像 → AXPress 恢复）；收起条点击最小化/恢复已补充隔离实例 + AX 实测（活动窗口首次点击最小化、应用仍处于前台时第二次点击恢复窗口，见下方本轮记录）；实验性角标读取仍未逐一实测（仅点击意图纯逻辑有测试）；窗口避让已通过直接启动继承信任完成真实 AX 实测（拖拽 + 缩放）；通过 `open`/Finder 启动的 ad-hoc 构建仍需用户在系统设置中手动授予辅助功能权限后才生效。
- 镜像最小化窗口未覆盖：非 `.app` 包形式的 accessory 进程（如裸二进制、XPC helper）不镜像；启动时已隐藏且没有 layer-0 CGWindow 的 accessory 应用，要等它再次持有 layer-0 窗口后的下一次 1.5s 发现周期才纳入（15s 安全重扫只重读已跟踪的 `appOrder`，不发现新应用）；拒绝 AX 通知注册的应用只能依赖 15s 安全重扫，状态最多延迟约 15s；被关闭但未触发应用级通知的最小化窗口同样最多延迟到 15s 安全重扫或点击失败后清理；窗口自身的实时缩略图永不提供（不请求录屏）。
- 深度隐藏原生 Dock 未实际触发（会改真实偏好并重启 Dock）；核心引擎由注入故障的单元测试覆盖，真实 `defaults`/`killall` 调用路径未运行。
- 固定自签证书已接入构建/发布/审计门禁（`scripts/setup_signing.sh`、默认 `LaunchDock Signing` 身份、DR 跨重签稳定已实测）；但 TCC 授权跨 Sparkle 更新的端到端手工验证尚未完成（需用户在系统设置授权一次，尤其 macOS 27.3 改为「系统与 App 保护覆盖」手动添加流程）。
- 真实拖动原生 Dock 分隔线改变 Dock 大小后的 1 秒内动态跟随未在真实系统 Dock 上实测（不改动用户 `com.apple.dock` 偏好）；由几何单测（Dock 带 67→100pt 时同边收起条/面板整体上移 33pt、跨边面板底边上移 33pt、自动隐藏/放大估算变化）与全屏切换触发的实时 `layout_updated` 覆盖同一重排链路。
- 窗口避让未在以下场景逐一实测：右/上/左边缘的实时拖拽与缩放、多显示器/外接屏上的边带、有最小尺寸或拒绝 AX 改尺寸的真实第三方应用、全屏 Space 进出时边带启停（单测覆盖但未真机全屏切换验证窗口边缘）、面板/弹窗等非标准窗口的排除（只做了逻辑过滤）、辅助功能权限在拖拽中途被撤销（每个 AX 写入口前有 `ensureTrusted` 二次检查，但未做真机撤销测试）；全屏启发式为既有近似判定，无边框铺满的普通窗口可能被误判为全屏使该屏避让暂时失效。
- 其余边缘（右/上）、外接屏 UI、macOS 26、x86_64 运行、跨屏拖拽、设置里的复制 Dock 对话框、文件夹拖拽与设置内常驻项拖拽排序未逐一自动化验证。
- 全屏检测：已加入公开绿色按钮 AX 子角色核验，并用窗口是否覆盖菜单栏带/物理顶边纠正 Dia 等自绘标题栏应用在原生全屏里仍上报 `AXFullScreenButton` 的陈旧信号；依赖辅助功能授权，未授权或读不到子角色时，自动隐藏原生 Dock 下铺满的缩放窗口仍会被几何误判为全屏（已写入 README 已知限制）。绿色按钮子角色与陈旧信号纠正已用自建 AppKit 窗口、系统 TextEdit 与 Dia 原生全屏验证；其它 Electron/自定义标题栏应用未逐一实测全屏态。
- 界面语言：已有配置文件若在旧版本中保存过 `"en"`（包括从未手动改过语言的旧默认值），升级后仍按显式 English 保留，不会自动切回跟随系统；需要时可在设置中改选「跟随系统」。
- 原生 Dock 真实显隐观测：窗口列表探针字段已用本机 Dock（pid 51812）实测翻转，纯策略/探针由单测覆盖；完整 App 级「触边—原生 Dock 出现—LaunchDock 上移」连续 E2E 受本机指针被用户输入打断影响未完整采到日志，仅验证了快速触边不上移与真值字段。
- FSEvents 自动重扫已接入但未做真实安装/卸载应用的端到端验证。
- 开发环境限制：CLT 缺少 XCTest、Swift Testing 宏插件与 SwiftUIMacros，故测试为可执行运行器，界面层用 `@StateObject` 替代 `@State`。
- 运行中应用临时磁贴（本轮，全部 Dock 统一显示）：新增 `Sources/LaunchDockCore/RunningDockApps.swift`（`RunningAppSnapshot` / `RunningDockApps.transientApps`）：只保留 `activationPolicy == .regular`、非空 bundle ID、非本 Dock 固定项、非排除列表的应用，按 `launchDate` 升序（无启动时间按名称/bundle ID 稳定排序）并去重；每个 Dock 都独立套用该规则，所以未固定的运行中应用会同时出现在所有 Dock，已固定某应用的那个 Dock 不重复显示，其他未固定它的 Dock 仍会临时显示。`AppModel` 从 `NSWorkspace.runningApplications` 发布 `runningApps` 快照（非应用库应用的名称用 `AppDisplayName` 解析并按语言缓存，后台应用只取 `localizedName` 避免额外读盘），启动/退出通知触发 `onRunningAppsChanged` → `DockCoordinator.refreshAll()`；`handleDockIconTap` 放开对应用库条目的硬依赖，使运行时应用也能激活/最小化/恢复。`DockStripCalculator` 的 `segments` / `metrics`、`DockLayoutCalculator.layout`、`DockMagnification.cells/layout/stageHeadroom` 增加 `transientAppCount`，临时应用占用与固定应用相同的磁贴槽位，排布顺序为固定项 → 临时运行中应用 → 可选镜像分隔线 → 镜像最小化窗口；镜像分隔线在固定项为空但存在临时应用时同样出现。收起条与放大浮层（`DockStripLiveContent` / `DockStripOverlayView`）共用 `StripTransientAppContentView` 渲染，使用 `run-<bundleID>` 作为悬停/按压反馈 key，运行指示点跟随该 Dock 的 `showRunningIndicators`，右键提供「固定到 Dock」（应用在库中时）、隐藏、退出；应用退出后临时磁贴与布局长度自动收缩，临时项不写入 `config.json`。
- 运行中应用临时磁贴验证：`swift run LaunchDockTests` 143 项全过（新增 `runningDockApps.transientPolicyFiltersBackgroundPinnedAndExcluded`、`runningDockApps.transientAppearsInEveryDockWhereNotPinned`、`geometry.transientRunningAppsExtendStripLikePinnedApps`）；`scripts/verify.sh` 全 7 步通过（48 个 Swift 文件 / 212 个词条 / 0 越界中文）。变异测试 3 类全部被捕获并还原复跑 143 全绿：去掉 `isRegular` 过滤（`got [bg, old, new]`）、忽略固定项排除（`got [pinned, old, new]` 且第二个测试失败）、几何计算忽略 `transientAppCount`（期望长度 130 得 72），均 exit 1。隔离实例实测（外接屏右边缘，`--config-dir` 隔离配置与日志）：启动后 `dock_ready.strip_frame_appkit` 长度 1058（1 个启动台入口 + 17 个运行中应用，48pt 图标 / 10pt 间距）；打开计算器后 `layout_updated` 长度 1116；终止计算器后 `layout_updated` 回到 1058。内建屏右边缘隔离实例整屏截图目视确认收起条渲染了未固定运行中应用（`/tmp/launchdock-transient-visual/full.png`，本地临时产物）。未改动现有运行中实例（`/Applications/LaunchDock.app`，pid 40950）。
- 内置更新（本轮）：维持 ad-hoc 签名，新增 Sparkle `2.11.1`（`Package.swift` / `Package.resolved`）与固定更新源 `https://github.com/shaoyahu/launch-dock/releases/latest/download/appcast.xml`。`scripts/build_app.sh` 支持 `LAUNCHDOCK_VERSION` / `LAUNCHDOCK_BUILD`（当前默认 `0.5.0` / `6`），把 `Sparkle.framework` 嵌入 `Contents/Frameworks` 并以 `@executable_path/../Frameworks` rpath 链接，写入 `SUFeedURL`、`SUPublicEDKey`、`SUEnableAutomaticChecks`、`SUVerifyUpdateBeforeExtraction`、`SURequireSignedFeed`、`SURequireFeedBundleIdentifier`，同时移除非 ad-hoc 分支的 `--options runtime`（ad-hoc 无 Team ID，Hardened Runtime 的 Library Validation 会阻止加载 Sparkle framework）。`scripts/audit.sh` 增加更新源、Ed25519 公钥格式、安全开关、framework 与 rpath 门禁。`Sources/LaunchDockApp/UpdateController.swift` 驱动菜单栏与「设置 → 关于 → 检查更新…」入口并在启动/每日自动检查（未打包成 `.app` 时禁用）；关于页与侧栏版本号改为读 Bundle，关于页文案提示更新后需重新开启辅助功能。`scripts/release.sh <version> <build>` 构建、打包（`ditto`）、嵌入发布说明、调用 `generate_appcast` 生成签名 `appcast.xml` 并校验，拒绝覆盖已有 zip，要求 build 严格大于上一发布 tag（及本地 appcast）的 build，并拒绝已存在的版本 tag；`scripts/verify_update.swift` 校验私钥与 App 内置 `SUPublicEDKey` 配对、appcast 版本/URL/长度及 zip 的 Ed25519 签名。EdDSA 私钥只存于仓库外 `~/.config/launchdock/sparkle_ed25519.key`（权限 600，需离线备份），公钥写入 `build_app.sh` 与生成的 `Info.plist`。
- 更新验证：`scripts/verify.sh` 全 7 步通过（143 项测试、48 个 Swift 文件、212 个词条、0 越界中文）；隔离配置启动 `dist/LaunchDock.app` 打开设置 → 关于，按钮可点并触发 Sparkle 拉取 feed（首次发布 `appcast.xml` 前返回 404 属预期）；临时版本 `0.3.99 (99)` 跑通 `release.sh` 全链路，篡改同长度 zip 被 `verify_update.swift` 拒绝，build ≤ 4 或 ≤ 上一份 appcast 被 `release.sh` 拒绝；独立探针 App（同一 Sparkle 2.11.1、同一 EdDSA 密钥与安全 `Info.plist`，ad-hoc）经本地 HTTP feed 从 `1.0.0 (1)` 更新到 `1.1.0 (2)`，完成 appcast 验签、zip 下载、EdDSA 验签、原子替换与重启，替换后 `codesign --verify --deep --strict` 通过（探针已清理）。未验证：真实 GitHub Release 发布与端到端下载（需先准备 `RELEASE_NOTES-v0.4.0.md` 并执行 `bash scripts/release.sh 0.4.0 5`；0.3.0 旧版本需手动安装这一次，之后才自动更新）。
- 固定自签证书（本轮）：新增 `scripts/setup_signing.sh`，在仓库外 `~/.config/launchdock/signing/` 创建专用 keychain（`LaunchDockSigning.keychain-db`、密码文件 `.pass` 权限 600）和 10 年期自签代码签名证书 `LaunchDock Signing`（SHA-256 `B6:19:F0:...:2F:66`）；重复运行检测到已有身份会保留并拒绝覆盖，证书/密码不入库，需离线备份。`scripts/build_app.sh` 默认改用该固定身份签名（`LAUNCHDOCK_SIGN_IDENTITY=-` 才进入显式 ad-hoc 分支并打印警告），签名后校验 DR 含 `identifier "com.launchdock.app"` 与证书锚点且不含 `cdhash`；`scripts/audit.sh` 与 `scripts/release.sh` 同样拒绝 ad-hoc/非证书签名；`scripts/verify.sh` 增加脚本语法与 `setup_signing.sh` 存在性检查；关于页 `.aboutRowUpgrade` 文案改为固定签名身份跨更新保留授权。实测：切换前 `/Applications/LaunchDock.app`（0.4.0 build 5）为 ad-hoc、DR 为 `cdhash H"e294..." or cdhash H"4b3c..."`；切换后 `dist/LaunchDock.app` 的 DR 为 `identifier "com.launchdock.app" and certificate leaf = H"776868ec6de82304103ad13d38734c26c54cd802"`，修改 `Localization.swift` 并重新构建后 DR 完全一致；`codesign --verify --deep --strict` 通过，`security find-identity -p codesigning` 可见该身份（自签未受信任，`-v` 显示 0 valid 属预期，`spctl` 仍拒绝）。`scripts/verify.sh` 全 7 步通过（143 项测试、48 个 Swift 文件、212 个词条、0 越界中文）。变异测试：用 `LAUNCHDOCK_SIGN_IDENTITY=-` 构建 ad-hoc 后 `scripts/audit.sh` exit 1；以 `LAUNCHDOCK_SIGN_IDENTITY=- bash scripts/release.sh 0.4.99 999`（临时 notes，随后清理）触发 `release FAIL: app is not signed with a stable certificate identity` exit 1，均随即恢复固定签名构建。未验证：macOS 27.3 上「固定签名包授权一次 → Sparkle 更新到新构建 → `AXIsProcessTrusted()` 仍为 true」的端到端手工流程（需用户在系统设置手动授权）；现有 `/Applications/LaunchDock.app` 仍是旧 ad-hoc 构建，尚未覆盖安装。
- 交互与放大优化（本轮）：① 放大流畅度：根因是 `StripMagnificationModel.pointerAlong` 为 `@Published`，每次指针移动同时让交互收起条 `DockStripLiveContent` 与点击穿透浮层 `DockStripOverlayView` 两棵 SwiftUI 树重算 `DockMagnification.layout`、重建全部磁贴（含右键/拖拽修饰器）并重新渲染图标（release 采样中 `NSHostingView.layout`、`DisplayList.ViewUpdater.render`、`ImageLayer.update` 热点明显）。改为：指针布局从发布属性移到 `StripMagnifyHitModel`，只由每格 `StripMagnifyHitTarget` 观察（`DockStripLiveContent` 仅持有普通引用，不随指针重算整条 body），为隐藏层保留命中/右键/拖拽/悬停语义；浮层从 SwiftUI 改为 AppKit `MagnifyOverlayView` + 每格 `MagnifyOverlayCellView`（内嵌 `NSHostingView` 静态托管 `OverlayPinnedCellRoot`/`OverlayTransientCellRoot`/`OverlayMinimizedCellRoot`，它们各自观察 `AppModel` 以响应角标/语言/标题变化），指针移动只算一次布局并直接写各格 `CALayer.transform`/`position`（在 `CATransaction` 禁用隐式动画；AppKit layer `anchorPoint=(0,0)`，由 Core 纯函数 `DockMagnifyOverlayGeometry.baseFrames/layerPlacement` 计算四边底左原点与边锚缩放+轴向偏移），进/出场与回场改用显式 `CABasicAnimation`（0.10s/0.15s easeOut），沿用 25ms entry commit 与 35ms exit handoff 防闪烁；`baseHidden` 时收起条按 segment 尺寸渲染 `Color.clear` 占位（`appTilePlaceholderSize`/`folderTilePlaceholderSize`/`separatorTilePlaceholderSize`），替换原 `.opacity(0)` 隐藏真实图标/文字，避免隐藏层仍渲染图片与文本。性能实测（release 二进制，隔离配置内建屏顶部：20 常驻 + 1 运行中临时 + 分隔线 + 1 镜像窗口 = 23 格，52pt 图标/间距 0/放大 0.8；120Hz、8ms 间隔鼠标扫过 7.5s，`sample <pid> 6 1` 对比）：改动前主线程 3709 样本（约 1542 空闲等待），`NSHostingView.layout` 分支约 452 样本、`DisplayList.ViewUpdater.render`/`ImageLayer.update`（`NSISIconImageRepGetCGImage`）持续出现；改动后主线程 4116 样本中 3377 在 `mach_msg2_trap` 空闲等待（约 82%），`NSHostingView.layout` 仅约 11 样本、无 `ImageLayer.update` 热点，`DockStripLiveContent.body` 不再随指针重算。隔离实例截图目视验证顶部（20+ 格含镜像）、右侧垂直、底部（`stripHeight=110`，向上放大）与带标签（`showLabels=true`，48pt/间距 10）四种布局，磁贴对齐、四边朝远离屏幕边缘方向放大、无布局跳动；放大状态下点击临时磁贴命中正确并按日志触发 `activateAndRestore`。② 启动台入口右键：`DockStripLiveContent.contextMenu(.launcher)` 去掉「取消常驻」，改为「打开启动台 /（分隔线）/ 设置…」；启动台面板底部货架 `shelfContextMenu(.launcher)` 同样去掉取消常驻并改为「设置…」（先 `onDismiss()` 再异步打开设置）；设置页 `PinnedEditorView` 中 `.launcher` 的移除按钮置灰。隔离实例放大状态下右键截图确认菜单只含「打开启动台 / 设置…」，点击「设置…」后 `settings_opened` 且设置窗口 `onscreen=true`。③ 最小化后再次点击恢复：`AccessibilityService.windowState(pid:)` 用与 `minimizeAllWindows`/`restoreMinimizedWindows` 相同的可读窗口集合，经 `DockWindowStateClassifier.classify(windowCount:visible:minimized:unreadable:)` 分类为 `.visibleWindows`/`.allMinimized`/`.noWindows`/`.unknown`（窗口列表读取失败 → `.unknown` 而非 `.noWindows`；存在读不出最小化状态的窗口时不算作全部最小化）；`DockClickResolver.intent(..., windowState:)` 在前台且 `.allMinimized` 时返回 `.activateAndRestore`，`.noWindows` 返回 `.noop`，`.visibleWindows`/`.unknown` 保持 `.minimize`；`AppModel.handleDockIconTap` 记录 `window_state` 并在恢复时记 `dock_icon_restored(windows)`。隔离实例 + 临时窗口 app 实测：第一次点击 `dock_icon_minimized windows=1`、`window_state=visibleWindows`、窗口 `minimized=true` 且 app 仍 `active=true`；第二次点击同坐标 `dock_icon_clicked intent=activateAndRestore window_state=allMinimized`、`dock_icon_restored windows=1`，窗口 `minimized=false` 且成为主窗口/前台。④ 设置窗口：`SettingsWindowController` 设 `collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]`、`hidesOnDeactivate = false`；`show()` 先 `deminiaturize`、已可见时强制 `alphaValue=1`（防淡入被打断后永久透明）、`makeKeyAndOrderFront` 后 `orderFrontRegardless`，淡入完成回调兜底透明值；显示器变化/唤醒时 `screenConfigurationDidChange()` 在窗口不完整位于任何屏幕 `visibleFrame` 时重新居中。实测在原生全屏 Space 通过顶部边缘唤起启动台并按齿轮打开设置：改动前记录到 `fullscreen_changed`/`space_switched` 并切回桌面 Space，改动后设置窗口直接 `onscreen=true` 出现在当前全屏 Space、全屏测试 app 保持全屏不切 Space；`--show-settings` 打开/点击其他应用/打开启动台后窗口均在屏。⑤ 角标悬停与底座不一致（追加修复）：根因是新 AppKit 放大浮层的每格 `OverlayPinnedCellRoot`/`OverlayTransientCellRoot`/`OverlayMinimizedCellRoot` 虽然 `@ObservedObject model`，但其内层 `StripPinnedItemContentView`/`AppTileView` 接收到的字段只有稳定引用与无捕获闭包，SwiftUI 判定输入未变而跳过重算——`badgeByAppName` 变化（以及固定应用的运行指示、名称、文件夹名变化）不会重绘浮层磁贴：浮层磁贴在角标读取前创建则悬停时无角标，先有值则悬停显示旧值（即“移入是假的、移出是真的”）。修复：新增 Core 纯函数 `DockMagnifyOverlayIdentity.pinnedStateKey/transientStateKey/minimizedStateKey`（纳入角标、运行态、名称、路径、isMissing、语言、窗口标题），三种 cell root 把 `stateKey` 作为新增的默认空串存储属性传入 `StripPinnedItemContentView`/`StripTransientAppContentView`/`MinimizedWindowTileView`，再传到 `AppTileView`/`TrashTileView`；显示值变化时 SwiftUI 因入参变化只重算内层 body、**保持视图身份不变**（不打断并行加入的 launch bounce / 按压反馈状态；最初尝试的 `.id(stateKey)` 会重建子树，已改为该写法），底座与浮层共用同一份实时 `badgeByAppName`。实测：① 原生微信/飞书角标（2/22→23）悬停浮层与底座一致；② 临时 `BadgeTestApp` 动态改 `NSApp.dockTile.badgeLabel`：角标 1 时悬停显示 1，指针保持悬停时改为 9，浮层在 3s 轮询内实时变为 9、移出底座仍为 9；③ 变异：单元层去掉键里的 badge 字段 → `magnification.overlayTileIdentityTracksBadgeRunningAndTitles` 失败 exit 1；UI 层把 OverlayPinnedCellRoot 传入的 `stateKey` 改为空串重建 debug 后，悬停角标消失而真实已变 3/9（截图对照确认；`.id(stateKey)` 版本也验证过旧值 2 停在浮层），还原后恢复实时刷新。验证：`swift run LaunchDockTests` 本轮新增 `magnification.overlayBaseFramesAlignWithStripOnEveryEdge`、`magnification.overlayLayerPlacementAnchorsEdgesAndAppliesAxisOffset`、`accessibility.windowStateClassificationIsConservative`、`magnification.overlayTileIdentityTracksBadgeRunningAndTitles`，并扩充 `accessibility.clickResolverMatchesSystemDockBehavior`（当前全量 152 项，含并行修改者新增的 5 项 launchBounce 测试）；`bash scripts/verify.sh` 全 7 步通过（合并并行 launchBounce 改动后当前为 152 项测试、50 个 Swift 文件、212 词条、0 越界中文）。变异测试 6 类全部被捕获并还原复跑全绿（本轮 4 类纯逻辑 + 角标身份键 1 类 + UI 层 `.id` 手动变异 1 类）：把 `.allMinimized` 改回 `.minimize`（`expected activateAndRestore, got minimize`，exit 1）、去掉 `.top` 边锚的 y 偏移（`top edge stays anchored...` 失败，exit 1）、`crossCenter` 偏 2pt（`vertical cell 0 centered across pill` 失败，exit 1）、去掉 `unreadable > 0` 的保守分支（`unreadable window may be visible; never claim all minimized` 失败，exit 1）、去掉角标身份键里的 badge 字段（`magnification.overlayTileIdentityTracksBadgeRunningAndTitles` 失败，exit 1）、UI 层把 pinned root 的 `stateKey` 入参改为空串后动态角标截图在悬停时缺失/停在旧值而真实已变 3（手动变异验证后还原）。未逐一验证：左边缘视觉截图（左/右共用垂直几何且纯函数测试覆盖四边）、轨道板滚动偏移下的实时放大（`contentOrigin` 位移由单测覆盖，`.onPreferenceChange` 到浮层的实时链路未真机滚轮测试）、减弱动态效果下的放大进/出场、文件夹/废纸篓/镜像磁贴在放大+标签同时开启时的占位尺寸目测、设置窗口在显示器热插拔与唤醒时的真实重定位、用户最初“设置页自己没掉”的原始触发步骤（未能直接复现，按 Space/全屏、最小化、透明淡入、离屏四种可解释路径做了加固）。
- 启动跳动（本轮，原生 Dock 风格打开提示）：打开未运行的应用时对应磁贴跳动。新增纯逻辑 `Sources/LaunchDockCore/LaunchBounce.swift`：`LaunchBouncePolicy`（最短 0.9 秒、最长 3 秒、单程 0.22 秒、轮询 0.1 秒、峰值位移 `clamp(0.25 × 图标尺寸, 6...12)`，12pt 上限落在收起条恒有的 14pt 内边距内，不会被 `.clipShape` 裁切；`shouldBounce(isRunning:requiresReopen:reduceMotion:)` 排除已运行、仅重开（访达）与减弱动态效果）、`LaunchBounceTracker`（`begin` 不重启进行中的跳动，`markFinishedLaunching` 只记首次完成时间，`endTime = min(max(start+min, finished), start+max)`，`prune` 返回到期 bundle ID）、`Edge.launchBounceOffset`（左 +x / 右 −x / 顶 +y / 底 −y，朝屏幕内侧跳）。`Sources/LaunchDockApp/LaunchBounce.swift` 新增 `LaunchBounceCenter: ObservableObject`（`@Published bouncingBundleIDs` 仅在开始/结束时发布，避免磁贴因 `AppModel` 其它发布频繁重算；内部持有 tracker、0.1 秒轮询 `NSRunningApplication.isFinishedLaunching` 与 `app_launch_bounce_started` / `app_launch_bounce_ended`（reason=launched/timeout/launch_failed）日志），由 `AppModel` 以 `let launchBounce` 持有并在 `openApp` 中按 `shouldBounce` 触发/在打开失败时 `cancel`。`LaunchBounceModifier` 在 `body` 内用 `.onReceive(center.$bouncingBundleIDs)` 直接订阅、`.onAppear` 读取当前状态，因此不依赖父视图重算叶子磁贴（盲区：放大浮层宿主 `OverlayPinnedCellRoot` 是无 `.id` 的固定输入视图，SwiftUI 会跳过其内层重算——首次实现依赖父级传入 `isBouncing`，实测浮层磁贴在 `fullscreen_changed` 重建时收到 `true` 后永远收不到 `false`、持续往复；改为直接订阅后消失）。`LaunchBounceModifier` 使用 `@StateObject LaunchBounceState`（CLT 缺 SwiftUIMacros 不能用 `@State`），`repeatForever(autoreverses: true)` 往返 0.22 秒，结束时弹簧回落；`AppTileView` 新增 `bounceEdge` 并在 `.dockTileTapFeedback` 之后叠加 `.launchBounce(center:bundleID:edge:iconSize:)`，所以收起条固定项、放大浮层副本、启动台网格/搜索/文件夹/顶部置顶与临时运行中磁贴都会在打开同一 bundle 时跳动。
- 启动跳动验证：`swift run LaunchDockTests launchBounce` 5 项（策略幅度/资格、快速启动最短两跳、慢启动持续到完成、3 秒硬上限与取消、四边方向）全过，全套 152 项通过；变异测试 5 类全部 exit 1 并还原（忽略 `finishedLaunchingAt` 恒用最短窗口 → 慢启动两例失败；`shouldBounce` 忽略 `isRunning` → 资格断言失败；右边方向反号；幅度不封顶；`begin` 允许重入重启跳动）。`scripts/verify.sh` 七步通过（152 项测试、50 个 Swift 文件、212 词条、0 越界中文）。隔离实例（测试 bundle id `com.launchdock.bouncetest`，仅内置屏右边新建 Dock，固定启动台 + 备忘录，`launchAtLogin=false`/热键关闭/不改用户登录项）实测：AXPress 备忘录 → 日志 `app_launch_bounce_started` 10:13:23.603 → `ended reason=launched` 10:13:24.562（0.96 秒，两跳）；逐帧截图（PIL 测黄色图标中心 x）静止 319.5 → 峰值 298.4（−21px≈−10.5pt）→ 回 319.2 → 再次峰值 295.5（−24px≈−12pt）→ 回 319.5 并停住；开启放大（0.8）悬停后同样通过放大浮层副本跳动（bbox 430–555 → 408–543，−12pt）且日志 0.95 秒结束；首次实现时发现浮层副本在 `fullscreen_changed` 重建后停止不了（实测日志 `change isBouncing=false` 只到达两个实例，重建出的浮层实例持续每 0.44 秒往复），改为 `LaunchBounceCenter` 直接订阅后复测：日志 `started` 1798194132.035 → `ended launched` 1798194133.02，帧序列在 `t=+0.985s` 后（f13 起）全部回到静止 x=435–556，base 收起条（放大 0）同样在 f12 后静止 x=359–389 且第二次点击运行中的备忘录 `intent=minimize`、`bounce_started` 计数不变；运行中再次点击备忘录 `intent=minimize` 且 `bounce_started` 计数不变（不跳动）；自建慢启动 App（先 sleep 1.6 秒再 `NSApplication.run`，`LSUIElement`）点击后 `started` 10:14:55.335 → `ended launched` 10:14:57.461（2.13 秒，持续到完成启动而非固定 0.9 秒）。测试实例、临时配置与慢启动 App 已清理，用户运行中的 `/Applications/LaunchDock.app` 未改动。
- v0.5.0 发布（2026-12-25）：`bash scripts/verify.sh` 全 7 步通过（152 项测试、50 个 Swift 文件、212 个词条、0 越界中文）；默认版本升为 `0.5.0` / build `6`；`bash scripts/release.sh 0.5.0 6` 使用固定身份 `LaunchDock Signing` 构建并生成 `LaunchDock-0.5.0-macOS-universal.zip`（4,990,472 字节，SHA-256 `bda7b14f12647b783aecd0d8a1b539f4337dcc6dc58085460ce427151432cde3`）与签名 `appcast.xml`，`scripts/verify_update.swift` 对版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名校验通过；README 同步新版本、下载链接、大小与校验和。
- 运行中应用右键「应用菜单」子菜单（本轮，2026-12-27）：新增 `Sources/LaunchDockCore/AppMenu.swift`（`AppMenuShortcut` 把 AX 的 `AXMenuItemCmdChar` / `AXMenuItemCmdVirtualKey` / `AXMenuItemCmdModifiers` 规范化为修饰键+键名/特殊键并生成 `⇧⌘N`、`⌘⌫`、`⌥⌘⎋` 展示串，未知的 Fn/Globe 高位标志直接跳过；`AppMenuNode` 值树；`AppMenuBuilder` 纯变换：跳过 Apple 系统菜单与空顶级菜单、按 Option 位（`mods & 0x2`）过滤 AppKit 暴露的备用项、丢弃空标题隐藏容器与非 `AXMenuItem` 控件（帮助搜索框、访达标签选择器）、空标题项转为分隔线并折叠连续/首尾分隔线、丢弃空子菜单、按 AX 路径生成唯一 id 并限制深度 12）、`Sources/LaunchDockCore/AppMenuReader.swift`（公开 AX API 读 `kAXMenuBarAttribute` 的完整递归菜单树并保留 `id → AXUIElement` 映射；`press` 用 `kAXPressAction`；读 Apple 菜单前先行跳过，实测整树读取 Finder 109ms / Dia 104ms / 飞书 42ms / 系统设置 80ms）、`Sources/LaunchDockCore/AppMenuStore.swift`（`ObservableObject` 缓存：`prefetch` 启动/激活时按 `launchRetryDelays=[0,0.5,1.5,4.0]` 重试预取，`requestRefresh` 菜单开始追踪时只刷新超过 `refreshInterval=2s` 或缺快照的项、合并 in-flight 与间隔内重复请求；后台读完成在主线程发布 `snapshots` / `unavailableBundleIDs`；`forget` 与世代号+epoch 丢弃已退出/权限撤销后的迟到结果；`press` 先按缓存 id 找 AX 元素直接 `AXPress`，失败或缺失时重读新树，先按 id+标题精确匹配再按标题回退，成功后用新树刷新缓存）。`Sources/LaunchDockApp/AppMenuSubmenu.swift` 提供 `RunningAppMenuSubmenu` / 递归 `AppMenuNodeView`（`Menu` 嵌套、`Toggle` 显示勾选、分隔线、`.keyboardShortcut` 原生右对齐快捷键）；`AppMenuSubmenuContent` 以 `@ObservedObject store` 观察缓存，`loading` / `unavailable` 占位可在菜单打开时就地更新。接入：`AppModel` 持有 `let appMenus`，启动/激活/信任恢复时仅对候选应用（全部普通前台应用 + 在应用库中的后台/菜单栏应用，跳过系统代理与自身）预取，`NSMenu.didBeginTrackingNotification` 时刷新过期项，终止应用 `forget`，AX 撤销 `invalidateAll`，`deactivate`/`teardown` 同步清理；`PanelViews.swift` 在共享 `launchpadAppContextMenu`（网格/搜索/文件夹/顶部置顶/货架）、收起条 `contextMenu(.app)` 与临时运行中磁贴 `transientContextMenu` 中加入 `App Menu`（未授权、未运行或自身时不显示）；新增 L10n 词条 `contextAppMenu` / `contextAppMenuLoading` / `contextAppMenuUnavailable`。
- 应用菜单验证：`swift run LaunchDockTests` 159 项全过（新增 7 项：`appMenu.builderFiltersAppleAlternatesSeparatorsAndHiddenContainers`、`appMenu.builderBuildsRecursiveSubmenusChecksAndMarks`、`appMenu.shortcutNormalizesModifiersAndSpecialKeys`、`appMenu.storeCachesSnapshotAndRefreshesInBackground`、`appMenu.storeRetriesUntilMenuAppearsThenPublishesUnavailable`、`appMenu.storeDropsLateResultsAndClearsOnForgetOrRevocation`、`appMenu.storePressesCachedElementAndFallsBackToFreshTree`）；变异测试 7 类全部 exit 1 并还原复跑全绿（去掉 Option 备用项过滤 → 重复 New Window；去掉未知 Fn 修饰位拦截 → 期望 nil 得到 leftArrow 快捷键；保留 Apple 菜单 → 顶级多出 Apple；忽略刷新间隔合并 → pendingCount 期望 0 得 1；失败不发布 unavailable → 期望 unavailable 得 loading；去掉失效世代号保护 → forget 后仍写入 Ghost 快照；findLeaf 恒返回 nil → 缓存元素失效应返回 true 得到 false）。`bash scripts/verify.sh` 全 7 步通过（159 项测试、54 个 Swift 文件、215 个词条、0 越界中文）。真机（macOS 27.3.1，隔离 `--config-dir` 启动 `dist/LaunchDock.app`，右侧自动隐藏关闭的独立 Dock，未改动用户运行中的 `/Applications/LaunchDock.app`）：① 启动后日志为 6 个运行中普通应用预取快照（Finder 139 项 / Dia 203 项 / 飞书 79 项 / MiniMax Code 41 项 / 系统设置 65 项 / 飞连 28 项，单项 18–114ms）；② 右键收起条 Dia 临时磁贴，菜单出现「App Menu ▸」，悬停展开 Dia/File/Edit/View/Tabs/Bookmarks/History/Extensions/Window/Help 10 个顶级菜单（无 Apple），日志显示 `NSMenu.didBeginTrackingNotification` 触发过期项后台刷新（Dia 111ms）；③ 继续悬停 File 显示三级菜单 `New Tab ⌘T`、`New Window ⇧⌘N`、`Reopen Closed Tab ⇧⌘T`、`Chat… ⌘E`、`Focus Chat ⌃⌘E`、`Close Window ⇧⌘W`、`Close Tab ⌘W`、`Print… ⌘P` 等，置灰项变暗、快捷键右对齐；④ 对自建 `/tmp/MenuProbe.app`（bundle id `com.launchdock.menuprobe`，含勾选项与启动后 1.5s 追加的 Late Item）右键临时磁贴：菜单仅「App Menu / Hide / Quit」，打开后日志 `app_menu_snapshot_loaded items=6`（菜单展开触发刷新拿到追加项），三级菜单显示 `Do Thing ⌘T`、`✓ Checked Item`、`More ▸`、`Late Item ⌘L`；点击 `Do Thing` 后探针 App 日志写入 `doThing`、LaunchDock 日志 `app_menu_pressed source=cache`；⑤ 点击收起条启动台入口打开面板，右键网格中运行中的 Dia 磁贴显示 `Open / App Menu ▸ / Hide / Quit / Pin to Top`。测试进程、临时 App 与探针文件已清理。未逐一验证：子菜单 `.keyboardShortcut` 在菜单打开时用真实键盘触发（只目视快捷键符号显示）；收起条常驻应用右键与货架项右键的截图（与已验证入口共用 `RunningAppMenuSubmenu` / `launchpadAppContextMenu` 代码路径）；仅在自己菜单展开时才生成条目的应用（快照读不到这类动态项）；后台/繁忙应用对 `AXPress` 的忽略与部分应用非 Option 备用项的隐藏；仅用 `AXMenuItemCmdChar` 的符号（如 Dia 的 `Set as Default Browser ⌘♡`）按原样显示。
- v0.6.0 发布（2026-12-27）：`bash scripts/verify.sh` 全 7 步通过（159 项测试、54 个 Swift 文件、215 个词条、0 越界中文）；默认版本升为 `0.6.0` / build `7`（`scripts/build_app.sh` 默认值同步）；`bash scripts/release.sh 0.6.0 7` 使用固定身份 `LaunchDock Signing` 构建并生成 `LaunchDock-0.6.0-macOS-universal.zip`（5,153,577 字节，SHA-256 `9391a3d8a4fecd37e4d7ff92c35f971c331e132af6213c3032f747c03b5e3683`）与签名 `appcast.xml`（嵌入最终发布说明并含 5.2 MB / SHA-256）；`scripts/verify_update.swift` 对版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名校验通过；README 同步新版本、下载链接、大小与校验和；本地 `dist/LaunchDock.app` 已是 0.6.0 (7)。
- v0.6.0 发布（2026-12-27）：`bash scripts/verify.sh` 全 7 步通过（159 项测试、54 个 Swift 文件、215 个词条、0 越界中文）；默认版本升为 `0.6.0` / build `7`（`scripts/build_app.sh` 默认值同步）；`bash scripts/release.sh 0.6.0 7` 使用固定身份 `LaunchDock Signing` 构建并生成 `LaunchDock-0.6.0-macOS-universal.zip`（5,153,577 字节，SHA-256 `9391a3d8a4fecd37e4d7ff92c35f971c331e132af6213c3032f747c03b5e3683`）与签名 `appcast.xml`（嵌入最终发布说明并含 5.2 MB / SHA-256）；`scripts/verify_update.swift` 对版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名校验通过；README 同步新版本、下载链接、大小与校验和；本地 `dist/LaunchDock.app` 已是 0.6.0 (7)。
- 设置页原生 macOS 风格重设计（本轮，2026-12-28）：重写 `Sources/LaunchDockApp/SettingsView.swift`，移除原编辑风格（暖纸 `#F6F2E9` / 点阵底纹 / 衬线大标题与超大页码 / 硬偏移阴影 / 自绘胶囊开关、芯片与虚线按钮），改为系统设置式原生布局：窗口改用 `NSColor.windowBackgroundColor` 与透明标题栏（`fullSizeContentView`、隐藏窗口标题，页面标题由内容绘制并与分组卡片左缘对齐）；侧边栏改为 `NSVisualEffectView(.sidebar, .behindWindow)` 材质 + 原生 `List(selection:).listStyle(.sidebar)` 源列表（头部为真实应用图标 + 名称，底部保留辅助功能状态与版本号，移除 `CONSOLE` 副标题）；详情区使用 `Form` + `.formStyle(.grouped)` 分组卡片与系统语义色（自动适配系统外观与强调色）；交互控件全部改为原生：`.toggleStyle(.switch)` 开关、分段 `Picker`（语言 / 全屏行为 / 热键 / 所在边）、`LabeledContent` + 原生 `Slider` 与等宽数字读数、`.roundedBorder` 文件夹输入框、`.bordered` / `.borderedProminent` 按钮（破坏性操作为红字 / 红图标 bordered 按钮）、无边框上移 / 下移 / 移除按钮、`Menu.menuStyle(.button)` 的「添加固定项」弹出菜单；侧边栏头部与关于页改用 `NSApp.applicationIconImage` 真实图标；关于页信息卡改为 `Form` 分区；状态消息由底部黑色状态条改为标题下方可关闭的行内提示条（不遮挡表单控件）；「复制 Dock」工作表改为原生单选列表 + 取消 / 复制按钮。显示器与 Dock 页按分区组织（显示器标题含主屏标签与分辨率、Dock 头部含边缘预览与复制 / 删除、所在边与离边距离、收起条、启动台面板、行为、常驻项含计数），保留原有全部模型调用、配置持久化、无障碍标签与中英文本地化；移除仅被旧自绘开关 / 侧边栏副标题使用的 3 个词条（`toggleOn` / `toggleOff` / `sidebarSubtitle`），`Localization.swift` 215 → 212 条，README 中英文计数同步为 212；保留供 `FolderIconPicker` / `PanelViews` 使用的 `Color(hex:)` 扩展；界面层仍全部使用 `@StateObject`（无 `@State`）。
- 设置页重设计验证（2026-12-28）：`swift run LaunchDockTests` 159 项全过；`bash scripts/verify.sh` 全 7 步通过（159 项测试、54 个 Swift 文件、212 个词条、0 越界中文、审计通过、菜单栏图标 61 项检查）。本机 macOS 27.3.1 隔离 `--config-dir /tmp/launchdock-design/config` 启动 `dist/LaunchDock.app --show-settings`（未改动运行中的 `/Applications/LaunchDock.app`）逐页截图核验：通用 / 显示器与 Dock / 应用库 / 关于四页在简体中文与 English 下布局正常，实际点击侧边栏切换四页与语言分段（立即切换为 English 并刷新控件文案）、调整窗口至最小尺寸（AX 900×620）无截断，多显示器（内建屏 + 外接屏）与无 Dock 屏的空状态正常，含文件夹与缺失应用的测试配置下重命名输入框与红字「移除 / 解散」按钮正常，「复制到…」工作表正常打开并显示目标单选列表（保留原生键盘焦点环）；测试实例已关闭，临时配置仅位于 `/tmp`。AX 功能抽样（隔离 `--config-dir /tmp/launchdock-design/func-config`）：真实拖动「高度」滑块 76 → 116 pt、点击「显示标签」开关、点击所在边「右边」再切回「左边」、通过「添加固定项」菜单用键盘加入「间隔」并点击下移 / 移除，均即时写入 `config.json`（stripHeight 116 / showLabels true / edge left / pinned 回到仅启动台入口）；AX 树中每个 `AXSlider` 的 description 与其标题一致（`SettingsSliderRow` 加了 `accessibilityLabel`）。未验证：深色模式实际观感（仅使用系统语义色与原生控件，未切换系统外观截图）、VoiceOver 逐项朗读与全部开关 / 滑块的逐一操作（已抽样覆盖核心绑定）。
- v0.7.0 发布（2026-12-28）：默认版本升为 `0.7.0` / build `8`（`scripts/build_app.sh` 默认值同步，`scripts/release.sh` 用法示例同步）；`bash scripts/release.sh 0.7.0 8` 使用固定身份 `LaunchDock Signing` 构建并生成 `LaunchDock-0.7.0-macOS-universal.zip`（4,990,708 字节 / 5.0 MB，SHA-256 `810a2b95581044031cf3bb45587f38541d18eee527bf0b012178ce016fe1198a`）与签名 `appcast.xml`（`sparkle:version` 8，嵌入含最终体积与 SHA-256 的 v0.7.0 中英文发布说明）；`scripts/verify_update.swift` 对版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名校验通过；README 中英文版本号、日期、下载链接、体积与校验和已同步（159 项测试、54 个 Swift 文件、212 个词条）；`bash scripts/verify.sh` 全 7 步通过（159 项测试、54 个 Swift 文件、212 个词条、0 越界中文、审计通过、菜单栏图标 61 项检查）。
- 全屏 Space 切回桌面后收起条不自动恢复（本轮，2026-12-30）：现象「从全屏应用切入到桌面后，桌面常驻（autoHide=false、hideInFullscreen=true）的 LaunchDock 栏不在，需要触边才出现」。根因：macOS 27 上 `CGWindowListCopyWindowInfo(.optionOnScreenOnly, .excludeDesktopElements)` 会把**所有 Space** 的窗口都列为屏上（实测：全屏测试 App 留在自己的全屏 Space、当前活跃 Space 为桌面时，其 1800×1130 窗口仍在窗口列表里并命中全屏几何；切到其它桌面 Space 时另一 Space 的普通窗口同样在列），因此从全屏 Space 切回桌面（全屏 App 不退出、继续留在自己的 Space）时 `FullscreenHeuristic` 仍把该屏判为全屏，`DockCoordinator` 保持 `fullscreenHidden`（只留 4pt 触发条），`activeSpaceDidChangeNotification` 触发的 `.spaceChange` 扫描算出的集合与旧值相同，不会切回 `desktopPinned`；旧轮验证的是「退出全屏（窗口缩回桌面 Space）」而不是「保留全屏 App 切到桌面 Space」，所以没有覆盖到。修复（仅公开 API）：`Sources/LaunchDockCore/FullscreenHeuristic.swift` 新增 `restrictingToActiveSpace(windows:axWindowsByPID:exemptPIDs:tolerance:12)`（AX 的 `kAXWindowsAttribute` 只列窗口所在显示器**当前活跃 Space** 的窗口——实测桌面 Space 下另一 Space 的普通窗口/全屏窗口 AX 列表为空、当前 Space 窗口帧与 CG 边界吻合、外接屏上活跃 Space 的 TRAE/iTerm/iPhone 镜像匹配而不活跃 Space 的 Chrome 为空；据此把 AX 窗口列表成功读到的 PID 中、帧与任一 AX 窗口都不在 12pt 容差内的 CG 窗口剔除；无 AX 条目的 PID 保留几何回退）与 `restrictingToFrontmostApp(windows:frontmostPID:)`（未授权辅助功能的单屏回退：只有前台应用能在活跃 Space 上显示）；`Sources/LaunchDockApp/Support.swift` 的 `FullscreenMonitor` 把 `accessibilityVerdicts` 改为 `accessibilitySurvey`（同时产出绿色按钮 verdict 与 `activeSpaceFrames`，整份 AX 窗口列表可读才记录；任一窗口帧读不到则回退几何），新增队列私有 `axOpaquePIDs`（候选应用处于前台时 AX 列表可读却为空 → 视为不暴露 AX 窗口的应用，豁免活跃 Space 过滤，避免无 AX 窗口的全屏应用被误判为桌面；读到非空列表即移出，并与当前候选 PID 求交）；多屏未授权时保留原几何启发式（系统级前台应用可能在另一块屏上）。新增单测 `fullscreenHeuristic.activeSpaceFilterDropsWindowsLeftInInactiveSpaces`（全屏窗口被空 AX 列表剔除→桌面不算全屏；活跃 Space 匹配帧保留→仍算全屏；12pt 容差内保留、帧不同剔除；无 AX 条目回退、其它 PID 不动；exempt 豁免；单屏前台回退与 frontmost 为 nil / 全屏应用本身）。变异测试 5 类全部 exit 1 并被对应断言捕获后还原全绿（`restrictingToActiveSpace` 直接返回输入→「window whose app has no AX windows on the active Space is dropped」失败；忽略 `exemptPIDs`→「exempt apps keep the geometry fallback」失败；帧匹配改成 `!frames.isEmpty`→「AX window at a different frame does not keep the off-Space window」失败；帧匹配无条件 true→首条断言失败；`restrictingToFrontmostApp` 直接返回输入→「non-AX fallback keeps only the frontmost app's windows」失败）。实机端到端（macOS 27.3.1，隔离 `--config-dir` 启动含修复的 `dist/LaunchDock.app`，底边 Dock `autoHide=false`/`hideInFullscreen=true` 复制用户配置并关闭窗口避让/深度隐藏/热键，未改动运行中的 `/Applications/LaunchDock.app`；Space 切换用 `/tmp` 临时 CGS 工具触发与真实切换相同的 `activeSpaceDidChangeNotification`）：① FullscreenKeeper（AppKit 全屏测试 App 留在全屏 Space）进入全屏 `10:07:13.246 fullscreen_state_changed [uuid]` → `fullscreenHidden`；切回桌面 Space 8：`10:07:15.359 fullscreen_state_changed []`、`15.360 state_changed fullscreenHidden→desktopPinned`、`15.365 strip_shown` 且 `LaunchDockStrip` 屏幕窗口列表 onscreen=true；再切回全屏 Space 236：`25.723 [uuid]` → `fullscreenHidden`、收起条隐藏；再切桌面：`28.788 []` → `desktopPinned`、`strip_shown`；在桌面时杀掉 keeper：无状态事件、保持 `desktopPinned`。② 正常进出全屏（helper `toggleFullScreen` 自动退出）：进入 `10:07:41.467 [uuid]` → `fullscreenHidden`；`helper_did_exit_fullscreen 46.705` 后 `10:07:46.856 fullscreen_state_changed []` → `desktopPinned` → `strip_shown`，原有行为不变。③ 隔离临时 profile 的 Chrome（`AXFullScreen=true` 进入原生全屏 Space 245）：全屏 Space 内 CG 有 4 个窗口（0,39,1800×41；0,80,1800×47；0,39,1800×124；0,127,1800×1042），AX 列表匹配其中 3 个（未匹配的辅助条被剔除），剩余 y=39..80/80..127/127..1169 连续铺满 → 仍判全屏 `10:08:57.970 [uuid]` → `fullscreenHidden`（Chromium 分离窗口检测无回归）；Chrome 保持全屏切回桌面：`10:09:07.418 fullscreen_state_changed []`、`state_changed desktopPinned`、`strip_shown`、收起条 onscreen；再切回 Chrome 全屏 Space：`10:09:10.747 [uuid]` → `fullscreenHidden`；`AXFullScreen=false` 退出全屏：`10:09:13.746 []` → `desktopPinned`、`strip_shown`。④ 真实桌面 Space 8 的 AX 对照：活跃 Space 的 MiniMax Code / TRAE / 微信 / iTerm2 等 CG 窗口都有匹配 AX 帧，非活跃 Space 的 keeper、另一桌面 Space 的飞连、外接屏非活跃 Space 的 Chrome 均 `ax:0`。文档同步：README 中英文「全屏行为 / Full-screen behavior」与「已知限制 / Known limitations」补充活跃 Space 过滤与单屏无辅助功能回退说明，测试数 159→160 共 8 处 + JSON 计数。`bash scripts/verify.sh` 全 7 步通过（160 项测试、54 个 Swift 文件、212 个词条、0 越界中文、审计通过、菜单栏图标 61 项检查）。未逐一验证：未授权辅助功能的单屏前台回退只经纯函数单测（未改本机 TCC 授权）、多屏无辅助功能与多屏 AX 活跃 Space 过滤的 Space 切换端到端（外接屏 `CGSManagedDisplaySetCurrentSpace` 不生效，仅以窗口 / AX 对照验证了外接屏活跃与非活跃 Space 的过滤行为）、真实触控板手势与 Mission Control 切换（用 CGS 切换触发同一通知与同样 AX 状态）。
- Mission Control 手势下原生 Dock 浮现（本轮排查，2026-12-30，无代码改动）：现象「四指上滑打开多桌面面板时原生 dock 浮现」。结论：Mission Control / App Exposé / Show Desktop 下 macOS 会强制显示原生 Dock，与深度隐藏无关——把 `com.apple.dock` 临时恢复为标准自动隐藏（仅 `autohide=1`、删除 `autohide-delay`/`autohide-time-modifier`，随后已恢复 `autohide=1`、`autohide-delay=1000`、`autohide-time-modifier=1.0` 并 `killall Dock`）后打开 Mission Control 同样出现 `程序坞 Dock` 全屏窗口（CG owner 本地化为「程序坞」，layer 20，0,0,1800×1169）；`strings` Dock 二进制含「In expose mode; did NOT hide」「Ignoring hide of temporarily-revealed Dock (already hidden)」，无公开偏好/API 可关闭，因此不能靠 `defaults` 或公开 API 抑制。实际用户看到原生 Dock 的触发因素：其机器上存在一个飞书原生全屏 Space（ManagedSpaceID 34），`/Applications/LaunchDock.app` 仍在运行旧构建（v0.7.0(8)，不含上一轮修复），旧逻辑把留在非活跃 Space 的飞书全屏窗口（CG 0,39,1800×1130 仍在 onScreenOnly 列表；AX 窗口在桌面 Space 为空）当作当前屏全屏，桌面态卡在 `fullscreenHidden`（只剩触发条）；此时 Mission Control 打开后，Mission Control 的原生 Dock 窗口（layer 20）露出来，旧版还要等周期扫描+1.5s `.forced` 兜底重扫才把条显示回来。修复版（`dist/LaunchDock.app`，上一轮改动）隔离实例（复制用户完整配置：21 固定项、底边 `autoHide=false`）实测：① 桌面 Space 8 打开 Mission Control（`open -a "Mission Control"`）保持 `desktopPinned`，`LaunchDockStrip`（layer 27，162,1089,1476×80）在 `程序坞 Dock`（layer 20）之上，截图底栏只有 LaunchDock 胶囊（宽 1476pt，盖住约 1100–1200pt 的原生 Dock），无原生 Dock 像素露出；② 切到飞书全屏 Space 34：`10:22:33.176 fullscreen_state_changed [uuid]` → `fullscreenHidden`；从该 Space 打开 Mission Control：`10:22:36.679 fullscreen_state_changed []` → `desktopPinned` → `strip_shown`（`activeSpaceDidChangeNotification` 即触发，~0.1s 内），双条（旧版+测试版）与 `程序坞 Dock` 窗口均 onscreen，截图确认只看到 LaunchDock 条；关 Mission Control 回到 Space 34：`10:23:12.036 [uuid]` → `fullscreenHidden`；切回桌面 8：`10:23:13.897 []` → `desktopPinned` → `strip_shown`。限制（已写入 README 中英文已知限制）：若 LaunchDock 为自动隐藏（如外接屏左条 `autoHide=true`）或与原生 Dock 不同边，Mission Control 期间不显示 LaunchDock 条，原生 Dock 仍会露出，无公开方案。未验证：真实四指手势（用 `open -a "Mission Control"` 打开同一 Mission Control UI，未合成触控板手势）、Show Desktop / App Exposé 等其他 Exposé 模式、旧版在 Mission Control 中约 1.5–2s 兜底恢复的时间窗是否即用户目击瞬间。注：测试期间 `/Applications/LaunchDock.app`（旧构建）因飞书全屏 Space 留在桌面 `fullscreenHidden`，未改动/未重启；修复版在 `dist/LaunchDock.app`（`verify.sh` 已验证，160 项测试）。
- v0.7.1 发布（2026-12-30）：默认版本升为 `0.7.1` / build `9`（`scripts/build_app.sh` 默认值同步，`scripts/release.sh` 用法示例同步）；`bash scripts/release.sh 0.7.1 9` 使用固定身份 `LaunchDock Signing` 构建并生成 `LaunchDock-0.7.1-macOS-universal.zip`（4,996,760 字节 / 5.0 MB，SHA-256 `7e408e78eaec9ce33f9a1c501fc8744f90fa30880393f3a835b933926ba4d0b9`）与签名 `appcast.xml`（`sparkle:version` 9、`sparkle:shortVersionString` 0.7.1，嵌入回填最终体积与 SHA-256 的 v0.7.1 中英文发布说明）；`scripts/verify_update.swift` 对版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名校验通过；README 中英文版本号、日期、下载链接与校验和已同步（160 项测试、54 个 Swift 文件、212 个词条）；`bash scripts/verify.sh` 全 7 步通过（160 项测试、54 个 Swift 文件、212 个词条、0 越界中文、审计通过、菜单栏图标 61 项检查）。内容：活跃 Space 全屏检测修复（全屏 Space 切回桌面后桌面常驻条自动恢复；辅助功能按 Space 过滤的 AX 窗口列表 + 单屏无辅助功能前台应用回退）与 Mission Control 强制显示原生 Dock 的行为说明/已知限制更新；本地 `dist/LaunchDock.app` 已是 0.7.1 (9)。
- 点击无窗口的运行中应用无反应（本轮，2026-12-31）：现象「点击 LaunchDock 中应用有时无反应，例如网易云音乐怎么点都点不开」。现场实测：`NSWorkspace.runningApplications` 中 `com.netease.163music`（pid 31600）`isFinishedLaunching=true`、`isActive=false`、`isHidden=false`，但 `kAXWindowsAttribute` 返回 0 个窗口（关窗后进程仍驻留后台），且 `open -a /Applications/NeteaseMusic.app` 能立即让同一 pid 的窗口 0→1 并成为前台。根因：`DockClickResolver.intent` 对运行中应用只按前台/后台区分——后台且无窗口走 `activateAndRestore`（`restoreMinimizedWindows` 恢复 0 个 + `NSRunningApplication.activate(options: [])`），前台且无窗口走 `noop`；`activate` 不会触发应用的 `applicationShouldHandleReopen`，因此无窗口应用永远不会重现窗口（首次点击后应用变前台，之后每次点击都是 noop）；`launchApp`（启动台面板/搜索/文件夹点击）同样只对运行中应用调用 `activate`。修复：`DockClickIntent` 新增 `.reopen`；`DockClickResolver.intent` 在辅助功能可信且 `windowState == .noWindows` 时（不论前台/后台）返回 `.reopen`，其余分支不变；`AppModel.openApp` 抽出共用 `openApplication(at:bundleID:name:)`（继续走 `NSWorkspace.openApplication(at:configuration:)`，运行中不触发启动跳动）；`handleDockIconTap` 新增 `.reopen` 分支 → `reopenRunningApp`（优先运行实例自身的 `running.bundleURL`，避免多份副本时打开另一份；无效再回退库内记录路径 `openApp`，都取不到才退回 `activate`）；`launchApp` 对运行中且 `accessibility.windowState(pid:) == .noWindows` 的应用改走 `reopenRunningApp` 并记录 `app_reopened`（与收起条共用同一路径 `reopenRunningApp`）。单测 `accessibility.clickResolverMatchesSystemDockBehavior` 更新并新增断言：前台无窗口 `.reopen`、后台无窗口 `.reopen`、无辅助功能时 `.noop`；变异测试：把 `.noWindows` 分支改回 `.noop` → `swift run LaunchDockTests` 失败（`expected reopen, got noop`，exit 1，159 passed / 1 failed），还原后全绿。实机对照（macOS 27.3.1）：① 解锁时 `open -a` 对正在运行且无窗口的网易云音乐触发 dismiss/reopen 事件，AX 窗口 0→1、同一 pid、成为前台；② 运行中应用在锁屏（`CGSSessionScreenIsLocked=Yes`）下无法对 LaunchDock UI 发真实点击，改用自建探针 App（`/tmp/LDReopenProbe.app`，`applicationShouldTerminateAfterLastWindowClosed=false`、窗口关闭后进程保留）做判别实验：关窗后进程运行中且 AX 窗口 0，旧逻辑 `NSRunningApplication.activate(options: [])` 后 AX 窗口仍 0，新逻辑 `NSWorkspace.shared.openApplication(at:configuration:)` 后探针日志依次 `shouldHandleReopen hasVisible=false` → `makeWindow windows=1`，AX 窗口 0→1（同一 pid，completion 返回同 pid 无错误）；③ 已把 `dist/LaunchDock.app`（0.7.1 (9)，固定签名 `LaunchDock Signing`）安装到 `/Applications/LaunchDock.app` 并重启（单进程）；锁屏期间对网易云音乐直接调用 `openApplication` 返回同 pid 无错误但窗口未出现（同锁屏下的探针能新建窗口，疑似网易云自身锁屏时不建窗），解锁后完成真实点击验证：用 CGEvent 鼠标事件点击 `/Applications/LaunchDock.app` 底边收起条里的网易云磁贴（坐标由截图红色图标像素定位）——1）运行中、无窗口、非前台：点击后同一 pid（31600）AX 窗口 0→1、active=true、前台为网易云音乐（截图确认窗口显示）；2）窗口可见且在前台时再次点击 → AX `min=1`（最小化）；最小化后 strip 因镜像最小化窗口磁贴出现而重新居中（宽度 1364→1440、X 218→180），指针原地第三次点击误中相邻 Apple Music（已退出），按新布局（图标中心 1002pt）点击网易云固定磁贴 → `min=0`、active=true、前台网易云（恢复路径正常）；3）用 Cmd+W 关闭网易云窗口（进程保留、active=true、AX 窗口 0，即原先会落入 `.noop` 死路的状态）后点击网易云磁贴 → 同一 pid AX 窗口 0→1、active=true、前台网易云。跨 Space 回归验证（临时探针 App + 临时 CGS 工具切换主屏 Space 8↔6，验证后切回 8 并退出）：探针窗口留在 Space 8、当前 Space 6 时 AX 窗口列表为空（确认 AX 按当前活跃 Space 过滤）；此时 `NSWorkspace.openApplication`（新 `.reopen` 路径）触发探针 `shouldHandleReopen hasVisible=true existingWindows=1`、未新建窗口（`makeWindow total=1`），当前 Space 仍为 6；旧 `NSRunningApplication.activate(options: [])` 同样不切 Space、不新建窗口（两者跨 Space 表现一致）。未做真实点击验证：启动台面板/搜索/文件夹中的点击路径（`launchApp`，与收起条共用 `reopenRunningApp`/`openApplication`，仅单测与代码路径确认）。`bash scripts/verify.sh` 全 7 步通过（160 项测试、54 个 Swift 文件、212 个词条、0 越界中文、审计通过、菜单栏图标 61 项检查）。
- v0.7.2 发布（2026-12-31）：默认版本升为 `0.7.2` / build `10`（`scripts/build_app.sh` 默认值同步，`scripts/release.sh` 用法示例同步）；`bash scripts/release.sh 0.7.2 10` 使用固定身份 `LaunchDock Signing` 生成 `LaunchDock-0.7.2-macOS-universal.zip`（4,997,826 字节 / 5.0 MB，SHA-256 `34b412dacbeefcf82938c9c172e4bfea993e4c9473784a98f36f3142a785d0db`）与签名 `appcast.xml`（`sparkle:version` 10、`sparkle:shortVersionString` 0.7.2，嵌入回填最终大小与 SHA-256 的 v0.7.2 中英文发布说明）；发布说明 `artifacts/releases/RELEASE_NOTES-v0.7.2.md` 回填实际 ZIP 大小与 SHA-256 后用与 `release.sh` 相同的 `generate_appcast` 参数从既有 ZIP 重新生成 `appcast.xml`，`scripts/verify_update.swift` 再次校验版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名通过；README 中英文版本号、日期、下载链接与校验和已同步（160 项测试、54 个 Swift 文件、212 个词条）；`bash scripts/verify.sh` 全 7 步通过。内容：运行中但已关闭全部窗口的应用（关窗留后台）点击收起条/启动台时改走 LaunchServices reopen 事件重建窗口（优先运行实例自身的 bundle URL，回退库路径），含跨 Space 对照、真实点击验证与对应单测/文档。
- 窗口避让拖动窗口被弹回（本轮，2026-12-31）：现象「把窗口拖到屏幕下方，下半部分与 LaunchDock 重叠就立即被弹上去」。根因：`WindowAvoidancePlanner` 把尺寸不变的纯移动（`pureMove`）整体推回边带并保持尺寸，AX 在每次 `kAXWindowMovedNotification` 上立即写回窗口位置，1.5s 兜底扫描也会继续推。修复（停放豁免 + 按窗口锁定 key 的拖动会话）：`WindowAvoidancePlanner.adjustedFrame(windowFrame:bands:displayBounds:limits:)` 移除 `previousFrame` 与 `pureMove` 分支，只对交来的帧按边带收缩/推出；`WindowAvoidanceWindowState` 新增 `isUserDragging`（AX 回调与定时/重排/启动扫描共用），`WindowAvoidanceEngine` 新增 `userPlaced` 集合：仅当纯移动（同尺寸：宽高变化均 <0.75pt；位置变化 ≥0.5pt）**上一帧合规、当前帧进入（违反）边带、且 `isUserDragging`** 时记入 `userPlaced`、更新 `lastFrames`、不推回边带；已停放窗口同帧重扫、继续被拖入带内或边带变厚时保持停放（`userPlaced` + 同尺寸 + 当前仍违规 → 跳过）；窗口尺寸再次变化（缩放/最大化/拖边改尺寸，哪怕只改宽）或窗口回到合规位（拖出边带/边带缩小）→ 清除 `userPlaced`（尺寸变化后两轴重新按边带约束；回到合规后再遇边带变厚仍会被纠偏）；无拖动会话或上一帧不合规的同尺寸位移（应用自行移入边带、AX 写入部分生效后应用恢复原帧）不记为停放，仍交给规划器与拒绝重试逻辑（`engineSideBand…` 的「恢复原帧后重试缩到 2484」断言保留并通过）；从未被拖动的窗口在 `updateDisplays` 清空拒绝后仍照旧纠偏；`forget`/`retain`/`reset` 同步清理 `userPlaced`。`WindowAvoidanceService` 用 `NSEvent.addGlobalMonitorForEvents([.leftMouseDown, .leftMouseDragged])` 维护全局拖动会话 `DragSessionTracker`（记录前台应用 pid、`CGEvent.location`、时间戳；`removeHooks` 移除监听并 `reset`），每个窗口状态按 Core 纯函数 `WindowDragSession.isDragging` 判定（同 pid + 未过期 ≤0.8s +（未锁定时）指针在窗口 CG 帧内 ±2pt；`process` 在首次匹配的 AX 回调上把会话 `lockedKey` 锁到该窗口的 `TrackedWindow.key`，之后只认这个 key，`leftMouseDown` 清锁；同应用重叠兄弟窗口不再按矩形同时匹配）；松手后才到的 AX 回调或先触发的 1.5s 兜底扫描共享同一会话状态、不会抢先纠偏。设置页帮助文案（`windowAvoidanceHelp` / `aboutRowWindowAvoidanceAX`）与 README 中英文功能列表、已知限制、术语表同步为「缩放/最大化进入边带时推回；手动拖动停在原地，直到再次缩放/改尺寸」；`docs/PLAN.md` §7.5 规划/引擎/边界同步。测试：planner 测试移除 `previousFrame` 参数与纯移动断言，新增「仅改宽仍拉回底边带」；`avoidance.engineEmitsOnceTracksGesturesAndConfirms` 覆盖拖动纯移动不调整、停放后无拖动标记重扫不动、停放后仅改宽仍被拉回到 `[100,151,700,369]`；新增 `avoidance.engineParkingNeedsDragAndClearsWhenCompliant`（无拖动标记的应用移入被纠正；拖动入带停放；带内停放随边带变厚保持；拖回合规位后边带变厚再纠正）与 `avoidance.dragSessionMatchesFreshSameAppPointerInWindow`（新鲜会话+同 pid+指针在窗内才匹配；过期/他应用/缺 pid/指针在外/从未拖动均不匹配；窗边 2pt 容差；锁定 key 后同应用重叠兄弟窗口不匹配）；`engineRejectedCorrectionBacksOffAndRetriesOnChange` 保留「显示刷新后同帧重试」；`engineSideBandConstrainsWidthAndRejectsPartialReadback` 保留部分写入恢复原帧后的重试断言；变异测试（去掉停放、去掉停放跳过、忽略上一帧合规、回合规不清除、忽略 `isUserDragging`、忽略 0.8s 过期、忽略 pid、忽略指针位置、忽略 `lockedKey` 共 9 类）全部被单测捕获（exit 1），逐项还原后 162 项全绿；`bash scripts/verify.sh` 全 7 步通过（162 项测试、54 个 Swift 文件、212 个词条、0 越界中文、审计通过、菜单栏图标 61 项检查）。`scripts/window_avoidance_harness/run.py` 新增第 3 步（缩放后真实拖拽标题栏下移 140pt 进入边带 → 停在松手位置、高度不变，等待 2.2s（越过 1.5s 兜底扫描）后无 `window_avoidance_adjusted`，截图 `03_after_move_drag.png`）；实机 harness 本轮未能跑通：五次执行时内建屏都处于某个全屏 Space（`fullscreen_state_changed` 列出内建屏、`window_avoidance_started` 未记录），按设计全屏 Space 不启用窗口避让，需在普通桌面 Space 下用明确关闭 `autoHide` 的底部 Dock 重跑（`bash scripts/window_avoidance_harness/run.sh`）。已把 `dist/LaunchDock.app` 安装到 `/Applications/LaunchDock.app` 并重启（单进程）。
- v0.7.3 发布（2026-12-31）：默认版本升为 `0.7.3` / build `11`（`scripts/build_app.sh` 默认值同步，`scripts/release.sh` 用法示例同步）；`bash scripts/release.sh 0.7.3 11` 使用固定身份 `LaunchDock Signing` 生成 `LaunchDock-0.7.3-macOS-universal.zip`（5,012,014 字节 / 5.0 MB，SHA-256 `3ca4d0108b50f57e7d63eb50e1779e49dbfe3d2e2a5fbbbe1213e6386bf7e0e7`）与签名 `appcast.xml`（`sparkle:version` 11、`sparkle:shortVersionString` 0.7.3，嵌入含最终体积与 SHA-256 的 v0.7.3 中英文发布说明）；发布说明 `artifacts/releases/RELEASE_NOTES-v0.7.3.md` 回填实际 ZIP 大小与 SHA-256 后用与 `release.sh` 相同的 `generate_appcast` 参数从既有 ZIP 重新生成 `appcast.xml`，`scripts/verify_update.swift` 再次校验版本、公钥配对、下载地址、压缩包长度与 Ed25519 签名通过；README 中英文版本号、日期、下载链接与校验和已同步（162 项测试、54 个 Swift 文件、212 个词条）；`bash scripts/verify.sh` 全 7 步通过。内容：窗口避让手动拖动窗口不再被弹回（停放豁免 + 拖动会话锁定窗口 key），发布说明如实注明真实鼠标窗口避让 harness 因全屏 Space 未执行到拖动、该交互尚未实机验证。
