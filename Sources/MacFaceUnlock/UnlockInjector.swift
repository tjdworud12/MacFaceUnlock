import ApplicationServices
import CoreGraphics
import Foundation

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

        // Convert to mutable UTF-16 buffer so we can zero it before returning.
        var utf16 = Array(password.utf16)
        defer {
            for i in utf16.indices { utf16[i] = 0 }
        }

        for i in utf16.indices {
            var unit = utf16[i]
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

        // Submit Return key
        guard let retDown = CGEvent(keyboardEventSource: source, virtualKey: Self.returnVirtualKey, keyDown: true),
              let retUp = CGEvent(keyboardEventSource: source, virtualKey: Self.returnVirtualKey, keyDown: false) else {
            throw UnlockInjectorError.eventCreationFailed
        }
        retDown.post(tap: .cghidEventTap)
        usleep(10_000)
        retUp.post(tap: .cghidEventTap)
    }
}
