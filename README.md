<p align="center">
  <img src="docs/banner.jpg" alt="MacFaceUnlock" width="100%">
</p>

# MacFaceUnlock

**English** | [한국어](README.ko.md)

A lightweight, 100% local face-recognition unlock utility and setup wizard for **macOS** — built for Touch ID-less Macs, older MacBooks, and clamshell / external display setups.

Built purely with **Swift + Apple Frameworks** (`AVFoundation`, `Vision`, `CoreGraphics`, `AppKit`, `SwiftUI`, `Security`, `CryptoKit`, `ServiceManagement`). **Zero Python, zero OpenCV, zero cloud calls.** Release ZIP is ~**312 KB**.

---

## Demo

<p align="center">
  <img src="docs/demo.gif" alt="MacFaceUnlock Setup Wizard Demo" width="540">
</p>

---

## Features

- **5-Step SwiftUI Setup Wizard:** `Welcome → Permissions → Enroll → Password → Finish` (no terminal required)
- **Live Circular Camera Preview + Progress Ring:** Mirrored webcam preview with oval alignment guide and radial progress gauge
- **Menu Bar Control:** Start/stop monitoring, run dry-run test, check for updates, clear cooldown, or open setup wizard anytime
- **Launch at Login:** Native `SMAppService.mainApp` toggle
- **Automatic Korean / English UI:** Follows macOS system language with a live `한국어 | EN` switcher in the setup wizard header
- **Local Encrypted Storage:**
  - 14D pose-normalized facial ratio descriptor encrypted with `AES-256-GCM` (`template.enc`, `0600`)
  - Login password and AES key stored in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`)
  - Zero raw frames saved · Zero plaintext password logging
- **Safety Guards:**
  - **2-strike auto-disable + 15-min cooldown** (`state.json`, `0600`)
  - **WindowServer lock-state guard (`CGSSessionScreenIsLocked`)** checked before camera launch AND immediately before `CGEvent` typing (never types into unlocked apps)
  - **Trusted Network Guard (optional toggle):** Zero Location permission — allows auto-unlock only on registered home/office routers matched via one-way `SHA-256(gateway IP + ARP MAC)` hash (`trusted_networks.json`, `0600`)
  - **Pre-authorization check** for Keychain ACL before enabling monitoring (prevents prompts hiding behind the lock screen)
- **Serverless Update Check:** Checks GitHub Releases API (`releases/latest`) directly — no backend server
- **Optional CLI Mode:** `enroll`, `verify [--dry-run]`, `listen [--dry-run]`, `status`, `reset`

---

## Installation (macOS Apple Silicon)

1. Download the latest `MacFaceUnlock-*-macOS-arm64.zip` from [Releases](https://github.com/tjdworud12/MacFaceUnlock/releases) and unzip
2. Move `MacFaceUnlock.app` to `/Applications`
3. Because this is a free ad-hoc signed release (no Apple notarization), bypass Gatekeeper once on first launch:
   - Click **Open Anyway** in `System Settings > Privacy & Security`, **or**
   - Run:
     ```bash
     xattr -dr com.apple.quarantine /Applications/MacFaceUnlock.app
     ```
4. Launch `MacFaceUnlock.app` and follow the 5-step setup wizard:
   - Grant **Camera** and **Accessibility** permissions
   - Enroll your face (look straight, then slightly move 2–5°)
   - Save your macOS login password to Keychain (optional; skip for dry-run testing)
   - Click **Start Monitoring** and choose **Always Allow** if Keychain prompts

> Closing the wizard window keeps the app accessible from the top menu bar.

---

## Security & Limitations

- **2D Webcam Heuristic (Prototype):** Apple Vision does not provide a public Face ID / ArcFace identity embedding API. Matching uses 14D normalized 2D landmark ratios plus micro-motion liveness checks. It deters static photos as a first-layer mitigation, but is vulnerable to video replay or high-detail masks. **Do not rely on it as the sole security boundary for sensitive data.**
- **Active-Session Lock Screen Only:** Works on active-session locks (e.g. `Ctrl + Cmd + Q` / short display sleep). It cannot unlock FileVault pre-boot, full logout, or locked Keychain states (`errSecInteractionNotAllowed`).
- **Ad-hoc Update Behavior:** Free ad-hoc builds require re-granting Camera, Accessibility, and Keychain permissions when replaced by a newer version.

---

## Build from Source

Requirements: macOS 14+, Swift 5.9+ (Xcode or Command Line Tools)

```bash
git clone https://github.com/tjdworud12/MacFaceUnlock.git
cd MacFaceUnlock
chmod +x scripts/build_and_sign.sh scripts/package_release.sh

# Build & ad-hoc sign -> dist/MacFaceUnlock.app
./scripts/build_and_sign.sh

# Package release ZIP + SHA-256 -> dist/MacFaceUnlock-<version>-macOS-arm64.zip
VERSION=0.4.0 ./scripts/package_release.sh
```

---

## License

[MIT License](LICENSE)
