import Foundation

public struct SearchKeyContext: Equatable, Sendable {
    public var keyCode: UInt16
    public var hasCommand: Bool
    public var hasOtherModifier: Bool
    public var inSearchField: Bool
    public var inResults: Bool
    public var isComposing: Bool
    public var hasSearchToken: Bool
    public var keywordEmpty: Bool

    public init(keyCode: UInt16, hasCommand: Bool, hasOtherModifier: Bool,
                inSearchField: Bool, inResults: Bool, isComposing: Bool,
                hasSearchToken: Bool = false,
                keywordEmpty: Bool = true) {
        self.keyCode = keyCode
        self.hasCommand = hasCommand
        self.hasOtherModifier = hasOtherModifier
        self.inSearchField = inSearchField
        self.inResults = inResults
        self.isComposing = isComposing
        self.hasSearchToken = hasSearchToken
        self.keywordEmpty = keywordEmpty
    }
}

public enum SearchKeyRoute: Equatable, Sendable {
    case move(Int)
    case submit
    case reveal
    case quickLook
    case copyPath
    case hide
    case passThrough
    case deleteSearchToken
}

public enum SearchKeyRouter {
    public static func route(_ context: SearchKeyContext) -> SearchKeyRoute {
        guard !context.isComposing else { return .passThrough }

        if context.hasCommand {
            switch context.keyCode {
            case 36, 76: return .reveal
            case 8: return .copyPath
            default: return .passThrough
            }
        }

        guard context.inSearchField || context.inResults, !context.hasOtherModifier else {
            return .passThrough
        }

        switch context.keyCode {
        case 125: return .move(1)
        case 116, 126: return .move(-1)
        case 36, 76: return .submit
        case 49: return context.inSearchField ? .passThrough : .quickLook
        case 51: return context.hasSearchToken && context.keywordEmpty ? .deleteSearchToken : .passThrough
        case 53: return .hide
        default: return .passThrough
        }
    }

}

public struct SearchResultNavigation: Equatable, Sendable {
    public private(set) var isActive = false
    public init() {}

    public mutating func record(_ route: SearchKeyRoute, hasResult: Bool) {
        switch route {
        case .move: isActive = hasResult
        case .quickLook: break
        default: isActive = false
        }
    }

    public mutating func reset() { isActive = false }
}
