import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

extension WorldDocument {
    package func edit(_ edits: [RegionEdit], label: String, id: UUID) async throws -> DocumentChange {
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        let prepared = try await preparation(edits, label: label, operation: id)
        return try await accept(prepared.edit, id: id)
    }

    package func prepareEdit(
        _ edits: [RegionEdit], label: String, context: Set<ColumnAddress>? = nil, countClearedBlocks: Bool = false
    ) async throws -> DocumentEditPreparation {
        try await preparation(edits, label: label, context: context, countClearedBlocks: countClearedBlocks)
    }

    package func matches(_ prepared: PreparedDocumentEdit) -> Bool {
        !saveBarrier && prepared.document == preparationIdentity && prepared.revision == view.revision
    }

    package func apply(_ prepared: PreparedDocumentEdit, id: UUID) async throws -> DocumentChange? {
        try begin(id)
        defer {
            finishOperation(id)
            committing = false
        }
        guard matches(prepared) else { return nil }
        if prepared.command.quarantine != nil, let backing = persistence {
            try await files.run { try backing.checkSources(prepared.sources) }
            try check(id)
            guard matches(prepared) else { return nil }
        }
        for address in prepared.sources.keys.sorted() {
            try check(id)
            guard
                let source = try await source(address)
                    ?? prepared.command.created?[address].map({ DocumentSource.vacant($0.address, version: $0.dataVersion) }),
                source.digest == prepared.sources[address]
            else {
                throw WorldError.invalid("The source world changed after the preview; no blocks were changed")
            }
            try checkWriteVersion(source.column)
        }
        return try await accept(prepared, id: id)
    }

    package func prepareQuarantineRemoval(_ record: QuarantinedRecord, expectedSource: Data? = nil) async throws -> PreparedDocumentEdit {
        let snapshot = view
        let address = record.column
        try checkPreparation(nil, revision: snapshot.revision)
        guard let backing = persistence, backing.isWorld, let source = try await source(address) else {
            throw WorldError.invalid("The quarantined source is unavailable; reopen the world")
        }
        try checkWriteVersion(source.column)
        if let expectedSource, expectedSource != source.digest {
            throw WorldError.invalid("The source changed after this record was inspected; reopen the world before removing it")
        }
        if record.folder == "entities" {
            guard let version = record.dataVersion, JavaWriteSupport.worldVersions.contains(version) else {
                throw WorldError.invalid(
                    "This entity container has an unknown, older or newer DataVersion and is read-only. Its original NBT remains preserved")
            }
        }
        guard source.column.isFullyGenerated else { throw WorldError.invalid("This chunk is still being generated and is read-only") }
        if let expected = archive.sources[address], expected != source.digest {
            throw WorldError.invalid("The source world changed; reopen it before removing a record")
        }
        let sources = [address: source.digest]
        try await files.run { try backing.checkSources(sources) }
        try checkPreparation(nil, revision: snapshot.revision)
        let base = snapshot.baselines[address] ?? source.column
        guard (snapshot.column(source.column).quarantined ?? []).contains(record) else {
            throw WorldError.invalid("This quarantined record changed; reload Issues before removing it")
        }
        let patch = try await compute.run { try QuarantinePatch.removing(record, from: base, previous: snapshot.quarantine[address]) }
        try checkPreparation(nil, revision: snapshot.revision)
        var command = DocumentCommand(label: "Remove quarantined record", selection: record.selection(in: base), changedBlocks: 0, pages: [])
        command.quarantine = QuarantineChange(column: address, before: snapshot.quarantine[address], after: patch)
        return PreparedDocumentEdit(
            document: preparationIdentity, revision: snapshot.revision, command: command, sources: sources, capturedSources: [:], placedEntityID: nil,
            clearedBlockCount: nil)
    }

