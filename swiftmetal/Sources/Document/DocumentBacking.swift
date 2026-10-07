import Foundation

struct DraftSnapshot: Sendable {
    let archive: DocumentArchive
    let digest: Data
}

enum HistoryLimits {
    static let bytes = 32 << 20
}

protocol HistoryStore: Sendable {
    var file: URL { get }
    func read() throws -> DraftSnapshot?
    func encode(_ archive: DocumentArchive) throws -> Data
    func write(_ archive: DocumentArchive,replacing expected: Data?) throws -> Data
    func write(_ data: Data,replacing expected: Data?) throws -> Data
    func preserve() throws -> String?
}

struct DocumentGrowthInfo: Sendable {
    let version: Int
    let height: WorldHeight
}

protocol DocumentSaveTransaction: Sendable {
    var directory: URL { get }
    func release()
    mutating func checkpoint(_ digest: Data) throws
    mutating func finish(removeStaging: Bool) throws
    func rollback() throws
}

struct SaveInstallation: Sendable {
    var transaction: any DocumentSaveTransaction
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
    func importedHistory() throws -> DraftSnapshot?
    func checkSources(_ expected: [ColumnAddress: Data]) throws
    func prepare(view: DocumentView,sources: [ColumnAddress: Data],draft: any HistoryStore,
                 progress: @Sendable (LoadingStep) -> Void) throws -> any DocumentSaveTransaction
    func install(_ transaction: any DocumentSaveTransaction,sources: [ColumnAddress: Data],
                 absentVersions: [ColumnAddress: Int]) throws -> SaveInstallation
    func schedulePrune(draft: any HistoryStore)
}
