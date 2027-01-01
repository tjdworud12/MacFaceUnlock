import Foundation
import MacFaceUnlockCore
import XCTest

final class TrustedNetworkStoreTests: XCTestCase {
    private var tempDir: URL!
    private var configURL: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFaceUnlockTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        configURL = tempDir.appendingPathComponent("trusted_networks.json")
        L10n.current = .en
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Parser Tests

    func testParseFieldExtractsGatewayAndInterface() {
        let routeOutput = """
           route to: default
        destination: default
               mask: default
            gateway: 172.30.1.254
          interface: en0
              flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
        """
        XCTAssertEqual(TrustedNetworkStore.parseField(in: routeOutput, key: "gateway:"), "172.30.1.254")
        XCTAssertEqual(TrustedNetworkStore.parseField(in: routeOutput, key: "interface:"), "en0")
        XCTAssertNil(TrustedNetworkStore.parseField(in: routeOutput, key: "missing:"))
    }

    func testParseFieldReturnsNilForEmptyValue() {
        let routeOutput = "    gateway:   \n  interface: en0\n"
        XCTAssertNil(TrustedNetworkStore.parseField(in: routeOutput, key: "gateway:"))
    }

    func testParseMACNormalizesSingleDigitHexOctets() {
        let line = "? (172.30.1.12) at 4:e4:b6:58:c9:e on en0 ifscope [ethernet]"
        XCTAssertEqual(TrustedNetworkStore.parseMAC(in: line, matchingIP: "172.30.1.12"), "04:e4:b6:58:c9:0e")
    }

    func testParseMACRejectsIncompleteAndMalformedEntries() {
        XCTAssertNil(TrustedNetworkStore.parseMAC(in: "? (172.30.1.254) at (incomplete) on en0 ifscope [ethernet]"))
        XCTAssertNil(TrustedNetworkStore.parseMAC(in: "172.30.1.254 (172.30.1.254) -- no entry"))
        XCTAssertNil(TrustedNetworkStore.parseMAC(in: "? (172.30.1.254) at zz:11:22:33:44:55 on en0"))
        XCTAssertNil(TrustedNetworkStore.parseMAC(in: "? (172.30.1.254) at 11:22:33:44 on en0"))
    }

    func testParseMACMatchesSpecificIPInFullTable() {
        let table = """
        ? (172.30.1.12) at 4:e4:b6:58:c9:3e on en0 ifscope [ethernet]
        ? (172.30.1.254) at 60:29:d5:ae:32:e6 on en0 ifscope [ethernet]
        """
        XCTAssertEqual(TrustedNetworkStore.parseMAC(in: table, matchingIP: "172.30.1.254"), "60:29:d5:ae:32:e6")
        XCTAssertNil(TrustedNetworkStore.parseMAC(in: table, matchingIP: "172.30.1.1"))
    }

    func testComputeHashIsCaseInsensitiveAndDeterministic() {
        let h1 = TrustedNetworkStore.computeHash(gatewayIP: "172.30.1.254", gatewayMAC: "60:29:D5:AE:32:E6")
        let h2 = TrustedNetworkStore.computeHash(gatewayIP: "172.30.1.254", gatewayMAC: "60:29:d5:ae:32:e6")
        XCTAssertEqual(h1, h2)
        XCTAssertEqual(h1.count, 64)
    }

    // MARK: - Policy & Fail-Loud Diagnostic Tests

    func testDisabledPolicyAllowsEmptyList() {
        let store = TrustedNetworkStore(configURL: configURL)
        let check = store.isCurrentNetworkAllowed()
        XCTAssertTrue(check.allowed)
        XCTAssertNil(check.reason)
    }

    func testEnabledEmptyListBlocksWithClearReason() throws {
        let store = TrustedNetworkStore(configURL: configURL)
        _ = try store.setEnabled(true)
        XCTAssertTrue(store.load().isBlockingDueToEmptyList)

        let check = store.isCurrentNetworkAllowed()
        XCTAssertFalse(check.allowed)
        XCTAssertNotNil(check.reason)
        XCTAssertTrue(check.reason?.contains("No trusted networks") == true)
    }

