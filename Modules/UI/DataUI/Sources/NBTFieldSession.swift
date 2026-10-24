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
    private var source: String?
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
        let cached = source == text ? root : nil,ticket = generation
        let result = try await worker.runCancellable { check in
            let root = try cached ?? SNBT.decode(text,check: check)
            if player,let rule = NBTFieldRule.player(path),let value = NBTPath(components: path).value(in: root) {
                try rule.validate(NBTOutline.value(draft,like: value))
            }
            let updated = try NBTOutline.replacing(root,at: path,text: draft)
            try check()
            return (try SNBT.encode(updated),updated)
        }
        try Task.checkCancellation()
        if generation == ticket,source == text { source = result.0; root = result.1 }
        return result.0
    }
}
