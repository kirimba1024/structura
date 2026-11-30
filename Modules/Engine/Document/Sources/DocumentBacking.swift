import Concurrency
import Foundation
import WorldModel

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
    func install(sources: [ColumnAddress: Data], absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation
}

package struct SavedFileChange: Sendable, Equatable {
    package let file: URL
    package let removed: Bool
    package init(file: URL, removed: Bool = false) {
        self.file = file.standardizedFileURL
        self.removed = removed
    }
    package static func merging(_ previous: [Self], with changes: [Self]) -> [Self] {
        var files = Dictionary(uniqueKeysWithValues: previous.map { ($0.file, $0) })
        for change in changes { files[change.file] = change }
        return files.values.sorted { $0.file.path < $1.file.path }
    }
}

package struct SaveInstallation: Sendable {
    package let backing: any DocumentBacking
    package let sources: [ColumnAddress: Data]
    package let files: [SavedFileChange]
    package init(backing: any DocumentBacking, sources: [ColumnAddress: Data], files: [SavedFileChange] = []) {
        self.backing = backing
        self.sources = sources
        self.files = files
    }
}

package struct SaveInstallationFailure: LocalizedError {
    package let installation: SaveInstallation
    package let cause: any Error
    package var errorDescription: String? {
        "Some files were saved. Keep this document open and try saving again. " + cause.localizedDescription
    }
    package init(installation: SaveInstallation, cause: any Error) {
        self.installation = installation
        self.cause = cause
    }
}

package protocol DocumentContext: Sendable {
    var url: URL { get }
    var isWorld: Bool { get }
    var structureVersion: Int? { get }
    var structureEntityColumns: Set<ColumnAddress> { get }
    func growthInfo() throws -> DocumentGrowthInfo
    func editingHeight() throws -> WorldHeight?
    func referenceScope() throws -> ObjectAnchors.Scope
    func validateCreation(_ columns: Set<ColumnAddress>, check: @Sendable () throws -> Void) throws
}

extension DocumentContext {
    package var structureEntityColumns: Set<ColumnAddress> { [] }
    package func referenceScope() throws -> ObjectAnchors.Scope { .structure }
    package func validateCreation(_ columns: Set<ColumnAddress>, check: @Sendable () throws -> Void) throws { try check() }
}

package protocol DocumentBacking: DocumentContext {
    func source(_ address: ColumnAddress) throws -> DocumentSource?
    func checkSources(_ expected: [ColumnAddress: Data]) throws
    func prepare(
        view: DocumentView, sources: [ColumnAddress: Data],
        progress: @Sendable (LoadingStep) -> Void
    ) throws -> any PreparedDocumentSave
}