    func testEnabledWithRegisteredNetworkAllowsMatchingAndBlocksOthers() throws {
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
        _ = try homeStore.setEnabled(true)
        let added = try homeStore.addCurrentNetworkDetailed()
        if case .failure(let err) = added {
            XCTFail("Expected addCurrentNetworkDetailed to succeed, got \(err)")
        }

        XCTAssertTrue(homeStore.isCurrentNetworkAllowed().allowed)

        let cafeStore = TrustedNetworkStore(configURL: configURL, detector: { .success(cafe) })
        let cafeCheck = cafeStore.isCurrentNetworkAllowed()
        XCTAssertFalse(cafeCheck.allowed)
        XCTAssertTrue(cafeCheck.reason?.contains("Untrusted network") == true)
    }

    func testCorruptConfigFailsClosedWithDiagnostic() throws {
        try Data("{ not valid json".utf8).write(to: configURL)
        let store = TrustedNetworkStore(configURL: configURL)
        if case .success = store.loadResult() {
            XCTFail("Expected loadResult() to fail on corrupt JSON")
        }
        let check = store.isCurrentNetworkAllowed()
        XCTAssertFalse(check.allowed)
        XCTAssertTrue(check.reason?.contains("corrupt/unreadable") == true)
    }

    func testDetectionFailurePropagatesDetailedError() throws {
        let expectedError = NetworkDetectionError.commandFailed(
            command: "/sbin/route -n get default",
            exitCode: 64,
            stderr: "not in table"
        )
        let store = TrustedNetworkStore(configURL: configURL, detector: { .failure(expectedError) })
        try store.save(TrustedNetworkConfig(
            enabled: true,
            entries: [TrustedNetworkEntry(id: UUID(), label: "home", hash: "abc", addedAt: Date())]
        ))

        let check = store.isCurrentNetworkAllowed()
        XCTAssertFalse(check.allowed)
        XCTAssertTrue(check.reason?.contains("code=64") == true)
        XCTAssertTrue(check.reason?.contains("not in table") == true)
    }

    // MARK: - Command Runner & Fallback Tests

