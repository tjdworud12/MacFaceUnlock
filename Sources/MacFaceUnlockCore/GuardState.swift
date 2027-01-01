import Foundation

/// Persists non-secret operational state for failure lockout & cooldown.
/// Never stores passwords, face templates, or raw camera frames.
public struct GuardState: Codable, Sendable {
    public static let maxConsecutiveFailures = 3
    public static let defaultCooldownSeconds: TimeInterval = 5 * 60

    public var consecutiveFailures: Int
    public var disabled: Bool
    public var cooldownUntil: Date?
    public var lastEvent: String
    public var lastUpdated: Date

    public init(
        consecutiveFailures: Int,
        disabled: Bool,
        cooldownUntil: Date?,
        lastEvent: String,
        lastUpdated: Date
    ) {
        self.consecutiveFailures = consecutiveFailures
        self.disabled = disabled
        self.cooldownUntil = cooldownUntil
        self.lastEvent = lastEvent
        self.lastUpdated = lastUpdated
    }

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("MacFaceUnlock", isDirectory: true)
    }

    public static var stateFileURL: URL {
        appSupportDirectory.appendingPathComponent("state.json")
    }

    public static var templateFileURL: URL {
        appSupportDirectory.appendingPathComponent("template.enc")
    }

    public static func ensureAppSupportDirectory() throws {
        let dir = appSupportDirectory
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    public static func load() -> GuardState {
        let url = stateFileURL
        guard let data = try? Data(contentsOf: url) else {
            return GuardState(
                consecutiveFailures: 0,
                disabled: false,
                cooldownUntil: nil,
                lastEvent: "initialized",
                lastUpdated: Date()
            )
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let state = try? decoder.decode(GuardState.self, from: data) {
            return state
        }
        return GuardState(
            consecutiveFailures: 0,
            disabled: false,
            cooldownUntil: nil,
            lastEvent: "corrupt_state_recovered",
            lastUpdated: Date()
        )
    }

    public func save() throws {
        try Self.ensureAppSupportDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        let url = Self.stateFileURL
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Returns true if verification is currently blocked due to auto-disable or active cooldown.
    public func isBlocked(now: Date = Date()) -> (blocked: Bool, reason: String?) {
        if let until = cooldownUntil {
            if now < until {
                let remaining = Int(ceil(until.timeIntervalSince(now)))
                return (
                    true,
                    L10n.t(
                        "쿨다운 중 (남은 시간: \(remaining)초). 연속 실패로 자동 비활성화됨.",
                        "Cooldown active (\(remaining)s remaining). Auto-disabled after repeated failures."
                    )
                )
            }
            // Cooldown expired — allow verification to resume automatically.
            return (false, nil)
        }
        if disabled {
            return (
                true,
                L10n.t(
                    "연속 실패 \(Self.maxConsecutiveFailures)회로 자동 비활성화됨. 쿨다운 해제 또는 재등록이 필요합니다.",
                    "Auto-disabled after \(Self.maxConsecutiveFailures) consecutive failures. Clear cooldown or re-enroll."
                )
            )
        }
        return (false, nil)
    }

    public mutating func recordSuccess(event: String = "verify_success") {
        consecutiveFailures = 0
        disabled = false
        cooldownUntil = nil
        lastEvent = event
        lastUpdated = Date()
    }

    /// Increments failure counter. At 2 consecutive failures, disables auto-unlock and sets cooldown.
    public mutating func recordFailure(
        event: String,
        cooldownSeconds: TimeInterval = Self.defaultCooldownSeconds
    ) {
        consecutiveFailures += 1
        lastEvent = event
        lastUpdated = Date()
        if consecutiveFailures >= Self.maxConsecutiveFailures {
            disabled = true
            cooldownUntil = Date().addingTimeInterval(cooldownSeconds)
            lastEvent = "\(event)_auto_disabled"
        }
    }

    public mutating func clearLockout() {
        consecutiveFailures = 0
        disabled = false
        cooldownUntil = nil
        lastEvent = "lockout_cleared"
        lastUpdated = Date()
    }
}
