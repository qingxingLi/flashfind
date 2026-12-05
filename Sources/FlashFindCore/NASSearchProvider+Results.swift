import Foundation

extension NASSearchProvider {

    func failureMessage(state: ProviderSearchState, kind: String?, apiCode: Int?, reason: String? = nil) -> String? {
        switch state {
        case .completed, .searching: return nil
        case .cancelled: return "\(config.displayName)：搜索已取消"
        case .truncated: return "\(config.displayName)：结果超过上限，只显示了前一部分；把搜索词写得更具体可以看全"
        case .limitedTraversal: return "\(config.displayName)：该设备没有服务端搜索，已改为逐层查找（较慢，可能不完整）"
        case .needsAuth: return "\(config.displayName)：登录已过期，请在「搜索来源」里重新连接后再搜"
        case .timedOut: return "\(config.displayName)：搜索超时（超过 \(queryBudgetMs / 1000) 秒）；可在设置里调大「NAS 搜索等待上限」"
        case .degraded: return "\(config.displayName)：暂时不可用，请稍后重试"
        case .blocked: return "继续输入以搜索 \(config.displayName)"
        case .deviceBusy:
            return "\(config.displayName)：设备暂时没有给出结果（搜索服务未就绪，短时间内连续搜索后常见）。请等十几秒再搜一次。"
        case .failed:
            return "\(config.displayName)：搜索失败——\(NASSearchFailureText.describe(kind: kind, apiCode: apiCode, reason: reason))"
        }
    }

    func skippedNote(unparsed: Int, duplicates: Int) -> String? {
        var parts: [String] = []
        if unparsed > 0 { parts.append("有 \(unparsed) 条结果因格式异常被跳过") }
        if duplicates > 0 { parts.append("有 \(duplicates) 条重复的结果已合并") }
        guard !parts.isEmpty else { return nil }
        return "\(config.displayName)：\(parts.joined(separator: "；"))（其余结果不受影响）"
    }


    var webOrigin: WebOrigin? {
        WebOrigin(scheme: config.usesPlainHTTP ? "http" : "https",
                  host: config.hostName, port: resolvedPort)
    }

    public func result(_ m: [String: Any], query: String = "", now: Date = Date()) -> SearchResult? {
        guard let path = m["path"] as? String, locatorSnapshot.contains(path: path),
              let name = m["name"] as? String, let id = m["id"] as? String,
              m["sourceID"] as? String == source.id else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0 == "@eaDir" || $0 == "#recycle" || $0 == "@Recycle" }),
              !path.contains("\0") else { return nil }
        var row = SearchResult(id: id, name: name, relativePath: path, sourceID: source.id,
                               sourceName: source.displayName,
                               kind: m["fileType"] as? String == "folder" ? "directory" : "file",
                               size: (m["size"] as? NSNumber)?.int64Value, localURL: nil)
        row.fileType = m["fileType"] as? String ?? "file"
        row.sourceType = .nas; row.isOnline = true
        if let date = m["modifiedDate"] as? String {
            row.modifiedDate = DeviceTimestamp.parse(date)
        }
        let evaluation = SearchMatch.evaluate(name: name, path: path, query: query)
        row.rank = evaluation.grade.legacyRank
        row.score = SearchRanking.score(match: evaluation.value, modified: row.modifiedDate, now: now)
        if let target = m["openTarget"] as? [String: Any], target["kind"] as? String == "smbLocation",
           target["host"] as? String == config.hostName,
           let share = target["share"] as? String, !share.isEmpty,
           let segments = target["relativeSegments"] as? [String],
           locatorSnapshot.smbSharesFromDevice || locatorSnapshot.shares.contains(share) {
            var c = URLComponents()
            c.scheme = "smb"; c.host = config.hostName
            c.path = "/" + share + "/" + segments.joined(separator: "/")
            if let url = c.url { row.openTarget = .smbLocation(url) }
        }
        let pathEqualityRequired = !locatorSnapshot.smbSharesFromDevice
        if let target = m["openTarget"] as? [String: Any], target["kind"] as? String == "webLocation",
           let raw = target["url"] as? String, let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
           webOrigin?.admits(url) == true,
           url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
           !pathEqualityRequired || url.path == path {
            row.openTarget = .webURL(url)
            row.canOpen = true
        }
        return row
    }
}