    func testDetectFallsBackToArpAllWhenTargetedArpIsIncomplete() {
        let runner: NetworkCommandRunner = { path, args, _ in
            if path == "/sbin/route" {
                return CommandResult(
                    exitCode: 0,
                    stdout: "  gateway: 172.30.1.254\n  interface: en0\n",
                    stderr: ""
                )
            }
            if path == "/usr/sbin/arp" && args == ["-n", "172.30.1.254"] {
                return CommandResult(
                    exitCode: 0,
                    stdout: "? (172.30.1.254) at (incomplete) on en0 ifscope [ethernet]\n",
                    stderr: ""
                )
            }
            if path == "/usr/sbin/arp" && args == ["-an"] {
                return CommandResult(
                    exitCode: 0,
                    stdout: "? (172.30.1.254) at 60:29:d5:ae:32:e6 on en0 ifscope [ethernet]\n",
                    stderr: ""
                )
            }
            return CommandResult(exitCode: 1, stdout: "", stderr: "unexpected call")
        }

        let res = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: runner)
        switch res {
        case .success(let info):
            XCTAssertEqual(info.gatewayIP, "172.30.1.254")
            XCTAssertEqual(info.gatewayMAC, "60:29:d5:ae:32:e6")
            XCTAssertEqual(info.interface, "en0")
        case .failure(let err):
            XCTFail("Expected fallback success, got \(err)")
        }
    }

    func testDetectReportsMissingGatewayAndRouteFailure() {
        let missingGWRunner: NetworkCommandRunner = { _, _, _ in
            CommandResult(exitCode: 0, stdout: "route to: default\ninterface: utun0\n", stderr: "")
        }
        if case let .failure(err) = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: missingGWRunner) {
            XCTAssertEqual(err, .missingGateway(routeOutput: "route to: default\ninterface: utun0\n"))
        } else {
            XCTFail("Expected missingGateway error")
        }

        let launchErrRunner: NetworkCommandRunner = { _, _, _ in
            CommandResult(exitCode: -1, stdout: "", stderr: "", launchError: "No such file")
        }
        if case let .failure(err) = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: launchErrRunner) {
            XCTAssertEqual(err, .commandLaunchFailed(command: "/sbin/route -n get default", reason: "No such file"))
        } else {
            XCTFail("Expected commandLaunchFailed error")
        }
    }

    func testRunCommandCapturesLargeOutputWithoutDeadlock() {
        let res = TrustedNetworkStore.runCommand("/usr/bin/python3", ["-c", "print('A' * 131072)"], timeout: 5.0)
        XCTAssertTrue(res.succeeded)
        XCTAssertGreaterThanOrEqual(res.stdout.count, 131072)
    }

    func testRunCommandCapturesNonZeroExitAndStderr() {
        let res = TrustedNetworkStore.runCommand("/usr/bin/python3", ["-c", "import sys; sys.stderr.write('boom'); sys.exit(42)"], timeout: 5.0)
        XCTAssertFalse(res.succeeded)
        XCTAssertEqual(res.exitCode, 42)
        XCTAssertEqual(res.stderr, "boom")
    }

    func testRunCommandEnforcesTimeout() {
        let start = Date()
        let res = TrustedNetworkStore.runCommand("/bin/sleep", ["5"], timeout: 0.4)
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(res.timedOut)
        XCTAssertLessThan(elapsed, 2.5)
    }

    func testRunCommandEscalatesSIGTERMToSIGKILL() {
        let start = Date()
        let res = TrustedNetworkStore.runCommand(
            "/usr/bin/python3",
            ["-c", "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(10)"],
            timeout: 0.4
        )
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(res.timedOut)
        XCTAssertLessThan(elapsed, 3.0)
    }

    func testRunCommandHandlesMissingExecutable() {
        let res = TrustedNetworkStore.runCommand("/nonexistent/binary/path", [], timeout: 2.0)
        XCTAssertFalse(res.succeeded)
        XCTAssertNotNil(res.launchError)
    }

    // MARK: - Live Environment Smoke Check

    func testLiveDetectCurrentNetworkOnHost() {
        // Only assert format if a default route exists on this host.
        let res = TrustedNetworkStore.detectCurrentNetworkDetailed()
        switch res {
        case .success(let info):
            XCTAssertFalse(info.gatewayIP.isEmpty)
            XCTAssertEqual(info.gatewayMAC.count, 17)
            XCTAssertEqual(info.hash.count, 64)
        case .failure(let err):
            // Fail-loud diagnostic must never be empty even if offline/VPN.
            XCTAssertFalse((err.errorDescription ?? "").isEmpty)
        }
    }

    func testDetectFallsBackToInterfaceScopedArpWhenNoEntry() {
        let runner: NetworkCommandRunner = { path, args, _ in
            if path == "/sbin/route" {
                return CommandResult(exitCode: 0, stdout: "  gateway: 192.168.0.1\n  interface: en0\n", stderr: "")
            }
            if args == ["-n", "192.168.0.1"] {
                return CommandResult(exitCode: 0, stdout: "192.168.0.1 (192.168.0.1) -- no entry\n", stderr: "")
            }
            if args == ["-n", "-i", "en0", "192.168.0.1"] {
                return CommandResult(exitCode: 0, stdout: "? (192.168.0.1) at aa:bb:cc:dd:ee:ff on en0 ifscope [ethernet]\n", stderr: "")
            }
            return CommandResult(exitCode: 1, stdout: "", stderr: "unexpected")
        }
        let res = TrustedNetworkStore.detectCurrentNetworkDetailed(runner: runner)
        switch res {
        case .success(let info):
            XCTAssertEqual(info.gatewayMAC, "aa:bb:cc:dd:ee:ff")
        case .failure(let err):
            XCTFail("Expected interface-scoped ARP fallback to succeed, got \(err)")
        }
    }

    func testNoEntryErrorIncludesLocalNetworkPermissionHint() {
        let err = NetworkDetectionError.arpLookupFailed(
            gatewayIP: "192.168.0.1",
            arpOutput: "192.168.0.1 (192.168.0.1) -- no entry",
            stderr: ""
        )
        XCTAssertTrue(err.errorDescription?.contains("Local Network") == true)
    }

    // MARK: - GuardState Sanity

    func testGuardStateLockoutAfterThreeConsecutiveFailures() {
        var state = GuardState(consecutiveFailures: 0, disabled: false, cooldownUntil: nil, lastEvent: "init", lastUpdated: Date())
        state.recordFailure(event: "fail1")
        XCTAssertFalse(state.isBlocked().blocked)
        state.recordFailure(event: "fail2")
        XCTAssertFalse(state.isBlocked().blocked)
        state.recordFailure(event: "fail3", cooldownSeconds: 60)
        XCTAssertTrue(state.isBlocked().blocked)
        XCTAssertFalse(state.isBlocked(now: Date().addingTimeInterval(61)).blocked)
        state.clearLockout()
        XCTAssertFalse(state.isBlocked().blocked)
    }
}
