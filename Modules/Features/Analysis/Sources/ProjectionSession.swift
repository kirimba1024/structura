import Assets
import Concurrency
import CoreGraphics
import Document
import Formats
import Foundation
import Meshing
import Observation
import Voxel
import WorldModel

package enum ProjectionScope: Equatable, Sendable {
    case selection, structure
}

@Observable @MainActor package final class ProjectionSession {
    package let presentation = ModelPresentation()
    private struct ContentKey: Equatable {
        let request: Request
        let dependencies: DocumentDependencies
        let materials: Data?
        var documentRevision: UInt64?
        var virtualRevision = 0
        var layers: ProjectionLayers = []
        var coloring: ProjectionColoring = .blocks
    }
    private struct SheetEntry {
        let key: ContentKey
        let sheet: ProjectionSheet
        let images: [CGImage]
        var bytes: Int {
            sheet.views.reduce(0) { $0 + $1.pixels.count * 2 + $1.depths.count * 4 } + (sheet.volumeOverlay?.geometryBytes ?? 0)
                + (sheet.volumeData?.byteCount ?? 0)
        }
    }
    private struct BlockContent: Sendable {
        let value: BlockClipboard
        let materials: Data?
    }
    package struct ProjectedSpace: Sendable {
        let revision: UInt64
        let source: BlockClipboard
        let envelope: StructureEnvelope

        package func matching(_ value: BlockClipboard, revision: UInt64?) -> StructureEnvelope? {
            guard revision == self.revision, value.dataVersion == source.dataVersion, value.hasSameBlocks(as: source),
                Set(value.objects.map(\.position)) == Set(source.objects.map(\.position))
            else { return nil }
            return envelope
        }
    }
    package typealias Request = SelectionRequest

    package var shown: Bool {
        didSet {
            storeSettings()
            if shown != oldValue { refresh() }
        }
    }
    package var mode: SelectionViewMode {
        get { presentation.mode }
        set {
            let previous = presentation.mode
            presentation.mode = newValue
            storeSettings()
            if mode != previous { refresh() }
        }
    }
    package var layers: ProjectionLayers {
        didSet {
            storeSettings()
            if layers != oldValue { refresh() }
        }
    }
    package var coloring: ProjectionColoring {
        didSet {
            storeSettings()
            if coloring != oldValue { refresh() }
        }
    }
    private var ready: SheetEntry?
    private var preparedVolumes: (key: ContentKey, value: ProjectionVolumes)?
    package var sheet: ProjectionSheet? { ready?.sheet }
    package var volumeOverlay: VolumeOverlay? {
        guard mode == .sides, let preparedVolumes, preparedVolumes.key.request == request, preparedVolumes.key.layers == layers,
            preparedVolumes.key.virtualRevision == virtualRevision,
            virtualValue != nil || preparedVolumes.key.dependencies == view.dependencies(in: preparedVolumes.key.request.dependencyBounds),
            preparedVolumes.key.documentRevision == documentRevision
        else { return nil }
        return preparedVolumes.value.overlay
    }
    package func projectedSpace(for request: Request) -> ProjectedSpace? {
        guard let captured, captured.request == request, self.request == request, captured.content.revision == view.revision,
            let preparedVolumes, let envelope = preparedVolumes.value.data.envelope, preparedVolumes.key.request == request,
            preparedVolumes.key.documentRevision == captured.content.revision, preparedVolumes.key.dependencies == captured.content.dependencies,
            preparedVolumes.key.virtualRevision == virtualRevision, virtualValue == nil
        else { return nil }
        return ProjectedSpace(revision: captured.content.revision, source: captured.content.value, envelope: envelope)
    }
    package var images: [CGImage] { ready?.images ?? [] }
    package var model: SelectionModel? { presentation.model }
    package private(set) var composition: SelectionComposition?
    package var modelRevision: Int { presentation.modelRevision }
    private var message = "Select an area to inspect it."
    package private(set) var status: String {
        get { failure ?? message }
        set { message = newValue }
    }
    package private(set) var failure: String? {
        get { presentation.failure }
        set { presentation.failure = newValue }
    }
    package var cachedSheetCount: Int { sheets.count }
    package var cachedSheetBytes: Int { sheets.reduce(0) { $0 + $1.bytes } }

    @discardableResult package func modelFailed(_ error: Error, revision: Int) -> Bool {
        presentation.modelFailed(error, revision: revision)
    }

    package private(set) var running: Bool {
        get { presentation.running }
        set { presentation.running = newValue }
    }
    package var materials: MaterialLibrary? { didSet { refresh() } }
    package var preservesEntityPose = false {
        didSet {
            guard preservesEntityPose != oldValue else { return }
            modelKey = nil
            modelEntityContent = nil
            refresh()
        }
    }
    package var orbit: ModelOrbit {
        get { presentation.orbit }
        set { presentation.orbit = newValue }
    }
    package var rotationPaused: Bool {
        get { presentation.rotationPaused }
        set { presentation.rotationPaused = newValue }
    }
    private let document: WorldDocument
    private let scope: ProjectionScope
    private let persist: @MainActor (PreviewSettings) -> Void
    private let pool: WorkPool
    private var request: Request?
    private var virtualValue: BlockClipboard?
    private var standaloneEntity: WorldEntity?
    private var virtualRevision = 0
    private var view = DocumentView()
    private let work = LatestTask()
    private var modelKey: ContentKey?
    private var modelEntityContent: NBT?
    private var modelEntityMaterials: Data?
    private var modelBlockContent: BlockContent?
    private var captured: (request: Request, content: CapturedSelection)?
    private let capture: (@Sendable (Request) async throws -> CapturedSelection)?
    private var documentRevision: UInt64? { capture == nil || virtualValue != nil ? nil : view.revision }
    private var sheets: [SheetEntry] = []
    package var requestedBounds: BlockSelection? { request?.selection }
    package var isEntity: Bool { request?.entity != nil || virtualValue.map(\.isEntityOnly) == true }

    package func hasReadyModel(for entity: WorldEntity) -> Bool {
        hasReadyModel(matching: modelContent(of: entity))
    }

    private func modelContent(of entity: WorldEntity) -> NBT? {
        preservesEntityPose ? entity.data : Self.previewContent(entity)
    }

    private func hasReadyModel(matching appearance: NBT?) -> Bool {
        return mode == .model && model != nil && appearance != nil && modelEntityContent == appearance
            && modelEntityMaterials == materials?.fingerprint
    }

    package init(
        document: WorldDocument, settings: PreviewSettings = PreviewSettings(), scope: ProjectionScope = .selection, pool: WorkPool? = nil,
        capture: (@Sendable (Request) async throws -> CapturedSelection)? = nil,
        persist: @escaping @MainActor (PreviewSettings) -> Void = { _ in }
    ) {
        self.document = document
        self.pool = pool ?? WorkPool(name: "Selection projections", count: 1)
        self.scope = scope
        self.capture = capture
        self.persist = persist
        shown = settings.shown
        layers = settings.layers
        coloring = settings.coloring
    }

    private func storeSettings() {
        persist(PreviewSettings(shown: shown, mode: mode, layers: layers, coloring: coloring))
    }

    package func update(_ request: Request?, preservingModel: Bool = false) {
        guard request != self.request || virtualValue != nil || standaloneEntity != nil else { return }
        let acceptsPreview = virtualValue != nil && request == self.request && modelBlockContent != nil
        if virtualValue != nil {
            clearReadyContent(preservingModel: preservingModel || acceptsPreview)
        } else if !preservingModel && !Self.sameEntity(self.request?.entity, request?.entity) {
            clearReadyContent()
        }
        virtualValue = nil
        standaloneEntity = nil
        self.request = request
        refresh()
    }

    package func showVirtual(_ value: BlockClipboard, at origin: BlockPosition = .zero, reveal: Bool = true) {
        clearReadyContent(preservingModel: preservesModel(matching: value))
        standaloneEntity = nil
        virtualRevision += 1
        virtualValue = value
        request = Request(selection: value.selection(at: origin))
        captured = nil
        if reveal, !shown {
            shown = true
        } else {
            refresh()
        }
    }

    package func preparePreview(_ message: String = "Preparing exact preview…", matching value: BlockClipboard? = nil) {
        cancel()
        clearReadyContent(preservingModel: value.map { preservesModel(matching: $0) } == true)
        request = nil
        virtualValue = nil
        standaloneEntity = nil
        status = message
    }

    package func showEntity(_ entity: WorldEntity) {
        guard standaloneEntity != entity, let point = try? EntityTree.block(entity.data) else { return }
        if !Self.sameEntity(standaloneEntity ?? request?.entity, entity) { clearReadyContent() }
        virtualRevision += 1
        standaloneEntity = entity
        virtualValue = nil
        request = Request(selection: BlockSelection(point, point), entity: entity)
        captured = nil
        if shown {
            refresh()
        } else {
            shown = true
        }
    }

    package func documentChanged(_ view: DocumentView) {
        guard view.revision >= self.view.revision else { return }
        let changed =
            capture != nil && view.revision != self.view.revision
            || (request.map { self.view.dependencies(in: $0.selection) != view.dependencies(in: $0.selection) } ?? false)
        self.view = view
        if let entity = request?.entity, let identity = EntityIdentity(entity.data),
            let current = view.entities.values.joined().first(where: { EntityIdentity($0.data) == identity }),
            current != entity, let point = try? EntityTree.block(current.data)
        {
            if standaloneEntity != nil { showEntity(current) } else { update(Request(selection: BlockSelection(point, point), entity: current)) }
            return
        }
        if changed, virtualValue == nil { refresh() }
    }

    package func waitUntilIdle() async { await work.wait() }

    private func isCurrent(_ content: CapturedSelection, request: Request, virtual: Bool) async -> Bool {
        if virtual { return true }
        if capture != nil { return await document.revision == content.revision }
        return await document.matches(content.dependencies, in: request.dependencyBounds)
    }

    package func cancel() {
        work.cancel()
        running = false
    }

    private func publish(model value: SelectionModel?, entityContent: NBT? = nil, blockContent: BlockContent? = nil) {
        presentation.publish(value)
        modelEntityContent = entityContent
        modelEntityMaterials = materials?.fingerprint
        modelBlockContent = blockContent
    }

    private func reuseModel(_ model: SelectionModel) {
        presentation.retryModel()
        let summary = Self.summary(model)
        if status != summary { status = summary }
    }

    private func clearReadyContent(preservingModel: Bool = false) {
        ready = nil
        composition = nil
        if !preservingModel, model != nil { publish(model: nil) }
        modelKey = nil
        captured = nil
        sheets = []
        preparedVolumes = nil
    }

    private static func sameEntity(_ first: WorldEntity?, _ second: WorldEntity?) -> Bool {
        guard let first, let second else { return false }
        if let identity = EntityIdentity(first.data) { return EntityIdentity(second.data) == identity }
        return previewContent(first) == previewContent(second)
    }

    private func refresh() {
        work.cancel()
        failure = nil
        guard let request else {
            running = false
            ready = nil
            if model != nil { publish(model: nil) }
            modelKey = nil
            captured = nil
            sheets = []
            preparedVolumes = nil
            status = "Select an area to see it."
            return
        }
        guard shown || scope == .structure && !layers.isEmpty else {
            running = false
            return
        }
        let entityContent = (standaloneEntity ?? request.entity).flatMap { modelContent(of: $0) }
        if let model, hasReadyModel(matching: entityContent) {
            running = false
            reuseModel(model)
            return
        }
        let dependencies = view.dependencies(in: request.dependencyBounds)
        let baseKey = ContentKey(
            request: request, dependencies: dependencies, materials: materials?.fingerprint, documentRevision: documentRevision,
            virtualRevision: virtualRevision)
        let key =
            mode != .sides
            ? baseKey
            : ContentKey(
                request: request, dependencies: dependencies, materials: materials?.fingerprint, documentRevision: documentRevision,
                virtualRevision: virtualRevision, layers: layers, coloring: coloring)
        if mode == .sides, let index = sheets.firstIndex(where: { $0.key == key }) {
            let ready = sheets.remove(at: index)
            sheets.append(ready)
            self.ready = ready
            rememberVolumes(ready.sheet, key: key)
            running = false
            status = Self.summary(ready.sheet)
            return
        }
        if mode != .sides, key == modelKey, let model {
            running = false
            reuseModel(model)
            return
        }
        let limit = mode != .sides ? SelectionModel.cellLimit : SelectionProjections.cellLimit
        guard request.selection.volume <= limit else {
            running = false
            ready = nil
            if model != nil { publish(model: nil) }
            status =
                scope == .structure
                ? "Isolate too large for six sides: \(request.selection.volume.formatted()) cells; limit \(limit.formatted()). Reduce the structure dimensions."
                : "Selection too large for this preview: \(request.selection.volume.formatted()) blocks; limit \(limit.formatted()). Reduce the A/B bounds."
            failure = status
            return
        }
        let document = document
        let pool = pool
        let layers = layers
        let coloring = coloring
        let materials = materials
        let mode = mode
        let scope = scope
        let virtualContent = virtualValue.map { CapturedSelection(revision: 0, value: $0, dependencies: dependencies) }
        let entityOnly = isEntity
        let standaloneEntity = standaloneEntity
        let preservesPose = preservesEntityPose
        if mode == .model ? model == nil : sheet == nil { status = "Updating selection…" }
        running = true
        work.start { [self] ticket in
            defer { if work.accepts(ticket) { running = false } }
            do {
                try Task.checkCancellation()
                if let standaloneEntity {
                    guard let materials else { throw WorldError.invalid("Entity textures are still loading") }
                    let mesh = try await pool.runCancellable { check in
                        try SurfaceMesh.build(
                            entity: preservesPose ? standaloneEntity : EntityTransform.aligned(standaloneEntity), materials: materials, check: check)
                    }
                    guard work.accepts(ticket) else { return }
                    if mode != .sides {
                        let built = try await pool.runCancellable { check in try SelectionModel.build(mesh, materials: materials, check: check) }
                        guard work.accepts(ticket) else { return }
                        publish(model: built, entityContent: entityContent)
                        modelKey = key
                        status = Self.summary(built)
                    } else {
                        let sheet = try await pool.runCancellable { check in
                            try EntityProjections.render(mesh, origin: request.selection.lower, materials: materials, check: check)
                        }
                        guard work.accepts(ticket) else { return }
                        remember(sheet, key: key)
                        status = Self.summary(sheet)
                    }
                    return
                }
                let content: CapturedSelection
                if let virtualContent {
                    content = virtualContent
                } else if let captured, captured.request == request, captured.content.dependencies == key.dependencies,
                    key.documentRevision == nil || captured.content.revision == key.documentRevision,
                    await isCurrent(captured.content, request: request, virtual: false)
                {
                    content = captured.content
                } else {
                    if let capture {
                        content = try await capture(request)
                    } else {
                        content = try await document.readSelection(request)
                    }
                    guard work.accepts(ticket) else { return }
                    captured = (request, content)
                }
                guard work.accepts(ticket) else { return }
                let readyKey = ContentKey(
                    request: request, dependencies: content.dependencies, materials: key.materials,
                    documentRevision: capture != nil && virtualContent == nil ? content.revision : nil,
                    virtualRevision: key.virtualRevision, layers: key.layers,
                    coloring: key.coloring)
                let preview = Self.preview(
                    content, excludingEntities: scope == .selection && virtualContent == nil && request.entity == nil && request.selection.volume == 1)
                let composition = try await pool.runCancellable { check in try SelectionComposition(preview.value, check: check) }
                guard work.accepts(ticket) else { return }
                self.composition = composition
                let entityOnly = entityOnly || scope == .structure && preview.value.isEntityOnly
                if scope == .structure, !preview.value.isEntityOnly, composition.excluded > 0 {
                    throw WorldError.invalid("Some Isolate blocks are unavailable. Six sides cannot show them as empty space.")
                }
                if mode != .sides {
                    guard let materials else { return }
                    let blockContent = entityOnly ? nil : BlockContent(value: preview.value, materials: materials.fingerprint)
                    let previous = modelBlockContent
                    let compatible: Bool
                    if let previous, let blockContent {
                        compatible = try await pool.runCancellable { check in try Self.sameContent(previous, blockContent, check: check) }
                    } else {
                        compatible = false
                    }
                    if compatible, let model {
                        let current = await isCurrent(content, request: request, virtual: virtualContent != nil)
                        guard current, work.accepts(ticket) else { return }
                        modelKey = readyKey
                        reuseModel(model)
                        return
                    }
                    let leafBackFaces = scope == .selection
                    let built = try await pool.runCancellable { check in
                        try SelectionModel.build(
                            entityOnly && !preservesPose ? try EntityTransform.aligned(preview.value) : preview.value, materials: materials,
                            leafBackFaces: leafBackFaces, check: check)
                    }
                    let current = await isCurrent(content, request: request, virtual: virtualContent != nil)
                    guard current, work.accepts(ticket)
                    else { return }
                    publish(model: built, entityContent: entityContent, blockContent: blockContent)
                    modelKey = readyKey
                    status = Self.summary(built)
                    return
                }
                let reusableVolumes = preparedVolumes.flatMap {
                    $0.key.request == readyKey.request && $0.key.dependencies == readyKey.dependencies && $0.key.virtualRevision == readyKey.virtualRevision
                        && $0.key.documentRevision == readyKey.documentRevision
                        ? $0 : nil
                }
                let volumeData = reusableVolumes?.value.data
                let volumePresentation = reusableVolumes.flatMap {
                    $0.key.layers == readyKey.layers ? $0.value : nil
                }
                let effectiveLayers: ProjectionLayers = entityOnly && scope != .structure || scope == .structure && composition.blocks == 0 ? [] : layers
                let volumes = try await pool.runCancellable { check in
                    try volumePresentation
                        ?? SelectionProjections.prepareVolumes(
                            preview.value, origin: request.selection.lower, layers: effectiveLayers, scope: scope,
                            cached: volumeData, check: check)
                }
                let volumeCurrent = await isCurrent(content, request: request, virtual: virtualContent != nil)
                guard volumeCurrent, work.accepts(ticket) else { return }
                if let volumes { preparedVolumes = (readyKey, volumes) }
                guard shown else { return }
                let sheet = try await pool.runCancellable { check in
                    if entityOnly, scope != .structure {
                        guard let materials else { throw WorldError.invalid("Entity textures are still loading") }
                        return try EntityProjections.render(
                            preview.value, origin: request.selection.lower, materials: materials,
                            preservingPose: preservesPose, check: check)
                    }
                    if scope == .structure, composition.entities > 0 {
                        guard composition.blocks <= SelectionModel.faceLimit / 6 else {
                            throw WorldError.invalid(
                                "Detailed room projections with entities exceed the geometry budget of \(SelectionModel.faceLimit.formatted()) faces.")
                        }
                    }
                    return try SelectionProjections.render(
                        preview.value, origin: request.selection.lower, materials: materials, coloring: coloring,
                        layers: effectiveLayers, scope: scope,
                        volumes: volumes, check: check)
                }
                let current = await isCurrent(content, request: request, virtual: virtualContent != nil)
                guard current, work.accepts(ticket) else {
                    return
                }
                remember(sheet, key: readyKey)
                status = Self.summary(sheet)
            } catch is CancellationError {
            } catch {
                guard work.accepts(ticket) else { return }
                status = error.localizedDescription
                failure = status
            }
        }
    }

    private static func preview(_ content: CapturedSelection, excludingEntities: Bool) -> CapturedSelection {
        guard excludingEntities, content.value.entities != nil else { return content }
        return CapturedSelection(revision: content.revision, value: content.value.withoutEntities, dependencies: content.dependencies)
    }

    private func preservesModel(matching value: BlockClipboard) -> Bool {
        guard let content = modelBlockContent, content.materials == materials?.fingerprint else { return false }
        let previous = content.value
        guard value.size == SIMD3(1, 1, 1), previous.size == value.size, value.entities?.isEmpty != false, previous.entities?.isEmpty != false else {
            return true
        }
        return value.state(.zero) == previous.state(.zero) && value.objects.first?.data == previous.objects.first?.data
    }

    nonisolated private static func sameContent(_ first: BlockContent, _ second: BlockContent, check: @Sendable () throws -> Void) throws -> Bool {
        try check()
        guard first.materials == second.materials else { return false }
        let a = first.value
        let b = second.value
        guard a.dataVersion == b.dataVersion, a.size == b.size, a.anchorScope == b.anchorScope, a.objects == b.objects, a.entities == b.entities else {
            return false
        }
        let same = a.hasSameBlocks(as: b)
        try check()
        return same
    }

    private static func previewContent(_ entity: WorldEntity) -> NBT? {
        guard case .compound(var fields) = entity.data else { return nil }
        fields["Pos"] = nil
        fields["Rotation"] = nil
        return .compound(fields)
    }

    private func remember(_ sheet: ProjectionSheet, key: ContentKey) {
        rememberVolumes(sheet, key: key)
        let entry = SheetEntry(key: key, sheet: sheet, images: sheet.views.compactMap(Self.image))
        ready = entry
        guard entry.bytes <= 32 << 20 else {
            sheets.removeAll()
            return
        }
        sheets.append(entry)
        while sheets.count > 4 || sheets.reduce(0, { $0 + $1.bytes }) > 32 << 20 { sheets.removeFirst() }
    }

    private func rememberVolumes(_ sheet: ProjectionSheet, key: ContentKey) {
        if let data = sheet.volumeData { preparedVolumes = (key, ProjectionVolumes(data: data, overlay: sheet.volumeOverlay)) }
    }

    private static func summary(_ sheet: ProjectionSheet) -> String {
        var parts: [String] = []
        if let radius = sheet.cavernRadius { parts.append("Cavern radius \(radius.formatted())") }
        if let ground = sheet.groundY { parts.append("ground Y \(ground)") }
        parts.append(
            contentsOf: sheet.limitations.map { limitation in
                if limitation.hasPrefix("Entity: ") {
                    return "Approximate entity model: " + limitation.dropFirst("Entity: ".count)
                        + ". Check the selected Minecraft client and resource packs."
                }
                if limitation.contains(":"), !limitation.contains(where: \.isWhitespace) {
                    return "Approximate block model: " + limitation + ". Check the selected Minecraft client and resource packs."
                }
                return limitation
            })
        return parts.joined(separator: " · ")
    }

    private static func summary(_ model: SelectionModel) -> String {
        model.faces == 0
            ? "The selection has no visible blocks."
            : "\(model.faces.formatted()) faces · scroll to zoom, hold to pause, drag to turn"
    }

    private static func image(_ view: ProjectionView) -> CGImage? {
        PixelImage.rgba(Data(view.pixels), width: view.pixelWidth, height: view.pixelHeight)
    }
}