    private func preparation(
        _ edits: [RegionEdit], label: String, operation id: UUID? = nil, context: Set<ColumnAddress>? = nil, countClearedBlocks: Bool = false
    ) async throws -> DocumentEditPreparation {
        guard let selection = edits.last?.selection else { throw WorldError.invalid("Invalid edit request") }
        _ = try EditLimits.validate(edits)
        let changesBlocks = edits.contains(where: \.changesBlocks)
        let updatesConnections = edits.contains(where: \.updatesConnections)
        if updatesConnections {
            guard edits.count == 1 else {
                throw WorldError.invalid("Automatic block connections need one plain Paint or Erase stroke")
            }
        }
        let snapshot = view
        var expectedSources = archive.sources
        var capturedSources: [ColumnAddress: Data] = [:]
        for edit in edits {
            guard let requirement = edit.sourceRequirement else { continue }
            guard requirement.document == preparationIdentity, !requirement.sources.isEmpty,
                snapshot.dependencies(in: requirement.selection) == requirement.dependencies
            else {
                throw WorldError.invalid("The captured source changed; cancel this preview and select again")
            }
            for (address, digest) in requirement.sources {
                if let expected = expectedSources[address], expected != digest {
                    throw WorldError.invalid("The captured source changed; no blocks were changed")
                }
                expectedSources[address] = digest
                capturedSources[address] = digest
            }
        }
        try checkPreparation(id, revision: snapshot.revision)
        for edit in edits {
            try edit.clipboard?.validate()
        }
        let destinationDimension: String?
        if edits.contains(where: { $0.clipboard?.entities?.isEmpty == false }) {
            destinationDimension = try await referenceScope().dimension
            try checkPreparation(id, revision: snapshot.revision)
        } else {
            destinationDimension = nil
        }
        let (placements, inputs, columns) = try await compute.runCancellable { check in
            let placements = try edits.map { edit in
                try check()
                let nodes: [NBT]
                if let replacement = edit.entityReplacement {
                    try WorldEntity.validateRoots(replacement.roots, dataVersion: replacement.dataVersion)
                    nodes = replacement.roots
                } else {
                    nodes = try EntityTree.translated(
                        edit.clipboard?.entities ?? [], by: edit.selection.lower.vector, copy: !edit.preserveEntityIDs,
                        dataVersion: edit.clipboard?.dataVersion, scope: edit.entityScope, destinationDimension: destinationDimension)
                }
                if edit.clipboard == nil {
                    guard try nodes.allSatisfy({ try edit.selection.contains(EntityTree.block($0)) }) else {
                        throw WorldError.invalid("Entity placement extends beyond the selected bounds")
                    }
                }
                if edit.entityReplacement != nil {
                    guard
                        try nodes.allSatisfy({
                            let point = try EntityTree.block($0)
                            return edit.affectedShape.contains(point, in: edit.selection, thickness: edit.thickness) && edit.cells?.contains(point) != false
                        })
                    else { throw WorldError.invalid("Entity placement extends beyond the selected area") }
                }
                return nodes
            }
            let inputs = try EditPreparation.Inputs(edits: edits, placements: placements, check: check)
            let columns = try EditLimits.validate(edits, created: Set(inputs.entities.flatMap { $0.keys }))
            return (placements, inputs, columns)
        }
        try checkPreparation(id, revision: snapshot.revision)
        if worldHeight == nil, let documentContext = self.context, documentContext.isWorld {
            worldHeight = try await files.run { try documentContext.editingHeight() }
        }
        try checkPreparation(id, revision: snapshot.revision)
        let originalBounds = bounds
        var grownBounds = originalBounds
        if let originalBounds {
            var expanded = originalBounds
            for (index, edit) in edits.enumerated() where edit.expandsStructure {
                if let extent = inputs.bounds[index] { expanded = expanded.union(extent) }
            }
            if expanded != originalBounds { try expanded.validateDocument() }
            grownBounds = expanded
        }
        var created: [ColumnAddress: ChunkColumn] = [:]
        if let originalBounds, let grownBounds, grownBounds != originalBounds {
            guard let version = self.context?.structureVersion else { throw WorldError.invalid("This document cannot grow while building") }
            let existing = changesBlocks ? [] : Set(originalBounds.columns)
            for address in grownBounds.columns where !existing.contains(address) {
                try checkPreparation(id, revision: snapshot.revision)
                if try await source(address) == nil { created[address] = DocumentSource.vacant(address, version: version).column }
            }
        }
        for (index, edit) in edits.enumerated() {
            guard let extent = inputs.bounds[index] else { continue }
            if let worldHeight {
                guard extent.lower.y >= worldHeight.minimum, extent.upper.y < worldHeight.maximum else {
                    throw WorldError.invalid("The edit is outside this dimension’s height range")
                }
            }
            if let bounds = edit.expandsStructure ? grownBounds : originalBounds {
                guard bounds.contains(extent.lower), bounds.contains(extent.upper) else {
                    throw WorldError.invalid("The edit extends beyond this structure. Keep the selection inside the document bounds")
                }
            }
        }
        var results: [ColumnAddress: PreparedColumnEdit] = [:]
        var available: [ColumnAddress: DocumentSource] = [:]
        var sources: [ColumnAddress: Data] = [:]
        var captured: [ColumnAddress: ChunkColumn] = [:]
        let validatesBlocks = self.context?.isWorld == true && changesBlocks
        let requiresVerifiedBlockData = self.context?.isWorld != false
        for address in columns {
            try checkPreparation(id, revision: snapshot.revision)
            guard let source = try await source(address) ?? created[address].map({ DocumentSource.vacant($0.address, version: $0.dataVersion) }) else {
                throw WorldError.invalid("Column \(address.x), \(address.z) is unavailable; no blocks were changed")
            }
            try checkPreparation(id, revision: snapshot.revision)
            guard source.column.isFullyGenerated else {
                throw WorldError.invalid(
                    "Chunk \(address.x), \(address.z) is still being generated. Its terrain is available for viewing; no edits were applied")
            }
            try checkWriteVersion(source.column)
            if let expected = expectedSources[address], expected != source.digest {
                throw WorldError.invalid("The source world changed; no blocks were changed")
            }
            sources[address] = source.digest
            available[address] = source
            if context != nil { captured[address] = source.column }
            let changed = try await compute.runCancellable { check in
                let registry = validatesBlocks ? try JavaBlockRegistry.schema(dataVersion: source.column.dataVersion) : nil
                return try EditPreparation.column(
                    source.column, view: snapshot, edits: edits, placements: placements, inputs: inputs, blockRegistry: registry,
                    requiresVerifiedBlockData: requiresVerifiedBlockData, countClearedBlocks: countClearedBlocks, check: check)
            }
            results[address] = changed
        }
        if updatesConnections {
            let initialResults = results
            let initialSources = available
            let connectionBounds = grownBounds ?? originalBounds
            let changedMasks = try await compute.runCancellable { check -> [ColumnAddress: [Int: Data]] in
                var masks: [ColumnAddress: [Int: Data]] = [:]
                for (address, result) in initialResults {
                    let original = snapshot.column(initialSources[address]!.column)
                    for page in result.pages {
                        try check()
                        if let mask = page.after.page.differences(from: original.sections[page.address.y]) {
                            masks[address, default: [:]][page.address.y] = mask
                        }
                    }
                }
                return masks
            }
            let demand = try await compute.runCancellable { check in
                try HorizontalConnections.columns(changed: changedMasks, bounds: connectionBounds, check: check)
            }
            for address in demand.subtracting(available.keys).sorted() {
                try checkPreparation(id, revision: snapshot.revision)
                guard let source = try await source(address) ?? created[address].map({ DocumentSource.vacant($0.address, version: $0.dataVersion) }) else {
                    continue
                }
                if let expected = expectedSources[address], expected != source.digest {
                    throw WorldError.invalid("The source world changed; no blocks were changed")
                }
                available[address] = source
                sources[address] = source.digest
                if context != nil { captured[address] = source.column }
            }
            let connectionSources = available
            let corrections = try await compute.runCancellable { check in
                var after = snapshot
                for result in initialResults.values {
                    for page in result.pages {
                        after.pages[page.address.column, default: [:]][page.address.y] = page.after
                    }
                }
                let columns = connectionSources.mapValues { after.column($0.column) }
                let before = connectionSources.mapValues { snapshot.column($0.column) }
                return try HorizontalConnections.corrections(
                    in: columns, before: before, changed: changedMasks, edits: edits,
                    bounds: connectionBounds, allowsUnverifiedChests: !requiresVerifiedBlockData, check: check)
            }
            if !corrections.edits.isEmpty {
                let combined = edits + corrections.edits
                _ = try EditLimits.validate(combined)
                let combinedPlacements: [[NBT]] = placements + Array(repeating: [], count: corrections.edits.count)
                let combinedInputs = try await compute.runCancellable { check in
                    try EditPreparation.Inputs(edits: combined, placements: combinedPlacements, check: check)
                }
                for address in Set(corrections.edits.flatMap { $0.selection.columns }).sorted() {
                    try checkPreparation(id, revision: snapshot.revision)
                    let source = available[address]!
                    try checkWriteVersion(source.column)
                    let changed = try await compute.runCancellable { check in
                        let registry = validatesBlocks ? try JavaBlockRegistry.schema(dataVersion: source.column.dataVersion) : nil
                        return try EditPreparation.column(
                            source.column, view: snapshot, edits: combined, placements: combinedPlacements,
                            inputs: combinedInputs, blockRegistry: registry, requiresVerifiedBlockData: requiresVerifiedBlockData,
                            countClearedBlocks: countClearedBlocks, check: check)
                    }
                    results[address] = changed
                }
            }
            if !corrections.dependencies.isEmpty {
                let untagged = results
                results = try await compute.runCancellable { check in
                    let dependencyPages = corrections.dependencyPages.flatMap { address, sections in
                        sections.map { PageAddress(column: address, y: $0) }
                    }
                    let affectedPages = Set(corrections.blocks.map { PageAddress(column: $0.column, y: $0.section) }).union(dependencyPages)
                    return try untagged.mapValues { result in
                        let tagged = try result.pages.map { page -> PageChange in
                            try check()
                            guard affectedPages.contains(page.address) else { return page }
                            var patch = page.after
                            patch.sourceDependencies = (patch.sourceDependencies ?? []).union(corrections.dependencies)
                            return PageChange(address: page.address, before: page.before, after: patch)
                        }
                        return PreparedColumnEdit(pages: tagged, entities: result.entities, count: result.count, clearedBlocks: result.clearedBlocks)
                    }
                }
            }
        }
        let ordered = results.keys.sorted().map { results[$0]! }
        let pages = ordered.flatMap(\.pages)
        let entityChanges = ordered.compactMap(\.entities)
        let count = ordered.reduce(0) { $0 + $1.count }
        try checkPreparation(id, revision: snapshot.revision)
        let extents = inputs.bounds.compactMap { $0 }
        let commandSelection =
            !changesBlocks
            ? extents.dropFirst().reduce(extents.first ?? selection) { $0.union($1) }
            : edits.last?.affectedSelection ?? extents.last ?? selection
        var command = DocumentCommand(
            label: label, selection: commandSelection, changedBlocks: count, pages: pages, entities: entityChanges.isEmpty ? nil : entityChanges)
        if grownBounds != originalBounds, let originalBounds, let grownBounds {
            command.extent = StructureExtentChange(before: originalBounds, after: grownBounds)
            if !created.isEmpty { command.created = created }
            for (address, column) in created { sources[address] = DocumentSource.vacant(address, version: column.dataVersion).digest }
        }
        let lit = try await prepareLighting(command, snapshot: snapshot, available: available, operation: id)
        command = lit.command
        for (address, value) in lit.sources {
            sources[address] = value.digest
            if context != nil { captured[address] = value.column }
        }
        if let context {
            let sparseClipboard = edits.contains { $0.clipboardWriteColumns != nil }
            for address in context.subtracting(captured.keys).sorted() {
                try checkPreparation(id, revision: snapshot.revision)
                captured[address] = try await source(address, fullyGeneratedOnly: sparseClipboard)?.column
            }
            try checkPreparation(id, revision: snapshot.revision)
        }
        if !capturedSources.isEmpty, let backing = persistence {
            let expected = capturedSources
            try await files.run { try backing.checkSources(expected) }
            try checkPreparation(id, revision: snapshot.revision)
        }
        let prepared = PreparedDocumentEdit(
            document: preparationIdentity, revision: snapshot.revision, command: command, sources: sources, capturedSources: capturedSources,
            placedEntityID: placements.first(where: { !$0.isEmpty })?.first.flatMap(EntityIdentity.init),
            clearedBlockCount: countClearedBlocks ? ordered.reduce(0) { $0 + $1.clearedBlocks } : nil)
        guard context != nil else { return DocumentEditPreparation(edit: prepared, before: [:], after: [:]) }
        let result = try await previewColumns(for: prepared, originals: captured, snapshot: snapshot)
        try checkPreparation(id, revision: snapshot.revision)
        return result
    }

