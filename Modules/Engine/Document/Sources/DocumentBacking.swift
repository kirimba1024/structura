import Meshing
import Concurrency
import WorldModel
import Foundation

package struct DocumentGrowthInfo: Sendable {
    package let version: Int
    package let height: WorldHeight
    package init(version: Int, height: WorldHeight) {
        self.version = version
        self.height = height
    }
}

package protocol PreparedDocumentSave: Sendable {
    func release()
    func install(sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation
}

package struct SaveInstallation: Sendable {
    package let backing: any DocumentBacking
    package let sources: [ColumnAddress: Data]
    package init(backing: any DocumentBacking, sources: [ColumnAddress: Data]) {
        self.backing = backing
        self.sources = sources
    }
}

package struct SaveInstallationFailure: LocalizedError {
    package let installation: SaveInstallation
    package let cause: any Error
    package var errorDescription: String? {
        "Some files were saved. Keep this document open and try saving again. "+cause.localizedDescription
    }
    package init(installation: SaveInstallation, cause: any Error) {
        self.installation = installation
        self.cause = cause
    }
}

package protocol DocumentBacking: Sendable {
    var url: URL { get }
    var isWorld: Bool { get }
    var structureVersion: Int? { get }
    func source(_ address: ColumnAddress) throws -> DocumentSource?
    func growthInfo() throws -> DocumentGrowthInfo
    func editingHeight() throws -> WorldHeight?
    func checkSources(_ expected: [ColumnAddress: Data]) throws
    func prepare(view: DocumentView,sources: [ColumnAddress: Data],
                 progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave
}
