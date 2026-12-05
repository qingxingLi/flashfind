import Foundation

public struct NASSourceConfig: Codable, Identifiable, Hashable {
    public enum Vendor: String, Codable, CaseIterable, Identifiable {
        case synology, qnap, ugreen, fnos, webdav, smb, generic, openlist
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .synology: return "群晖 Synology"
            case .qnap: return "威联通 QNAP"
            case .ugreen: return "绿联 UGREEN"
            case .fnos: return "飞牛 fnOS"
            case .webdav: return "WebDAV"
            case .smb: return "SMB / CIFS"
            case .generic: return "其他 NAS"
            case .openlist: return "OpenList"
            }
        }
        public var symbol: String {
            switch self {
            case .synology: return "externaldrive.connected.to.line.below"
            case .qnap: return "server.rack"
            case .ugreen: return "externaldrive"
            case .fnos: return "externaldrive.badge.icloud"
            case .webdav: return "globe"
            case .smb: return "network"
            case .generic: return "questionmark.circle"
            case .openlist: return "cloud"
            }
        }

        public var shortTitle: String {
            switch self {
            case .synology: return "群晖"
            case .qnap: return "威联通"
            case .ugreen: return "绿联"
            case .fnos: return "飞牛"
            case .webdav: return "WebDAV"
            case .smb: return "SMB"
            case .generic: return "网络存储"
            case .openlist: return "OpenList"
            }
        }

        public static let selectableVendors: [Vendor] = [.synology, .fnos, .openlist]

        public enum AdapterStatus: Sendable {
            case deviceVerified
            case portedUnverified
            case retired
            case notPorted
        }

        public var adapterStatus: AdapterStatus {
            switch self {
            case .synology, .webdav, .openlist, .fnos: return .deviceVerified
            case .qnap, .ugreen: return .portedUnverified
            case .smb, .generic: return .notPorted
            }
        }

        public var defaultInsecureHTTP: Bool {
            switch self {
            case .qnap, .fnos, .ugreen: return true
            case .synology, .webdav, .smb, .generic, .openlist: return false
            }
        }

        public var allowsPlainHTTPChoice: Bool { self != .synology }

        public enum LoginMethod: Sendable, Equatable {
            case accountPassword
            case browserAuthorization
        }

        public var loginMethod: LoginMethod {
            self == .fnos ? .browserAuthorization : .accountPassword
        }

        public var requiresAccountPassword: Bool { loginMethod == .accountPassword }

        public var allowsBasePath: Bool { self == .webdav }

        public var hasNativeSearch: Bool {
            switch self {
            case .synology, .qnap, .ugreen, .openlist, .fnos: return true
            case .webdav, .smb, .generic: return false
            }
        }

        public var exposesSMBShares: Bool {
            self != .openlist && self != .fnos
        }

        public var nativelySupported: Bool {
            hasNativeSearch && adapterStatus == .deviceVerified
        }

        public var hasAdapter: Bool {
            switch adapterStatus {
            case .deviceVerified, .portedUnverified: return true
            case .retired, .notPorted: return false
            }
        }

        public var upstreamAdapter: String? {
            switch self {
            case .synology: return "SynologyAdapter"
            case .qnap: return "QnapAdapter"
            case .ugreen: return "UGreenAdapter"
            case .fnos: return "FnOSAdapter"
            case .webdav: return "WebDavAdapter"
            case .smb: return "SmbAdapter"
            case .generic: return nil
            case .openlist: return nil
            }
        }

        public var supportMessage: String {
            switch adapterStatus {
            case .deviceVerified:
                return hasNativeSearch
                    ? "支持服务端原生搜索，连接后即可在共享目录内搜索文件。"
                    : "可以连接，但这个协议本身不提供服务端搜索，搜索能力受协议限制。"
            case .portedUnverified:
                return hasNativeSearch
                    ? "\(title) 的适配器已经接进闪寻，但还没在真机上验证过。可以先连试试；如果这个型号或固件的接口不一样，可能会连不上——真机结果会用来校准适配器。"
                    : "\(title) 的适配器已经接进闪寻，但还没在真机上验证过，而且这个协议不提供服务端搜索。可以先连试试。"
            case .retired:
                return "\(title) 的适配器已经下线：既有实现与真实设备的协议不符，选它连不上。要连这个设备，请改用它能提供的标准协议（多数是 WebDAV）。"
            case .notPorted:
                if let adapter = upstreamAdapter {
                    return "\(title) 的原生搜索还没接进闪寻。MyNAS 上游已经有 \(adapter)，移植过来就能用；现在可以先把地址与账号存下来。"
                }
                return "\(title) 现在还没有可用的原生搜索接入方式，资料可以先保存。"
            }
        }

        public var serviceHint: String {
            switch self {
            case .fnos:
                return "填飞牛管理口的地址与端口（常见 5666，出厂多为明文 HTTP）。连接时会打开浏览器让你在飞牛页面登录并授权——飞牛没有账号密码直连这条路。要连它 5005 上的 WebDAV 文件服务，请改选「WebDAV」。"
            case .webdav:
                return "填 WebDAV 服务自己的地址与端口。端点不在站点根时（OpenList / Alist 在 /dav）再填下面的「路径」。多数设备只提供明文 HTTP：如果浏览器里访问的是 http://，请把下面的协议开关切到明文。"
            case .openlist:
                return "填 OpenList 网站本身的地址与端口（默认 5244）——不是 WebDAV 那个 /dav 端点。用 OpenList 的账号登录。「搜索位置」要勾具体的存储：这个服务按目录检索，不勾任何存储就搜不到东西。"
            case .synology:
                return "填 DSM 的地址与端口（走 HTTPS，证书固定），用 NAS 账号登录即可。"
            case .qnap, .ugreen:
                return "填设备管理口的地址与端口（这类设备的管理口出厂多为明文 HTTP，协议开关已按此默认打开）。"
            case .smb:
                return "SMB 只用于打开文件，不参与索引搜索。要能搜，需要另配上面几种类型之一。"
            case .generic:
                return "先用上面最接近的类型试；都不行时地址与账号可以先存下来。"
            }
        }

        public var connectionFooter: String {
            switch self {
            case .synology:
                return "在浏览器打开 DSM 管理页面，地址栏里的就是地址与端口。群晖常见端口是 5001（HTTPS）。"
            case .openlist:
                return "在浏览器打开 OpenList 网站，地址栏里的地址与端口就是这里要填的（默认 http://…:5244）。"
            case .qnap, .ugreen:
                return "在浏览器打开设备的管理页面，地址栏里的就是地址与端口（这类管理口出厂多为明文 HTTP）。"
            case .webdav:
                return "填能在浏览器里列出文件的那个地址。路径见上面的「路径」框。"
            case .smb:
                return "填提供 SMB 共享的那台机器的地址与端口（默认 445）。"
            case .fnos:
                return "填飞牛管理口的地址与端口（常见 5666）。搜索走管理口的文件索引，打开结果靠同主机的 SMB 共享。"
            case .generic:
                return "填这台设备的地址与端口。不确定就先存下来。"
            }
        }
    }

    public var id: String
    public var name: String
    public var vendor: Vendor
    public var host: String
    public var port: Int
    public var username: String

    public var usePlainHTTP: Bool?

    public var usesPlainHTTP: Bool { usePlainHTTP ?? vendor.defaultInsecureHTTP }

    public var basePath: String?

    public var effectiveBasePath: String {
        guard vendor.allowsBasePath else { return "" }
        return BasePathField.parse(basePath ?? "") ?? ""
    }

    public mutating func adoptVendor(_ newVendor: Vendor) {
        vendor = newVendor
        usePlainHTTP = nil
        basePath = nil
        host = ""
        port = 0
        username = ""
    }

    public var scopes: [String]
    public var scope: String { scopes.first ?? "" }
    public var certificateSHA256: String
    public var allowExpiredCertificate: Bool
    public var enabled: Bool
    public var smbUsername: String?
    public var rememberPassword: Bool

    public init(id: String = UUID().uuidString, name: String = "", vendor: Vendor = .synology,
                host: String = "", port: Int = 0, username: String = "", scope: String = "", scopes: [String]? = nil,
                certificateSHA256: String = "", allowExpiredCertificate: Bool = false,
                enabled: Bool = true, smbUsername: String? = nil, rememberPassword: Bool = true,
                basePath: String? = nil) {
        self.id = id
        self.name = name
        self.vendor = vendor
        self.host = host
        self.port = port
        self.username = username
        let resolved = scopes ?? (scope.isEmpty ? [] : [scope])
        var seen = Set<String>()
        self.scopes = resolved.filter { !$0.isEmpty && seen.insert($0).inserted }
        self.certificateSHA256 = certificateSHA256
        self.allowExpiredCertificate = allowExpiredCertificate
        self.enabled = enabled
        self.smbUsername = smbUsername
        self.rememberPassword = rememberPassword
        self.basePath = basePath
    }

    public var credentialAccount: String { CredentialAccount.source(id) }

    public var credentialIdentity: CredentialIdentity {
        CredentialIdentity(host: hostName, port: effectivePort, username: username)
    }

    public var sourceID: String { Self.protocolIdentifier(for: id) }

    private static let allowedIdentifierCharacters: Set<Character> = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")

    public static func protocolIdentifier(for rawID: String) -> String {
        let direct = String(rawID.prefix(48))
        if !direct.isEmpty, direct.allSatisfy({ allowedIdentifierCharacters.contains($0) }) { return direct }
        let cleaned = rawID.map { allowedIdentifierCharacters.contains($0) ? $0 : "-" }
        return "nas_" + String(cleaned.prefix(48))
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? vendor.title : trimmed
    }

    public var hostName: String { EndpointProbe.host(of: host) ?? "" }

    public var saveBlockingReason: String? {
        var normalized = self
        normalized.normalizeHost()
        if normalized.hostName.isEmpty { return "请填写 NAS 地址" }
        guard normalized.vendor.requiresAccountPassword else { return nil }
        if normalized.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写 NAS 账号"
        }
        return nil
    }

    public func hasSameConnection(as other: NASSourceConfig) -> Bool {
        var mine = self
        var theirs = other
        mine.name = ""
        theirs.name = ""
        return mine == theirs
    }

    public var hasPort: Bool { (1...65535).contains(port) }

    public static func portFromHost(_ text: String) -> Int? {
        splitHost(text).port
    }

    public var effectivePort: Int {
        if hasPort { return port }
        return Self.portFromHost(host) ?? 0
    }

    public var hasEffectivePort: Bool { (1...65535).contains(effectivePort) }

    public func hasSameEndpoint(as other: NASSourceConfig) -> Bool {
        hostName == other.hostName && username == other.username
    }

    public var isSearchConfigured: Bool {
        !hostName.isEmpty && hasEffectivePort && accountConfigured
            && !scopes.isEmpty
            && scopes.allSatisfy { $0.hasPrefix("/") && $0 != "/" }
    }

    public var isConnectConfigured: Bool {
        !hostName.isEmpty && hasEffectivePort && accountConfigured
    }

    private var accountConfigured: Bool {
        !vendor.requiresAccountPassword
            || !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func splitHost(_ text: String) -> (host: String, port: Int?, path: String?) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where t.lowercased().hasPrefix(scheme) {
            t = String(t.dropFirst(scheme.count)); break
        }
        var path: String?
        if let slash = t.firstIndex(of: "/") {
            path = String(t[slash...])
            t = String(t[..<slash])
        }
        if let at = t.lastIndex(of: "@") { t = String(t[t.index(after: at)...]) }
        var port: Int?
        if let colon = t.lastIndex(of: ":") {
            let digits = t[t.index(after: colon)...]
            if !digits.isEmpty, digits.allSatisfy({ $0.isNumber }),
               let value = Int(digits), (1...65535).contains(value) {
                port = value
                t = String(t[..<colon])
            }
        }
        return (t, port, path)
    }
}

public extension NASSourceConfig {
    mutating func normalizeHost() {
        let (hostText, portValue, path) = Self.splitHost(host)
        if vendor.allowsBasePath, let path, let derived = BasePathField.parse(path) {
            basePath = derived
        }
        if let portValue { port = portValue }
        host = hostText
    }
}
