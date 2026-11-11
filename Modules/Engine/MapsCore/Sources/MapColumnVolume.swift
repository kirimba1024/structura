import Meshing
import WorldModel

package struct MapColumnVolume: Sendable {
    private let retained: ChunkColumn
    package var address: ColumnAddress { retained.address }
    package var fingerprint: UInt32 { retained.fingerprint }
    package var pages: [Int: SectionPage] { retained.sections }

    package init(_ column: ChunkColumn) {
        retained = column
    }

    package var byteCount: Int {
        128 + retained.byteCount - retained.sourceBytes
    }

    package func column() -> ChunkColumn {
        retained
    }
}
