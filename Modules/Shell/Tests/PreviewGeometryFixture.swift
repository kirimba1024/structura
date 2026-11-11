import Assets
import Concurrency
import Document
import Foundation
import Meshing
import Voxel
import WorldModel

enum PreviewGeometryFixture {
    private static let pool = WorkPool(name: "Preview fixture geometry", count: 1)

    static func build(_ edits: [RegionEdit], columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) async throws -> PreviewGeometry {
        let groups = try await pool.runCancellable { check in try EditPreview.groups(edits, check: check) }
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-preview/" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let prepared = try await document.prepareEdit(edits, label: "Test preview", context: Set(columns.keys))
        return try await pool.runCancellable { check in
            try EditPreview.geometry(groups, before: prepared.before, after: prepared.after, materials: materials, check: check)
        }
    }
}
