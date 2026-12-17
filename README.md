<p align="center">
  <img src="Sources/DockCounts/Resources/AppIcon.png" width="112" height="112" alt="DockWink Icon">
</p>

<h1 align="center">DockWink</h1>

<p align="center"><strong>Your Dock, with better window control.</strong></p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  See window counts in the Dock, click an icon to choose a window, and bring minimized windows back with <code>⌘Tab</code>.
</p>

<p align="center">
  <img src="assets/showcase.png" width="800" alt="The light Notes menu shows row actions and the dark Preview menu shows bulk actions. Their Dock badges read 4↓1 and 4↓2.">
</p>

---

## Four independent controls

The menu bar and Settings share the same switches. Pause DockWink or turn off a feature without losing your choices.

| Feature | Settings tab | What it does |
| --- | --- | --- |
| **Dock Badges** | Dock | Count windows and show how many are minimized. Choose Current Desktop, Current Display or All Windows. |
| **Dock Click** | Dock | Click an icon to open the Window Menu. Click the active app’s Dock icon to minimize its only window, even with the menu turned off. |
| **Pin Dock** | Dock | Keep a bottom Dock on your chosen display in multi-monitor setups. Hold `⌥` at another screen’s bottom edge to move and re-pin it there. |
| **⌘Tab** | ⌘Tab | When all windows are minimized, restore a single window automatically. For multiple windows, show the centered Window Menu or restore the most recent window. Optionally ask apps with no windows to open one. |

## Window Menu

Dock Click and ⌘Tab share the same Window Menu. By default, clicking a Dock icon shows the menu for apps with multiple windows. Choose **Any Window** to include single windows. Click the same icon again to run the system default action or simply dismiss the menu.

- Use the arrow keys and Return or press `1–9` to select a window. A checkmark marks the main window and an outlined diamond marks a minimized window.
- Hover over a row to minimize, restore or close it. Hover over the app name for **Show All**, **Minimize All** or **Close All**. Closing all requires confirmation and stops if a window needs attention.
- Preview the Window Menu and Dock Badges in **Appearance**. Choose System, Light or Dark independently for DockWink, the Window Menu and Dock Badges.

## Reading a badge

In the example above, Notes shows `4↓1` for four windows with one minimized. Preview shows `4↓2` for four windows with two minimized. The minimized count appears whenever an app has minimized windows. Set **Total Count** to Auto, Always or Hide. Auto shows only `↓4` when all four are minimized. Customize style, size and opacity in **Appearance**.

## Installation

**Upgrading from DockCounts** Quit the old app, rename `/Applications/DockCounts.app` to `DockWink.app`, then replace it with the new version. Both names share the same bundle ID and preferences. Keep a single copy and check Accessibility and Login Items after upgrading.

1. Download the latest universal ZIP (Apple Silicon & Intel, macOS 15+) from [GitHub Releases](https://github.com/whdichrn/DockWink/releases/latest).
2. Extract and move `DockWink.app` into `/Applications`, then launch it.
3. Grant Accessibility access under **System Settings → Privacy & Security → Accessibility**.
   > **Note**: Release archives are ad-hoc signed. If macOS prompts for Accessibility again after replacing an older release build, remove the old entry in Accessibility settings and re-enable `/Applications/DockWink.app`. Local builds from source automatically sign with an installed development certificate so future updates keep permissions.
4. Optionally enable **Minimize windows into application icon** in **System Settings → Desktop & Dock**.

## Build & Test

Requirements: macOS 15+, Xcode 16 or newer (Swift 6 toolchain). Generating icons from `Artwork/*.svg` requires `librsvg` (`rsvg-convert`).

```sh
# 1. Run unit tests (no Accessibility permission needed)
swift test

# 2. Build native .app bundle
scripts/build-app.sh

# Or build Apple Silicon + Intel universal binary
DOCKCOUNTS_UNIVERSAL=1 scripts/build-app.sh
scripts/verify-universal.sh

# 3. Regenerate icon and menu bar template assets from SVG (requires librsvg)
scripts/generate-icons.sh
```

Integration tests need Accessibility permission. Quit DockWink and use a regular desktop with the Dock visible.

```sh
DOCKCOUNTS_TEST_MENU=1 scripts/test-live.sh
```

## Architecture & Privacy Boundaries

- DockWink takes no screenshots, collects no telemetry and makes no background network requests. It queries GitHub Releases when you click **Check for Updates**.
- Dock Click leaves right-clicks, modified clicks and drags to macOS. ⌘Tab checks for desktop changes and visible windows before asking an app to open a new window.
- Pin Dock runs a lightweight mouse-move event tap only when multiple displays are connected and the Dock is at the bottom, stays dormant on single displays or left/right Docks, and preserves crossing between vertically stacked displays.
- Apple’s `NSDockTile` only allows an app to badge its own Dock icon; `DockWink` renders mouse-transparent `NSPanel` overlays positioned from Accessibility Dock item coordinates.
- Configure badge counts under **Dock → Dock Badges → Count Scope**. **Current Desktop** follows the active Space on the display containing the Dock (the entire active desktop when displays share Spaces). **Current Display** includes that display's inactive Spaces. **All Windows** is the default and covers all displays and Spaces.
- Badge counts use Accessibility and read-only WindowServer metadata. When the private macOS Space APIs are unavailable, badges use the windows each app reports over Accessibility. Some apps expose only partial window data, so counts across Spaces may be incomplete.
- `scripts/build-app.sh` prefers an installed `Developer ID Application`, `Apple Development`, or `DockCounts` certificate in your Keychain (override via `DOCKCOUNTS_SIGN_IDENTITY`, pass `-` to force ad-hoc) and automatically falls back to ad-hoc signing in CI.
- Enable local logs under **General → Diagnostics**. Logs include bundle identifiers, process IDs, counts, and action outcomes. They omit window titles, document paths, and contents. The app keeps up to seven UTC calendar days and 20 MB in `~/Library/Logs/DockWink`. You can open the folder or clear the logs in Settings.

## License

Released under the [MIT License](LICENSE).
