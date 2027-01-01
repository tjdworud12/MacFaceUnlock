# AGENTS.md — MacFaceUnlock

Canonical engineering rules for AI coding agents working in this repository (incorporating `pstack` core principles: *Prove It Works*, *Fix Root Causes*, *Sequence Work into Verifiable Units*, *Test Behavior Not Implementation*).

## Architecture
- `Sources/MacFaceUnlockCore/`: Pure Foundation/CryptoKit library target containing testable domain logic (`L10n`, `GuardState`, `TrustedNetworkStore`).
- `Sources/MacFaceUnlock/`: SwiftUI + AppKit + AVFoundation + Vision executable target (`main.swift`, `LockWakeMonitor`, `UI/*`).
- `Tests/MacFaceUnlockTests/`: SwiftPM XCTest suite exercising `MacFaceUnlockCore` behavior and edge cases.

## Verified Commands
- Core unit checks (Command Line Tools only, no Xcode required): `./scripts/verify_core.sh`
- Full XCTest suite (Xcode / GitHub Actions `macos-15`): `swift test`
- Release build: `swift build -c release`
- Bundle & ad-hoc sign: `./scripts/build_and_sign.sh`
- Release ZIP packaging: `VERSION=x.y.z ./scripts/package_release.sh`

## Engineering Rules (pstack-aligned)
1. **Fix root causes, never silent fallbacks.** Do not swallow subprocess errors, non-zero exit codes, or `decode` failures into bare `nil`. Return structured, localized (`L10n.t`) errors with command, exit code, and `stderr`.
2. **Prove it works before finishing.** Run `swift test` and `swift build` for code changes. Do not claim a fix works from compilation or eyeball inspection alone.
3. **Test behavior, not implementation.** Put pure logic in `MacFaceUnlockCore` with injectable boundaries (`NetworkCommandRunner`, `configURL`, detector closure) and cover edge cases (empty config, malformed input, timeout, >64KB pipe output, fallback paths).
4. **Never weaken tests.** Do not delete, skip, or loosen assertions to make a failing run green.
5. **Fail-closed states must be loud in UI.** Whenever security policy blocks auto-unlock (lockout cooldown, empty trusted network list, detection failure), surface the concrete reason in both `SetupWizardView` and `MenuBarView`.
6. **Subprocess safety.** When spawning `Process`, drain `stdout` and `stderr` concurrently before waiting, ensure `/usr/bin:/bin:/usr/sbin:/sbin` is in `PATH`, and enforce an explicit timeout.

## macOS Pitfalls (Do Not Regress)
- `VNFaceObservation.yaw` is quantized in 45° steps — keep the continuous nose/eye ratio proxy.
- `AVCaptureVideoPreviewLayer`: assign `self.layer = previewLayer` before `wantsLayer = true`.
- Keychain ACL: pre-check both template key and login password on monitoring start so prompts never stall behind the lock screen.
- `CGSSessionScreenIsLocked`: double-check real lock state before camera verification and before `CGEvent` typing.
- SwiftUI light mode: avoid `.tint(.primary)` on `.borderedProminent` buttons.
- Carbon `HIToolbox` `TIS*` APIs (`TISCopyCurrentKeyboardInputSource`, `TISGetInputSourceProperty`, `TISSelectInputSource`): assert the **main queue** — calling from a background queue crashes with `SIGTRAP` (`_dispatch_assert_queue_fail`). Always wrap in `DispatchQueue.main.sync` (guarded by `Thread.isMainThread`).
