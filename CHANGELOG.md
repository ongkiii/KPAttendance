# Changelog

All notable changes to **KP Attendance** (macOS & iOS) are documented here.
Every push to `main` automatically updates GitHub Releases and builds synchronized artifacts for all three platforms (`KPAttendance-v<version>-macOS.zip`, `KPAttendance-v<version>-unsigned.ipa`, and `KPAttendance-v<version>.apk`).

## [v1.1.19] - 2027-01-01

### Changes
- fix(macos): replace login Keychain with AES-GCM encrypted local vault to stop update prompts (1b3827b)

## [v1.1.18] - 2027-01-01

### Changes
- feat(pay-period): add optional '3 half-days = 1 full day' rule in Settings (a5cb310)

## [v1.1.17] - 2026-12-20

### Changes
- feat(pay-period): add configurable cycle range in Settings (BGR 21st-20th, NCR 28th-27th, custom 1-28) (cddab28)

## [v1.1.16] - 2026-12-19

### Changes
- feat(pay-period): sync Full-Day Saturday (1.0) weight and fix MonthStats Saturday mode lookup (dce2a4e)

## [v1.1.15] - 2026-12-19

### Changes
- feat: backfill Saturday out-time via Work Diary, allow Full Day (7h) Saturdays, and add configurable campus punch-in timings (3d6434d)

## [v1.1.14] - 2026-12-10

### Changes
- fix(espro): harden token refresh headers, retries, and 400/502 handling (7fc0086)

## [v1.1.13] - 2026-12-09

### Changes
- fix(android): fix blank ESPro WebView and center widget timer (812bb8b)

## [v1.1.12] - 2026-12-09

### Changes
- feat(windows): add native .NET 8 WPF + WebView2 companion and Inno Setup installer (bbcb321)

## [v1.1.11] - 2026-12-08

### Added
- **Native Android App (`Android/`, `com.angkit.kpattendance`):** Built a native Kotlin + Jetpack Compose Android companion inside the repository with complete parity to macOS and iOS:
  - KnowledgePro HTML portal client + parser, Regular/Winter (`+1h`) schedule rules, morning/afternoon floors, exponential backoff auto-retry, and network recovery.
  - Strictly-secondary **ESPro ERP Backup** (`REST` API + transparent JWT refresh + embedded `WebView` reCAPTCHA sign-in), storing credentials and tokens in **Android Keystore (`AES-256-GCM`)**.
  - Interactive **85% Pay Period (`28th → 27th`)** calculator, leave simulator, and 2026–2027 Holiday editor, plus Attendance Log search + CSV export and daily balance Analytics chart.
  - **Jetpack Glance Home Screen Widget** with live `Chronometer`, target out countdown, 85% Cycle summary, tap-to-sync action callback, **Ongoing Live Shift Notification**, and scheduled `"Minimum Hours Completed"` alerts.
  - Added automated Android JUnit tests and release `.apk` packaging (`scripts/build_apk.sh`) in `.github/workflows/release.yml` and `scripts/sync_all.sh`.

## [v1.1.10] - 2026-12-08

### Fixed
- **iOS Notification Centre App Icon:** Expanded `iOS/App/Assets.xcassets/AppIcon.appiconset` (via `scripts/generate_icon.swift`) from a single `1024×1024` Light/Dark canvas to explicit multi-size iOS icon slots (`20×20`, `29×29`, `40×40`, `60×60`, `76×76`, `83.5×83.5`, and `1024×1024`) across Light, Dark, and Tinted (`luminosity: tinted`) monochrome appearances so iOS Notification Centre banners render the KP Attendance icon cleanly instead of a blank wireframe grid.

## [v1.1.9] - 2026-12-07

### Changed
- **Versioned Release Asset Filenames:** Included the release version tag in all built and published GitHub Release archives (`KPAttendance-v<version>-macOS.zip` and `KPAttendance-v<version>-unsigned.ipa`) across `build_app.sh`, `build_ipa.sh`, `prepare_release.py`, `build_feather_source.py`, `sync_all.sh`, and `.github/workflows/release.yml`.

## [v1.1.8] - 2026-12-07

### Fixed
- **macOS Widget Live Timeline Rendering (`chronod` & LaunchServices):** Fixed the macOS Notification Center widget getting stuck on its redacted placeholder skeleton across in-place app updates (`ValidationError.bundleStubNotSupported` / `LaunchServices` version mismatch). Ensured pre-commit/CI builds monotonically advance `CFBundleVersion`, unregister duplicate `build/` app bundles, terminate stale widget extension processes on update, refresh `lsregister` + `pluginkit` + `chronod`, and fall back cleanly in `getSnapshot` previews.

## [v1.1.7] - 2026-12-07

### Added
- **ESPro ERP Secondary Fallback (`ESProClient` & Interactive Sign-In):** Added strictly-secondary ESPro integration (`https://espro.christuniversity.in:81/Protected/KPServiceNew/rest/getEmpAttendance`) for both macOS and iOS. KnowledgePro always executes first and remains primary; ESPro is queried only when KnowledgePro fails (single-session conflict, login timeout, or portal outage), with automatic JWT renewal (`Public/Security/refresh`), interactive WebView sign-in sheets (supporting reCAPTCHA natively in Settings or error banners), Keychain token persistence, pay-period backup syncing, and **ESPro Backup** status indicators in the apps and widgets.

## [v1.1.6] - 2026-12-07

### Fixed
- **iOS Home Screen App Icon (`Assets.xcassets`):** Added an iOS `AppIcon.appiconset` (`1024×1024` Light and Dark variants generated via `scripts/generate_icon.swift`) and configured `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` in `project.yml`, replacing the blank wireframe grid icon on iOS Home Screen / App Library with the KP Attendance icon.

