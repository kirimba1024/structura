import Foundation

enum RecoveryValidation {
    static func sources(_ expected: [ColumnAddress: Data],in backing: DocumentPersistence) throws {
        let current = try backing.reloaded()
        let worldVersion: Int?
        if case .world(let world) = current,expected.values.contains(where: { DocumentSource.vacantVersion($0) != nil }) {
            worldVersion = try AnvilReader(world: world).growthVersion().version
        } else { worldVersion = nil }
        for (address,digest) in expected {
            let source = try current.source(address)
            let absentVersion = DocumentSource.vacantVersion(digest)
            let matches = source?.digest == digest || source == nil && absentVersion != nil && absentVersion == worldVersion
            guard matches else { throw WorldError.invalid("Chunk \(address.x), \(address.z) changed on disk after this document was opened. Nothing was recovered; reopen the document before using Recover") }
        }
    }

    static func check(_ edit: RegionEdit,in current: ChunkColumn) throws {
        guard let expected = edit.recoveryExpected else { return }
        guard current.dataVersion == expected.dataVersion else { throw WorldError.invalid("The document version changed after the recovery preview. Reopen Recover before applying") }
        let objects = Dictionary(uniqueKeysWithValues: current.blockEntities.map { ($0.position,$0) })
        let before = Dictionary(uniqueKeysWithValues: expected.objects.map { ($0.position,$0) })
        let size = expected.size
        for i in expected.indices.indices where expected.indices[i] != BlockClipboard.omitted {
            let local = BlockPosition(x: i % size.x,y: i/(size.x*size.z),z: i/size.x % size.z)
            let p = BlockPosition(x: edit.selection.lower.x+local.x,y: edit.selection.lower.y+local.y,z: edit.selection.lower.z+local.z)
            guard p.column == current.address else { continue }
            let state = current.sections[p.section]?.state(p.x & 15,p.y & 15,p.z & 15) ?? BlockFill.air
            guard state == expected.palette[Int(expected.indices[i])],objects[p] == before[local]?.moved(to: p) else {
                throw WorldError.invalid("Block \(p.x), \(p.y), \(p.z) changed after the recovery preview. Nothing was recovered; reopen Recover before applying")
            }
        }
        if edit.removeEntities {
            let roots = try EntityTree.roots(current.entities).filter { try edit.selection.contains(EntityTree.block($0)) }
            let wanted = try EntityTree.translated(expected.entities ?? [],by: edit.selection.lower.vector)
            guard roots == wanted else { throw WorldError.invalid("Creatures changed after the recovery preview. Nothing was recovered; reopen Recover before applying") }
        }
    }
}
