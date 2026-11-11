import Foundation
import Voxel
import WorldModel

extension DocumentSource {
    package static func vacant(_ address: ColumnAddress, version: Int) -> Self {
        Self(
            column: ChunkColumn(address: address, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0),
            digest: Data("Structura absent column v1:\(version)".utf8))
    }
    package static func vacantVersion(_ digest: Data) -> Int? {
        let prefix = "Structura absent column v1:"
        guard let text = String(data: digest, encoding: .utf8), text.hasPrefix(prefix), let version = Int(text.dropFirst(prefix.count)),
            (1...Int(Int32.max)).contains(version)
        else { return nil }
        return version
    }
}

extension WorldDocument {
    package func buildingColumn(_ address: ColumnAddress, view snapshot: DocumentView? = nil) async throws -> ChunkColumn? {
        if let column = try await column(address, view: snapshot) { return column }
        guard bounds != nil, let version = context?.structureVersion else { return nil }
        return DocumentSource.vacant(address, version: version).column
    }

    package func source(_ address: ColumnAddress) async throws -> DocumentSource? {
        if let source = try await read(address) { return source }
        if let column = view.created[address] { return .vacant(address, version: column.dataVersion) }
        return nil
    }

    package func growStructure(to extent: BlockSelection, id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        try extent.validateDocument()
        guard let before = bounds, let version = context?.structureVersion,
            extent.contains(before.lower), extent.contains(before.upper)
        else { throw WorldError.invalid("Grow the complete structure without removing existing cells") }
        var created: [ColumnAddress: ChunkColumn] = [:]
        var next = archive
        for address in extent.columns {
            try check(id)
            if try await self.source(address) == nil {
                let vacant = DocumentSource.vacant(address, version: version)
                created[address] = vacant.column
                next.sources[address] = vacant.digest
            }
        }
        guard extent != before else { return DocumentChange(view: view, affected: [], changedBlocks: 0, label: "No change") }
        let command = DocumentCommand(
            label: "Grow structure", selection: extent, changedBlocks: 1, pages: [], created: created,
            extent: StructureExtentChange(before: before, after: extent))
        append(command, to: &next)
        return try await commit(next, command: command, id: id)
    }

    package func createColumns(_ selection: BlockSelection, id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        try selection.validateEdit()
        guard bounds == nil, let context, context.isWorld else { throw WorldError.invalid("Create columns is available in Java worlds") }
        let columns = Set(selection.columns)
        let info = try await files.runCancellable { check in
            let info = try context.growthInfo()
            try context.validateCreation(columns, check: check)
            return info
        }
        guard selection.lower.y >= info.height.minimum, selection.upper.y < info.height.maximum else {
            throw WorldError.invalid("Selection is outside this dimension’s height range")
        }
        var created: [ColumnAddress: ChunkColumn] = [:]
        var next = archive
        for address in selection.columns {
            try check(id)
            if try await source(address) == nil {
                let source = DocumentSource.vacant(address, version: info.version)
                created[address] = source.column
                next.sources[address] = source.digest
            }
        }
        guard !created.isEmpty else { return DocumentChange(view: view, affected: [], changedBlocks: 0, label: "All selected columns already exist") }
        let command = DocumentCommand(label: "Create empty columns", selection: selection, changedBlocks: created.count, pages: [], created: created)
        append(command, to: &next)
        return try await commit(next, command: command, id: id)
    }
}