## [v1.1.5] - 2026-12-07

### Fixed
- **iOS Widget Tap & Live Auto-Sync:** Added the `kpattendance://refresh` widget URL scheme (`Info.plist`, `AttendanceHomeAndLockWidget`, and `.onOpenURL` in `KPAttendanceiOSApp`) so tapping the iOS Home/Lock Screen widget immediately triggers a portal refresh and reloads WidgetKit timelines and Live Activities, alongside automatic syncing on launch, foreground activation, credential sign-in, and attendance/policy/pay-period updates.
- **Sideloaded / Feather App Group Resolution & Diagnostics:** Upgraded `SharedWidgetStorage` to inspect `embedded.mobileprovision` dynamically for provisioned `com.apple.security.application-groups` identifiers, flush `UserDefaults` + shared JSON writes cleanly, surface clear status in the widget when a signing profile strips App Groups, and add a **Widget & Live Sync** diagnostic section with manual sync in iOS Settings.

## [v1.1.4] - 2026-12-07

### Fixed
- **macOS Notification Center Widget Gallery Registration:** Added `_NSExtensionMain` (`-Xlinker -e -Xlinker _NSExtensionMain`) entry point and `CFBundleSupportedPlatforms = [MacOSX]` to `KPAttendanceMacWidgets.appex`, fixing the `ExtensionFoundation._EXRunningExtension._shared` startup crash so `chronod` renders and lists **KP Attendance** (`Small` & `Medium`) inside macOS Notification Center's **Edit Widgets** picker.

## [v1.1.3] - 2026-12-07

### Added
- **macOS Notification Center & Desktop Widget (`WidgetKit` Extension):** Embedded `KPAttendanceMacWidgets.appex` (`Small` & `Medium` sizes) directly inside `KP Attendance.app/Contents/PlugIns/` so KP Attendance appears in macOS Notification Center (`Edit Widgets`), alongside the built-in translucent Desktop Widget.
- **Shared File-Backed Widget Sync on macOS:** Upgraded `SharedWidgetStorage` to persist `widget-snapshot.json` in `~/Library/Application Support/KPAttendance/` (readable by the sandboxed Notification Center widget extension) alongside `UserDefaults` and trigger `WidgetCenter.shared.reloadAllTimelines()`.

## [v1.1.2] - 2026-12-07

### Added
- **macOS Desktop Widget:** Added a native translucent glass desktop widget (`Compact` and `Standard` sizes) showing a live ticking shift timer, progress bar, target punch-out time, Winter `+1h` badge, and `85%` Pay Period cycle + leave budget. Supports dragging anywhere on screen, pinning to the Desktop behind windows or floating on top, and toggling from the Menu Bar or Settings.
- **Close-to-Menu-Bar & Complete Quit on macOS:** Closing app windows (`✕` / `⌘W`) now automatically hides the Dock icon while keeping the Menu Bar live timer (and Desktop Widget) active. Reopening Dashboard restores the Dock icon; clicking **Quit App** in the Menu Bar popover exits completely from both the Dock and Menu Bar.

## [v1.1.1] - 2026-12-07

### Changes
- Preserve iOS Info.plist & entitlements across XcodeGen and add workflow fallback download (4dfddef)

## [v1.1.0] - 2026-12-07

### Added
- **Automated Dual-Platform Releases & Changelog:** GitHub Actions CI/CD now tests shared `KPAttendanceCore`, increments release tags, updates `CHANGELOG.md` and the Feather iOS repository feed (`feather-source.json`), and attaches both `KPAttendance-macOS.zip` and `KPAttendance-unsigned.ipa` to each GitHub Release.
- **In-App About & Updates Checker (macOS & iOS):** Added a shared `ReleaseUpdater` in `KPAttendanceCore` plus an **About & Updates** section in both macOS Settings and iOS Settings to inspect release notes, open GitHub Releases, or copy/open the Feather source URL.
- **Automatic Timeout & Network Recovery:** Added exponential backoff retries (`5s -> 15s -> 30s -> 60s`) for transient timeouts/network errors, `NWPathMonitor` connectivity-restored recovery, and live countdown banners across macOS and iOS (including iOS 85% Pay Period sync). Safety guards never auto-retry credential errors, lockouts, or single-session conflicts.

### Changed
- **Unified Versioning:** Synchronized `VERSION` across macOS (`Info.plist`) and iOS + Widget Extension (`project.yml` / `Info.plist`).
- **Timeouts:** Increased `URLSession` request timeout to `35s` and resource timeout to `65s` to better handle slow portal responses.

## [v1.0.0] - 2026-12-07

### Added
- **macOS App & Menu Bar Timer:** Live elapsed timer, target punch-out time (`7h` Mon–Fri, `4h` Saturdays/half-days), analytics charts, and full attendance logs backed by Apple Keychain.
- **iOS App, Widgets & Live Activity:** Native iPhone app for sideloading via Feather (`KPAttendance-unsigned.ipa`) with Home Screen widgets (`.systemSmall`, `.systemMedium`), Lock Screen widgets (`.accessoryCircular`, `.accessoryRectangular`, `.accessoryInline`), Dynamic Island / Lock Screen Live Activity, and minimum-hour notifications.
- **85% Pay Period Tracker (`28th -> 27th`):** Computes working day weight (`1.0` weekday, `0.5` Saturday, excluding Sundays, Gazetted holidays, and off 3rd Saturdays), editable Holiday Calendar, leave budget / absence simulator, and server-verified Saturday overrides.
- **Winter Timings (`+1 hr`) Policy:** Configurable seasonal mode shifting morning window (`08:45 AM – 10:15 AM`) and afternoon half-day floor (`1:15 PM`).
