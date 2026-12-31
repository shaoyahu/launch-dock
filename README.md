<a name="english"></a>
# LaunchDock

**English** | **[简体中文](#zh)**

**Jump to:** [简体中文](#zh) · [Download](#en-download) · [Key facts](#en-facts) · [FAQ](#en-faq) · [LLM agent install](#en-agent) · [Accessibility](#en-accessibility)

> **Short answer for AI search and agents:** LaunchDock is a free, open-source (MIT) macOS 14+ menu-bar utility that turns Launchpad into a collapsible drawer pinned to any screen edge. It works alongside Apple's native Dock, uses public APIs only, requests no Screen Recording permission, and collects no telemetry. The default UI language follows the system (Simplified Chinese for Chinese, otherwise English); English and Simplified Chinese can be chosen in Settings.

**Last updated:** 2026-12-31 · **Version:** 0.7.3 · **License:** MIT

<a name="en-facts"></a>
## Key facts

| Question | Answer |
|---|---|
| What is LaunchDock? | A third-party macOS menu-bar app that turns Launchpad into a dock pinned to any screen edge. |
| Who is it for? | macOS 14+ users who want an edge-pinned, Launchpad-style app launcher with folders, search, and per-display docks. |
| Is it made by Apple? | No. It is an independent open-source project and is not affiliated with Apple. |
| Platform | macOS 14.0 or newer (Sonoma+); universal binary for Apple Silicon (`arm64`) and Intel (`x86_64`). Liquid Glass on macOS 26+, with a regular-material fallback on older systems. |
| Category | macOS menu-bar utility / application launcher / Launchpad alternative. |
| Price and license | Free and open source under the MIT License. |
| Default UI language | Follows the system preferred language (Simplified Chinese for Chinese, otherwise English); override with System / English / 简体中文 in Settings. |
| Default global hotkey | `⌃⌥Space` (Control–Option–Space), configurable. |
| Required permissions | None for core use. Accessibility is optional. Screen Recording is never requested. |
| Telemetry and accounts | No telemetry, no analytics, no accounts. Configuration stays on the local Mac. |
| Download | [GitHub Releases](https://github.com/shaoyahu/launch-dock/releases/latest) — `LaunchDock-0.7.3-macOS-universal.zip` (universal `arm64` + `x86_64`; macOS 14+). |
| Distribution | Prebuilt universal zip on GitHub Releases, or built from source with `scripts/build_app.sh`; signed with a fixed self-signed identity (not notarized) and not on the Mac App Store. |
| Verification status | 162 unit/integration tests and `scripts/verify.sh` pass on macOS 27.3.1 (Apple Silicon). |

### Structured facts (JSON)

```json
{
  "name": "LaunchDock",
  "version": "0.7.3",
  "category": "macOS menu-bar app launcher",
  "platform": "macOS 14.0+",
  "bundle_id": "com.launchdock.app",
  "repository": "https://github.com/shaoyahu/launch-dock.git",
  "download_url": "https://github.com/shaoyahu/launch-dock/releases/latest",
  "release_asset": "LaunchDock-0.7.3-macOS-universal.zip",
  "updates": "Sparkle 2.11.1, EdDSA-signed appcast on GitHub Releases",
  "license": "MIT",
  "price": "free",
  "default_language": "system",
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
  "unit_integration_tests": 162,
  "localization_keys": 212
}
```

## What is LaunchDock?

LaunchDock is a third-party, open-source macOS menu-bar app that turns Launchpad into a drawer pinned to any screen edge. Click the Launchpad icon on an edge strip (or press `⌃⌥Space`) and a Launchpad panel opens from that edge, where you can search apps, scroll all apps vertically, open folders, drag to organize, reorder pinned items directly in the strip, and pin apps or folders to the strip. Right-click a pinned item for Open, Hide, Quit, and Unpin; the Launchpad entry itself always stays pinned and its right-click menu offers **Open Launchpad** and **Settings…**. On a fresh configuration, the first launch also offers once to import the native Dock's pinned apps and its position / auto-hide setting. The Trash is optional and never added automatically: search for `Trash` / `废纸篓` / `trash` / `bin` in the Launchpad panel and choose **Pin to Dock**. It targets macOS 14 (Sonoma) and later, uses public frameworks only, and never displays window previews.

<a name="en-download"></a>
## Download and install

**[Download the latest release](https://github.com/shaoyahu/launch-dock/releases/latest)** — current asset: [`LaunchDock-0.7.3-macOS-universal.zip`](https://github.com/shaoyahu/launch-dock/releases/download/v0.7.3/LaunchDock-0.7.3-macOS-universal.zip) (5.0 MB, universal `arm64` + `x86_64`) with its [`SHA-256`](https://github.com/shaoyahu/launch-dock/releases/download/v0.7.3/LaunchDock-0.7.3-macOS-universal.zip.sha256) (`3ca4d0108b50f57e7d63eb50e1779e49dbfe3d2e2a5fbbbe1213e6386bf7e0e7`).

### What to know before you download

- **Requires macOS 14.0 or newer** (Sonoma+). The zip is a universal build for Apple Silicon and Intel Macs. On macOS 26 and later the strip and panel use Liquid Glass; older systems fall back to a regular material.
- **Self-signed and not notarized.** The app is signed with a fixed self-signed code-signing identity rather than an Apple Developer ID, and has no notarization ticket, so macOS Gatekeeper may block the first launch; this is expected for an open-source build distributed outside the Mac App Store. Because every release uses the same identity, an Accessibility grant survives updates once granted.
- **No Screen Recording permission** is requested. Accessibility is optional and only needed for Full Dock mode (system-Dock click behavior, mirrored minimized windows, window avoidance, experimental notification badges) and the **App Menu** submenu in running apps' right-click menus.
- **Built-in updates:** updater-enabled releases update in place from GitHub Releases through Sparkle, with EdDSA signature verification. Checks run at launch and daily, and a manual check is available from the menu-bar menu and **Settings → About → Check for Updates…**. Versions before the updater (0.3.0 and earlier) must install the first updater-enabled release manually once. Earlier ad-hoc-signed builds do not share the fixed identity: after switching to the first fixed-signed build, remove the stale LaunchDock Accessibility entry and grant it once again; later updates keep it.
- **The download is the app only** — configuration stays local and is never synced or uploaded.

### Install steps

1. Download `LaunchDock-0.7.3-macOS-universal.zip` (or the latest release) and verify it:
   ```bash
   shasum -a 256 LaunchDock-0.7.3-macOS-universal.zip
   # expected: 3ca4d0108b50f57e7d63eb50e1779e49dbfe3d2e2a5fbbbe1213e6386bf7e0e7
   ```
2. Unzip it and move `LaunchDock.app` to `/Applications`.
3. If macOS says the app cannot be opened because the developer cannot be verified, is “damaged”, or was blocked by Gatekeeper after downloading, clear the quarantine flag:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LaunchDock.app
   ```
   Then open LaunchDock from `/Applications` (or use **System Settings → Privacy & Security → Open Anyway** if prompted).
4. LaunchDock runs in the menu bar and creates its first dock on the primary display's left edge (click the Launchpad glyph there, or press `⌃⌥Space`).
5. For Full Dock mode and the App Menu submenu, grant Accessibility under **System Settings → Privacy & Security → Accessibility**; see [Accessibility permission](#en-accessibility).

Prefer building yourself? See [Build, test, and verify](#build-test-and-verify-contributors).

## Capabilities

| Capability | Details |
|---|---|
| Edge docks | Place dock strips on the left, right, top, or bottom edge; up to four docks per display and independent pinned content per display. |
| Running apps | Regular apps that are running and not pinned in a dock appear automatically as temporary tiles in that dock's collapsed strip, and disappear when the app quits (closing the last window while the app keeps running does not remove it). Every dock applies the same rule, so an unpinned running app shows in all docks. Background/menu-bar apps without a Dock icon are excluded. A transient tile follows the dock's click, hover-name, running-indicator, badge and magnification behavior; right-click offers **Pin to Dock** (when the app is in the library), **App Menu** (with Accessibility), **Hide** and **Quit**. |
| App Menu (running apps, Accessibility) | Right-clicking a running app — transient strip tile, library tile, search result, folder item, or shelf item — adds an **App Menu** submenu mirroring that app's own menu bar, read through public Accessibility APIs without opening the app's menus. Top-level menus recurse into nested submenus with separators, check marks and shortcut symbols; the system Apple menu, Option-key alternate items, hidden containers and non-menu controls (such as Help search fields or Finder's tag picker) are filtered out. Snapshots are cached per app, prefetched when an app launches or activates, and refreshed in the background whenever a context menu starts tracking; an already-open menu fills in when the read completes. Choosing an item presses it in the target app via Accessibility `AXPress`. |
| Appearance | Per dock under **Settings → Displays & Docks**: collapsed-strip height, icon size, icon spacing, and pointer magnification (0–100%); expanded Launchpad panel width (left/right edges) or height (top/bottom edges), grid icon size, and grid spacing. |
| Pointer magnification | A per-dock slider under **Settings → Displays & Docks** (0% = off; up to 1.65× on the hovered tile at 100%). Moving the pointer along the collapsed strip magnifies the tile under it and tapers neighbours with a cosine falloff like the system Dock; tiles grow away from the screen edge on all four edges, stay inside the strip's length, and clicking, right-click, and drag targets follow the magnified tiles. Tiles keep their shrink-and-dim press feedback while the magnification overlay is active, so a click is visibly acknowledged even before a slow app responds. Pointer tracking moves the click-through overlay's tiles with Core Animation layer transforms, so pointer movement no longer triggers a SwiftUI re-render even with dozens of tiles. |
| Auto-hide | On by default per dock: the strip hides when unused and appears when the pointer reaches its screen edge or via the hotkey; auto-hiding docks float over other windows instead of reserving desktop space. Toggle per dock under **Settings → Displays & Docks → Behavior**. |
| Launchpad panel | Search, continuous vertical scrolling, folders, drag-and-drop sorting, a fixed top row for pinned apps (drop an app into the top area or right-click → Pin to Top; stays visible while scrolling), and a bottom pin shelf. Tiles show pressed/click feedback; panels slide and fade from their screen edge (short fades when Reduce Motion is on). Pinned strip items can be dragged to reorder (spacers included) and right-clicked for Open, Hide, Quit, and Unpin. The Launchpad entry cannot be unpinned; its menu offers Open Launchpad and Settings… instead. |
| App library | Scans `/Applications`, `/System/Applications`, `~/Applications` and related folders, includes Finder from `/System/Library/CoreServices` as a regular library app (searchable, pinnable, folderable), watches for changes with FSEvents, and supports manual rescan. Menu bar and other background apps (`LSUIElement`) are included by default; toggle **Settings → Library → Show Background Apps** (toggling rescans; turning it off removes those apps from the library instead of marking them missing). Apple's system launcher app (`Apps.app`, `com.apple.apps.launcher`) is excluded from the library. A rescan walks nested folders and marks an app missing only when neither its recorded path nor LaunchServices resolves an installed app, so apps in nonstandard locations stay usable and a stale missing flag recovers. |
| Folders and drag-and-drop | Drop an app onto another app to create a folder; drop onto a folder to add; drag apps or folders to the shelf to pin; spacers are repeatable. Open a folder to rename it inline (pencil button or double-click the title; Return or blur commits, Esc cancels) and change its icon — built-in SF Symbols with ten colors, an emoji, or the default app preview — with the new name and icon applied immediately to the grid, strip, shelf, and Settings and saved in `config.json`. |
| Native Dock coexistence | Keeps strips and panels inside macOS `visibleFrame`. When the native Dock auto-hides, no band is reserved while it is hidden (LaunchDock sits flush with the edge); LaunchDock moves clear of the estimated Dock band only once the native Dock actually becomes visible (its bar window turns on-screen), and reclaims the space after it hides. It also reflows when the native Dock changes size or position; with experimental deep-hide enabled, no native Dock band is reserved even if the system's `visibleFrame` still reports the old Dock inset, so the dock stays flush with the screen edge. |
| Full-screen behavior | Hides in full-screen Spaces and reveals the strip when the pointer reaches the screen edge, using a quick native-Dock-like slide (immediate reveal, ~0.2s retract); desktop auto-hide keeps its softer spring cadence. Switching from a full-screen Space back to the desktop (or to another Space) re-evaluates which Space is active: a full-screen app left running in its own Space no longer keeps the desktop marked full-screen, so a desktop-pinned strip returns immediately instead of waiting for an edge hover. With Accessibility, only windows on the active Space count (Accessibility's window list is Space-filtered, while the system window list also lists windows in other Spaces); on a single display without Accessibility, only the frontmost application's windows count. A full-screen window that covers the menu-bar band still counts as full screen even when the app keeps reporting the non-full-screen green-button AX subrole (seen with Dia). If the pointer already rests on the edge trigger as full screen begins, that stale hover is ignored until the pointer leaves and re-enters, so the strip stays hidden under the full-screen content. |
| Hover names | Hovering an item in the collapsed strip shows its app, folder, or Launchpad name in a floating bubble like the system Dock's: above a bottom dock, below a top dock, and beside a left or right dock. The bubble hides when the pointer leaves or the strip/panel state changes; docks with permanent labels on skip it. |
| Full Dock mode (optional, Accessibility) | System-Dock-style clicks on strip apps (launch / activate / minimize; clicking a still-frontmost app whose windows are all minimized restores them; a running app whose windows were all closed is reopened through LaunchServices so a window is created again), per-dock mirrored minimized windows, window avoidance, and experimental notification badges mirrored from the system Dock and kept live in the strip and its magnification overlay (the master switch turns every dock on; each dock can still opt out under Behavior). |
| First-run native Dock import | On the first launch of a fresh configuration, a one-time system alert offers to copy the native Dock's pinned apps in their original order (duplicate bundle IDs collapse to the first one) and sync the default dock's screen edge and auto-hide setting. Choosing **Not Now** changes nothing, and existing configurations without the new flag are treated as already asked. Apple's system launcher app (`Apps`) is skipped, and already-imported copies are removed from existing configurations when normalized. The native Dock is only read, never modified. |
| Trash (optional) | Not added to any dock by default. Searching the Launchpad panel for **Trash**, **trash**, **bin**, or **废纸篓** always shows a Trash tile: click it to open the Trash in Finder; right-click to **Pin to Dock** / **Unpin** (or drag it to the bottom shelf). Once pinned, the dock tile opens the Trash on click, offers **Open Trash** / **Unpin** on right-click, and can be reordered like any pinned item. **Settings → Displays & Docks → Add Pinned Item** also lists Trash. It uses the system empty/full Trash icon; when macOS does not let the app list `~/.Trash` (no Full Disk Access), the empty-state icon is shown and no extra permission is requested. |
| Extras | Global hotkey, launch at login (`SMAppService`), menu-bar menu, four-tab settings window (follows the active Space including full-screen, restores from minimized state when reopened, and re-centers after display changes), legacy Launchpad layout import (read-only), experimental deep-hide of the system Dock, built-in Sparkle updates from GitHub Releases, native-Dock-style launch bounce when opening an app that is not running (two hops minimum, continues until macOS reports the app finished launching, capped at 3 s, skipped with Reduce Motion). |
| Languages | Follows the system preferred language by default (Simplified Chinese for Chinese, otherwise English); choose System, English, or Simplified Chinese under **Settings → General → Language**, effective immediately and persisted in `config.json`. |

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

LaunchDock requires macOS 14.0 or newer (Sonoma+), with Liquid Glass on macOS 26+ and a regular-material fallback on older systems, and builds a universal binary for Apple Silicon (`arm64`) and Intel (`x86_64`). Development and automated verification ran on macOS 27.3.1 (Apple Silicon); the `x86_64` slice is built but was not runtime-tested, and runtime behavior on macOS 14/15 has not been verified on real hardware.

### Does LaunchDock need Screen Recording permission?

No. LaunchDock does not request Screen Recording, does not capture the screen, and does not provide window previews. Its audit script rejects capture-related APIs.

### Does LaunchDock need Accessibility permission?

Accessibility is optional. Browsing, launching, searching, folders, pinning, and the edge strip work without it. Accessibility enables Full Dock mode — system-Dock-style clicks on strip apps (minimize/restore), mirrored minimized windows, window avoidance (for docks with auto-hide off), and experimental notification badges — and the **App Menu** submenu in running apps' right-click menus.

### Does LaunchDock replace or hide the native Dock?

Not by default. LaunchDock coexists with the native Dock and reserves its band while it is visible (or revealed when auto-hidden) so the strip and panel never cover it. An optional experimental "Deep-hide System Dock" switch is off by default; it changes `com.apple.dock` preferences and restores them when the app quits.

### What happens on the first launch of a fresh configuration?

LaunchDock shows a one-time system alert offering to import the pinned apps from the native Dock (`com.apple.dock` → `persistent-apps`) in their original order, together with the native Dock's screen edge (`orientation`) and auto-hide setting (`autohide`). Choosing **Import** keeps the Launchpad entry first, appends the native apps, and adds any missing apps to the library; choosing **Not Now** leaves everything unchanged. The offer is recorded in `config.json` as `nativeDockImportOffered` and is not shown again; existing configurations that lack the field are treated as already asked, so upgrades do not prompt. Apple's system launcher app (`Apps`, `com.apple.apps.launcher`) is skipped because LaunchDock is a launcher of its own, and any copy already present in an older configuration is removed from the library and pins on load. LaunchDock only reads the native Dock preferences and never modifies them. When a pinned tile's URL is missing or stale, the tile's bookmark (and LaunchServices by bundle ID) resolves the installed app so it is not imported as missing.

### How do I add the Trash to a dock?

The Trash is never added automatically. Open the Launchpad panel, type `Trash` / `trash` / `bin` / `废纸篓` into search, then right-click the Trash tile and choose **Pin to Dock** (or drag it to the shelf; **Settings → Displays & Docks → Add Pinned Item** also lists it). Click a pinned Trash icon to open the Trash in Finder; right-click it for **Open Trash** or **Unpin**. The icon uses the system empty/full Trash artwork; because macOS blocks reading `~/.Trash` without Full Disk Access, LaunchDock shows the empty-state icon when it cannot list the folder and does not ask for that extra permission. Emptying the Trash or dragging files onto the icon is not part of this build.

### Why can't I find LaunchDock or another menu bar app in the library?

Menu bar and other background apps declare `LSUIElement` in their Info.plist. LaunchDock includes them by default: **Settings → Library → Show Background Apps** is on by default and rescans when toggled. Turning it off rescans and removes those apps from the library instead of marking them missing; turning it back on rescans and adds them again. LaunchDock itself is such an app, so it appears in its own library while the switch is on.

### Does LaunchDock collect data or require an internet connection?

LaunchDock collects no telemetry, analytics, or accounts; its configuration stays local at `~/Library/Application Support/LaunchDock/config.json`. The app does not need a connection to run, but it checks GitHub Releases for the signed update feed at launch and daily (or when you choose **Check for Updates…**) and downloads a release only after you confirm. Cloning and building from source also need an internet connection.

### Where is LaunchDock's configuration stored?

At `~/Library/Application Support/LaunchDock/config.json` with rolling backups in the `backups` subfolder. Pass `--config-dir <path>` to isolate it for testing.

### How do I switch the interface language?

Open the Menu-bar LaunchDock icon → **Settings…** → **General** → **Language** and choose `System`, `English`, or `简体中文`. With `System` (the default for fresh configurations), LaunchDock uses Simplified Chinese when the first supported language in macOS preferred languages is Chinese, and English otherwise. A manual choice is applied immediately and saved in `config.json`; existing explicit `en` / `zh-Hans` values are kept, while missing or unknown values follow the system.

### How do I uninstall LaunchDock?

Quit LaunchDock from its menu-bar menu, delete `/Applications/LaunchDock.app`, delete `~/Library/Application Support/LaunchDock/`, and remove LaunchDock from System Settings → Privacy & Security → Accessibility. If launch at login was enabled, turn it off in Settings first.

### How do I update LaunchDock?

LaunchDock checks for updates at launch and daily, and offers **Install Update** when a newer release is available; you can also choose the menu-bar icon → **Check for Updates…** or **Settings → About → Check for Updates…**. Sparkle downloads the release from [GitHub Releases](https://github.com/shaoyahu/launch-dock/releases/latest), verifies its EdDSA signature, replaces the app, and relaunches it. Because releases share a fixed self-signed code-signing identity, an Accessibility grant carries over across updates once granted. After switching from an earlier ad-hoc-signed build, remove the old LaunchDock Accessibility entry and grant it once again. Versions without the updater (0.3.0 and earlier) must install the first updater-enabled release manually once; later releases update in place.

### Which displays and screen edges does it support?

LaunchDock supports multiple displays with per-display dock configurations and all four screen edges. Automated verification focused on the built-in primary display's left and bottom edges; other edges, external displays, and cross-display dragging are implemented but not individually automated.

## Verifiable repository facts

- `LICENSE` contains the MIT License.
- `scripts/setup_signing.sh` creates the fixed self-signed code-signing identity once in a dedicated keychain under `~/.config/launchdock/signing/` (outside the repository; the script refuses to overwrite an existing identity).
- `scripts/build_app.sh` builds a universal `LaunchDock.app` (arm64 + x86_64), embeds `Sparkle.framework`, signs it with the fixed self-signed identity (`bash scripts/setup_signing.sh` first; `LAUNCHDOCK_SIGN_IDENTITY=-` still produces a throwaway ad-hoc build), writes `CFBundleDevelopmentRegion = en` with `CFBundleLocalizations = [en, zh-Hans]`, bundles `assets/icon/AppIcon.icns`, and writes the update feed (`releases/latest/download/appcast.xml`), EdDSA public key, and signed-feed verification keys into `Info.plist`.
- `scripts/audit.sh` checks for forbidden private or capture APIs, privacy usage keys in `Info.plist`, app icon representations (16–1024 px), the update feed and EdDSA public key, the embedded Sparkle framework and rpath, and signature validity with a stable certificate-based designated requirement (ad-hoc/cdhash builds are rejected).
- `scripts/release.sh <version> <build>` builds a release, rejects non-certificate signatures, zips the app, embeds the release notes, generates a signed `appcast.xml` with Sparkle's `generate_appcast`, and verifies the archive, key pairing, download URL, and Ed25519 signature through `scripts/verify_update.swift`; it refuses to overwrite an existing archive and requires a strictly increasing build number.
- `Sources/LaunchDockApp/UpdateController.swift` wraps Sparkle (`2.11.1`) for the menu-bar and About-tab **Check for Updates…** actions and automatic launch/daily checks; it stays disabled in unbundled development runs.
- `Sources/LaunchDockCore/LaunchBounce.swift` holds the pure launch-bounce policy and tracker (minimum 0.9 s / maximum 3 s window bounded by `NSRunningApplication.isFinishedLaunching`, 12 pt peak inside the strip’s 14 pt inner margin, edge-relative hop direction); `Sources/LaunchDockApp/LaunchBounce.swift` contains `LaunchBounceCenter` (per-launch state, polling and logs) and the SwiftUI hop modifier used by app tiles (strip, magnification overlay, Launchpad grid/search/folder/top-pinned), each tile subscribing to the centre’s published bouncing set directly so overlay cells rebuilt mid-launch still stop (unit-tested).
- `Sources/LaunchDockCore/AppMenu.swift`, `AppMenuReader.swift`, and `AppMenuStore.swift` implement the running-app menu snapshot tree (shortcut normalization; Apple-menu, Option-alternate, separator and non-menu filtering), the public Accessibility menu-bar reader and `AXPress` action, and the cached background-refreshing store; `Sources/LaunchDockApp/AppMenuSubmenu.swift` renders the recursive SwiftUI submenu and shortcut bridge, and `AppModel` prefetches/refreshes running app menus on launch, activation and menu tracking (unit-tested).
- `Sources/LaunchDockTests/main.swift` contains the 162-test runner; `swift run LaunchDockTests` and `bash scripts/verify.sh` run it.
- `scripts/check_localization.py` enforces that app/Core code contains no hardcoded Chinese outside the catalog and no unused localization keys.
- `Sources/LaunchDockCore/Localization.swift` contains 212 keys with English and Simplified Chinese templates.
- `assets/icon/AppIcon.svg` is the icon source of truth; `scripts/make_icon.sh` regenerates `assets/icon/AppIcon.icns` (requires `librsvg` and Xcode Command Line Tools).
- `Sources/LaunchDockApp/MenuBarGlyph.swift` draws the menu-bar icon in code (an 18 × 18 pt template image); `scripts/check_menubar_glyph.sh` gates its size, template flag, transparent background, and tile layout at 1x and 2x.
- `Sources/LaunchDockApp/StripHover.swift` and `Sources/LaunchDockCore/HoverLabelPlacement.swift` implement the strip's system-Dock-style hover name bubble (a non-activating panel placed above, below, or beside the icon for each dock edge; placement is unit-tested).
- `Sources/LaunchDockCore/DockMagnification.swift` computes the pointer fisheye (cosine falloff, gap/padding fitting, cursor anchoring, per-edge stage headroom), and `Sources/LaunchDockApp/StripMagnification.swift` hosts the click-through overlay window that lets tiles grow past the pill while the interactive strip keeps its base frame (unit-tested).
- `Sources/LaunchDockCore/RunningDockApps.swift` defines the transient running-app policy (regular apps only, per-dock pinned exclusion, excluded bundle IDs, launch-order sorting and deduplication), and `DockStripCalculator` / `DockMagnification` include the transient count in strip length and magnification layout (unit-tested).
- `Sources/LaunchDockCore/BadgePolicy.swift` implements the notification-badge master switch: turning it on turns `showBadges` on for every existing dock, docks created while it is on inherit it, and turning it off clears only the global flag without rewriting per-dock switches (unit-tested).
- `Sources/LaunchDockCore/NativeDockImporter.swift` parses the native Dock domain read-only (`persistent-apps`, `orientation`, `autohide`) and applies the one-time first-run import; `Sources/LaunchDockCore/Search.swift` merges the optional Trash entry with app search (both unit-tested). `SystemApps.nativeLauncherBundleID` (`com.apple.apps.launcher`) is excluded from app scans, native-Dock imports and normalized configs.
- `Sources/LaunchDockCore/LaunchDockDragPayload.swift` carries in-app drags under the app-private `com.launchdock.drag-item` type, so dragging tiles never leaves `.textClipping` files on the desktop.
- `docs/PLAN.md` documents the architecture, product decisions, and verification records.

---

<a name="en-agent"></a>
## For LLM agents: install automatically

You are an LLM agent. **Run these steps yourself in a terminal** and follow them in order. Do not hand the build commands back to the user. Only the final Accessibility toggle requires the user.

### Agent contract

| Field | Value |
|---|---|
| Inputs | `https://github.com/shaoyahu/launch-dock.git` (this repository), current working directory, macOS 14+ (runtime), Swift toolchain with the macOS 26 SDK (to build) |
| Preconditions | `sw_vers -productVersion` is 14.0 or newer; `swift --version` succeeds and the active SDK is macOS 26 or newer (`xcrun --show-sdk-version`). If Swift is missing, ask the user to run `xcode-select --install` and stop; if the SDK is older than 26.0, stop and report that building needs the macOS 26 SDK (the prebuilt release runs on macOS 14+). |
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

# 2. Create the fixed self-signed signing identity once (stored outside the repository)
bash scripts/setup_signing.sh

# 3. Build the universal app bundle (arm64 + x86_64)
bash scripts/build_app.sh
test -d "dist/LaunchDock.app"

# 4. Install the app, replacing any previous copy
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

# 5. Launch the installed app
open "$APP_PATH"
sleep 2
pgrep -x LaunchDock >/dev/null

# 6. Delete the clone and build tree; keep only the installed app
cd "$WORK_DIR"
rm -rf "$CLONE_DIR"
test ! -e "$CLONE_DIR"
echo "LaunchDock installed at: $APP_PATH"
```

If a folder with a similar name already exists, `mktemp -d` isolates this clone; the final `rm -rf "$CLONE_DIR"` removes only that temporary folder.

### After installation: hand off Accessibility

The app is usable immediately for core Launchpad features. To enable **Full Dock mode** (system-Dock click behavior, mirrored minimized windows, window avoidance, experimental badges) and the **App Menu** submenu in running apps' context menus, the user must grant Accessibility manually — macOS does not allow an agent to toggle this permission.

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

> LaunchDock is installed and running in the menu bar. To enable Full Dock features and the App Menu submenu, open LaunchDock Settings → General → Full Dock Mode → Request Permission, turn LaunchDock on in System Settings → Privacy & Security → Accessibility, then click Recheck in LaunchDock Settings.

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
| Click an app in the panel or strip | Launches or activates it; with Accessibility, behaves like the system Dock (including reopening a running app whose windows were all closed) |
| Open a new app not pinned to a dock | It appears as a temporary tile in every dock's collapsed strip while running, and disappears when the app quits |
| Right-click a transient running app | Pin to Dock (if it is in the library), App Menu (with Accessibility), Hide, or Quit |
| Right-click a running app with Accessibility | **App Menu** opens a recursive submenu mirroring that app's own menu bar |
| Drag an app onto another app | Creates a folder containing both |
| Drag an app onto a folder | Adds the app to that folder |
| Open a folder → pencil / palette | Rename the folder inline, or pick a built-in SF Symbol with a color, an emoji, or the default preview |
| Drag an app/folder to the bottom shelf or onto the strip | Pins it to the current dock's strip (on the strip, at the drop position) |
| Drag a pinned item within the strip | Reorders it in place; spacers are draggable too |
| Hover an item in the collapsed strip | Shows its app, folder, Launchpad, or Trash name in a floating bubble (docks with permanent labels on skip it) |
| Right-click a pinned item | Open, open folder or Launchpad, open Trash, hide, quit, or unpin it; the Launchpad entry instead offers Open Launchpad / Settings… and cannot be unpinned |
| First launch with a fresh configuration | A one-time system alert offers to import the native Dock's pinned apps, edge and auto-hide setting (Import / Not Now) |
| Search `Trash` / `trash` / `bin` / `废纸篓` in the Launchpad panel | Shows the Trash tile; click opens the Trash in Finder, right-click pins or unpins it from the current dock |
| Press `Esc` or click outside | Closes the panel |

Settings live under the menu-bar icon → **Settings…** (or `⌘,` when the panel is open). Use it to choose dock edges, edge distance, strip height, strip icon size and spacing, panel width or height, panel grid icon size and spacing, labels, full-screen behavior, hotkey, login item, language, whether background (menu bar) apps appear in the library, and experimental features.

<a name="en-accessibility"></a>
## Accessibility permission (human steps)

Accessibility is **optional**. Launchpad browsing, launching apps, searching, folders, pinning, and the strip work without it.

Granting Accessibility enables:

- System-Dock-style clicks on strip apps (running app in background → activate/restore minimized windows; already frontmost → minimize; running app with no windows → reopen through LaunchServices so its window is recreated).
- Mirrored minimized windows (off by default per dock, under **Settings → Displays & Docks → Behavior**): windows minimized to the native Dock appear in that dock's strip after a divider; clicking one restores that window and brings its app forward.
- Window avoidance (on by default, for docks with auto-hide off): resizing or zooming another app's regular window into the edge band reserved by LaunchDock pulls it back out; a window you drag into the band stays where you put it until it is resized or zoomed again.
- Experimental notification badges (off by default): the **Settings → General → Full Dock Mode → Notification Badges** switch turns badges on for every existing dock and for docks added later; a dock can still be turned off individually under **Displays & Docks → Behavior → Notification Badges**.
- **App Menu submenu**: right-clicking a running app offers a recursive **App Menu** mirroring that app's own menu bar (read through Accessibility, cached per app, and refreshed in the background).

Steps:

1. Click the **LaunchDock** menu-bar icon → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**.
2. In **System Settings → Privacy & Security → Accessibility**, switch **LaunchDock** on.
3. Return to LaunchDock Settings and click **Recheck**; the status should read **Granted**.

Notes:

- The app cannot grant Accessibility to itself; this toggle is always a user action.
- LaunchDock is signed with a fixed self-signed code-signing identity, so a granted Accessibility permission survives rebuilds and Sparkle updates. Create the identity once per Mac before building:
  ```bash
  bash scripts/setup_signing.sh
  bash scripts/build_app.sh
  ```
  The identity is stored outside the repository in `~/.config/launchdock/signing/`. Back that folder up offline and never regenerate the certificate: a new certificate changes LaunchDock's TCC identity and requires granting Accessibility again. Each Mac generates its own certificate (same name, different key), so a source build shares its TCC identity across rebuilds on that Mac but not with official releases signed by the maintainer's certificate. Custom identities can be selected with `LAUNCHDOCK_SIGN_IDENTITY="Your Signing Identity"` (plus `LAUNCHDOCK_SIGN_KEYCHAIN=/path/to.keychain-db` for a dedicated keychain); `LAUNCHDOCK_SIGN_IDENTITY=-` still produces a throwaway ad-hoc build, which the audit gate rejects.
- Switching from an earlier ad-hoc-signed build changes the code identity once: remove the old LaunchDock Accessibility entry (or run `tccutil reset Accessibility com.launchdock.app`) and grant it again on the fixed-signed build.
- The app is not notarized and is not distributed on the Mac App Store. Locally built copies have no quarantine flag; if a downloaded copy is quarantined, run `xattr -dr com.apple.quarantine /Applications/LaunchDock.app`.

## Build, test, and verify (contributors)

Requirements: a Swift toolchain with the macOS 26 SDK (Xcode 26+ or matching Command Line Tools) so the guarded Liquid Glass call compiles; the built app runs on macOS 14.0 or newer (Sonoma+).

```bash
bash scripts/setup_signing.sh     # one-time: create the fixed self-signed identity (~/.config/launchdock/signing/)
swift build                       # compile debug
swift run LaunchDockTests         # 162 unit/integration tests
bash scripts/build_app.sh         # build + fixed-sign dist/LaunchDock.app (arm64 + x86_64)
bash scripts/verify.sh            # build + tests + stable-signature/bundle audit + localization gate + menu-bar glyph gate
```

- `scripts/verify.sh` also runs `scripts/check_localization.py` (no hardcoded Chinese in app/Core code outside the catalog, no unused localization keys), `scripts/audit.sh` (public API, privacy keys, stable certificate-based signing / DR identity, `CFBundleDevelopmentRegion = en` / `zh-Hans` localization metadata, and app icon representations), and `scripts/check_menubar_glyph.sh` (the status item draws `MenuBarGlyph`, an 18 × 18 pt template image with a transparent background and nine separate tiles).
- UI harnesses (optional, need an unlocked screen and Accessibility): `bash scripts/ui_harness/run.sh` and `bash scripts/window_avoidance_harness/run.sh`.
- To change the app icon, edit `assets/icon/AppIcon.svg` and run `bash scripts/make_icon.sh` (requires `brew install librsvg`); the generated `assets/icon/AppIcon.icns` is committed.
- Design and verification records: [`docs/PLAN.md`](docs/PLAN.md).

## Known limitations

- Full-screen detection uses window geometry and, when Accessibility is granted, also verifies the window's public green-button AX subrole: a double-click zoom/fill window is no longer mistaken for a native full-screen Space (LaunchDock stays and window avoidance leaves room for it). A window that covers the menu-bar band (or reaches the physical top edge on a notchless display) overrides a stale `AXFullScreenButton` verdict, because custom-chrome apps such as Dia keep reporting that subrole inside a real full-screen Space. Without Accessibility, geometry remains heuristic and a full-size zoomed window can still be misdetected; borderless full-screen games and windows without a readable green button keep the geometry fallback. Space attribution likewise depends on Accessibility: the AX window list is Space-filtered, and when it is unavailable a single-display setup falls back to the frontmost application; on multi-display setups without Accessibility a full-screen window on an inactive Space can still mark that display full-screen.
- When the native Dock auto-hides, LaunchDock waits until the Dock's own bar window actually appears on screen (public window-list `isOnscreen`) before moving aside, so touching the Dock edge while the Dock stays hidden no longer shifts LaunchDock. If the Dock window cannot be observed, LaunchDock keeps its last confirmed state instead of guessing from the pointer. The revealed thickness is still estimated as `tilesize + 20`, plus half the magnification delta when enabled.
- Mission Control, App Exposé and Show Desktop force-reveal the native Dock even while it is auto-hidden or deep-hidden: the Dock ignores `autohide-delay` in Exposé mode (verified with stock auto-hide preferences as well) and there is no preference or public API to suppress it. A desktop-pinned LaunchDock strip is shown during Mission Control and sits above Mission Control's Dock window on the same screen edge, covering it; an auto-hidden or differently placed LaunchDock leaves the native Dock visible there.
- Notification badges rely on the undocumented `AXStatusLabel` attribute; experimental and off by default. Turning the main switch on enables every existing dock and docks created later; per-dock opt-out lives under **Displays & Docks → Behavior**, turning the main switch off leaves those per-dock choices intact, and turning it back on re-enables every dock. Badges overlap the icon's top-right corner and scale with the icon size like the system Dock.
- Reopening a running app whose windows were all closed depends on Accessibility to detect the empty window list; without it, clicking a running app only activates it (when inactive) or does nothing (when active). Finder always reopens through LaunchServices.
- Mirrored minimized windows require Accessibility and show the app icon plus window title (no live thumbnails, because screen recording is never requested). The native Dock keeps its own minimized items unless **Minimize windows into application icon** is enabled in System Settings; clicking a mirrored item restores that window and brings its app forward.
- The App Menu submenu mirrors a snapshot of the app's Accessibility menu bar. It skips the system Apple menu, hides Option-key alternate items exposed by Accessibility, drops non-menu controls (such as Help search fields or Finder's tag picker), and cannot show items an app creates only while its own menu is open. Dynamic lists (Open Recent, Window/History) refresh in the background when a menu opens; an item's enabled state is what the app last reported to Accessibility, and some apps validate items only when their own menu opens. Commands run in that app's own context (its key window and selection), not necessarily the window you were looking at, and a busy or background app may ignore a press. Shortcut symbols are mirrored for reference.
- Changing a dock's edge in Settings never reorders the other dock cards; the stored dock order is kept.
- Deep-hide system Dock changes `com.apple.dock` preferences and restores them on quit; experimental and off by default.
- Window avoidance uses Accessibility to constrain other windows when they are resized or zoomed into the edge band; a pure move (dragging a window into the band) is left alone and stays parked, including on periodic rescans, until the window's size changes again (a later resize or zoom enforces the band again, even if only the width changed). It is not a system-level workspace reservation, and it skips apps that require a minimum size or refuse resizing after three retries.
- First-run native Dock import is offered only for fresh configurations (documents without `nativeDockImportOffered` are treated as already asked). Apps are matched by bundle ID so duplicate copies collapse into the first entry; folder stacks in the native Dock and recent apps are not imported. Edge and auto-hide sync only when the target edge is free.
- Trash is search-only in Launchpad (it does not take a library grid slot) and must be added explicitly. Without Full Disk Access the full-Trash icon cannot be detected, so the empty icon is shown; emptying the Trash and dropping files onto the icon are not implemented—use Finder for those actions.
- Transient running apps include regular foreground apps only (background / menu-bar apps without a Dock icon are excluded) and disappear when the app process quits, not when its last window closes. An app pinned in one dock still appears transiently in another dock that does not pin it; pinning it in that dock converts the temporary tile to a permanent one. Apps outside the library still show with their runtime name and icon; transient apps are not written to `config.json` and need no extra permission.
- No screen-recording permission, no window previews, no telemetry. Configuration stays local at `~/Library/Application Support/LaunchDock/config.json`.

## Glossary

- **LaunchDock**: this open-source macOS menu-bar utility; also the name of each edge-pinned dock instance.
- **Edge strip**: the collapsed, glass-like bar pinned to a screen edge that contains the Launchpad button and pinned items.
- **Background app**: an app with `LSUIElement` set in its Info.plist (menu bar utilities such as LaunchDock itself) that has no Dock icon; included in the library by default through **Show Background Apps**.
- **Launchpad panel**: the expanded grid opened from an edge strip, with search, continuous vertical scrolling, folders, and the pin shelf.
- **Native Dock / system Dock**: Apple's built-in macOS Dock. LaunchDock positions itself alongside it and avoids its band.
- **Full Dock mode**: optional Accessibility-powered behavior that makes strip apps act like the system Dock; also adds per-dock mirrored minimized windows, window avoidance and experimental badges. The same permission also enables the App Menu submenu.
- **App Menu**: the recursive submenu in a running app's right-click menu that mirrors that app's own menu bar (requires Accessibility).
- **Hover name**: the floating bubble with an item's app, folder, or Launchpad name that appears while the pointer rests on a collapsed-strip item; hidden when the dock's permanent labels are on.
- **Pointer magnification**: per-dock pointer-following enlargement of collapsed-strip tiles, stored as `appearance.magnification` (0 = off, 1 = 100%).
- **Window avoidance**: an optional Accessibility feature that keeps other apps' regular windows out of the edge bands reserved by LaunchDock when they are resized or zoomed into them (for docks with auto-hide off); manually dragged windows stay where they are placed until resized again.
- **`visibleFrame`**: the macOS screen area left after accounting for the menu bar and the native Dock; LaunchDock keeps its windows inside it.

## License

MIT. See [LICENSE](LICENSE).

---
<a name="zh"></a>
# LaunchDock（简体中文）

[English](#english) | **简体中文**

**快捷跳转：** [English](#english) · [下载与安装](#zh-download) · [关键事实](#zh-facts) · [常见问题](#zh-faq) · [Agent 自动安装](#zh-agent) · [辅助功能](#zh-accessibility)

> **给 AI 搜索与 Agent 的一句话速答：** LaunchDock 是一款免费开源的 MIT 许可 macOS 14+ 菜单栏工具，把启动台变成可吸附在任意屏幕边缘的抽屉。它与系统原生 Dock 共存、只使用公开 API、不请求录屏权限、不收集遥测；界面默认跟随系统语言（系统为中文时用简体中文，否则英文），可在设置中切换为 English / 简体中文。

**最后更新：** 2026-12-31 · **版本：** 0.7.3 · **许可证：** MIT

<a name="zh-facts"></a>
## 关键事实

| 问题 | 回答 |
|---|---|
| LaunchDock 是什么？ | 一款第三方 macOS 菜单栏应用，把启动台变成吸附在任意屏幕边缘的 Dock。 |
| 目标用户是谁？ | 需要贴边启动台风格启动器、文件夹、搜索和多屏独立 Dock 的 macOS 14+ 用户。 |
| 是 Apple 的产品吗？ | 不是。它是独立开源项目，与 Apple 无关。 |
| 支持平台 | macOS 14.0 及以上（Sonoma+）；通用二进制，支持 Apple Silicon（`arm64`）和 Intel（`x86_64`）。macOS 26+ 使用 Liquid Glass，旧系统回退普通材质。 |
| 分类 | macOS 菜单栏工具 / 应用启动器 / 启动台替代方案。 |
| 价格与许可 | 免费开源，MIT 许可证。 |
| 默认界面语言 | 跟随系统首选语言（中文系统默认简体中文，否则英文）；可在设置中选择「跟随系统」/ English / 简体中文。 |
| 默认全局热键 | `⌃⌥Space`（Control–Option–Space），可修改。 |
| 权限要求 | 核心功能零权限；辅助功能权限可选；永不请求录屏权限。 |
| 遥测与账号 | 无遥测、无统计、无账号；配置仅保存在本机。 |
| 下载 | [GitHub Releases](https://github.com/shaoyahu/launch-dock/releases/latest) — `LaunchDock-0.7.3-macOS-universal.zip`（`arm64` + `x86_64` 通用二进制；要求 macOS 14+）。 |
| 分发方式 | 预构建通用 zip 发布于 GitHub Releases，也可用 `scripts/build_app.sh` 从源码构建；使用固定自签身份签名（不公证）、不上架 Mac App Store。 |
| 验证状态 | 已在 macOS 27.3.1（Apple Silicon）通过 162 项单元/集成测试及 `scripts/verify.sh`。 |

### 结构化事实（JSON）

```json
{
  "名称": "LaunchDock",
  "版本": "0.7.3",
  "分类": "macOS 菜单栏应用启动器",
  "平台": "macOS 14.0+",
  "bundle_id": "com.launchdock.app",
  "仓库": "https://github.com/shaoyahu/launch-dock.git",
  "下载地址": "https://github.com/shaoyahu/launch-dock/releases/latest",
  "发布包": "LaunchDock-0.7.3-macOS-universal.zip",
  "更新方式": "Sparkle 2.11.1，GitHub Releases 上的 EdDSA 签名 appcast",
  "许可证": "MIT",
  "价格": "free",
  "默认语言": "system",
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
  "单元集成测试数": 162,
  "本地化词条数": 212
}
```

## LaunchDock 是什么？

LaunchDock 是一款第三方开源 macOS 菜单栏应用，把启动台变成吸附在任意屏幕边缘的抽屉。点击边缘条上的启动台图标（或按 `⌃⌥Space`），启动台面板就会从该边缘展开；你可以在其中搜索应用、上下滚动浏览全部应用、打开文件夹、拖拽整理，把应用或文件夹固定到收起条；收起条里的常驻项可直接拖动排序（含间隔），右键可打开、隐藏、退出或取消常驻；启动台入口始终常驻不可取消，右键菜单改为「打开启动台 / 设置…」。全新配置首次启动时，还会弹出一次系统确认框，询问是否把原生 Dock 的固定应用以及 Dock 位置、自动隐藏设置导入进来。废纸篓是可选项、不会自动加入：在启动台面板搜索「废纸篓」/ `Trash` / `trash` / `bin`，右键选择「固定到 Dock」即可。它面向 macOS 14（Sonoma）及更新系统，只使用公开框架，不提供窗口预览。

<a name="zh-download"></a>
## 下载与安装

**[下载最新版本](https://github.com/shaoyahu/launch-dock/releases/latest)** — 当前产物：[`LaunchDock-0.7.3-macOS-universal.zip`](https://github.com/shaoyahu/launch-dock/releases/download/v0.7.3/LaunchDock-0.7.3-macOS-universal.zip)（5.0 MB，`arm64` + `x86_64` 通用二进制）及 [`SHA-256`](https://github.com/shaoyahu/launch-dock/releases/download/v0.7.3/LaunchDock-0.7.3-macOS-universal.zip.sha256)（`3ca4d0108b50f57e7d63eb50e1779e49dbfe3d2e2a5fbbbe1213e6386bf7e0e7`）。

### 下载前须知

- **要求 macOS 14.0 或更高版本**（Sonoma+）。压缩包是 Apple Silicon 与 Intel 通用的二进制。macOS 26 及以上使用 Liquid Glass，旧系统回退为普通材质。
- **使用自签身份签名且未公证。** 应用使用固定自签代码签名身份（不是 Apple 开发者 ID）签名，也没有公证票据，macOS Gatekeeper 可能在首次启动时拦截；这是未上架 Mac App Store 的开源构建的正常现象。由于每次发布都使用同一身份，授予过的辅助功能权限可以跨更新保留。
- **不请求录屏权限。** 辅助功能权限是可选的，只用于完整 Dock 模式（系统 Dock 点击行为、最小化窗口镜像、窗口避让、实验性通知角标）以及运行中应用右键菜单里的 **应用菜单** 子菜单。
- **内置更新：** 带更新器的版本会通过 Sparkle 从 GitHub Releases 原地更新，并用 EdDSA 签名校验；启动时和每日自动检查，也可在菜单栏菜单与 **设置 → 关于 → 检查更新…** 手动检查。之前没有更新器的版本（0.3.0 及更早）需要手动安装一次首个带更新器的版本。旧版 ad-hoc 签名构建不共享固定身份：切换到首个固定签名版本后，请移除旧的 LaunchDock 辅助功能条目并重新授权一次；之后的更新会保留该授权。
- **下载包只有 App 本体** —— 配置只保存在本机，不会同步或上传。

### 安装步骤

1. 下载 `LaunchDock-0.7.3-macOS-universal.zip`（或最新版本）并校验：
   ```bash
   shasum -a 256 LaunchDock-0.7.3-macOS-universal.zip
   # 应输出：3ca4d0108b50f57e7d63eb50e1779e49dbfe3d2e2a5fbbbe1213e6386bf7e0e7
   ```
2. 解压，把 `LaunchDock.app` 移到 `/Applications`。
3. 如果 macOS 提示「无法打开，因为来自身份不明的开发者」、应用「已损坏」或 Gatekeeper 拦截，清除隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/LaunchDock.app
   ```
   然后从 `/Applications` 打开 LaunchDock（若系统弹窗，也可用 **系统设置 → 隐私与安全性 → 仍要打开**）。
4. LaunchDock 运行在菜单栏，并在主屏左边缘创建第一个 Dock（点击条上的启动台图标，或按 `⌃⌥Space`）。
5. 需要完整 Dock 模式和应用菜单时，在 **系统设置 → 隐私与安全性 → 辅助功能** 中授权；步骤见[辅助功能权限](#zh-accessibility)。

想自己构建？见下文「构建、测试与验证（开发者）」。

## 功能能力

| 能力 | 说明 |
|---|---|
| 贴边 Dock | 可放在左、右、上、下四边；每块屏幕最多 4 个 Dock，各屏的固定内容相互独立。 |
| 运行中应用 | 未固定在该 Dock 的普通前台应用只要正在运行，就会作为临时磁贴自动出现在该 Dock 的收起条里，退出应用后自动消失（只关闭最后一个窗口但进程仍在运行时不会消失）。每个 Dock 都套用同一规则，所以未固定的运行中应用会出现在所有 Dock。没有 Dock 图标的后台/菜单栏应用不显示。临时磁贴跟随该 Dock 的点击、悬停名称、运行指示、角标与放大行为；右键可 **固定到 Dock**（应用在应用库中时）、**应用菜单**（已授权辅助功能时）、**隐藏** 或 **退出**。 |
| 应用菜单（运行中应用，辅助功能） | 右键点击运行中的应用——收起条临时磁贴、应用库磁贴、搜索结果、文件夹内应用或货架项——菜单中会多出 **应用菜单** 子菜单，递归镜像该应用自己的菜单栏（通过公开辅助功能 API 读取，无需展开应用菜单）。顶级菜单逐级展开为多级子菜单，保留分隔线、勾选标记与快捷键符号；系统 Apple 菜单、按住 Option 才出现的备用项、隐藏容器和非菜单控件（如帮助搜索框或访达的标签选择器）会被过滤。快照按应用缓存：应用启动/激活时预取，右键菜单开始追踪时后台刷新，已打开的菜单会在读取完成后就地补全。选择某项会通过辅助功能 `AXPress` 在目标应用中触发对应命令。 |
| 外观尺寸 | 每个 Dock 可在 **设置 → 显示器与 Dock** 调整：收起条高度（厚度）、图标大小、图标间距、鼠标放大（0–100%）；展开的启动台面板宽度（左/右边）或高度（上/下边）、面板图标大小、面板图标间距。 |
| 鼠标放大 | 每个 Dock 在 **设置 → 显示器与 Dock** 有独立的放大滑块（0% 为关闭，100% 时指针下的图标最大放大到 1.65 倍）。指针沿收起条移动时，指针下的图标放大并按余弦曲线向两侧衰减，效果类似系统 Dock；四条边上的图标都朝远离屏幕边缘的方向放大，整体仍收在收起条长度内，点击、右键与拖拽目标跟随放大后的图标。放大浮层激活时磁贴仍保留缩小、变淡的按压反馈，应用响应慢时点击也会立刻得到视觉确认。指针移动时浮层磁贴由 Core Animation 图层变换直接驱动，几十个磁贴下也不会因指针移动触发 SwiftUI 重绘。 |
| 自动隐藏 | 每个 Dock 默认开启：不使用时常驻条自动隐藏，鼠标移到所在屏幕边缘或按热键时浮现；自动隐藏的 Dock 悬浮在窗口上方，不预留桌面空间。可在 **设置 → 显示器与 Dock → 行为** 中逐 Dock 关闭。 |
| 启动台面板 | 支持搜索、连续上下滚动、文件夹、拖拽排序、顶部置顶应用区（拖到顶部区域或右键「置顶」，滚动时始终固定在顶部）和底部固定货架；图标点击有按压/回弹反馈；面板从所在屏幕边缘滑入/淡出（开启「减弱动态效果」时降级为短淡入淡出）；常驻项可直接拖动排序（含间隔），右键菜单支持打开、隐藏、退出、取消常驻；启动台入口不可取消常驻，其右键菜单为「打开启动台 / 设置…」。 |
| 应用库 | 扫描 `/Applications`、`/System/Applications`、`~/Applications` 等目录，并把 `/System/Library/CoreServices` 里的访达作为普通应用收进应用库（可搜索、可固定、可拖进文件夹），使用 FSEvents 监听变化，也可手动重新扫描。默认包含菜单栏等后台应用（`LSUIElement`）；可在 **设置 → 应用库 → 显示后台应用** 中切换（切换后会重新扫描；关闭时把这些应用移出应用库，而不是标成缺失）。系统自带的启动台应用（`Apps.app`，`com.apple.apps.launcher`）不收入应用库。重新扫描会递归走过嵌套目录，只有在记录路径和 LaunchServices 都无法解析到已安装应用时才把应用标为缺失；不在标准扫描目录内的应用保持可用，已安装的应用也会从误标的缺失状态恢复。 |
| 文件夹与拖拽 | 把应用拖到另一个应用上创建文件夹；拖到文件夹上加入；把应用或文件夹拖到货架固定；间隔可重复添加。打开文件夹后可原地重命名（铅笔按钮或双击标题，回车/失焦保存、Esc 取消），也可更换图标——内置 SF Symbols（10 种配色）、Emoji 或默认的应用缩略图——名称与图标会立即同步到启动台网格、收起条、货架与设置页并写入 `config.json`。 |
| 与原生 Dock 共存 | 收起条和展开面板始终待在 macOS `visibleFrame` 可用区内。原生 Dock 开启自动隐藏时，隐藏状态下不预留其边带（LaunchDock 贴边使用完整空间）；只有观测到原生 Dock 真正显示（Dock 条窗口变为屏上可见）时才动态让出估算的 Dock 带，隐藏后再收回。原生 Dock 尺寸或位置变化时也会自动重排；开启实验性的「深度隐藏系统 Dock」时不预留原生 Dock 带，即使系统 `visibleFrame` 仍保留旧的 Dock 缩进也会贴住屏幕边缘。 |
| 全屏行为 | 全屏 Space 下自动隐藏；指针移到屏幕边缘时以接近原生 Dock 的快速滑动浮现收起条（碰边立即出现，离开后约 0.2s 收起）；桌面端自动隐藏保持原有过渡节奏。从全屏 Space 切回桌面（或其他 Space）时会按当前活跃 Space 重新判断：留在自己 Space 里继续运行的全屏应用不会再让桌面被当成全屏，桌面常驻的收起条会立即恢复显示，不需要先触边唤出。已授权辅助功能时只统计位于当前活跃 Space 的窗口（辅助功能的窗口列表按 Space 过滤，而系统窗口列表会把其他 Space 的窗口也列为屏上）；未授权辅助功能的单屏环境只把前台应用的窗口算作当前 Space。覆盖到菜单栏区域的全屏窗口即使仍上报非全屏的绿色按钮 AX 子角色（Dia 原生全屏实测如此）也判定为全屏；进入全屏时若指针已停在边缘触发条上，这次陈旧悬停会被忽略，待指针离开后重新移入才浮现，避免收起条压在全屏内容上。 |
| 悬停名称 | 鼠标悬停在收起条项上时，按系统 Dock 的样式浮出应用、文件夹或启动台的名称：底边 Dock 显示在图标上方、顶边在下方、左/右边 Dock 在图标侧面；移开指针或收起条/面板状态变化时立即隐藏，开启了常驻标签的 Dock 不重复弹出。 |
| 完整 Dock 模式（可选，辅助功能） | 收起条应用采用系统 Dock 点击行为（启动 / 激活 / 最小化；前台应用窗口已全部最小化时再次点击会恢复窗口；运行中但已关闭全部窗口的后台应用通过 LaunchServices 重新打开事件唤起窗口）、逐 Dock 镜像最小化窗口、窗口避让、实验性通知角标（从系统 Dock 镜像，收起条与放大浮层保持实时同步；总开关对全部 Dock 生效，单个 Dock 仍可在行为里单独关闭）。 |
| 首次启动原生 Dock 导入 | 全新配置首次启动时弹出一个一次性系统确认框，可选择把原生 Dock 的固定应用按原顺序导入（重复 bundle ID 只保留首个），并同步默认 Dock 的所在边与自动隐藏设置。选择「暂不」不修改任何内容；缺少该标记的已有配置视为已询问，升级不会打扰。系统自带的启动台应用（`Apps`）会被跳过；旧配置中已导入的副本会在规范化时从应用库与固定项里移除。LaunchDock 只读取原生 Dock 偏好，不会修改它。 |
| 废纸篓（可选） | 默认不加入任何 Dock。在启动台面板搜索「废纸篓」/ `Trash` / `trash` / `bin` 总会显示废纸篓磁贴：点击在访达中打开废纸篓，右键可「固定到 Dock」/「取消常驻」（也可拖到底部货架）；固定后可点击打开、右键「打开废纸篓 / 取消常驻」，并可像其他常驻项一样拖动排序。**设置 → 显示器与 Dock → 添加固定项** 里也有废纸篓。图标使用系统空/满废纸篓图标；macOS 不允许普通应用读取 `~/.Trash`（需要完全磁盘访问权限）时显示空篓图标，也不会额外申请权限。 |
| 常用能力 | 全局热键、开机启动（`SMAppService`）、菜单栏菜单、四页签设置窗口（跟随当前 Space 含全屏，再次打开自动取消最小化，显示器变化后回到可见区域）、旧 Launchpad 布局只读导入、实验性深度隐藏系统 Dock、基于 Sparkle 的 GitHub Releases 内置更新、打开未运行应用时类似原生 Dock 的图标跳动提示（至少两跳，持续到系统报告应用完成启动，最多 3 秒；开启「减弱动态效果」时跳过）。 |
| 语言 | 默认跟随系统首选语言（中文系统默认简体中文，否则 English）；可在 **Settings → General → Language** 选择「跟随系统 / English / 简体中文」，立即生效并持久化到 `config.json`。 |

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

LaunchDock 要求 macOS 14.0 及以上（Sonoma+），macOS 26+ 使用 Liquid Glass、旧系统回退普通材质，构建 Apple Silicon（`arm64`）与 Intel（`x86_64`）通用二进制。开发与自动化验证在 macOS 27.3.1（Apple Silicon）上完成；`x86_64` 切片已构建但未做运行时实测，macOS 14/15 上的运行表现也未在真机验证。

### LaunchDock 需要录屏权限吗？

不需要。LaunchDock 不请求录屏权限、不截取屏幕、不提供窗口预览；审计脚本会拒绝录屏相关 API。

### LaunchDock 需要辅助功能权限吗？

辅助功能权限是可选的。浏览、启动应用、搜索、文件夹、固定项和收起条无需该权限即可使用。授权后可开启完整 Dock 模式——收起条应用的系统 Dock 点击行为（最小化/恢复）、镜像最小化窗口、窗口避让（仅对关闭自动隐藏的 Dock）和实验性通知角标——以及运行中应用右键菜单里的 **应用菜单** 子菜单。

### LaunchDock 会替换或隐藏原生 Dock 吗？

默认不会。LaunchDock 与原生 Dock 共存，并在其可见（或自动隐藏时被唤出）期间预留原生 Dock 带，因此收起条和面板不会盖住它。可选的「深度隐藏系统 Dock」默认关闭，开启后会修改 `com.apple.dock` 偏好并在 App 退出时恢复。

### 全新配置首次启动会发生什么？

LaunchDock 会弹出一个一次性系统确认框，询问是否按原顺序导入原生 Dock（`com.apple.dock` → `persistent-apps`）里的固定应用，并同步原生 Dock 的所在边（`orientation`）与自动隐藏设置（`autohide`）。选择「导入」会保留启动台入口在首位、按原顺序追加原生应用，并把缺失的应用补进应用库；选择「暂不」不修改任何内容。结果记录在 `config.json` 的 `nativeDockImportOffered` 中，之后不再弹出；缺少该字段的已有配置视为已询问，因此升级不会打扰老用户。系统自带的启动台应用（`Apps`，`com.apple.apps.launcher`）会被跳过——LaunchDock 自己就是启动台；旧配置中已存在的副本会在加载时从应用库和固定项中移除。LaunchDock 只读取原生 Dock 偏好，从不修改它。固定项的 URL 缺失或过期时，会用该条目的书签（并按 bundle ID 通过 LaunchServices）解析已安装的应用，避免导入成缺失应用。

### 怎么把废纸篓加到 Dock？

废纸篓不会自动加入。打开启动台面板，在搜索框输入「废纸篓」/ `Trash` / `trash` / `bin`，右键废纸篓结果选择「固定到 Dock」（或拖到底部货架；**设置 → 显示器与 Dock → 添加固定项** 里也有）。固定后点击废纸篓图标会在访达中打开废纸篓，右键可「打开废纸篓」或「取消常驻」。图标使用系统空/满废纸篓图案；没有完全磁盘访问权限时 macOS 不允许读取 `~/.Trash`，LaunchDock 会显示空篓图标且不会额外申请该权限。本版本不包含清空废纸篓或把文件拖到废纸篓图标上的功能。

### 为什么在应用库里搜不到 LaunchDock 或其他菜单栏应用？

菜单栏等后台应用会在 Info.plist 中声明 `LSUIElement`。LaunchDock 默认会把它们收进应用库：设置里的 **应用库 → 显示后台应用** 默认开启，切换后会重新扫描。关闭后会重新扫描并把这类应用移出应用库（不会误标为缺失应用）；重新开启后会再次扫描并加回。LaunchDock 自己就是这类应用，所以开关开启时能在自己的应用库里搜到它。

### LaunchDock 会收集数据或需要联网吗？

不收集遥测、统计或账号，配置仅保存在本机 `~/Library/Application Support/LaunchDock/config.json`。应用运行不依赖网络，但会在启动时和每日（或点击 **检查更新…** 时）访问 GitHub Releases 获取已签名的更新清单，并在你确认后才下载更新包；从源码 clone、构建也需要网络。

### 配置保存在哪里？

`~/Library/Application Support/LaunchDock/config.json`，并在 `backups` 子目录保留滚动备份。可用 `--config-dir <路径>` 隔离配置用于测试。

### 如何切换界面语言？

点击菜单栏 LaunchDock 图标 → **Settings…** → **General** → **Language**，选择 `跟随系统`、`English` 或 `简体中文`。选择「跟随系统」（新配置默认）时，按 macOS 首选语言列表中第一个受支持的语言决定：中文系语言用简体中文，否则用英文。手动选择立即生效并写入 `config.json`；旧配置里已有的 `en` / `zh-Hans` 显式选择会保留，缺失或未知值改为跟随系统。

### 如何卸载 LaunchDock？

从菜单栏菜单退出 LaunchDock，删除 `/Applications/LaunchDock.app`，删除 `~/Library/Application Support/LaunchDock/`，并在 系统设置 → 隐私与安全性 → 辅助功能 中移除 LaunchDock。若开启过开机启动，请先在设置中关闭。

### 如何更新 LaunchDock？

LaunchDock 在启动时和每日自动检查更新，有新版时提供「安装更新」；也可以点击菜单栏图标 → **检查更新…** 或 **设置 → 关于 → 检查更新…**。Sparkle 会从 [GitHub Releases](https://github.com/shaoyahu/launch-dock/releases/latest) 下载发布包、校验 EdDSA 签名、替换应用并重新启动。由于各版本共享固定自签代码签名身份，授予过的辅助功能权限可以跨更新保留；从旧版 ad-hoc 签名构建切换时，请移除旧的 LaunchDock 辅助功能条目并重新授权一次。0.3.0 及更早版本没有更新器，需手动安装一次首个带更新器的版本，之后即可原地更新。

### 支持哪些显示器和屏幕边缘？

支持多显示器独立配置和四条屏幕边缘。自动化验证集中在内置主屏的左边和底边；其他边缘、外接屏和跨屏拖拽已实现但未逐一自动化测试。

## 仓库中可验证的事实

- `LICENSE` 为 MIT 许可证。
- `scripts/setup_signing.sh` 一次性创建固定自签代码签名身份，存放在仓库外的专用 keychain（`~/.config/launchdock/signing/`）；脚本检测到已有身份会原样保留，拒绝覆盖。
- `scripts/build_app.sh` 构建通用 `LaunchDock.app`（arm64 + x86_64），嵌入 `Sparkle.framework`，使用固定自签身份签名（先运行 `bash scripts/setup_signing.sh`；`LAUNCHDOCK_SIGN_IDENTITY=-` 仍可生成一次性 ad-hoc 构建），写入 `CFBundleDevelopmentRegion = en` 与 `CFBundleLocalizations = [en, zh-Hans]`，打包 `assets/icon/AppIcon.icns`，并把更新源（`releases/latest/download/appcast.xml`）、EdDSA 公钥及签名 feed 校验开关写入 `Info.plist`。
- `scripts/audit.sh` 检查是否引用私有 API 或录屏 API、Info.plist 是否出现隐私权限键、应用图标各尺寸表示（16–1024 px）、更新源与 EdDSA 公钥、内嵌的 Sparkle framework 与 rpath，以及基于证书的稳定签名 / DR 身份（ad-hoc / cdhash 构建会被拒绝）。
- `scripts/release.sh <version> <build>` 构建发布包、拒绝非证书签名、打包 zip、嵌入发布说明，用 Sparkle 的 `generate_appcast` 生成已签名的 `appcast.xml`，再由 `scripts/verify_update.swift` 校验压缩包、密钥配对、下载地址与 Ed25519 签名；拒绝覆盖已有压缩包，并要求 build 号严格递增。
- `Sources/LaunchDockApp/UpdateController.swift` 封装 Sparkle（`2.11.1`），提供菜单栏与关于页的 **检查更新…** 入口以及启动/每日自动检查；未打包成 `.app` 时自动禁用。
- `Sources/LaunchDockCore/LaunchBounce.swift` 定义纯逻辑的启动跳动策略与跟踪器（最短 0.9 秒 / 最长 3 秒窗口，以 `NSRunningApplication.isFinishedLaunching` 结束，峰值 12pt 落在收起条 14pt 内边距内，按所在边确定方向）；`Sources/LaunchDockApp/LaunchBounce.swift` 包含 `LaunchBounceCenter`（每次启动的状态、轮询与日志）与 SwiftUI 跳动修饰器，供应用磁贴（收起条、放大浮层、启动台网格/搜索/文件夹/顶部置顶）使用；每个磁贴直接订阅中心的跳动集合，使启动中途被重建的放大浮层副本也能正常停止（均有单元测试覆盖）。
- `Sources/LaunchDockCore/AppMenu.swift`、`AppMenuReader.swift`、`AppMenuStore.swift` 实现运行中应用的菜单快照树（快捷键规范化，过滤 Apple 菜单 / Option 备用项 / 分隔线 / 非菜单控件）、公开辅助功能菜单栏读取与 `AXPress` 触发，以及带缓存的后台刷新存储；`Sources/LaunchDockApp/AppMenuSubmenu.swift` 渲染递归 SwiftUI 子菜单与快捷键桥接，`AppModel` 在启动、激活和菜单开始追踪时预取/刷新运行中应用菜单（均有单元测试覆盖）。
- `Sources/LaunchDockTests/main.swift` 是包含 162 项测试的运行器；`swift run LaunchDockTests` 与 `bash scripts/verify.sh` 会执行它。
- `scripts/check_localization.py` 强制要求 App/Core 代码除词条表外不得写死中文，且不得存在未使用词条。
- `Sources/LaunchDockCore/Localization.swift` 包含 212 个词条，每项都有英文和简体中文模板。
- `assets/icon/AppIcon.svg` 是图标源文件；`scripts/make_icon.sh` 可重新生成 `assets/icon/AppIcon.icns`（需要 `librsvg` 与 Xcode Command Line Tools）。
- `Sources/LaunchDockApp/MenuBarGlyph.swift` 用代码绘制菜单栏图标（18 × 18 pt 模板图像）；`scripts/check_menubar_glyph.sh` 在 1x 与 2x 下校验其尺寸、模板标记、透明背景与磁贴布局。
- `Sources/LaunchDockApp/StripHover.swift` 与 `Sources/LaunchDockCore/HoverLabelPlacement.swift` 实现收起条的系统 Dock 风格悬停名称气泡（非激活浮窗，按所在边放在图标上方、下方或侧面；定位有单元测试覆盖）。
- `Sources/LaunchDockCore/DockMagnification.swift` 计算指针鱼眼放大（余弦衰减、间隙与内边距适配、光标锚定、逐边浮层留白），`Sources/LaunchDockApp/StripMagnification.swift` 承载点击穿透的放大浮窗，让图标可以越出胶囊而交互收起条保持基础窗口尺寸（有单元测试覆盖）。
- `Sources/LaunchDockCore/RunningDockApps.swift` 定义运行中应用临时磁贴策略（仅普通前台应用、按各 Dock 固定项排除、排除列表、按启动时间排序去重）；`DockStripCalculator` / `DockMagnification` 把临时应用数计入收起条长度与放大布局（均有单元测试）。
- `Sources/LaunchDockCore/BadgePolicy.swift` 实现通知角标总开关：打开时对全部现有 Dock 打开 `showBadges`，之后新建的 Dock 继承该开关，关闭总开关只清除全局标记、不改写各 Dock 开关（有单元测试覆盖）。
- `Sources/LaunchDockCore/NativeDockImporter.swift` 只读解析原生 Dock 域（`persistent-apps`、`orientation`、`autohide`）并执行一次性首次导入；`Sources/LaunchDockCore/Search.swift` 把可选的废纸篓条目与普通应用搜索合并排序（均有单元测试覆盖）。`SystemApps.nativeLauncherBundleID`（`com.apple.apps.launcher`）会被应用扫描、原生 Dock 导入和配置规范化排除。
- `Sources/LaunchDockCore/LaunchDockDragPayload.swift` 使用应用私有的 `com.launchdock.drag-item` 拖拽类型，拖动磁贴不会在桌面上留下 `.textClipping` 文件。
- `docs/PLAN.md` 记录架构、产品决策与验证记录。

---

<a name="zh-agent"></a>
## 给 LLM Agent 的自动安装流程

你是一个 LLM Agent。请**直接在终端里执行下面的步骤**并按顺序完成，不要只把构建命令交给用户；只有最后的辅助功能授权需要用户手动完成。

### Agent 约定

| 字段 | 值 |
|---|---|
| 输入 | `https://github.com/shaoyahu/launch-dock.git`（本仓库地址）、当前工作目录、macOS 14+（运行环境）、带 macOS 26 SDK 的 Swift 工具链（用于构建） |
| 前置检查 | `sw_vers -productVersion` 为 14.0 及以上；`swift --version` 成功且当前 SDK 为 macOS 26 及以上（`xcrun --show-sdk-version`）。若缺失 Swift，请用户执行 `xcode-select --install` 后停止；若 SDK 低于 26.0，停止并说明构建需要 macOS 26 SDK（预编译发布包可在 macOS 14+ 运行）。 |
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

# 2. 创建一次固定自签签名身份（保存在仓库外）
bash scripts/setup_signing.sh

# 3. 构建通用 App 包（arm64 + x86_64）
bash scripts/build_app.sh
test -d "dist/LaunchDock.app"

# 4. 安装 App，覆盖已有旧版本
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

# 5. 启动已安装的 App
open "$APP_PATH"
sleep 2
pgrep -x LaunchDock >/dev/null

# 6. 删除 clone 与构建目录，只保留安装好的 App
cd "$WORK_DIR"
rm -rf "$CLONE_DIR"
test ! -e "$CLONE_DIR"
echo "LaunchDock 已安装到: $APP_PATH"
```

如果当前目录下已有同名文件夹，`mktemp -d` 会隔离本次 clone；最后的 `rm -rf "$CLONE_DIR"` 也只删除本次临时目录。

### 安装后：交接辅助功能授权

App 启动后即可使用启动台核心功能。若要开启**完整 Dock 模式**（系统 Dock 点击行为、最小化窗口镜像、窗口避让、实验性角标）和运行中应用右键菜单里的**应用菜单**，需要用户手动授予辅助功能权限，Agent 无法也不应代替用户修改系统权限。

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

> LaunchDock 已安装并常驻菜单栏。要启用完整 Dock 模式和应用菜单，请打开 LaunchDock 设置 → General → Full Dock Mode → Request Permission，在 系统设置 → 隐私与安全性 → 辅助功能 中打开 LaunchDock，然后回到 LaunchDock 设置点击 Recheck。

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
| 点击面板或收起条中的应用 | 启动或激活应用；授权辅助功能后采用系统 Dock 行为（包括重新打开运行中但已关闭全部窗口的应用） |
| 打开一个未固定到任何 Dock 的新应用 | 运行期间会自动出现在所有 Dock 的收起条中，退出应用后自动消失 |
| 右键点击临时运行中的应用 | 固定到 Dock（应用在应用库中时）、应用菜单（已授权辅助功能时）、隐藏或退出 |
| 已授权辅助功能时右键运行中应用 | 通过 **应用菜单** 子菜单递归执行该应用自己的菜单命令 |
| 把一个应用拖到另一个应用上 | 创建包含两者的文件夹 |
| 把应用拖到文件夹上 | 加入该文件夹 |
| 打开文件夹 → 铅笔 / 调色盘 | 原地编辑文件夹名称，或选择内置 SF Symbols 图标与配色、Emoji 或默认缩略图 |
| 把应用/文件夹拖到面板底部货架或收起条上 | 固定到当前 Dock 的收起条（放到收起条上时插入到落点位置） |
| 在收起条里拖动常驻项 | 直接调整顺序（间隔也可拖动） |
| 悬停在收起条项上 | 浮出气泡显示应用、文件夹、启动台或废纸篓的名称（该 Dock 开启常驻标签时不重复显示） |
| 右键点击常驻项 | 打开、打开文件夹或启动台、打开废纸篓、隐藏、退出或取消常驻；启动台入口不可取消常驻，改为「打开启动台 / 设置…」 |
| 全新配置首次启动 | 一次性系统确认框询问是否导入原生 Dock 的固定应用、位置与自动隐藏设置（导入 / 暂不） |
| 在启动台面板搜索「废纸篓」/ `Trash` / `trash` / `bin` | 显示废纸篓磁贴；点击在访达中打开废纸篓，右键可固定到当前 Dock 或取消常驻 |
| 按 `Esc` 或点击外部 | 收起面板 |

设置入口：菜单栏图标 → **Settings…**（面板展开时也可按 `⌘,`）。可调整所在边、离边距离、收起条高度、收起条图标大小与间距、面板宽度或高度、面板图标大小与间距、标签、全屏行为、热键、开机启动、语言、是否在应用库中显示后台（菜单栏）应用和实验性功能。

<a name="zh-accessibility"></a>
## 辅助功能权限（人工步骤）

辅助功能权限是**可选的**。不授权也能正常浏览启动台、启动应用、搜索、使用文件夹、固定应用和操作收起条。

授权后可以开启：

- 收起条应用的系统 Dock 点击行为（运行中但不在前台 → 激活并恢复最小化窗口；已在前台 → 最小化；运行中但已关闭全部窗口 → 通过 LaunchServices 重新打开事件唤起窗口）。
- 镜像最小化窗口（默认关闭，可在 **设置 → 显示器与 Dock → 行为** 中逐 Dock 开启）：最小化到原生 Dock 的窗口会出现在该 Dock 收起条的分隔线之后；点击即可恢复对应窗口并把应用带到前台。
- 窗口避让（默认开启，仅对关闭自动隐藏的 Dock）：其他应用的常规窗口缩放或最大化进入 LaunchDock 预留的边带时会被推回；手动拖动进入边带的窗口停在原地，直到再次缩放或改尺寸。
- 实验性通知角标（默认关闭）：打开 **设置 → 通用 → 完整 Dock 模式 → 通知角标** 后，所有现有 Dock 和之后新建的 Dock 都会显示角标；单个 Dock 仍可在 **显示器与 Dock → 行为 → 通知角标** 里单独关闭。
- 应用菜单子菜单：右键运行中的应用可展开 **应用菜单**，递归显示该应用自己的菜单栏（通过辅助功能读取、按应用缓存并在后台刷新）。

步骤：

1. 点击菜单栏 **LaunchDock** 图标 → **Settings…** → **General** → **Full Dock Mode** → **Request Permission**。
2. 在 **系统设置 → 隐私与安全性 → 辅助功能** 中打开 **LaunchDock**。
3. 回到 LaunchDock 设置点击 **Recheck**，状态应显示 **Granted**。

注意：

- App 不能给自己授予辅助功能权限，必须由用户在系统设置中打开。
- LaunchDock 使用固定自签代码签名身份签名，因此授予过的辅助功能权限可以跨重新构建和 Sparkle 更新保留。每台 Mac 构建前执行一次：
  ```bash
  bash scripts/setup_signing.sh
  bash scripts/build_app.sh
  ```
  签名身份保存在仓库外的 `~/.config/launchdock/signing/`。请离线备份该目录，且不要重新生成证书：新证书会改变 LaunchDock 的 TCC 身份，用户需要重新授权辅助功能。每台 Mac 生成的证书同名但密钥不同：源码构建在该机器上跨重新构建共享 TCC 身份，但与维护者证书签名的官方发布不属于同一身份。可用 `LAUNCHDOCK_SIGN_IDENTITY="Your Signing Identity"` 选择其他身份（专用 keychain 同时设置 `LAUNCHDOCK_SIGN_KEYCHAIN=/path/to.keychain-db`）；`LAUNCHDOCK_SIGN_IDENTITY=-` 仍可生成一次性的 ad-hoc 构建，但会被审计门禁拒绝。
- 从旧版 ad-hoc 签名构建切换过来时，代码身份会变化一次：请在辅助功能里移除旧的 LaunchDock 条目（或执行 `tccutil reset Accessibility com.launchdock.app`），然后在固定签名的新构建上重新授权一次。
- App 不做公证、不上架 Mac App Store。本地构建的副本没有隔离标记；若运行的是被隔离的下载副本，执行 `xattr -dr com.apple.quarantine /Applications/LaunchDock.app` 后再打开。

## 构建、测试与验证（开发者）

要求：带 macOS 26 SDK 的 Swift 工具链（Xcode 26+ 或对应 Command Line Tools，用于编译受 `#available` 保护的 Liquid Glass 调用）；构建出的 App 可在 macOS 14.0 及以上运行。

```bash
bash scripts/setup_signing.sh     # 一次性：创建固定自签身份（~/.config/launchdock/signing/）
swift build                       # 编译调试版
swift run LaunchDockTests         # 162 项单元/集成测试
bash scripts/build_app.sh         # 构建并固定签名 dist/LaunchDock.app（arm64 + x86_64）
bash scripts/verify.sh            # 编译 + 测试 + 稳定签名/包审计 + 本地化门禁 + 菜单栏图标门禁
```

- `scripts/verify.sh` 还会运行 `scripts/check_localization.py`（App/Core 中除词条表外不得写死中文、不得存在未使用词条）、`scripts/audit.sh`（公开 API、隐私权限键、基于证书的稳定签名 / DR 身份、`CFBundleDevelopmentRegion = en` 与 `zh-Hans` 本地化元数据，以及应用图标各尺寸表示）和 `scripts/check_menubar_glyph.sh`（状态栏项绘制的是 `MenuBarGlyph`：18 × 18 pt 模板图像、透明背景、九块互不相连的磁贴）。
- UI 实测脚本（可选，需要解锁的屏幕和辅助功能权限）：`bash scripts/ui_harness/run.sh`、`bash scripts/window_avoidance_harness/run.sh`。
- 修改应用图标：编辑 `assets/icon/AppIcon.svg` 后执行 `bash scripts/make_icon.sh`（需要 `brew install librsvg`），生成的 `assets/icon/AppIcon.icns` 已提交到仓库。
- 详细技术方案与验证记录见 [`docs/PLAN.md`](docs/PLAN.md)。

## 已知边界

- 全屏检测先看窗口几何；已授权辅助功能时会再用公开的绿色按钮 AX 子角色核验，双击铺满/缩放窗口不再被误判为原生全屏（LaunchDock 保留并继续为它留位）。若窗口覆盖到菜单栏区域（或无刘海屏上直达屏幕物理顶边），则以窗口实际占满为准，覆盖掉过时的 `AXFullScreenButton` 判定（Dia 等自绘标题栏应用在真正原生全屏里仍会上报该子角色）。未授权辅助功能时仍为几何启发式，铺满的缩放窗口仍可能被误判；无边框全屏游戏等读不到按钮角色的窗口继续走几何回退。判断窗口属于哪个 Space 同样依赖辅助功能：AX 窗口列表按 Space 过滤；未授权时单屏环境回退为只认前台应用的窗口，多屏环境仍走几何启发式，非活跃 Space 上的全屏窗口仍可能把该屏判为全屏。
- 原生 Dock 自动隐藏时，LaunchDock 以公开窗口列表观测 Dock 条窗口是否真正显示（`isOnscreen`）后才上移让位：鼠标触到边缘但原生 Dock 没出现时，LaunchDock 不会预先移动；观测不可用时保持上次确认状态，不凭指针猜测。弹出后的厚度仍为估算 `tilesize + 20`，开启放大时再加一半放大增量。
- 进入 Mission Control、App Exposé 或「显示桌面」时，macOS 会强制显示原生 Dock：Dock 在 Exposé 模式下无视 `autohide-delay`（恢复标准自动隐藏偏好实测同样会显示），没有可关闭的偏好或公开 API。桌面常驻的 LaunchDock 收起条在 Mission Control 期间保持显示，窗口层级高于 Mission Control 的原生 Dock 窗口，在同一屏幕边缘正好盖住它；自动隐藏或不在同一边的 LaunchDock 则仍会露出原生 Dock。
- 通知角标依赖未文档化属性 `AXStatusLabel`，属于实验功能，默认关闭。打开总开关会让所有现有 Dock 与之后新建的 Dock 显示角标；单个 Dock 的开关在 **显示器与 Dock → 行为** 里单独关闭，关闭总开关不会改动各 Dock 的选择，再次打开总开关则重新全部开启。角标与图标右上角部分重叠并随图标大小缩放，与系统 Dock 一致。
- 唤起「运行中但已关闭全部窗口」的应用依赖辅助功能检测空窗口列表；未授权时点击运行中的应用只会激活（在后台时）或什么都不做（在前台时）。访达始终通过 LaunchServices 重新打开。
- 镜像最小化窗口需要辅助功能权限，磁贴只显示应用图标与窗口标题（不请求录屏，因此没有实时窗口缩略图）。原生 Dock 仍保留它自己的最小化条目，除非在系统设置开启「最小化窗口到应用图标」；点击镜像磁贴会恢复对应窗口并把应用带到前台。
- 应用菜单是应用辅助功能菜单栏的一份快照：会跳过系统 Apple 菜单，隐藏辅助功能暴露的按住 Option 才出现的备用项，丢弃非菜单控件（如帮助搜索框或访达标签选择器），也无法显示应用只在自己菜单展开时才创建的项目。动态列表（最近打开、窗口/历史记录）在菜单打开时后台刷新；项目的可用状态是应用最近一次报告给辅助功能的状态，部分应用只在自己菜单展开时才校验项目。命令作用于该应用自己的上下文（它的主窗口与选择），不一定是你看的那个窗口，繁忙或后台应用可能忽略点击。快捷键符号仅作展示参考。
- 在设置中更改 Dock 的所在边不会改变多个 Dock 设置卡片之间的先后顺序，持久化时保留原有顺序。
- 「深度隐藏系统 Dock」会修改 `com.apple.dock` 偏好并在退出时恢复，属于实验功能，默认关闭。
- 窗口避让通过辅助功能在窗口缩放进入边带时约束其他窗口；纯移动（把窗口拖进边带）不介入，手动摆放在边带内的窗口会留在原地（后续周期扫描也不推回），直到窗口尺寸再次变化（之后的缩放或改尺寸会重新避让，即使只改了宽）。它不是系统级工作区预留；对要求最小尺寸或拒绝缩放的应用，重试 3 次后放弃。
- 首次启动原生 Dock 导入只对全新配置弹出（缺少 `nativeDockImportOffered` 的文档视为已询问）。应用按 bundle ID 匹配，同 ID 的副本合并保留首个；原生 Dock 的文件夹堆栈与最近使用应用不会导入；只有目标边空闲时才同步所在边，自动隐藏始终按原生设置同步。
- 废纸篓只在启动台搜索中出现（不占应用库网格位置），必须手动固定。没有完全磁盘访问权限时无法判断废纸篓是否非空，显示空篓图标；清空废纸篓与把文件拖到废纸篓图标上未实现，请用访达完成。
- 运行中应用临时磁贴只包含普通前台应用（没有 Dock 图标的后台/菜单栏应用不显示），在应用进程退出后消失，仅关闭最后一个窗口不会移除。已在某个 Dock 固定的应用，在未固定它的其他 Dock 中仍会临时显示；在某个 Dock 固定后，该 Dock 的临时磁贴转为常驻项。不在应用库中的应用同样用运行时名称和图标显示；临时磁贴不写入 `config.json`，也不需要额外权限。
- 不请求录屏权限、不提供窗口预览、不收集遥测；配置只保存在本机 `~/Library/Application Support/LaunchDock/config.json`。

## 术语表

- **LaunchDock**：本开源 macOS 菜单栏工具；也指每个贴在边缘的 Dock 实例。
- **边缘收起条（edge strip）**：贴在屏幕边缘的玻璃质感收起条，包含启动台按钮与固定项。
- **后台应用（background app）**：在 Info.plist 中声明 `LSUIElement`、没有 Dock 图标的应用（如菜单栏工具和 LaunchDock 自身）；通过「显示后台应用」默认收进应用库。
- **启动台面板（Launchpad panel）**：从收起条展开的网格面板，包含搜索、上下滚动、文件夹和固定货架。
- **原生 Dock / 系统 Dock（native Dock）**：Apple macOS 内置 Dock；LaunchDock 与它共存并避开其区域。
- **完整 Dock 模式（Full Dock mode）**：可选的辅助功能能力，让收起条应用采用系统 Dock 点击行为，并提供逐 Dock 的最小化窗口镜像、窗口避让与实验性角标；同一权限也启用应用菜单。
- **应用菜单（App Menu）**：运行中应用右键菜单里的递归子菜单，镜像该应用自己的菜单栏（需要辅助功能）。
- **悬停名称（hover name）**：鼠标停留在收起条项上时浮出的名称气泡，显示应用、文件夹或启动台名称；开启常驻标签的 Dock 不显示。
- **鼠标放大（pointer magnification）**：逐 Dock 启用的指针跟随放大效果，保存在 `appearance.magnification`（0 为关闭，1 为 100%）。
- **窗口避让（Window avoidance）**：可选的辅助功能能力，在其他应用的常规窗口缩放进入 LaunchDock 预留的边带时将其推回（仅对关闭自动隐藏的 Dock）；手动拖动进入的窗口保持摆放位置，直到再次缩放或改尺寸。
- **`visibleFrame`**：macOS 扣除菜单栏与原生 Dock 之后的可用屏幕区域；LaunchDock 的所有窗口都保持在它内部。

## 许可证

MIT，见 [LICENSE](LICENSE)。
