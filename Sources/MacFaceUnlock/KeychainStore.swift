import Foundation
import MacFaceUnlockCore
import Security

enum KeychainError: LocalizedError {
    case unexpectedStatus(OSStatus, String)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status, let context):
            let msg = (SecCopyErrorMessageString(status, nil) as String?) ?? "Unknown OSStatus"
            return L10n.t(
                "Keychain 오류 (\(context)): \(status) - \(msg)",
                "Keychain error (\(context)): \(status) - \(msg)"
            )
        case .invalidData:
            return L10n.t(
                "Keychain 데이터가 손상되었거나 UTF-8 디코딩에 실패했습니다.",
                "Keychain data is corrupted or failed UTF-8 decoding."
            )
        }
    }
}

/// Manages macOS login password and AES-GCM template key in the login Keychain.
///
/// Security note:
/// Items are stored with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
/// Tradeoff: While the Mac screen is genuinely locked, macOS Keychain denies reads
/// with `errSecInteractionNotAllowed` (-25308). This prototype intentionally keeps
/// the strict accessibility attribute instead of weakening storage to disk plaintext
/// or an always-readable keychain class. See README.md for details.
final class KeychainStore {
    static let serviceName = "com.macfaceunlock.local"
    static let passwordAccount = "login-password"
    static let templateKeyAccount = "face-template-aes-key"

    private static func baseQuery(account: String) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
    }

    func saveSecret(_ data: Data, account: String) throws {
        let query = Self.baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(updateStatus, "update:\(account)")
        }

        var addQuery = query
        for (k, v) in attributes {
            addQuery[k] = v
        }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus, "add:\(account)")
        }
    }

    func loadSecret(account: String) throws -> Data? {
        var query = Self.baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status, "load:\(account)")
        }
        guard let data = result as? Data else {
            throw KeychainError.invalidData
        }
        return data
    }

    func deleteSecret(account: String) throws {
        let status = SecItemDelete(Self.baseQuery(account: account) as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(status, "delete:\(account)")
        }
    }

    func exists(account: String) -> Bool {
        var query = Self.baseQuery(account: account)
        query[kSecReturnAttributes as String] = false
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    // MARK: - Password convenience

    func savePassword(_ password: String) throws {
        var bytes = Array(password.utf8)
        defer {
            // Best-effort zeroing of temporary UTF-8 buffer.
            for i in bytes.indices { bytes[i] = 0 }
        }
        let data = Data(bytes)
        try saveSecret(data, account: Self.passwordAccount)
    }

    func loadPassword() throws -> String? {
        guard let data = try loadSecret(account: Self.passwordAccount) else {
            return nil
        }
        guard let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return value
    }

    func deletePassword() throws {
        try deleteSecret(account: Self.passwordAccount)
    }

    func hasPassword() -> Bool {
        return exists(account: Self.passwordAccount)
    }
}
