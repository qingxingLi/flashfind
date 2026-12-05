import Foundation

public enum SearchSourceType: String, Sendable { case local, nas }
public enum SearchOpenTarget: Hashable, Sendable {
    case mountedFile(URL), smbLocation(URL), unavailable
    case webURL(URL)
}
public struct SearchSource: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let type: SearchSourceType
    public let displayName: String
    public init(id: String, name: String, type: SearchSourceType, displayName: String? = nil) {
        self.id=id; self.name=name; self.type=type; self.displayName=displayName ?? name
    }
    public static let local = SearchSource(id: "local_mac", name: "本机", type: .local, displayName: "此 Mac")
    public static let apps = SearchSource(id: "local_apps", name: "应用程序", type: .local, displayName: "应用程序")
    public static func nas(id: String, displayName: String) -> SearchSource {
        SearchSource(id: id, name: displayName, type: .nas, displayName: displayName)
    }

    public static func isLocalResultSource(_ sourceID: String?) -> Bool {
        guard let sourceID else { return true }
        return sourceID == local.id || sourceID == apps.id
    }
}
public enum ProviderSearchState: String, Sendable {
    case searching, completed, cancelled, timedOut, failed, degraded, blocked
    case truncated
    case needsAuth
    case limitedTraversal
    case deviceBusy

    public static func fromCore(_ raw: String?) -> ProviderSearchState {
        switch raw {
        case .some("searching"): return .searching
        case .some("completed"): return .completed
        case .some("cancelled"): return .cancelled
        case .some("timedOut"): return .timedOut
        case .some("truncated"): return .truncated
        case .some("needsAuth"): return .needsAuth
        case .some("limitedTraversal"): return .limitedTraversal
        case .some("deviceBusy"): return .deviceBusy
        case .some("failed"): return .failed
        default: return .failed
        }
    }

    public static func isKnownCoreState(_ raw: String?) -> Bool {
        guard let raw else { return false }
        return fromCore(raw).rawValue == raw
    }
}

public enum NASSearchFailureText {
    public static func describe(kind: String?, apiCode: Int?, reason: String?) -> String {
        if let reason, !reason.isEmpty { return reason }
        return describe(kind: kind, apiCode: apiCode)
    }

    public static let sentences: [String: String] = [
        "AuthenticationFailed": "账号或密码被设备拒绝，请在「搜索来源」里更新凭据",
        "AccountDisabled": "该账号已被设备停用",
        "PasswordLifecycle": "设备要求修改或重新设置密码",
        "NeedsOTP": "设备要求两步验证码；重新连接并填写动态码",
        "OTPRejected": "设备拒绝了这个动态验证码，请重新连接并重新填写",
        "IPBlocked": "设备的防暴力破解已封禁本机地址，请在设备上解封后重试",
        "PermissionDenied": "该账号没有这个目录的权限",
        "SessionExpired": "登录已过期，请在「搜索来源」里重新连接后再搜",
        "NeedsAuth": "登录已过期，请在「搜索来源」里重新连接后再搜",
        "IdentityUnverified": "未能确认账号身份，请重新连接",
        "NetworkFailure": "网络中断或设备没有响应",
        "TimedOut": "设备响应超时",
        "Cancelled": "这次搜索已取消",
        "TLSRejected": "TLS 握手失败：协议或端口可能不对（有些设备的管理口只讲明文 HTTP），请检查连接信息里的协议与端口",
        "HttpFailure": "设备返回了 HTTP 错误响应（与账号密码无关）",
        "HttpDenied": "设备拒绝了这次请求（HTTP 401/403）：登录态可能已失效，或该账号没有这个位置的权限",
        "RedirectRejected": "设备把请求重定向到了别的地址，闪寻已拒绝跟随（常见原因：协议或端口填错）",
        "ResponseTooLarge": "设备返回的响应过大，闪寻已停止读取；请缩小搜索范围",
        "UnsafeEndpoint": "连接地址不符合安全要求：必须是 https，且不能带用户名密码或路径",
        "ProtocolViolation": "设备返回的内容不符合预期（反向代理或登录门户页也可能造成这个现象）",
        "RateLimited": "服务器在限流（请求过多），与账号密码无关；请等几分钟再试",
        "EmptyScope": "已连接，但这个根目录下没有可搜索的文件夹（详见上方说明）",
        "UnexpectedFailure": "闪寻内部处理这次请求时出了意外，请把诊断信息反馈给我们",
        "UnknownFailure": "发生了未归类的错误，请把诊断信息反馈给我们",
        "AdapterUnavailable": "这台设备的适配器还不可用",
        "UnverifiedAdapter": "这个品牌还没有在真机上验证过，连接可能失败",
        "DirectoryUnstable": "搜索过程中目录内容发生了变化，请重试",
        "ResultsNotReady": "设备的搜索服务暂时没准备好结果（短时间内连续搜索后常见），请等一会儿再搜",
        "IncompleteResponse": "设备返回的分页数据不完整，请重新搜索",
        "UnknownSubmission": "搜索已提交但设备没有确认，任务状态不明",
        "TaskNotFound": "搜索任务已被设备清理",
        "PathMissing": "目录在设备上不存在",
        "UnsupportedApi": "该设备固件不支持文件搜索接口",
        "UnsupportedVersion": "该设备固件不支持文件搜索接口",
        "UnsupportedSearchNoFallback": "该设备没有可用的服务端搜索",
        "UnsupportedQuery": "该设备不接受这个搜索词",
        "UnsupportedVendor": "这个品牌还没有对应的接入实现，暂时无法搜索",
        "ScopeDenied": "所选目录不在该账号的可搜索范围内",
        "ScopeUnavailable": "所选目录不在该账号的可搜索范围内",
        "ScopeUnset": "还没有选择这台 NAS 的搜索位置",
        "ResultLimit": "结果超过上限",
        "UnsafeLogicalPath": "设备返回了不安全的路径，已拒绝",
        "UnknownApiError": "设备返回了未知错误",
        "ApiError": "设备返回了一个业务错误",
        "InvalidTrustConfiguration": "证书固定配置不完整或已失效，请在「搜索来源」里删除这个来源后重新添加",
        "ExplicitCertificateConfirmationRequired": "这台设备的证书需要你确认后才能继续，请在连接向导里完成确认",
        "DownloadFailed": "从 NAS 下载文件没有成功，请稍后重试",
        "DownloadUnsupported": "这个来源不支持下载打开",
    ]

