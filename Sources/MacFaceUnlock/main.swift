import AppKit
import AVFoundation
import Foundation
import MacFaceUnlockCore

// MARK: - Helpers

private func readPasswordSecurely(prompt: String) -> String? {
    guard let cStr = getpass(prompt) else { return nil }
    let value = String(cString: cStr)
    // Zero getpass internal buffer best-effort.
    memset(cStr, 0, strlen(cStr))
    return value.isEmpty ? nil : value
}

private func printUsage() {
    let usage = """
    MacFaceUnlock — MacBook Neo용 로컬 얼굴 인식 잠금 해제 프로토타입 (Swift + Apple Frameworks)

    사용법:
      MacFaceUnlock enroll                 얼굴 등록 + macOS 로그인 비밀번호 Keychain 저장
      MacFaceUnlock verify [--dry-run]     1회 얼굴 검증 (--dry-run 시 키 입력 생략)
      MacFaceUnlock listen [--dry-run]     NSWorkspace 깨어남/잠금 이벤트 리스너 상주 모드
      MacFaceUnlock status                 등록/권한/실패 카운터/쿨다운 상태 출력
      MacFaceUnlock reset [--clear-lockout | --keep-password]
                                       잠금해제 쿨다운 초기화 또는 전체 데이터 삭제

    옵션:
      --dry-run         검증 성공 시에도 CGEvent 비밀번호 입력을 수행하지 않음
      --timeout <초>    verify 타임아웃 지정 (기본: 5.5)
      --clear-lockout   reset 시 얼굴/비밀번호는 유지하고 연속 실패/쿨다운만 초기화
      --keep-password   reset 시 얼굴 템플릿만 삭제하고 Keychain 비밀번호는 유지
    """
    print(usage)
}

private func formatDate(_ date: Date?) -> String {
    guard let date = date else { return "없음" }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.string(from: date)
}

// MARK: - Commands

private func runStatus() {
    let keychain = KeychainStore()
    let templateStore = FaceTemplateStore(keychain: keychain)
    let state = GuardState.load()
    let block = state.isBlocked()

    let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
    let camLabel: String
    switch camStatus {
    case .authorized: camLabel = "허용됨"
    case .notDetermined: camLabel = "미결정"
    case .denied: camLabel = "거부됨"
    case .restricted: camLabel = "제한됨"
    @unknown default: camLabel = "알 수 없음"
    }

    let axTrusted = UnlockInjector.isAccessibilityTrusted(prompt: false)

    print("=== MacFaceUnlock 상태 ===")
    print("얼굴 템플릿(AES-GCM): \(templateStore.hasTemplate ? "등록됨" : "미등록")")
    print("Keychain 비밀번호: \(keychain.hasPassword() ? "저장됨 (WhenUnlockedThisDeviceOnly)" : "미저장")")
    print("카메라 권한: \(camLabel)")
    print("손쉬운 사용(AX) 권한: \(axTrusted ? "허용됨" : "미허용")")
    print("연속 실패 횟수: \(state.consecutiveFailures) / \(GuardState.maxConsecutiveFailures)")
    print("자동 비활성화 여부: \(state.disabled ? "예" : "아니오")")
    print("쿨다운 종료 시각: \(formatDate(state.cooldownUntil))")
    if block.blocked, let reason = block.reason {
        print("현재 차단 사유: \(reason)")
    }
    print("최근 이벤트: \(state.lastEvent) (\(formatDate(state.lastUpdated)))")
    print("상태 파일 경로: \(GuardState.stateFileURL.path)")
    print("템플릿 파일 경로: \(GuardState.templateFileURL.path)")
}

