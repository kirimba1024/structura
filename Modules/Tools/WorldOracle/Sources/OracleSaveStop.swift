import Concurrency
import Darwin
import Document
import Foundation
import WorldFiles
import WorldModel

package struct OracleSaveStop: Sendable {
    package let target: String
    package let after: Bool
    private let report: URL

    package init(_ request: String, report: URL) throws {
        let parts = request.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, ["before", "after"].contains(parts[0]), !parts[1].isEmpty else {
            throw WorldError.invalid("Use before|after:RELATIVE_FILE_OR_entities-exchange")
        }
        target = String(parts[1])
        after = parts[0] == "after"
        self.report = report
    }

    package func checkpoint(_ target: String, after: Bool) throws {
        guard self.target == target, self.after == after else { return }
        let record: [String: Any] = ["pid": getpid(), "target": target, "after": after]
        try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys]).write(to: report, options: .atomic)
        guard raise(SIGSTOP) == 0 else { throw WorldError.invalid("Unable to stop at the Save publication boundary") }
        throw WorldError.invalid("The Save publication checkpoint was resumed unexpectedly")
    }
}

package struct OracleSaveBacking: DocumentBacking {
    package let backing: DocumentPersistence
    package let stop: OracleSaveStop
    package var url: URL { backing.url }
    package var isWorld: Bool { backing.isWorld }
    package var structureVersion: Int? { backing.structureVersion }
    package func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    package func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    package func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    package func validateCreation(_ columns: Set<ColumnAddress>, check: @Sendable () throws -> Void) throws {
        try backing.validateCreation(columns, check: check)
    }
    package func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }

    package func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        guard let prepared = try backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite else {
            throw WorldError.invalid("The oracle Save was not prepared as file writes")
        }
        let atomicEntities = prepared.plan?.atomicEntities == true
        let base = url.path + "/"
        func relative(_ file: URL) -> String { String(file.path.dropFirst(base.count)) }
        let targets =
            prepared.writes.filter { !atomicEntities || $0.file.deletingLastPathComponent().lastPathComponent != "entities" }.map { relative($0.file) }
            + (atomicEntities ? ["entities-exchange"] : [])
        guard targets.contains(stop.target) else {
            prepared.release()
            throw WorldError.invalid("The requested publication checkpoint is absent from this Save")
        }
        return DocumentWrite(
            backing: backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan, savedBacking: prepared.savedBacking,
            installFile: { write in
                let target = String(write.file.path.dropFirst(base.count))
                try stop.checkpoint(target, after: false)
                try write.install()
                try stop.checkpoint(target, after: true)
            },
            exchangeDirectory: { stage in
                try stop.checkpoint("entities-exchange", after: false)
                try stage.exchange()
                try stop.checkpoint("entities-exchange", after: true)
            })
    }
}
