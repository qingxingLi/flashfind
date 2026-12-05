public struct TourRunToken: Sendable, Equatable {
    public private(set) var generation: UInt64 = 0

    public init() {}

    @discardableResult
    public mutating func begin() -> UInt64 {
        generation &+= 1
        return generation
    }

    public mutating func invalidate() {
        generation &+= 1
    }

    public func accepts(_ token: UInt64) -> Bool {
        token != 0 && token == generation
    }
}
