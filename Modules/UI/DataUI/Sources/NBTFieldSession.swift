import PixelUI
import Meshing
import Formats
import Document
import Concurrency
import WorldModel
import Foundation
import Observation

@Observable @MainActor  package final class NBTFieldSession {
    package private(set) var root: NBT?
    package private(set) var rows: [NBTRow] = []
    package private(set) var problem = ""
    package private(set) var source: String?
    private var generation: UInt64 = 0
    private let worker: WorkPool

    package init(worker: WorkPool) { self.worker = worker }

    package func refresh(_ text: String,expanded: Set<[NBTPath.Component]>,search: String,paths: [[NBTPath.Component]]? = nil,allExpanded: Bool = false) async {
        generation &+= 1
        let ticket = generation,cached = source == text ? root : nil
        do {
            let result = try await worker.runCancellable { check in
                let root = try cached ?? SNBT.decode(text,check: check)
                let rows = try search.isEmpty ? NBTOutline.rows(root,expanded: expanded,paths: paths,allExpanded: allExpanded,check: check) : NBTOutline.matches(root,text: search,paths: paths,check: check)
                return (root,rows)
            }
            guard generation == ticket,!Task.isCancelled else { return }
            source = text; root = result.0; rows = result.1; problem = ""
        } catch is CancellationError {}
        catch {
            guard generation == ticket,!Task.isCancelled else { return }
            source = nil; root = nil; rows = []
            problem = text.isEmpty ? "Inspect a block or find creatures to see their fields." : "The NBT text has an error: \(error.localizedDescription)"
        }
    }

    package func replacing(_ text: String,at path: [NBTPath.Component],with draft: String,player: Bool) async throws -> String {
        let cached = source == text ? root : nil
        let result = try await worker.runCancellable { check in
            let root = try cached ?? SNBT.decode(text,check: check)
            if player,let rule = NBTFieldRule.player(path),let value = NBTPath(components: path).value(in: root) {
                try rule.validate(NBTOutline.value(draft,like: value))
            }
            let updated = try NBTOutline.replacing(root,at: path,text: draft)
            try check()
            return try SNBT.encode(updated)
        }
        try Task.checkCancellation()
        return result
    }
}

@Observable @MainActor package final class NBTTreeInput {
    package struct Field {
        package let id = UUID()
        package var row: NBTRow
        package var draft: String
        package let source: String
        package var inline: Bool
        package var feedback = ""
    }

    package var field: Field?

    package init() {}

    package func choose(_ row: NBTRow,value: NBT,source: String,inline: Bool = false) {
        field = Field(row: row,draft: NBTOutline.editingText(value),source: source,inline: inline)
    }

    package func refresh(_ root: NBT?,source: String) {
        guard let field else { return }
        guard let root,let value = NBTPath(components: field.row.path).value(in: root) else { self.field = nil; return }
        if field.source == source { self.field?.row = NBTOutline.row(value,path: field.row.path) }
        else { choose(NBTOutline.row(value,path: field.row.path),value: value,source: source) }
    }

    package func replacing(_ field: Field,using fields: NBTFieldSession,player: Bool) async throws -> String? {
        guard field.row.editable,self.field?.id == field.id,self.field?.draft == field.draft else { return nil }
        let updated = try await fields.replacing(field.source,at: field.row.path,with: field.draft,player: player)
        guard !Task.isCancelled,self.field?.id == field.id,self.field?.draft == field.draft else { return nil }
        self.field?.inline = false
        self.field?.feedback = player ? "Updated \(field.row.pathText); Save player accepts it" : "Updated \(field.row.pathText); Preview NBT shows it"
        return updated
    }
}
