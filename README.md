<div align="center">
  <img src="assets/icon.png" alt="KP Attendance Icon" width="88" height="88" />
  <h1>KP Attendance</h1>
  <p><strong>Native macOS, iOS, Android &amp; Windows Attendance Tracker for Christ University KnowledgePro</strong></p>

  <p>
    <a href="https://github.com/ongkiii/KPAttendance/releases/latest">
      <img src="https://img.shields.io/github/v/release/ongkiii/KPAttendance?style=flat-square&color=1773EB" alt="Latest Release" />
    </a>
    <a href="https://github.com/ongkiii/KPAttendance/actions/workflows/release.yml">
      <img src="https://img.shields.io/github/actions/workflow/status/ongkiii/KPAttendance/release.yml?branch=main&style=flat-square&label=CI%20%2F%20Builds" alt="CI Status" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/iOS-17%2B%20IPA-29A19C?style=flat-square&logo=apple" alt="iOS 17+" />
    <img src="https://img.shields.io/badge/Android-8.0%2B%20APK-3DDC84?style=flat-square&logo=android" alt="Android 8.0+" />
    <img src="https://img.shields.io/badge/Windows-10%2F11%20Setup-0078D4?style=flat-square&logo=windows" alt="Windows 10/11" />
  </p>

  <p>
    <a href="https://github.com/ongkiii/KPAttendance/releases">Releases &amp; Downloads</a> •
    <a href="CHANGELOG.md">Changelog</a> •
    <a href="https://raw.githubusercontent.com/ongkiii/KPAttendance/feather-repo/feather-source.json">Feather Repo JSON</a>
  </p>
</div>

---

**KP Attendance** is a lightweight, native companion for faculty and staff using the **KnowledgePro** biometric attendance portal (with strictly-secondary **ESPro** backup support). Attendance rules, pay-period math, Winter Timings, and network retry behavior stay synchronized across macOS, iOS, Android, and Windows.

## Features