    package func extendPreviewContext(
        _ preparation: DocumentEditPreparation, with columns: Set<ColumnAddress>, fullyGeneratedOnly: Bool
    ) async throws -> DocumentEditPreparation {
        let addresses = columns.subtracting(preparation.before.keys)
        guard !addresses.isEmpty else { return preparation }
        guard matches(preparation.edit) else { throw CancellationError() }
        let snapshot = view
        var originals: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses.sorted() {
            try checkPreparation(nil, revision: snapshot.revision)
            originals[address] = try await source(address, fullyGeneratedOnly: fullyGeneratedOnly)?.column
        }
        try checkPreparation(nil, revision: snapshot.revision)
        guard !originals.isEmpty else { return preparation }
        let additional = try await previewColumns(for: preparation.edit, originals: originals, snapshot: snapshot)
        try checkPreparation(nil, revision: snapshot.revision)
        return DocumentEditPreparation(
            edit: preparation.edit, before: preparation.before.merging(additional.before) { _, new in new },
            after: preparation.after.merging(additional.after) { _, new in new })
    }

    private func previewColumns(
        for prepared: PreparedDocumentEdit, originals: [ColumnAddress: ChunkColumn], snapshot: DocumentView
    ) async throws -> DocumentEditPreparation {
        let previewCommand = prepared.command
        return try await compute.runCancellable { check in
            var preview = snapshot
            preview.pages = originals.keys.reduce(into: [:]) { $0[$1] = snapshot.pages[$1] }
            preview.entities = originals.keys.reduce(into: [:]) { $0[$1] = snapshot.entities[$1] }
            for change in previewCommand.pages where originals[change.address.column] != nil {
                try check()
                preview.pages[change.address.column, default: [:]][change.address.y] = change.after
            }
            for change in previewCommand.entities ?? [] where originals[change.column] != nil {
                try check()
                preview.entities[change.column] = change.after
            }
            for change in previewCommand.lighting ?? [] where originals[change.column] != nil {
                preview.lighting[change.column] = change.after
            }
            let before = try originals.mapValues {
                try check()
                return snapshot.column($0)
            }
            let after = try originals.mapValues {
                try check()
                return preview.column($0)
            }
            return DocumentEditPreparation(edit: prepared, before: before, after: after)
        }
    }

