# Croissant (iOS)

A minimal, offline-first RSS & Atom reader for iPhone built with SwiftUI, SQLite (`GRDB`), and `SwiftSoup`.

## Features
- **Universal RSS & Atom support:** Subscribe to any RSS 2.0, RSS 1.0, or Atom feed—or paste a website URL to auto-discover its feed.
- **Chronological unified feed:** Browse **Feed**, **Unread**, **Saved**, and **Feeds** with no algorithmic ranking or clutter.
- **Offline-first reading:** Automatically extracts full article text and caches thumbnails and inline images locally for the latest 100 unread articles (configurable in Settings: 50 / 100 / 200), while permanently preserving all **Saved** articles.
- **Clean native reader:** Configurable Serif/Sans typography, adjustable text size, System/Light/Dark themes, swipe actions, optional mark-read-while-scrolling, and an in-app Safari fallback when a site blocks full-text extraction.
- **Background & foreground refresh:** Refreshes automatically when returning to the app (after a 15-minute cooldown), on pull-to-refresh, and opportunistically via iOS `BGAppRefreshTask`.

## Building the `.ipa` on Windows (No Mac Required)
Reads uses **XcodeGen** ([project.yml](project.yml)) and **GitHub Actions** ([.github/workflows/build-ipa.yml](.github/workflows/build-ipa.yml)) to compile an unsigned `.ipa` on `macos-latest`.

1. Create a new repository on GitHub (for example, `reads-ios`).
2. Push this folder to `main`:
   ```powershell
   cd C:\Users\noahg\.gemini\antigravity\scratch\reads-ios
   git branch -M main
   git remote add origin https://github.com/<your-username>/reads-ios.git
   git push -u origin main
   ```
3. On GitHub, open **Actions → Build Unsigned IPA** (runs automatically on push, or click **Run workflow**).
4. When the workflow finishes, download the **`Croissant-unsigned-ipa`** artifact and unzip it to get `Croissant-unsigned.ipa`.

## Installing on iPhone with SideStore
1. Transfer `Croissant-unsigned.ipa` to your iPhone (e.g., via iCloud Drive, local transfer, or Files).
2. Ensure your SideStore VPN (WireGuard) is active if refreshing/installing away from a computer.
3. Open **SideStore → My Apps → `+`** and select `Croissant-unsigned.ipa`.
4. SideStore signs the app with your free Apple ID certificate (valid for 7 days and refreshable over Wi-Fi inside SideStore).

> **Note on Free Apple ID Limits:** Apple limits free developer accounts to **3 active sideloaded apps** at once (SideStore counts as 1). If you also keep `VergeReader` installed, Croissant will use the 3rd slot.