private func runEnroll() -> Int32 {
    let keychain = KeychainStore()
    let templateStore = FaceTemplateStore(keychain: keychain)
    let verifier = CameraFaceVerifier()

    print("[1/2] 얼굴 등록을 시작합니다. 카메라를 바라보고 고개를 좌우로 살짝(약 10°) 움직여 주세요...")
    do {
        let result = try verifier.enroll()
        try templateStore.save(template: result.template)
        print(
            String(
                format: "✓ 얼굴 템플릿 암호화 저장 완료 (샘플 %d개, yaw 변화 %.3f rad, 내부 최대 거리 %.4f)",
                result.template.sampleCount,
                result.observedYawDelta,
                result.template.maxIntraDistance
            )
        )
    } catch {
        fputs("✗ 얼굴 등록 실패: \(error.localizedDescription)\n", stderr)
        return 1
    }

    print("[2/2] Keychain에 저장할 macOS 로그인 비밀번호를 입력하세요 (입력 문자 숨김, Enter만 누르면 건너뜀):")
    if let password = readPasswordSecurely(prompt: "Password: ") {
        do {
            try keychain.savePassword(password)
            print("✓ Keychain 저장 완료 (kSecAttrAccessibleWhenUnlockedThisDeviceOnly)")
        } catch {
            fputs("✗ Keychain 저장 실패: \(error.localizedDescription)\n", stderr)
            return 1
        }
    } else {
        print("- 비밀번호 저장을 건너뛰었습니다. (dry-run 검증만 가능)")
    }

    var state = GuardState.load()
    state.clearLockout()
    state.lastEvent = "enrolled"
    try? state.save()
    return 0
}

func runVerify(dryRun: Bool, timeoutSeconds: TimeInterval) -> Int32 {
    var state = GuardState.load()
    let block = state.isBlocked()
    if block.blocked {
        fputs("✗ 검증 차단: \(block.reason ?? "비활성화 상태")\n", stderr)
        return 2
    }

    let keychain = KeychainStore()
    let templateStore = FaceTemplateStore(keychain: keychain)
    let template: FaceTemplate
    do {
        template = try templateStore.load()
    } catch {
        // Keychain lock error (`errSecInteractionNotAllowed`) happens here when Mac is locked.
        fputs("✗ 템플릿 로드 실패 (즉시 폴백): \(error.localizedDescription)\n", stderr)
        return 3
    }

    let verifier = CameraFaceVerifier()
    let verifyResult: VerificationResult
    do {
        verifyResult = try verifier.verify(template: template, timeoutSeconds: timeoutSeconds)
    } catch let camErr as CameraVerifierError {
        switch camErr {
        case .cameraPermissionDenied, .cameraPermissionNotDetermined, .noCameraDevice, .sessionConfigurationFailed:
            // Camera hardware/permission failure: immediately fall back without burning lockout strikes.
            fputs("✗ 카메라 오류 (즉시 폴백 종료): \(camErr.localizedDescription)\n", stderr)
            return 4
        default:
            state.recordFailure(event: "verify_failed")
            try? state.save()
            fputs("✗ 얼굴 검증 실패 (\(state.consecutiveFailures)/\(GuardState.maxConsecutiveFailures)): \(camErr.localizedDescription)\n", stderr)
            if state.disabled {
                fputs("⚠ 연속 실패 \(GuardState.maxConsecutiveFailures)회 도달: 자동 비활성화 및 쿨다운이 적용되었습니다.\n", stderr)
            }
            return 1
        }
    } catch {
        fputs("✗ 예기치 못한 검증 오류 (즉시 폴백 종료): \(error.localizedDescription)\n", stderr)
        return 4
    }

    print(
        String(
            format: "✓ 얼굴 일치 (연속 %d프레임, 거리 %.4f <= %.4f, 대칭 변화 %.3f, %.2fs)",
            verifyResult.matchedFrames,
            verifyResult.bestDistance,
            verifyResult.threshold,
            verifyResult.observedYawDelta,
            verifyResult.elapsedSeconds
        )
    )
    AppLogger.shared.log(
        category: "perf",
        String(
            format: "face match completed in %dms (frames=%d, dist=%.4f, yawDelta=%.3f)",
            Int(verifyResult.elapsedSeconds * 1000),
            verifyResult.matchedFrames,
            verifyResult.bestDistance,
            verifyResult.observedYawDelta
        )
    )

    if dryRun {
        state.recordSuccess(event: "verify_success_dry_run")
        try? state.save()
        print("- [dry-run] 비밀번호 입력을 생략했습니다.")
        return 0
    }

    let password: String
    do {
        guard let loaded = try keychain.loadPassword() else {
            fputs("✗ Keychain에 저장된 비밀번호가 없습니다. `MacFaceUnlock enroll`을 다시 실행하세요.\n", stderr)
            return 3
        }
        password = loaded
    } catch {
        fputs("✗ Keychain 비밀번호 조회 실패 (잠금 상태에서는 errSecInteractionNotAllowed 발생 가능): \(error.localizedDescription)\n", stderr)
        return 3
    }

    // Final authoritative safety gate: if the user unlocked manually during the 1.5s face scan
    // (or invoked verify while unlocked), NEVER type the password into an active app window.
    guard LockWakeMonitor.isSessionActuallyLocked() else {
        fputs("✗ 키 입력 중단: 현재 화면이 잠겨 있지 않습니다. (평문 오입력 방지)\n", stderr)
        return 6
    }

    let injector = UnlockInjector()
    do {
        try injector.typePasswordAndSubmit(password)
        state.recordSuccess(event: "verify_and_inject_success")
        try? state.save()
        print("✓ CGEvent 입력 완료 (비밀번호는 로그에 기록되지 않음)")
        return 0
    } catch {
        fputs("✗ 키 입력 실패: \(error.localizedDescription)\n", stderr)
        return 5
    }
}

