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
            return "손쉬운 사용(Accessibility) 권한이 없습니다. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 MacFaceUnlock를 허용하세요."
        case .eventSourceCreationFailed:
            return "CGEventSource 생성에 실패했습니다."
        case .eventCreationFailed:
            return "CGEvent 키 입력 이벤트 생성에 실패했습니다."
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

    func typePasswordAndSubmit(_ password: String, perCharDelayMicros: useconds_t = 12_000) throws {
        guard Self.isAccessibilityTrusted(prompt: false) else {
            throw UnlockInjectorError.accessibilityNotGranted
        }
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw UnlockInjectorError.eventSourceCreationFailed
        }

        // Switch to an ASCII-capable input source (e.g., ABC / U.S.) when Korean or another
        // non-ASCII IME is active so password keystrokes are not swallowed or composed as Hangul.
        let previousInputSource = Self.switchToASCIIInputSourceIfNeeded()
        defer {
            if let prev = previousInputSource {
                usleep(30_000)
                TISSelectInputSource(prev)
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
                if stroke.needsShift {
                    down.flags = .maskShift
                    up.flags = .maskShift
                }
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

        // Submit Return key
        guard let retDown = CGEvent(keyboardEventSource: source, virtualKey: Self.returnVirtualKey, keyDown: true),
              let retUp = CGEvent(keyboardEventSource: source, virtualKey: Self.returnVirtualKey, keyDown: false) else {
            throw UnlockInjectorError.eventCreationFailed
        }
        retDown.post(tap: .cghidEventTap)
        usleep(10_000)
        retUp.post(tap: .cghidEventTap)
    }

    /// Switches to an ASCII-capable keyboard input source if the current one is not ASCII-capable.
    /// Returns the previous input source to restore after submitting, or `nil` if no switch occurred.
    private static func switchToASCIIInputSourceIfNeeded() -> TISInputSource? {
        guard let currentUnmanaged = TISCopyCurrentKeyboardInputSource() else { return nil }
        let current = currentUnmanaged.takeRetainedValue()
        if let rawPtr = TISGetInputSourceProperty(current, kTISPropertyInputSourceIsASCIICapable) {
            let isASCII = Unmanaged<CFBoolean>.fromOpaque(rawPtr).takeUnretainedValue() == kCFBooleanTrue
            if isASCII {
                return nil
            }
        }

        guard let asciiUnmanaged = TISCopyCurrentASCIICapableKeyboardInputSource() else {
            AppLogger.shared.log(category: "unlock", "no ASCII-capable input source available to switch")
            return nil
        }
        let asciiSource = asciiUnmanaged.takeRetainedValue()
        let status = TISSelectInputSource(asciiSource)
        if status == noErr {
            AppLogger.shared.log(category: "unlock", "temporarily switched input source to ASCII-capable layout")
            usleep(25_000)
            return current
        }
        AppLogger.shared.log(category: "unlock", "failed to switch input source to ASCII (OSStatus=\(status))")
        return nil
    }
}
