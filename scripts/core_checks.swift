import Foundation

private var failures = 0
private var passed = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if condition() {
        passed += 1
    } else {
        failures += 1
        fputs("FAIL (line \(line)): \(message)\n", stderr)
    }
}

private func runTests() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("MacFaceUnlockChecks-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let configURL = tempDir.appendingPathComponent("trusted_networks.json")
    let previousLang = L10n.current
    defer { L10n.current = previousLang }
    L10n.current = .en

    // 1. parseField
    let routeOutput = """
       route to: default
    destination: default
           mask: default
        gateway: 172.30.1.254
      interface: en0
          flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
    """
    expect(TrustedNetworkStore.parseField(in: routeOutput, key: "gateway:") == "172.30.1.254", "parseField gateway")
    expect(TrustedNetworkStore.parseField(in: routeOutput, key: "interface:") == "en0", "parseField interface")
    expect(TrustedNetworkStore.parseField(in: routeOutput, key: "missing:") == nil, "parseField missing")
    expect(TrustedNetworkStore.parseField(in: "  gateway:   \n", key: "gateway:") == nil, "parseField empty")

    // 2. parseMAC
    expect(
        TrustedNetworkStore.parseMAC(in: "? (172.30.1.12) at 4:e4:b6:58:c9:e on en0 ifscope [ethernet]", matchingIP: "172.30.1.12") == "04:e4:b6:58:c9:0e",
        "parseMAC normalizes single-digit hex octets"
    )
    expect(TrustedNetworkStore.parseMAC(in: "? (172.30.1.254) at (incomplete) on en0 ifscope [ethernet]") == nil, "parseMAC rejects incomplete")
    expect(TrustedNetworkStore.parseMAC(in: "172.30.1.254 (172.30.1.254) -- no entry") == nil, "parseMAC rejects no entry")
    expect(TrustedNetworkStore.parseMAC(in: "? (172.30.1.254) at zz:11:22:33:44:55 on en0") == nil, "parseMAC rejects non-hex")
    expect(TrustedNetworkStore.parseMAC(in: "? (172.30.1.254) at 11:22:33:44 on en0") == nil, "parseMAC rejects short MAC")

    let fullTable = """
    ? (172.30.1.12) at 4:e4:b6:58:c9:3e on en0 ifscope [ethernet]
    ? (172.30.1.254) at 60:29:d5:ae:32:e6 on en0 ifscope [ethernet]
    """
    expect(TrustedNetworkStore.parseMAC(in: fullTable, matchingIP: "172.30.1.254") == "60:29:d5:ae:32:e6", "parseMAC matches target IP")
    expect(TrustedNetworkStore.parseMAC(in: fullTable, matchingIP: "172.30.1.1") == nil, "parseMAC returns nil for unmatched IP")

    // 3. computeHash
    let h1 = TrustedNetworkStore.computeHash(gatewayIP: "172.30.1.254", gatewayMAC: "60:29:D5:AE:32:E6")
    let h2 = TrustedNetworkStore.computeHash(gatewayIP: "172.30.1.254", gatewayMAC: "60:29:d5:ae:32:e6")
    expect(h1 == h2 && h1.count == 64, "computeHash case-insensitive SHA-256")

    // 4. Policy checks
    let disabledStore = TrustedNetworkStore(configURL: configURL)
    expect(disabledStore.isCurrentNetworkAllowed().allowed, "disabled policy allows empty list")

    _ = try disabledStore.setEnabled(true)
    expect(disabledStore.load().isBlockingDueToEmptyList, "isBlockingDueToEmptyList true when enabled+empty")
    let emptyCheck = disabledStore.isCurrentNetworkAllowed()
    expect(!emptyCheck.allowed, "enabled+empty blocks auto-unlock")
    expect(emptyCheck.reason?.contains("No trusted networks") == true, "enabled+empty returns clear reason")

    let home = CurrentNetworkInfo(
        interface: "en0",
        gatewayIP: "192.168.0.1",
        gatewayMAC: "aa:bb:cc:dd:ee:01",
        hash: TrustedNetworkStore.computeHash(gatewayIP: "192.168.0.1", gatewayMAC: "aa:bb:cc:dd:ee:01"),
        displayLabel: "GW 192.168.0.1 · *:EE:01"
    )
    let cafe = CurrentNetworkInfo(
        interface: "en0",
        gatewayIP: "10.0.0.1",
        gatewayMAC: "11:22:33:44:55:66",
        hash: TrustedNetworkStore.computeHash(gatewayIP: "10.0.0.1", gatewayMAC: "11:22:33:44:55:66"),
        displayLabel: "GW 10.0.0.1 · *:55:66"
    )
    let homeStore = TrustedNetworkStore(configURL: configURL, detector: { .success(home) })
    let addRes = try homeStore.addCurrentNetworkDetailed()
    if case .success = addRes {
        expect(true, "addCurrentNetworkDetailed succeeded")
    } else {
        expect(false, "addCurrentNetworkDetailed failed unexpectedly")
    }
    expect(homeStore.isCurrentNetworkAllowed().allowed, "matching trusted network allowed")

    let cafeStore = TrustedNetworkStore(configURL: configURL, detector: { .success(cafe) })
    let cafeCheck = cafeStore.isCurrentNetworkAllowed()
    expect(!cafeCheck.allowed && cafeCheck.reason?.contains("Untrusted network") == true, "untrusted network blocked with reason")

    // 4b. Corrupt JSON must fail-closed with diagnostic reason (never silent fail-open)
    let corruptURL = tempDir.appendingPathComponent("corrupt_networks.json")
    try Data("{ not valid json".utf8).write(to: corruptURL)
    let corruptStore = TrustedNetworkStore(configURL: corruptURL)
    if case .failure = corruptStore.loadResult() {
        expect(true, "loadResult returns failure on corrupt JSON")
    } else {
        expect(false, "loadResult should fail on corrupt JSON")
    }
    let corruptCheck = corruptStore.isCurrentNetworkAllowed()
    expect(!corruptCheck.allowed, "corrupt JSON fails closed")
    expect(corruptCheck.reason?.contains("corrupt/unreadable") == true, "corrupt JSON reports diagnostic reason")

    // 5. Detection error propagation
    let failStore = TrustedNetworkStore(
        configURL: configURL,
        detector: {
            .failure(.commandFailed(command: "/sbin/route -n get default", exitCode: 64, stderr: "not in table"))
        }
    )
    let failCheck = failStore.isCurrentNetworkAllowed()
    expect(!failCheck.allowed, "detection failure blocks (fail-closed)")
    expect(failCheck.reason?.contains("code=64") == true, "detection failure includes exit code")
    expect(failCheck.reason?.contains("not in table") == true, "detection failure includes stderr")

    // 6. arp -an fallback
    let fallbackRunner: NetworkCommandRunner = { path, args, _ in
        if path == "/sbin/route" {
            return CommandResult(exitCode: 0, stdout: "  gateway: 172.30.1.254\n  interface: en0\n", stderr: "")
        }
        if path == "/usr/sbin/arp" && args == ["-n", "172.30.1.254"] {
            return CommandResult(exitCode: 0, stdout: "? (172.30.1.254) at (incomplete) on en0\n", stderr: "")
        }
        if path == "/usr/sbin/arp" && args == ["-an"] {
            return CommandResult(exitCode: 0, stdout: "? (172.30.1.254) at 60:29:d5:ae:32:e6 on en0 ifscope [ethernet]\n", stderr: "")
        }
        return CommandResult(exitCode: 1, stdout: "", stderr: "unexpected")
    }
    if case let .success(info) = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: fallbackRunner) {
        expect(info.gatewayMAC == "60:29:d5:ae:32:e6", "arp -an fallback resolves MAC")
    } else {
        expect(false, "arp -an fallback should succeed")
    }

    // 7. Missing gateway / launch error
    let missingGWRunner: NetworkCommandRunner = { _, _, _ in
        CommandResult(exitCode: 0, stdout: "route to: default\ninterface: utun0\n", stderr: "")
    }
    if case .failure(.missingGateway) = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: missingGWRunner) {
        expect(true, "missingGateway reported explicitly")
    } else {
        expect(false, "expected missingGateway error")
    }

    let launchErrRunner: NetworkCommandRunner = { _, _, _ in
        CommandResult(exitCode: -1, stdout: "", stderr: "", launchError: "No such file")
    }
    if case .failure(.commandLaunchFailed) = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: launchErrRunner) {
        expect(true, "commandLaunchFailed reported explicitly")
    } else {
        expect(false, "expected commandLaunchFailed error")
    }

    // 8. Real subprocess safety: large stdout (no deadlock), non-zero+stderr, timeout, missing binary
    let bigOut = TrustedNetworkStore.runCommand("/usr/bin/python3", ["-c", "print('A' * 131072)"], timeout: 5.0)
    expect(bigOut.succeeded && bigOut.stdout.count >= 131072, "large stdout (>128KB) does not deadlock")

    let errOut = TrustedNetworkStore.runCommand("/usr/bin/python3", ["-c", "import sys; sys.stderr.write('boom'); sys.exit(42)"], timeout: 5.0)
    expect(!errOut.succeeded && errOut.exitCode == 42 && errOut.stderr == "boom", "non-zero exit and stderr captured")

    let start = Date()
    let timedOut = TrustedNetworkStore.runCommand("/bin/sleep", ["5"], timeout: 0.4)
    expect(timedOut.timedOut && Date().timeIntervalSince(start) < 2.5, "timeout terminates hung subprocess")

    let sigtermStart = Date()
    let sigtermIgnored = TrustedNetworkStore.runCommand(
        "/usr/bin/python3",
        ["-c", "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(10)"],
        timeout: 0.4
    )
    expect(
        sigtermIgnored.timedOut && Date().timeIntervalSince(sigtermStart) < 3.0,
        "timeout escalates SIGTERM to SIGKILL when process ignores SIGTERM"
    )

    let missingBin = TrustedNetworkStore.runCommand("/nonexistent/binary/path", [], timeout: 2.0)
    expect(!missingBin.succeeded && missingBin.launchError != nil, "missing binary returns launchError")

    // 9. Live host smoke check
    let live = TrustedNetworkStore.detectCurrentNetworkDetailed()
    switch live {
    case let .success(info):
        expect(!info.gatewayIP.isEmpty && info.gatewayMAC.count == 17 && info.hash.count == 64, "live detect returns valid IP/MAC/hash")
    case let .failure(err):
        expect(!(err.errorDescription ?? "").isEmpty, "live detect failure has diagnostic message")
    }

    // 10. GuardState sanity (3 failures / 5-min cooldown + auto-unblock after expiry)
    var state = GuardState(consecutiveFailures: 0, disabled: false, cooldownUntil: nil, lastEvent: "init", lastUpdated: Date())
    state.recordFailure(event: "f1")
    expect(!state.isBlocked().blocked, "1 failure does not block")
    state.recordFailure(event: "f2")
    expect(!state.isBlocked().blocked, "2 failures do not block under 3-strike policy")
    state.recordFailure(event: "f3", cooldownSeconds: 60)
    expect(state.isBlocked().blocked, "3 consecutive failures block")
    let afterExpiry = Date().addingTimeInterval(61)
    expect(!state.isBlocked(now: afterExpiry).blocked, "cooldown expiry automatically unblocks")
    state.clearLockout()
    expect(!state.isBlocked().blocked, "clearLockout unblocks")

    // 11. AppLogger permissions, newline collapsing, and rotation
    let logURL = tempDir.appendingPathComponent("logger-test/app.log")
    let logger = AppLogger(logFileURL: logURL, maxBytes: 1024)
    logger.log(category: "trusted-network", "first\nsecond\rthird")
    let firstLog = try String(contentsOf: logURL, encoding: .utf8)
    expect(firstLog.contains("[trusted-network] first | second third"), "AppLogger collapses newlines cleanly")
    let logAttrs = try FileManager.default.attributesOfItem(atPath: logURL.path)
    let logPerms = (logAttrs[.posixPermissions] as? NSNumber)?.intValue
    expect(logPerms == 0o600, "AppLogger creates owner-only 0600 log file")
    let pad = String(repeating: "a", count: 300)
    for i in 0..<6 {
        logger.log(category: "rotate", "row-\(i)-\(pad)")
    }
    expect(FileManager.default.fileExists(atPath: logger.backupLogFileURL.path), "AppLogger rotates log file to .1")
    let rotatedCurrent = try String(contentsOf: logURL, encoding: .utf8)
    expect(rotatedCurrent.contains("row-5-"), "AppLogger keeps latest entry after rotation")

    // 12. Interface-scoped ARP fallback & Local Network hint on `-- no entry`
    let ifaceFallback = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: { path, args, _ in
        if path == "/sbin/route" {
            return CommandResult(exitCode: 0, stdout: "   gateway: 192.168.0.1\n interface: en0\n", stderr: "")
        }
        if args == ["-n", "192.168.0.1"] {
            return CommandResult(exitCode: 0, stdout: "192.168.0.1 (192.168.0.1) -- no entry\n", stderr: "")
        }
        if args == ["-n", "-i", "en0", "192.168.0.1"] {
            return CommandResult(exitCode: 0, stdout: "? (192.168.0.1) at aa:bb:cc:dd:ee:ff on en0 ifscope [ethernet]\n", stderr: "")
        }
        return CommandResult(exitCode: 1, stdout: "", stderr: "unexpected")
    })
    switch ifaceFallback {
    case let .success(info):
        expect(info.gatewayMAC == "aa:bb:cc:dd:ee:ff", "arp -n -i <iface> fallback resolves MAC when arp -n returns no entry")
    case let .failure(err):
        expect(false, "expected interface-scoped fallback success, got \(err)")
    }

    let noEntryErr = NetworkDetectionError.arpLookupFailed(
        gatewayIP: "192.168.0.1",
        arpOutput: "192.168.0.1 (192.168.0.1) -- no entry",
        stderr: ""
    )
    expect(
        (noEntryErr.errorDescription ?? "").contains("로컬 네트워크") || (noEntryErr.errorDescription ?? "").contains("Local Network"),
        "arp no entry error includes Local Network permission hint"
    )

    // 13. Native sysctl ARP smoke check on live host
    if case let .success(info) = live {
        let sysctlRes = TrustedNetworkStore.resolveGatewayMACViaSysctl(gatewayIP: info.gatewayIP)
        expect(sysctlRes.mac == info.gatewayMAC, "sysctl RTF_LLINFO matches arp MAC (\(sysctlRes.note ?? "ok"))")
    }

    // 14. ASCIIKeyMap covers all printable ASCII (0x20...0x7E)
    var unmapped: [UInt32] = []
    for code in UInt32(0x20)...UInt32(0x7E) {
        if let scalar = Unicode.Scalar(code), ASCIIKeyMap.stroke(for: scalar) == nil {
            unmapped.append(code)
        }
    }
    expect(unmapped.isEmpty, "ASCIIKeyMap covers all printable ASCII chars (missing: \(unmapped))")
    expect(ASCIIKeyMap.stroke(for: "A")?.needsShift == true && ASCIIKeyMap.stroke(for: "a")?.needsShift == false, "ASCIIKeyMap sets shift for uppercase")
    expect(ASCIIKeyMap.stroke(for: "!".unicodeScalars.first!) == ASCIIKeyStroke(keyCode: 18, needsShift: true), "ASCIIKeyMap maps shifted symbol '!'")
    expect(ASCIIKeyMap.stroke(for: "한".unicodeScalars.first!) == nil && !ASCIIKeyMap.isPureASCII("한글"), "ASCIIKeyMap returns nil for Hangul")
}

@main
struct CoreChecks {
    static func main() {
        do {
            try runTests()
            print("CORE CHECKS: \(passed) passed, \(failures) failed")
            exit(failures == 0 ? 0 : 1)
        } catch {
            fputs("FATAL: \(error)\n", stderr)
            exit(2)
        }
    }
}
