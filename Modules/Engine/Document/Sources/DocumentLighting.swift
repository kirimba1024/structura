import Foundation
import Voxel
import WorldModel

extension WorldDocument {
    func prepareLighting(
        _ command: DocumentCommand, snapshot: DocumentView, available: [ColumnAddress: DocumentSource], operation: UUID?
    ) async throws -> (command: DocumentCommand, sources: [ColumnAddress: DocumentSource]) {
        guard !command.pages.isEmpty else { return (command, available) }
        let plan = try await compute.runCancellable { check in
            var before: [ColumnAddress: ChunkColumn] = [:]
            var overlay = snapshot
            overlay.pages = [:]
            var masks: [ColumnAddress: [Int: Data]] = [:]
            for page in command.pages {
                try check()
                let address = page.address.column
                guard let source = available[address] else { throw WorldError.invalid("Local lighting source is unavailable") }
                let original = before[address] ?? snapshot.column(source.column)
                before[address] = original
                guard original.light != nil, let mask = page.after.page.differences(from: original.sections[page.address.y]) else { continue }
                if overlay.pages[address] == nil { overlay.pages[address] = snapshot.pages[address] ?? [:] }
                overlay.pages[address, default: [:]][page.address.y] = page.after
                masks[address, default: [:]][page.address.y] = mask
            }
            let after = try masks.keys.reduce(into: [ColumnAddress: ChunkColumn]()) {
                try check()
                $0[$1] = overlay.column(available[$1]!.column)
            }
            return (update: try LightPropagation.prepare(before: before, after: after, changed: masks, check: check), after: after)
        }
        try checkPreparation(operation, revision: snapshot.revision)
        guard !plan.update.isEmpty else { return (command, available) }
        var sources = available
        let demand = Set(plan.update.columns.flatMap(\.neighbors))
        for address in demand.subtracting(sources.keys).sorted() {
            try checkPreparation(operation, revision: snapshot.revision)
            guard let value = try await source(address, fullyGeneratedOnly: true) else { continue }
            if let expected = archive.sources[address], expected != value.digest {
                throw WorldError.invalid("The source world changed during local lighting; no blocks were changed")
            }
            sources[address] = value
        }
        try checkPreparation(operation, revision: snapshot.revision)
        let inputs = sources
        let height = worldHeight
        let result = try await compute.runCancellable { check in
            let afterColumns = try inputs.mapValues {
                try check()
                return plan.after[$0.column.address] ?? snapshot.column($0.column)
            }
            let patches = try LightPropagation.calculate(plan.update, after: afterColumns, height: height, check: check)
            var prepared = command
            prepared.lighting = patches.keys.sorted().map { address in
                let before = snapshot.lighting[address]
                var patch = before?.patch ?? LightPropagation.Patch(sections: afterColumns[address]?.light ?? [:])
                patch.sections.merge(patches[address]!.sections) { _, new in new }
                patch.issues = Array(Set(patch.issues + patches[address]!.issues)).sorted()
                let sources = Set((before?.sources ?? []) + inputs.keys).sorted()
                return LightChange(column: address, before: before, after: DocumentLightState(patch: patch, sources: sources))
            }
            if prepared.lighting?.isEmpty == true { prepared.lighting = nil }
            return prepared
        }
        try checkPreparation(operation, revision: snapshot.revision)
        return (result, sources)
    }
}
