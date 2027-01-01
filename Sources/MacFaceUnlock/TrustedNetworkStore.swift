import CryptoKit
import Foundation

struct TrustedNetworkEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let label: String
    let hash: String
    let addedAt: Date
}

struct TrustedNetworkConfig: Codable {
    var enabled: Bool
    var entries: [TrustedNetworkEntry]
}

struct CurrentNetworkInfo: Sendable {
    let interface: String
    let gatewayIP: String
    let gatewayMAC: String
    let hash: String
    let displayLabel: String
}

/// Zero-permission Trusted Network policy based on default gateway IP + ARP MAC address.
/// Avoids macOS Location Services permission (required for SSID/BSSID) and resists simple SSID spoofing.
/// Stores only one-way SHA-256 hashes (no raw router MAC/IP written to disk).
final class TrustedNetworkStore {
    static var configURL: URL {
        GuardState.appSupportDirectory.appendingPathComponent("trusted_networks.json")
    }

    func load() -> TrustedNetworkConfig {
        guard let data = try? Data(contentsOf: Self.configURL) else {
            return TrustedNetworkConfig(enabled: false, entries: [])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(TrustedNetworkConfig.self, from: data))
            ?? TrustedNetworkConfig(enabled: false, entries: [])
    }

    func save(_ config: TrustedNetworkConfig) throws {
        try GuardState.ensureAppSupportDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(config)
        let url = Self.configURL
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func setEnabled(_ enabled: Bool) throws -> TrustedNetworkConfig {
        var cfg = load()
        cfg.enabled = enabled
        try save(cfg)
        return cfg
    }

    func addCurrentNetwork() throws -> (config: TrustedNetworkConfig, added: TrustedNetworkEntry)? {
        guard let info = Self.detectCurrentNetwork() else {
            return nil
        }
        var cfg = load()
        if let existing = cfg.entries.first(where: { $0.hash == info.hash }) {
            return (cfg, existing)
        }
        let entry = TrustedNetworkEntry(
            id: UUID(),
            label: info.displayLabel,
            hash: info.hash,
            addedAt: Date()
        )
        cfg.entries.append(entry)
        try save(cfg)
        return (cfg, entry)
    }

    func removeEntry(id: UUID) throws -> TrustedNetworkConfig {
        var cfg = load()
        cfg.entries.removeAll { $0.id == id }
        try save(cfg)
        return cfg
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: Self.configURL)
    }

    /// Fail-closed check when policy is enabled: unknown or offline networks block auto-unlock.
    func isCurrentNetworkAllowed() -> (allowed: Bool, reason: String?) {
        let cfg = load()
        guard cfg.enabled else {
            return (true, nil)
        }
        guard !cfg.entries.isEmpty else {
            return (false, L10n.t("신뢰 네트워크 목록이 비어 있습니다.", "No trusted networks registered."))
        }
        guard let info = Self.detectCurrentNetwork() else {
            return (false, L10n.t("현재 네트워크(게이트웨이)를 확인할 수 없습니다.", "Current network gateway could not be detected."))
        }
        if cfg.entries.contains(where: { $0.hash == info.hash }) {
            return (true, nil)
        }
        return (false, L10n.t("미등록 네트워크 환경 (\(info.displayLabel)) — 암호 입력으로 폴백", "Untrusted network (\(info.displayLabel)) — fallback to password"))
    }

    // MARK: - Gateway Detection (Zero Location Permission)

    static func detectCurrentNetwork() -> CurrentNetworkInfo? {
        guard let routeOut = runCommand("/sbin/route", ["-n", "get", "default"]),
              let gwIP = parseField(in: routeOut, key: "gateway:"),
              let iface = parseField(in: routeOut, key: "interface:") else {
            return nil
        }

        let arpOut = runCommand("/usr/sbin/arp", ["-n", gwIP]) ?? ""
        guard let mac = parseMAC(in: arpOut) else {
            return nil
        }

        let canonical = "\(gwIP)|\(mac.lowercased())"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let macTail = mac.split(separator: ":").suffix(2).joined(separator: ":").uppercased()
        let label = "GW \(gwIP) · *:\(macTail)"

        return CurrentNetworkInfo(
            interface: iface,
            gatewayIP: gwIP,
            gatewayMAC: mac.lowercased(),
            hash: hex,
            displayLabel: label
        )
    }

    private static func runCommand(_ path: String, _ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private static func parseField(in text: String, key: String) -> String? {
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(key) {
                let value = line.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    private static func parseMAC(in arpOutput: String) -> String? {
        // Example: "? (172.30.1.254) at 60:29:d5:ae:32:e6 on en0 ifscope [ethernet]"
        guard let atRange = arpOutput.range(of: " at ") else { return nil }
        let after = arpOutput[atRange.upperBound...]
        guard let token = after.split(separator: " ").first else { return nil }
        let s = String(token)
        if s == "(incomplete)" || !s.contains(":") { return nil }
        // Normalize single-digit hex octets (e.g. "0:a:..." -> "00:0a:...").
        let normalized = s.split(separator: ":").map { $0.count == 1 ? "0\($0)" : String($0) }.joined(separator: ":")
        return normalized.count == 17 ? normalized : nil
    }
}
