protocol TerrainDestination: Sendable {
    func install(_ packet: TerrainPacket) async throws -> UInt64?
    func retain(_ addresses: Set<ColumnAddress>, revision: UInt64) async -> Set<ColumnAddress>
}
