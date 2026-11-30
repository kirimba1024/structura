import WorldModel

package protocol TerrainDestination: Sendable {
    func install(_ packets: [TerrainPacket], removing: Set<ColumnAddress>, documentRevision: UInt64) async throws -> UInt64?
    func invalidate(_ addresses: Set<ColumnAddress>, documentRevision: UInt64) async
    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) async -> Set<ColumnAddress>
}

extension TerrainDestination {
    package func install(_ packets: [TerrainPacket], documentRevision: UInt64) async throws -> UInt64? {
        try await install(packets, removing: [], documentRevision: documentRevision)
    }
    package func install(_ packet: TerrainPacket) async throws -> UInt64? { try await install([packet], documentRevision: 0) }
}
