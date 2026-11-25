package enum EntityVersion: Codable, Equatable, Sendable {
    case known(Int)
    case unknown

    package init(_ value: Int?) { self = value.map(Self.known) ?? .unknown }

    package var value: Int? {
        if case .known(let value) = self { return value }
        return nil
    }
}
