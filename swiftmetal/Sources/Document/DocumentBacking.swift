import Foundation

struct DocumentGrowthInfo: Sendable {
    let version: Int
    let height: WorldHeight
}

protocol PreparedDocumentSave: Sendable {
    func release()
    func install(sources: [ColumnAddress: Data],absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation
}

struct SaveInstallation: Sendable {
    let backing: any DocumentBacking
    let sources: [ColumnAddress: Data]
}

protocol DocumentBacking: Sendable {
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
