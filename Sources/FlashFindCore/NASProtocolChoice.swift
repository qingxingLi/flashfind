import Foundation

public enum NASProtocolChoice: String, CaseIterable, Identifiable, Sendable {
    case https
    case plainHTTP

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .https: return "加密 HTTPS"
        case .plainHTTP: return "明文 HTTP"
        }
    }

    public init(usesPlainHTTP: Bool) {
        self = usesPlainHTTP ? .plainHTTP : .https
    }

    public var usesPlainHTTP: Bool { self == .plainHTTP }
}
