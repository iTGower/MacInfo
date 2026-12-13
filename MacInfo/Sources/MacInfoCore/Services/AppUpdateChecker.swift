import AppKit
import Combine
import Foundation

struct GitHubReleaseInfo: Sendable {
    let tagName: String
    let version: String
    let releasePageURL: URL
    let dmgDownloadURL: URL?
}

@MainActor
final class AppUpdateChecker: ObservableObject {
    static let shared = AppUpdateChecker()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(String)
        case updateAvailable(version: String, downloadURL: URL, pageURL: URL)
        case failed(String)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.checking, .checking): return true
            case let (.upToDate(a), .upToDate(b)): return a == b
            case let (.updateAvailable(v1, d1, p1), .updateAvailable(v2, d2, p2)):
                return v1 == v2 && d1 == d2 && p1 == p2
            case let (.failed(a), .failed(b)): return a == b
            default: return false
            }
        }
    }

    @Published private(set) var state: State = .idle

    private let repoAPI: URL = {
        var c = URLComponents()
        c.scheme = "https"
        c.host = "api." + "github.com"
        c.path = "/repos/iTGower/MacInfo/releases/latest"
        return c.url!
    }()
    private let releasesFallback: URL = {
        var c = URLComponents()
        c.scheme = "https"
        c.host = "github.com"
        c.path = "/iTGower/MacInfo/releases"
        return c.url!
    }()
    private let lastCheckKey = "AppUpdateChecker.lastCheckTimestamp"

    func checkIfNeeded() {
        let autoCheck = UserDefaults.standard.object(forKey: "autoCheckUpdates") as? Bool ?? true
        guard autoCheck else { return }
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        if Date().timeIntervalSince1970 - last < 86400 { return }
        checkNow(silent: true)
    }

    func checkNow(silent: Bool = false) {
        if case .checking = state { return }
        if !silent { state = .checking }

        Task {
            do {
                let info = try await fetchLatestRelease()
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
                let current = Self.normalizedVersion(AppInfo.version)
                if Self.isVersion(info.version, newerThan: current) {
                    let targetURL = info.dmgDownloadURL ?? info.releasePageURL
                    self.state = .updateAvailable(
                        version: info.tagName,
                        downloadURL: targetURL,
                        pageURL: info.releasePageURL
                    )
                } else if !silent {
                    self.state = .upToDate(current)
                }
            } catch {
                if !silent {
                    self.state = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func fetchLatestRelease() async throws -> GitHubReleaseInfo {
        var req = URLRequest(url: repoAPI)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 12
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacInfo/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 403 || http.statusCode == 429 {
                return try await fetchLatestReleaseViaWebRedirect()
            }
            guard (200...299).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw URLError(.cannotParseResponse)
        }

        let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesFallback
        let assets = json["assets"] as? [[String: Any]] ?? []
        let dmgURL = Self.pickBestAssetURL(from: assets)

        return GitHubReleaseInfo(
            tagName: tag,
            version: Self.normalizedVersion(tag),
            releasePageURL: htmlURL,
            dmgDownloadURL: dmgURL
        )
    }

    private func fetchLatestReleaseViaWebRedirect() async throws -> GitHubReleaseInfo {
        let latestPage = releasesFallback.appendingPathComponent("latest")
        var req = URLRequest(url: latestPage)
        req.httpMethod = "HEAD"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 12
        req.setValue("MacInfo/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse,
              (200...399).contains(http.statusCode),
              let finalURL = http.url,
              finalURL.path.contains("/releases/tag/"),
              let tag = finalURL.pathComponents.last,
              !tag.isEmpty,
              tag != "latest" else {
            throw URLError(.badServerResponse)
        }

        return GitHubReleaseInfo(
            tagName: tag,
            version: Self.normalizedVersion(tag),
            releasePageURL: finalURL,
            dmgDownloadURL: nil
        )
    }

    nonisolated private static func pickBestAssetURL(from assets: [[String: Any]]) -> URL? {
        #if arch(arm64)
        let preferredSuffix = "-arm64.dmg"
        #else
        let preferredSuffix = "-x86_64.dmg"
        #endif

        var archMatch: URL?
        var universalMatch: URL?
        var anyDmg: URL?

        for asset in assets {
            guard let name = asset["name"] as? String,
                  let urlStr = asset["browser_download_url"] as? String,
                  let url = URL(string: urlStr) else { continue }
            let lower = name.lowercased()
            if lower.hasSuffix(preferredSuffix) {
                archMatch = url
            } else if lower.hasSuffix("-universal.dmg") {
                universalMatch = url
            } else if lower.hasSuffix(".dmg") {
                anyDmg = url
            }
        }
        return archMatch ?? universalMatch ?? anyDmg
    }

    nonisolated static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let noPrefix = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") ? String(trimmed.dropFirst()) : trimmed
        return noPrefix.split(separator: " ").first.map(String.init) ?? noPrefix
    }

    nonisolated static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").compactMap { Int($0) }
        let b = current.split(separator: ".").compactMap { Int($0) }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
