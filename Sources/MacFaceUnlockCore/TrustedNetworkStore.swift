import CryptoKit
import Foundation

public struct TrustedNetworkEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let label: String
    public let hash: String
    public let addedAt: Date

    public init(id: UUID, label: String, hash: String, addedAt: Date) {
        self.id = id
        self.label = label
        self.hash = hash
        self.addedAt = addedAt
    }
}

public struct TrustedNetworkConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var entries: [TrustedNetworkEntry]

    public init(enabled: Bool, entries: [TrustedNetworkEntry]) {
        self.enabled = enabled
        self.entries = entries
    }

    /// True when the guard is enabled but has zero registered trusted networks (fail-closed lockout).
    public var isBlockingDueToEmptyList: Bool {
        enabled && entries.isEmpty
    }
}

public struct CurrentNetworkInfo: Equatable, Sendable {
    public let interface: String
    public let gatewayIP: String
    public let gatewayMAC: String
    public let hash: String
    public let displayLabel: String

    public init(interface: String, gatewayIP: String, gatewayMAC: String, hash: String, displayLabel: String) {
        self.interface = interface
        self.gatewayIP = gatewayIP
        self.gatewayMAC = gatewayMAC
        self.hash = hash
        self.displayLabel = displayLabel
    }
}

public struct CommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public let launchError: String?

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        timedOut: Bool = false,
        launchError: String? = nil
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.launchError = launchError
    }

    public var succeeded: Bool {
        launchError == nil && !timedOut && exitCode == 0
    }
}

public enum NetworkDetectionError: Error, LocalizedError, Equatable, Sendable {
    case commandLaunchFailed(command: String, reason: String)
    case commandTimedOut(command: String, timeoutSeconds: TimeInterval)
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case missingGateway(routeOutput: String)
    case missingInterface(routeOutput: String)
    case arpLookupFailed(gatewayIP: String, arpOutput: String, stderr: String)

    public var errorDescription: String? {
        switch self {
        case let .commandLaunchFailed(command, reason):
            return L10n.t(
                "네트워크 명령 실행 실패 (\(command)): \(reason)",
                "Failed to run network command (\(command)): \(reason)"
            )
        case let .commandTimedOut(command, timeoutSeconds):
            let secs = String(format: "%.1f", timeoutSeconds)
            return L10n.t(
                "네트워크 명령 시간 초과 (\(command), \(secs)s)",
                "Network command timed out (\(command), \(secs)s)"
            )
        case let .commandFailed(command, exitCode, stderr):
            let detail = stderr.isEmpty ? "" : " — \(stderr)"
            return L10n.t(
                "네트워크 명령 실패 (\(command), code=\(exitCode))\(detail)",
                "Network command failed (\(command), code=\(exitCode))\(detail)"
            )
        case let .missingGateway(routeOutput):
            let summary = Self.compact(routeOutput)
            return L10n.t(
                "기본 게이트웨이(gateway:)를 찾을 수 없습니다. \(summary.isEmpty ? "" : "(\(summary))")",
                "Default gateway (gateway:) not found in route output. \(summary.isEmpty ? "" : "(\(summary))")"
            )
        case let .missingInterface(routeOutput):
            let summary = Self.compact(routeOutput)
            return L10n.t(
                "네트워크 인터페이스(interface:)를 찾을 수 없습니다. \(summary.isEmpty ? "" : "(\(summary))")",
                "Default interface (interface:) not found in route output. \(summary.isEmpty ? "" : "(\(summary))")"
            )
        case let .arpLookupFailed(gatewayIP, arpOutput, stderr):
            let parts = [Self.compact(arpOutput), Self.compact(stderr)].filter { !$0.isEmpty }
            let detail = parts.isEmpty ? "" : " — \(parts.joined(separator: " / "))"
            return L10n.t(
                "게이트웨이(\(gatewayIP))의 ARP MAC 주소를 확인할 수 없습니다.\(detail)",
                "Could not resolve ARP MAC address for gateway (\(gatewayIP)).\(detail)"
            )
        }
    }

    private static func compact(_ text: String, maxLength: Int = 140) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        if singleLine.count <= maxLength {
            return singleLine
        }
        return String(singleLine.prefix(maxLength)) + "…"
    }
}