    public static let internalKinds: Set<String> = [
        "AuthInProgress", "InputTooLarge", "OriginChanged", "ShuttingDown",
        "SourceExists", "TrustStoreFailure", "UnknownSource", "UnsafeApiPath",
        "UnsafeOpenTarget", "UnsupportedCommand", "UnsupportedFormat", "UnsupportedMode",
    ]

    public static var registeredKinds: Set<String> {
        Set(sentences.keys).union(internalKinds)
    }

    public static func describe(kind: String?, apiCode: Int?) -> String {
        let sentence: String
        if let kind, let hit = sentences[kind] {
            sentence = hit
        } else if let kind {
            sentence = "设备返回了未预期的错误（\(kind)）"
        } else {
            sentence = "设备没有说明原因"
        }
        if let apiCode { return "\(sentence)（设备错误码 \(apiCode)）" }
        if let kind, kind != "UnknownApiError" { return "\(sentence)（错误类型 \(kind)）" }
        return sentence
    }
}
public struct ProviderEvent: Sendable {
    public let queryID: UUID
    public let sourceID: String
    public let results: [SearchResult]
    public let state: ProviderSearchState
    public let message: String?
    public let resultsIncomplete: Bool
    public let reportedTotal: Int?
    public let cleanupState: String?
    public let isMetadataUpdate: Bool

    public var isTerminal: Bool { !isMetadataUpdate && state != .searching }

    public init(queryID: UUID, sourceID: String, results: [SearchResult] = [], state: ProviderSearchState, message: String? = nil, resultsIncomplete: Bool = false, reportedTotal:Int? = nil, cleanupState:String? = nil, isMetadataUpdate:Bool = false) {
        self.queryID=queryID;self.sourceID=sourceID;self.results=results;self.state=state;self.message=message;self.resultsIncomplete=resultsIncomplete;self.reportedTotal=reportedTotal;self.cleanupState=cleanupState;self.isMetadataUpdate=isMetadataUpdate
    }
}
@MainActor public protocol SearchProvider: AnyObject {
    var source: SearchSource { get }
    func search(_ text: String, queryID: UUID, emit: @escaping @MainActor (ProviderEvent) -> Void) async
    func search(_ text: String, queryID: UUID, owner: SearchOwner,
                emit: @escaping @MainActor (ProviderEvent) -> Void) async
    func search(_ text: String, queryID: UUID, owner: SearchOwner,
                rootLimit: SearchRootLimit?,
                emit: @escaping @MainActor (ProviderEvent) -> Void) async
    func cancel(queryID: UUID)
}

extension SearchProvider {
    public func search(_ text: String, queryID: UUID, owner: SearchOwner,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        await search(text, queryID: queryID, emit: emit)
    }

    public func search(_ text: String, queryID: UUID, owner: SearchOwner,
                       rootLimit: SearchRootLimit?,
                       emit: @escaping @MainActor (ProviderEvent) -> Void) async {
        await search(text, queryID: queryID, owner: owner, emit: emit)
    }
}
public enum NASQueryPolicy {
    public static func accepted(_ text: String) -> Bool {
        let text=text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        var count=0
        for scalar in text.unicodeScalars {
            let n=scalar.value
            if (0x3400...0x9fff).contains(n) || (0x20000...0x3134f).contains(n) || (65...90).contains(n) || (97...122).contains(n) || (48...57).contains(n) { count += 1 }
            else if scalar != " " && scalar != "_" && scalar != "-" && scalar != "." { return false }
        }
        return count >= 2
    }
}