### Shared Core Rules (macOS, iOS, Android & Windows)
- **Live Elapsed & Target Out Countdown:** Parses official server punch timestamps (`punchInTimeMilliSec`) and calculates remaining time (`7h` Mon–Fri, `4h` Saturdays & half-days).
- **Winter Timings (`+1 hr`) Toggle:** Switches cleanly between regular (`07:45 AM – 09:15 AM`, afternoon `12:15 PM`) and Winter operational schedules (`08:45 AM – 10:15 AM`, afternoon `1:15 PM`).
- **85% Pay Period Tracker (`28th → 27th`):** Computes working day weights (`1.0` weekday, `0.5` Saturday), automatically excludes Sundays, Gazetted holidays, and off 3rd Saturdays (respecting server-updated working Saturdays), includes an interactive **Holiday Calendar editor**, and simulates leave allowances (full days / half days).
- **Automatic Timeout & Network Recovery:** Retries transient network/timeout failures with exponential backoff (`5s → 15s → 30s → 60s`) and monitors network recovery, while **never** auto-retrying invalid passwords, lockouts, or active single-session conflicts.
- **In-App Updates & Changelog Viewer:** Checks [GitHub Releases](https://github.com/ongkiii/KPAttendance/releases) directly from Settings across platforms.

### macOS App (`KP Attendance.app`)
- Native **Menu Bar live timer**, elapsed progress, and one-click dashboard.
- **Notification Center & Desktop Gallery Widgets (`KPAttendanceMacWidgets.appex`):** Native `WidgetKit` extension (`Small` & `Medium`) for macOS Notification Center (`Edit Widgets`) and Desktop pinning.
- **Close-to-Menu-Bar Dock Auto-Hide:** Closing app windows removes the Dock icon while keeping the Menu Bar timer active; **Quit App** from the Menu Bar exits completely from both Dock and Menu Bar.
- **Built-in Floating Desktop Widget:** Frosted translucent desktop widget (`Compact` and `Standard` sizes) with 1-second live timer, target punch-out, and `85%` pay-period summary — draggable across screens and configurable to pin to Desktop or float on top.
- Monthly overview, analytics breakdown charts, full attendance logs, and customizable work-hour policies.
- Automatic single-session release after sync so browser portals never get locked out.

### iOS App, Widgets & Live Activity (`KPAttendance-v<version>-unsigned.ipa`)
- **Home Screen Widgets** (`.systemSmall`, `.systemMedium`) & **Lock Screen Widgets** (`.accessoryCircular`, `.accessoryRectangular`, `.accessoryInline`).
- **Live Activity & Dynamic Island** live shift timer and 85% cycle status.
- Local scheduled notifications when minimum daily hours are complete.

### Android App, Glance Widget & Live Shift Notification (`KPAttendance-v<version>.apk`)
- Native **Kotlin + Jetpack Compose** app ([`Android/`](Android)) sharing exact KnowledgePro & ESPro rules, 85% cycle calculator, log CSV export, and analytics.
- **Jetpack Glance Home Screen Widget** with live `Chronometer`, target out time, `85% Cycle` badge, and one-tap Sync trigger.
- **Ongoing Live Shift Notification** + scheduled **Minimum Hours Completed** alerts.
- Credentials and ESPro session tokens stored encrypted using **Android Keystore (`AES-256-GCM`)**.

### Windows App, System Tray, Floating Widget & Setup Installer (`KPAttendance-v<version>-Windows-Setup.exe`)
- Native **.NET 8 WPF + Microsoft Edge WebView2** desktop app ([`Windows/`](Windows)) compiled & packaged via Inno Setup (`KPAttendance-v<version>-Windows-Setup.exe`, self-contained x64 with zero `.NET` prerequisite).
- **System Tray Live Badge & Flyout:** Status-colored tray icon, live elapsed/remaining hover tooltip, left-click flyout dashboard (`Close-to-Tray`), optional Windows startup launch (`--background`), and bounded portal logout on quit.
- **Floating Desktop Widget:** Translucent frameless widget (`Compact` & `Standard` sizes) with 1-second live timer, target out, and `85%` cycle budget — draggable across monitors and configurable to **Pin to Desktop** (`HWND_BOTTOM`) or **Float Above Windows**.
- **Edge WebView2 ESPro Sign-In & Windows Toast Notifications:** Handles interactive ESPro reCAPTCHA fallback login and sends native Windows Toast notifications for `"Minimum Hours Completed"`.
- Credentials and ESPro tokens stored encrypted using **Windows DPAPI (`ProtectedData`)**.

---

## Downloads & Installation

All builds are compiled automatically in GitHub Actions and published in **[Releases](https://github.com/ongkiii/KPAttendance/releases)**.

### Windows (`KPAttendance-v<version>-Windows-Setup.exe`)
1. Download **`KPAttendance-v<version>-Windows-Setup.exe`** from the [latest release](https://github.com/ongkiii/KPAttendance/releases/latest).
2. Run the setup wizard (installs cleanly per-user with Start Menu/AppUserModelID notification support, optional Desktop shortcut & optional Windows startup background launch).
3. *(First-run SmartScreen note: because community builds are unsigned, click **More info → Run anyway** if Windows SmartScreen prompts.)*

### macOS (`KPAttendance-v<version>-macOS.zip`)
1. Download **`KPAttendance-v<version>-macOS.zip`** from the [latest release](https://github.com/ongkiii/KPAttendance/releases/latest).
2. Extract and drag `KP Attendance.app` to `/Applications`.
3. Because release zips are ad-hoc signed, if macOS blocks the first open, right-click the app → **Open**, or run:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/KP Attendance.app"
   ```

### iOS Sideloading via Feather (`KPAttendance-v<version>-unsigned.ipa`)
- **Option A — One-Tap Feather Repository (Recommended for auto-updates):**
  Add this repository URL inside **Feather** → Sources:
  ```text
  https://raw.githubusercontent.com/ongkiii/KPAttendance/feather-repo/feather-source.json
  ```
  Or open directly on iPhone: `feather://source/https://raw.githubusercontent.com/ongkiii/KPAttendance/feather-repo/feather-source.json`
- **Option B — Manual IPA Import:**
  Download **`KPAttendance-v<version>-unsigned.ipa`** from [Releases](https://github.com/ongkiii/KPAttendance/releases/latest) and import it into Feather.

> **Feather App Group / Live Activity Note:** Widgets and main app communicate via App Group `group.com.angkit.KPAttendance` (with a safe fallback to standard defaults inside the app if sideload signing strips App Group entitlements).

### Android (`KPAttendance-v<version>.apk`)
1. Download **`KPAttendance-v<version>.apk`** from [Releases](https://github.com/ongkiii/KPAttendance/releases/latest) directly on your Android 8.0+ phone (or check **Settings → About & Updates** in the app).
2. Tap the downloaded `.apk` to install (allow **Install unknown apps** for your browser/files app if prompted).

---

## Automated Sync & Release Pipeline

Every push to `main` automatically runs [`.github/workflows/release.yml`](.github/workflows/release.yml) across `ubuntu-latest`, `macos-15`, and `windows-latest`:
1. Resolves the unified version from [`VERSION`](VERSION) (auto-bumping patch version when new commits arrive without a manual bump) and updates [`CHANGELOG.md`](CHANGELOG.md) + `project.yml`.
2. Runs `swift test` across shared [`KPAttendanceCore`](Sources/KPAttendanceCore) and builds `KPAttendance-v<version>-macOS.zip`, `KPAttendance-v<version>-unsigned.ipa`, and `KPAttendance-v<version>.apk` on `macos-15`.
3. In parallel on `windows-latest`, runs `dotnet test` across [`Windows/KPAttendance.sln`](Windows/KPAttendance.sln), publishes self-contained `win-x64`, and packages `KPAttendance-v<version>-Windows-Setup.exe` via Inno Setup.
4. Publishes ONE unified **GitHub Release** with all 4 platform installers/packages, `SHA256SUMS.txt`, and `feather-repo` updates.

To sync Apple/Android locally from a macOS workstation, run:
```bash
./scripts/sync_all.sh
```

---

## Build from Source

```bash
# Run shared Swift unit tests
swift test

# Build macOS .app bundle + release zip
./scripts/build_app.sh

# Build unsigned iOS IPA (requires full Xcode + iPhoneOS SDK)
./scripts/build_ipa.sh

# Run Android unit tests & build release APK (requires Java 17 + Android SDK Platform 36)
./scripts/build_apk.sh
```

On Windows (PowerShell with .NET 8 SDK + Inno Setup 6):
```powershell
.\scripts\build_windows.ps1
```

## Privacy & Security
- Credentials and ESPro session tokens are stored **only** on your device inside Apple **Keychain** (`com.angkit.KPAttendance`), **Android Keystore** (`AES-256-GCM`), or **Windows DPAPI** (`ProtectedData`, scoped to the signed-in Windows user).
- Network requests communicate directly with the Christ University KnowledgePro / ESPro portals (plus optional public GitHub Releases checks for app updates). Zero analytics, tracking, or external servers are used.
