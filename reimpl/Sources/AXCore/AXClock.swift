import Foundation

public protocol AXClock {
    func now() -> Date
}

public struct AXSystemClock: AXClock {
    public init() {}
    public func now() -> Date { Date() }
}

public struct AXFixedClock: AXClock {
    public let date: Date
    public init(date: Date) { self.date = date }
    public func now() -> Date { date }
}
