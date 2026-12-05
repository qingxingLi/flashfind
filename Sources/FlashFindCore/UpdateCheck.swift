import Foundation

public enum UpdateCheck {

    public static let repository = "qingxingLi/flashfind"

    public static var latestReleaseAPI: URL {

        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    public static var releasesPage: URL {
        URL(string: "https://github.com/\(repository)/releases")!
    }

    public typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    public static let live: Transport = { request in
        try await URLSession.shared.data(for: request)
    }

    public struct LatestRelease: Equatable, Sendable {

        public let tag: String

        public let page: URL?

        public init(tag: String, page: URL?) {
            self.tag = tag
            self.page = page
        }
    }

    public enum Outcome: Equatable, Sendable {

        case upToDate(current: String)

        case updateAvailable(latest: String, page: URL?)

        case incomparable(current: String)

        case failed(reason: String)
    }

    public enum Failure: Error, Equatable {
        case httpStatus(Int)
        case malformedResponse

        public var text: String {
            switch self {
            case .httpStatus(403):

                return "GitHub 暂时限制了查询频率，请过一会儿再试"
            case .httpStatus(404):
                return "公开仓里还没有发布版本"
            case .httpStatus(let code):
                return "GitHub 返回了 HTTP \(code)"
            case .malformedResponse:
                return "GitHub 返回的内容看不懂，接口可能变了"
            }
        }
    }

    public static func isComparable(_ version: String) -> Bool {
        numbers(in: version) != nil
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = numbers(in: candidate), let b = numbers(in: current) else { return false }
        for index in 0 ..< max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return isPrerelease(current) && !isPrerelease(candidate)
    }

    static func numbers(in version: String) -> [Int]? {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let dash = text.firstIndex(of: "-") { text = String(text[..<dash]) }
        guard !text.isEmpty else { return nil }
        var result: [Int] = []
        for part in text.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = part.prefix { $0.isNumber }
            guard !digits.isEmpty, let value = Int(digits) else { return nil }
            result.append(value)
        }
        return result.isEmpty ? nil : result
    }

    static func isPrerelease(_ version: String) -> Bool {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        return text.contains("-")
    }

    public static func displayTag(_ tag: String) -> String {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        return text
    }

    public static func parseLatestRelease(_ data: Data) throws -> LatestRelease {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let raw = root["tag_name"] as? String else {
            throw Failure.malformedResponse
        }
        let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { throw Failure.malformedResponse }
        return LatestRelease(tag: tag, page: releasePage(from: root["html_url"] as? String))
    }

    static func releasePage(from raw: String?) -> URL? {
        guard let raw,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    public static func evaluate(current: String,
                                transport: Transport = UpdateCheck.live) async -> Outcome {

        guard isComparable(current) else { return .incomparable(current: current) }

        var request = URLRequest(url: latestReleaseAPI)
        request.httpMethod = "GET"
        request.timeoutInterval = 15

        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        request.setValue("FlashFind/" + current, forHTTPHeaderField: "User-Agent")

        let body: Data
        do {
            let (data, response) = try await transport(request)
            guard let http = response as? HTTPURLResponse else { throw Failure.malformedResponse }
            guard http.statusCode == 200 else { throw Failure.httpStatus(http.statusCode) }
            body = data
        } catch let failure as Failure {
            return .failed(reason: failure.text)
        } catch {
            return .failed(reason: "连不上 GitHub：\(error.localizedDescription)")
        }

        do {
            let latest = try parseLatestRelease(body)
            guard isNewer(latest.tag, than: current) else { return .upToDate(current: current) }
            return .updateAvailable(latest: displayTag(latest.tag), page: latest.page)
        } catch let failure as Failure {
            return .failed(reason: failure.text)
        } catch {
            return .failed(reason: error.localizedDescription)
        }
    }
}

public enum UpdateCheckText {

    public static func button(checking: Bool) -> String {
        checking ? "正在检查…" : "检查更新"
    }

    public static func message(for outcome: UpdateCheck.Outcome) -> String {
        switch outcome {
        case .upToDate(let current):
            return "已是最新版本（\(current)）。"
        case .updateAvailable(let latest, _):
            return "有新版本 \(latest) 可以下载。"
        case .incomparable(let current):
            return "当前是\(current)，没有可比较的版本号。"
        case .failed(let reason):
            return "检查失败：\(reason)"
        }
    }

    public static func linkTitle(for outcome: UpdateCheck.Outcome) -> String? {
        switch outcome {
        case .updateAvailable: return "前往下载"
        case .failed: return "打开发布页"
        case .upToDate, .incomparable: return nil
        }
    }

    public static func link(for outcome: UpdateCheck.Outcome) -> URL? {
        switch outcome {
        case .updateAvailable(_, let page): return page ?? UpdateCheck.releasesPage
        case .failed: return UpdateCheck.releasesPage
        case .upToDate, .incomparable: return nil
        }
    }
}