private func runReset(clearLockoutOnly: Bool, keepPassword: Bool) -> Int32 {
    if clearLockoutOnly {
        var state = GuardState.load()
        state.clearLockout()
        do {
            try state.save()
            print("✓ 연속 실패 카운터 및 쿨다운이 초기화되었습니다.")
            return 0
        } catch {
            fputs("✗ 상태 저장 실패: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    let keychain = KeychainStore()
    let templateStore = FaceTemplateStore(keychain: keychain)
    do {
        try templateStore.delete()
        if !keepPassword {
            try keychain.deletePassword()
        }
        var state = GuardState.load()
        state.clearLockout()
        state.lastEvent = keepPassword ? "reset_template_only" : "reset_full"
        try state.save()
        print(keepPassword ? "✓ 얼굴 템플릿/쿨다운 삭제 완료 (비밀번호 유지)" : "✓ 모든 템플릿·Keychain 비밀번호·상태 초기화 완료")
        return 0
    } catch {
        fputs("✗ 초기화 실패: \(error.localizedDescription)\n", stderr)
        return 1
    }
}

// MARK: - Entry Point

// Disable stdout/stderr buffering so logs flush immediately under `| tee` and `launchd`.
setbuf(stdout, nil)
setbuf(stderr, nil)

// Strip macOS LaunchServices `-psn_*` argument when launched via Finder / `open`.
let rawArgs = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }

if rawArgs.isEmpty || rawArgs.first == "gui" {
    MacFaceUnlockApp.main()
    exit(0)
}

let args = rawArgs
guard let command = args.first else {
    printUsage()
    exit(1)
}

let dryRun = args.contains("--dry-run")
var timeoutSeconds: TimeInterval = 5.5
if let idx = args.firstIndex(of: "--timeout"), idx + 1 < args.count, let parsed = TimeInterval(args[idx + 1]) {
    timeoutSeconds = max(2.0, min(parsed, 30.0))
}

switch command {
case "enroll":
    exit(runEnroll())
case "verify":
    exit(runVerify(dryRun: dryRun, timeoutSeconds: timeoutSeconds))
case "status":
    runStatus()
    exit(0)
case "reset":
    let clearOnly = args.contains("--clear-lockout")
    let keepPassword = args.contains("--keep-password")
    exit(runReset(clearLockoutOnly: clearOnly, keepPassword: keepPassword))
case "listen":
    let monitor = LockWakeMonitor(dryRun: dryRun)
    monitor.start()
    RunLoop.main.run()
case "-h", "--help", "help":
    printUsage()
    exit(0)
default:
    fputs("알 수 없는 명령: \(command)\n\n", stderr)
    printUsage()
    exit(1)
}
