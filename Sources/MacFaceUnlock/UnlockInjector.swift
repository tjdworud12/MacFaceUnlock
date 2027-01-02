import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import MacFaceUnlockCore

enum UnlockInjectorError: LocalizedError {
    case accessibilityNotGranted
    case eventSourceCreationFailed
    case eventCreationFailed

    var errorDescription: String? {
        switch self {
        case .accessibilityNotGranted:
            return L10n.t(
                "손쉬운 사용(Accessibility) 권한이 없습니다. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 MacFaceUnlock를 허용하세요.",
                "Accessibility permission is required. Enable MacFaceUnlock in System Settings > Privacy & Security > Accessibility."
            )
        case .eventSourceCreationFailed:
            return L10n.t("CGEventSource 생성에 실패했습니다.", "Failed to create CGEventSource.")
        case .eventCreationFailed:
            return L10n.t("CGEvent 키 입력 이벤트 생성에 실패했습니다.", "Failed to create CGEvent key event.")
        }
    }
}

/// Injects Unicode text and Return using `CGEvent` (Accessibility permission required).
///
/// IMPORTANT macOS LoginWindow LIMITATION:
/// - macOS LoginWindow / FileVault pre-boot / Secure Input (`EnableSecureEventInput`)
///   explicitly block synthetic `CGEvent` keystrokes from unprivileged user-space agents.
/// - Therefore, `UnlockInjector` only works in contexts where macOS allows Accessibility
///   events (e.g., certain screensaver / unlocked test fields / non-secure prompts).
/// - Never log or persist the password string passed into `typePasswordAndSubmit`.
final class UnlockInjector {
    private static let returnVirtualKey: CGKeyCode = 36

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func typePasswordAndSubmit(_ password: String, perCharDelayMicros: useconds_t = 4_500) throws {
        guard Self.isAccessibilityTrusted(prompt: false) else {
            throw UnlockInjectorError.accessibilityNotGranted
        }
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw UnlockInjectorError.eventSourceCreationFailed
        }

        let typingStart = Date()
        let capsLockActive = CGEventSource.flagsState(.hidSystemState).contains(.maskAlphaShift)
        if capsLockActive {
            AppLogger.shared.log(category: "unlock", "Caps Lock is ON; clearing maskAlphaShift on injected CGEvent flags")
        }
        // Switch to an ASCII-capable input source (e.g., ABC / U.S.) when Korean or another
        // non-ASCII IME is active so password keystrokes are not swallowed or composed as Hangul.
        // HIToolbox TIS APIs assert the main queue, so always invoke them on the main thread.
        let previousInputSource = Self.switchToASCIIInputSourceIfNeeded()
        defer {
            if let prev = previousInputSource {
                usleep(20_000)
                Self.selectInputSourceOnMain(prev)
            }
        }

        // Convert to mutable UTF-16 buffer so we can zero it before returning.
        var utf16 = Array(password.utf16)
        defer {
            for i in utf16.indices { utf16[i] = 0 }
        }

        var usedUnicodeFallback = false
        for scalar in password.unicodeScalars {
            if let stroke = ASCIIKeyMap.stroke(for: scalar) {
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: stroke.keyCode, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: stroke.keyCode, keyDown: false) else {
                    throw UnlockInjectorError.eventCreationFailed
                }
                let desiredFlags: CGEventFlags = stroke.needsShift ? .maskShift : []
                down.flags = desiredFlags
                up.flags = desiredFlags
                down.post(tap: .cghidEventTap)
                usleep(perCharDelayMicros / 2)
                up.post(tap: .cghidEventTap)
                usleep(perCharDelayMicros)
            } else {
                usedUnicodeFallback = true
                var units = Array(String(scalar).utf16)
                defer {
                    for i in units.indices { units[i] = 0 }
                }
                for i in units.indices {
                    var unit = units[i]
                    guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                          let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                        throw UnlockInjectorError.eventCreationFailed
                    }
                    down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
                    up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
                    down.post(tap: .cghidEventTap)
                    usleep(perCharDelayMicros / 2)
                    up.post(tap: .cghidEventTap)
                    usleep(perCharDelayMicros)
                }
            }
        }
        if usedUnicodeFallback {
            AppLogger.shared.log(category: "unlock", "password contains non-ASCII scalar; used Unicode CGEvent fallback")
        }

        // Brief settle window before Return so LoginWindow secure input finishes committing the last character.
        usleep(45_000)

        // Submit Return key with explicit empty flags (prevents inherited Shift/Caps Lock modifiers).
        guard let retDown = CGEvent(keyboardEventSource: source, virtualKey: Self.returnVirtualKey, keyDown: true),
              let retUp = CGEvent(keyboardEventSource: source, virtualKey: Self.returnVirtualKey, keyDown: false) else {
            throw UnlockInjectorError.eventCreationFailed
        }
        retDown.flags = []
        retUp.flags = []
        retDown.post(tap: .cghidEventTap)
        usleep(14_000)
        retUp.post(tap: .cghidEventTap)
        let typingMs = Int(Date().timeIntervalSince(typingStart) * 1000)
        AppLogger.shared.log(category: "perf", "unlock typing completed in \(typingMs)ms (perChar=\(perCharDelayMicros)us, returnSettle=45ms, returnHold=14ms)")
    }

    /// Runs a HIToolbox/TIS closure on the main thread without deadlocking if already on main.
    private static func onMainSync<T>(_ work: () -> T) -> T {
        if Thread.isMainThread {
            return work()
        }
        return DispatchQueue.main.sync(execute: work)
    }

    private static func selectInputSourceOnMain(_ source: TISInputSource) {
        onMainSync {
            let status = TISSelectInputSource(source)
            if status != noErr {
                AppLogger.shared.log(category: "unlock", "failed to restore input source (OSStatus=\(status))")
            }
        }
    }

    /// Switches to an ASCII-capable keyboard input source if the current one is not ASCII-capable.
    /// Returns the previous input source to restore after submitting, or `nil` if no switch occurred.
    @discardableResult
    static func switchToASCIIInputSourceIfNeeded() -> TISInputSource? {
        let switched: (prev: TISInputSource?, didSwitch: Bool) = onMainSync {
            guard let currentUnmanaged = TISCopyCurrentKeyboardInputSource() else { return (nil, false) }
            let current = currentUnmanaged.takeRetainedValue()
            if let rawPtr = TISGetInputSourceProperty(current, kTISPropertyInputSourceIsASCIICapable) {
                let isASCII = Unmanaged<CFBoolean>.fromOpaque(rawPtr).takeUnretainedValue() == kCFBooleanTrue
                if isASCII {
                    return (nil, false)
                }
            }

            guard let asciiUnmanaged = TISCopyCurrentASCIICapableKeyboardInputSource() else {
                AppLogger.shared.log(category: "unlock", "no ASCII-capable input source available to switch")
                return (nil, false)
            }
            let asciiSource = asciiUnmanaged.takeRetainedValue()
            let status = TISSelectInputSource(asciiSource)
            if status == noErr {
                AppLogger.shared.log(category: "unlock", "temporarily switched input source to ASCII-capable layout")
                return (current, true)
            }
            AppLogger.shared.log(category: "unlock", "failed to switch input source to ASCII (OSStatus=\(status))")
            return (nil, false)
        }
        if switched.didSwitch {
            usleep(15_000)
            return switched.prev
        }
        return nil
    }
}