public typealias NetworkCommandRunner = @Sendable (_ path: String, _ args: [String], _ timeout: TimeInterval) -> CommandResult

/// Zero-permission Trusted Network policy based on default gateway IP + ARP MAC address.
/// Avoids macOS Location Services permission (required for SSID/BSSID) and resists simple SSID spoofing.
/// Stores only one-way SHA-256 hashes (no raw router MAC/IP written to disk).
public final class TrustedNetworkStore: @unchecked Sendable {
    public static let defaultCommandTimeout: TimeInterval = 3.0

    public static var defaultConfigURL: URL {
        GuardState.appSupportDirectory.appendingPathComponent("trusted_networks.json")
    }

    public static var configURL: URL {
        defaultConfigURL
    }

    private let fileURL: URL
    private let detector: @Sendable () -> Result<CurrentNetworkInfo, NetworkDetectionError>

    public init(
        configURL: URL? = nil,
        detector: (@Sendable () -> Result<CurrentNetworkInfo, NetworkDetectionError>)? = nil
    ) {
        self.fileURL = configURL ?? Self.defaultConfigURL
        self.detector = detector ?? { Self.detectCurrentNetworkDetailed() }
    }

    public func loadResult() -> Result<TrustedNetworkConfig, Error> {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .success(TrustedNetworkConfig(enabled: false, entries: []))
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let cfg = try decoder.decode(TrustedNetworkConfig.self, from: data)
            return .success(cfg)
        } catch {
            AppLogger.shared.log(
                category: "trusted-network",
                "failed to load \(fileURL.lastPathComponent): \(error.localizedDescription)",
                toStderr: true
            )
            return .failure(error)
        }
    }

    public func load() -> TrustedNetworkConfig {
        switch loadResult() {
        case let .success(cfg):
            return cfg
        case .failure:
            return TrustedNetworkConfig(enabled: false, entries: [])
        }
    }

    public func save(_ config: TrustedNetworkConfig) throws {
        let dir = fileURL.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        try data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func setEnabled(_ enabled: Bool) throws -> TrustedNetworkConfig {
        var cfg = load()
        cfg.enabled = enabled
        try save(cfg)
        return cfg
    }

    public func addCurrentNetworkDetailed() throws -> Result<(config: TrustedNetworkConfig, added: TrustedNetworkEntry), NetworkDetectionError> {
        switch detector() {
        case let .failure(error):
            return .failure(error)
        case let .success(info):
            var cfg = load()
            if let existing = cfg.entries.first(where: { $0.hash == info.hash }) {
                return .success((cfg, existing))
            }
            let entry = TrustedNetworkEntry(
                id: UUID(),
                label: info.displayLabel,
                hash: info.hash,
                addedAt: Date()
            )
            cfg.entries.append(entry)
            try save(cfg)
            return .success((cfg, entry))
        }
    }

    public func addCurrentNetwork() throws -> (config: TrustedNetworkConfig, added: TrustedNetworkEntry)? {
        switch try addCurrentNetworkDetailed() {
        case let .success(result):
            return result
        case .failure:
            return nil
        }
    }

    public func removeEntry(id: UUID) throws -> TrustedNetworkConfig {
        var cfg = load()
        cfg.entries.removeAll { $0.id == id }
        try save(cfg)
        return cfg
    }

    public func clearAll() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Fail-closed check when policy is enabled: corrupt config, unknown, empty, or undetectable networks
    /// block auto-unlock and always return a concrete, actionable diagnostic reason.
    public func isCurrentNetworkAllowed() -> (allowed: Bool, reason: String?) {
        let cfg: TrustedNetworkConfig
        switch loadResult() {
        case let .failure(error):
            return (
                false,
                L10n.t(
                    "신뢰 네트워크 설정 파일(trusted_networks.json) 손상/읽기 실패 — 자동 잠금 해제 차단 중 (\(error.localizedDescription))",
                    "Trusted network config (trusted_networks.json) is corrupt/unreadable — auto-unlock blocked (\(error.localizedDescription))"
                )
            )
        case let .success(loaded):
            cfg = loaded
        }
        guard cfg.enabled else {
            return (true, nil)
        }
        guard !cfg.entries.isEmpty else {
            return (
                false,
                L10n.t(
                    "신뢰 네트워크 목록이 비어 있습니다. (자동 잠금 해제 차단 중 — 네트워크 등록 또는 제한 OFF 필요)",
                    "No trusted networks registered (auto-unlock blocked — add a network or disable the guard)."
                )
            )
        }
        switch detector() {
        case let .failure(error):
            return (false, error.localizedDescription)
        case let .success(info):
            if cfg.entries.contains(where: { $0.hash == info.hash }) {
                return (true, nil)
            }
            return (
                false,
                L10n.t(
                    "미등록 네트워크 환경 (\(info.displayLabel)) — 암호 입력으로 폴백",
                    "Untrusted network (\(info.displayLabel)) — fallback to password"
                )
            )
        }
    }

    // MARK: - Gateway Detection (Zero Location Permission)

    public static func detectCurrentNetwork() -> CurrentNetworkInfo? {
        try? detectCurrentNetworkDetailed().get()
    }

    public static func detectCurrentNetworkDetailed(
        runner: NetworkCommandRunner = { path, args, timeout in
            TrustedNetworkStore.runCommand(path, args, timeout: timeout)
        },
        timeout: TimeInterval = defaultCommandTimeout
    ) -> Result<CurrentNetworkInfo, NetworkDetectionError> {
        let routeCmd = "/sbin/route -n get default"
        let routeRes = runner("/sbin/route", ["-n", "get", "default"], timeout)
        if let err = routeRes.launchError {
            return .failure(.commandLaunchFailed(command: routeCmd, reason: err))
        }
        if routeRes.timedOut {
            return .failure(.commandTimedOut(command: routeCmd, timeoutSeconds: timeout))
        }
        if routeRes.exitCode != 0 {
            return .failure(
                .commandFailed(
                    command: routeCmd,
                    exitCode: routeRes.exitCode,
                    stderr: routeRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            )
        }

        guard let gwIP = parseField(in: routeRes.stdout, key: "gateway:") else {
            return .failure(.missingGateway(routeOutput: routeRes.stdout))
        }
        guard let iface = parseField(in: routeRes.stdout, key: "interface:") else {
            return .failure(.missingInterface(routeOutput: routeRes.stdout))
        }

        let arpRes = runner("/usr/sbin/arp", ["-n", gwIP], timeout)
        var resolvedMAC: String? = nil
        if arpRes.succeeded {
            resolvedMAC = parseMAC(in: arpRes.stdout, matchingIP: gwIP)
        }

        // Fallback: query full ARP table without hostname resolution if targeted lookup failed or was incomplete.
        var lastArpOut = arpRes.stdout
        var lastArpErr = arpRes.stderr
        if resolvedMAC == nil {
            let arpAllRes = runner("/usr/sbin/arp", ["-an"], timeout)
            if arpAllRes.succeeded, let fallbackMAC = parseMAC(in: arpAllRes.stdout, matchingIP: gwIP) {
                resolvedMAC = fallbackMAC
            } else {
                if !arpAllRes.stdout.isEmpty { lastArpOut = arpAllRes.stdout }
                let extraErr: String
                if let launchErr = arpAllRes.launchError {
                    extraErr = "arp -an launch error: \(launchErr)"
                } else if arpAllRes.timedOut {
                    extraErr = "arp -an timed out"
                } else {
                    extraErr = arpAllRes.stderr
                }
                if !extraErr.isEmpty {
                    lastArpErr = [lastArpErr, extraErr].filter { !$0.isEmpty }.joined(separator: "; ")
                }
            }
        }

        guard let mac = resolvedMAC else {
            return .failure(
                .arpLookupFailed(
                    gatewayIP: gwIP,
                    arpOutput: lastArpOut,
                    stderr: lastArpErr
                )
            )
        }

        let hex = computeHash(gatewayIP: gwIP, gatewayMAC: mac)
        let macTail = mac.split(separator: ":").suffix(2).joined(separator: ":").uppercased()
        let label = "GW \(gwIP) · *:\(macTail)"

        return .success(
            CurrentNetworkInfo(
                interface: iface,
                gatewayIP: gwIP,
                gatewayMAC: mac.lowercased(),
                hash: hex,
                displayLabel: label
            )
        )
    }

    public static func computeHash(gatewayIP: String, gatewayMAC: String) -> String {
        let canonical = "\(gatewayIP)|\(gatewayMAC.lowercased())"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Runs a subprocess safely: drains stdout & stderr concurrently to prevent pipe deadlocks,
    /// ensures standard system paths in `PATH`, and enforces a timeout.
    public static func runCommand(
        _ path: String,
        _ args: [String],
        timeout: TimeInterval = defaultCommandTimeout
    ) -> CommandResult {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args

        var env = ProcessInfo.processInfo.environment
        let defaultPaths = "/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            if !existing.contains("/sbin") {
                env["PATH"] = "\(existing):\(defaultPaths)"
            }
        } else {
            env["PATH"] = defaultPaths
        }
        proc.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let doneSemaphore = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            doneSemaphore.signal()
        }

        do {
            try proc.run()
        } catch {
            try? stdoutPipe.fileHandleForReading.close()
            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForWriting.close()
            return CommandResult(
                exitCode: -1,
                stdout: "",
                stderr: "",
                timedOut: false,
                launchError: error.localizedDescription
            )
        }

        // Drain stdout & stderr concurrently so large outputs never deadlock waitUntilExit().
        let ioGroup = DispatchGroup()
        let dataLock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock()
            stdoutData = data
            dataLock.unlock()
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock()
            stderrData = data
            dataLock.unlock()
            ioGroup.leave()
        }

        let waitResult = doneSemaphore.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            proc.terminate()
            if doneSemaphore.wait(timeout: .now() + 0.5) == .timedOut, proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
                _ = doneSemaphore.wait(timeout: .now() + 0.5)
            }
            if ioGroup.wait(timeout: .now() + 0.5) == .timedOut {
                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()
            }
            dataLock.lock()
            let out = String(data: stdoutData, encoding: .utf8) ?? ""
            let err = String(data: stderrData, encoding: .utf8) ?? ""
            dataLock.unlock()
            return CommandResult(
                exitCode: -1,
                stdout: out,
                stderr: err,
                timedOut: true,
                launchError: nil
            )
        }

        if ioGroup.wait(timeout: .now() + 1.0) == .timedOut {
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
        }
        dataLock.lock()
        let out = String(data: stdoutData, encoding: .utf8) ?? ""
        let err = String(data: stderrData, encoding: .utf8) ?? ""
        dataLock.unlock()

        return CommandResult(
            exitCode: proc.terminationStatus,
            stdout: out,
            stderr: err,
            timedOut: false,
            launchError: nil
        )
    }

    public static func parseField(in text: String, key: String) -> String? {
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix(key) {
                let value = line.dropFirst(key.count).trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    public static func parseMAC(in arpOutput: String, matchingIP: String? = nil) -> String? {
        // Example: "? (172.30.1.254) at 60:29:d5:ae:32:e6 on en0 ifscope [ethernet]"
        for rawLine in arpOutput.split(separator: "\n") {
            let line = String(rawLine)
            if let ip = matchingIP, !line.contains("(\(ip))") {
                continue
            }
            guard let atRange = line.range(of: " at ") else { continue }
            let after = line[atRange.upperBound...]
            guard let token = after.split(separator: " ").first else { continue }
            let s = String(token)
            if s == "(incomplete)" || !s.contains(":") { continue }
            let octets = s.split(separator: ":")
            guard octets.count == 6 else { continue }
            let validHex = octets.allSatisfy { octet in
                octet.count >= 1 && octet.count <= 2 && octet.allSatisfy { $0.isHexDigit }
            }
            guard validHex else { continue }
            // Normalize single-digit hex octets (e.g. "0:a:..." -> "00:0a:...").
            let normalized = octets.map { $0.count == 1 ? "0\($0)" : String($0) }.joined(separator: ":").lowercased()
            if normalized.count == 17 {
                return normalized
            }
        }
        return nil
    }
}