    func checkPreparation(_ id: UUID?, revision: UInt64) throws {
        try Task.checkCancellation()
        if let id { try check(id) } else if saveBarrier || view.revision != revision { throw CancellationError() }
    }

    func checkWriteVersion(_ column: ChunkColumn) throws {
        guard context?.isWorld == true, !JavaWriteSupport.worldVersions.contains(column.dataVersion) else { return }
        throw WorldError.invalid(
            "Chunk \(column.address.x), \(column.address.z) uses DataVersion \(column.dataVersion) and is read-only. World editing supports Java 1.18–\(MinecraftTarget.name); export a selection to edit it separately"
        )
    }

    private func accept(_ prepared: PreparedDocumentEdit, id: UUID) async throws -> DocumentChange {
        try check(id)
        if !prepared.capturedSources.isEmpty, let backing = persistence {
            try await files.run { try backing.checkSources(prepared.capturedSources) }
            try check(id)
            guard prepared.revision == view.revision else { throw CancellationError() }
        }
        let command = prepared.command
        guard command.changedBlocks > 0 || command.quarantine != nil else {
            return DocumentChange(view: view, affected: [], changedBlocks: 0, label: "No change")
        }
        var next = archive
        append(command, to: &next)
        var sources = archive.sources
        sources.merge(prepared.sources) { _, new in new }
        let retained = Set(view.baselines.keys).union(view.digests.keys).union(view.created.keys)
        var used = next.commands.reduce(into: retained) { $0.formUnion($1.columns) }
        for state in view.lighting.values { used.formUnion(state.sources) }
        for pages in view.pages.values { for patch in pages.values { used.formUnion(patch.sourceDependencies ?? []) } }
        for command in next.commands {
            for change in command.lighting ?? [] {
                used.formUnion(change.before?.sources ?? [])
                used.formUnion(change.after.sources)
            }
            for page in command.pages {
                used.formUnion(page.before?.sourceDependencies ?? [])
                used.formUnion(page.after.sourceDependencies ?? [])
            }
        }
        next.sources = sources.filter { used.contains($0.key) }
        var change = try await commit(next, command: command, id: id)
        change.placedEntityID = prepared.placedEntityID
        change.commandID = command.identifier
        return change
    }
}
