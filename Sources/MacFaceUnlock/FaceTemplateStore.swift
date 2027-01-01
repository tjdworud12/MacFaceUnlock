import CryptoKit
import Foundation
import MacFaceUnlockCore

enum FaceTemplateError: LocalizedError {
    case missingTemplate
    case missingKey
    case emptySamples
    case corruptedCiphertext

    var errorDescription: String? {
        switch self {
        case .missingTemplate:
            return "등록된 얼굴 템플릿이 없습니다. 먼저 `MacFaceUnlock enroll`을 실행하세요."
        case .missingKey:
            return "Keychain에 템플릿 암호화 키가 없습니다. 재등록이 필요합니다."
        case .emptySamples:
            return "유효한 얼굴 특징 샘플이 없습니다."
        case .corruptedCiphertext:
            return "암호화된 얼굴 템플릿 데이터가 손상되었거나 복호화 인증에 실패했습니다."
        }
    }
}

/// Encrypted local face descriptor template.
/// Stores only a pose-normalized geometric ratio vector (no raw images).
struct FaceTemplate: Codable {
    let version: Int
    let createdAt: Date
    let sampleCount: Int
    let meanDescriptor: [Double]
    let maxIntraDistance: Double
}

final class FaceTemplateStore {
    private let keychain: KeychainStore
    private let templateURL: URL

    init(
        keychain: KeychainStore = KeychainStore(),
        templateURL: URL = GuardState.templateFileURL
    ) {
        self.keychain = keychain
        self.templateURL = templateURL
    }

    var hasTemplate: Bool {
        return FileManager.default.fileExists(atPath: templateURL.path)
            && keychain.exists(account: KeychainStore.templateKeyAccount)
    }

    func save(template: FaceTemplate) throws {
        try GuardState.ensureAppSupportDirectory()
        let key = try loadOrCreateSymmetricKey()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext = try encoder.encode(template)

        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw FaceTemplateError.corruptedCiphertext
        }

        try combined.write(to: templateURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: templateURL.path
        )
    }

    func load() throws -> FaceTemplate {
        guard FileManager.default.fileExists(atPath: templateURL.path) else {
            throw FaceTemplateError.missingTemplate
        }
        guard let keyData = try keychain.loadSecret(account: KeychainStore.templateKeyAccount) else {
            throw FaceTemplateError.missingKey
        }
        let key = SymmetricKey(data: keyData)
        let combined = try Data(contentsOf: templateURL)

        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.SealedBox(combined: combined)
        } catch {
            throw FaceTemplateError.corruptedCiphertext
        }

        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(box, using: key)
        } catch {
            throw FaceTemplateError.corruptedCiphertext
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(FaceTemplate.self, from: plaintext)
    }

    func delete() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: templateURL.path) {
            try fm.removeItem(at: templateURL)
        }
        try keychain.deleteSecret(account: KeychainStore.templateKeyAccount)
    }

    private func loadOrCreateSymmetricKey() throws -> SymmetricKey {
        if let existing = try keychain.loadSecret(account: KeychainStore.templateKeyAccount) {
            return SymmetricKey(data: existing)
        }
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        try keychain.saveSecret(keyData, account: KeychainStore.templateKeyAccount)
        return key
    }
}
