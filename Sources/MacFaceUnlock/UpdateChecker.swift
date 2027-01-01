import Foundation
import MacFaceUnlockCore

enum UpdateCheckResult: Sendable {
    case upToDate(current: String, latest: String)
    case updateAvailable(current: String, latest: String, url: URL)
    case failed(String)
}

/// Checks GitHub Releases API for newer versions without any custom backend server.
/// Uses unauthenticated requests (60 req/hr/IP); automatic silent checks ignore network/rate-limit errors.
final class UpdateChecker: Sendable {
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/tjdworud12/MacFaceUnlock/releases/latest")!
    static let fallbackReleasesPage = URL(string: "https://github.com/tjdworud12/MacFaceUnlock/releases")!

    static var currentVersion: String {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, !v.isEmpty {
            return v
        }
        return "0.4.0"
    }

    private struct GitHubReleaseResponse: Decodable {
        let tag_name: String
        let html_url: String
    }

    func check(currentVersion: String = UpdateChecker.currentVersion) async -> UpdateCheckResult {
        var req = URLRequest(url: Self.latestReleaseAPI)
        req.timeoutInterval = 8
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacFaceUnlock/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                return .failed(L10n.t("응답 형식을 확인할 수 없습니다.", "Unable to verify server response."))
            }
            if http.statusCode == 403 {
                return .failed(L10n.t("GitHub API 호출 한도 초과 (잠시 후 다시 시도)", "GitHub API rate limit exceeded. Try again later."))
            }
            guard (200...299).contains(http.statusCode) else {
                return .failed(L10n.t("업데이트 확인 실패 (HTTP \(http.statusCode))", "Update check failed (HTTP \(http.statusCode))."))
            }

            let decoded = try JSONDecoder().decode(GitHubReleaseResponse.self, from: data)
            let latest = Self.normalize(decoded.tag_name)
            let current = Self.normalize(currentVersion)
            let url = URL(string: decoded.html_url) ?? Self.fallbackReleasesPage

            if Self.compare(latest, current) > 0 {
                return .updateAvailable(current: current, latest: latest, url: url)
            }
            return .upToDate(current: current, latest: latest)
        } catch {
            return .failed(L10n.t("네트워크 오류: \(error.localizedDescription)", "Network error: \(error.localizedDescription)"))
        }
    }

    private static func normalize(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Returns 1 if a > b, -1 if a < b, 0 if equal (numeric semver comparison).
    static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(pa.count, pb.count)
        for i in 0..<count {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb ? 1 : -1 }
        }
        return 0
    }
}
