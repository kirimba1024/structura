import Assets
import Concurrency
import CoreGraphics
import Document
import Formats
import Meshing
import Minecraft
import Observation
import PixelUI
import SwiftUI
import Voxel
import WorldModel

@MainActor @Observable package final class CatalogPreview {
    package private(set) var identifier: String?
    package private(set) var frames: [CGImage] = []
    package private(set) var isModel = false
    package private(set) var running = false
    package private(set) var problem: String?
    private let worker = WorkPool.inventory
    private var request = UUID()
    private struct Content: Equatable {
        let identifier: String?
        let kind: String?
        let materials: Data?
        let entity: WorldEntity?
        let count: Int
        let side: Int
        let iconOnly: Bool

        func canReuseFrames(_ other: Self) -> Bool {
            identifier == other.identifier && kind == other.kind && materials == other.materials && entity == other.entity && iconOnly == other.iconOnly
        }
    }
    private var content: Content?
    private var prepared: Content?
    package init() {}

    package func matches(_ identifier: String, kind: String?, materials: MaterialLibrary?) -> Bool {
        content?.identifier == identifier && content?.kind == kind && content?.materials == materials?.fingerprint
    }

    package func load(
        _ identifier: String?, kind: String?, materials: MaterialLibrary?, motion: Bool = true, views: Int = 1, entity: WorldEntity? = nil,
        iconOnly: Bool = false, side: Int = 64
    ) async {
        let count = motion ? 72 : max(1, min(8, views))
        let resolution = min(256, max(32, side))
        let content = Content(
            identifier: identifier, kind: kind, materials: materials?.fingerprint, entity: entity, count: count, side: resolution, iconOnly: iconOnly)
        if prepared == content, !running { return }
        let ticket = UUID()
        request = ticket
        running = true
        problem = nil
        defer { if request == ticket { running = false } }
        if self.content?.canReuseFrames(content) != true {
            frames = []
            isModel = false
            prepared = nil
        }
        self.content = content
        self.identifier = identifier
        guard let identifier, let materials else {
            frames = []
            isModel = false
            prepared = content
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(120))
            let prepared = try await worker.runCancellable { check -> (images: [RasterImage], model: Bool, problem: String?) in
                if entity == nil,
                    kind == "effect" || InventoryItemIcon.typeSymbol(identifier, kind: kind) != nil
                        || InventoryItemIcon.placeholder(identifier, kind: kind) != nil
                {
                    return (try InventoryItemIcon.catalog(identifier, kind: kind, materials: materials).map { [$0] } ?? [], false, nil)
                }
                if iconOnly, kind == "entity", let objects = materials.objects {
                    let selected =
                        try entity
                        ?? WorldEntity.read(
                            .list(
                                type: 10,
                                IndividualTemplate.create(kind: .entity, identifier: identifier, dataVersion: MinecraftTarget.dataVersion).clipboard().entities
                                    ?? [])
                        ).first
                    if let selected, let icon = EntityIcons.icon(selected, models: objects) {
                        return ([RasterImage(width: icon.width, height: icon.height, pixels: icon.pixels)], false, nil)
                    }
                }
                let effect: EntityEffect?
                if let entity {
                    effect = try EntityEffect.read(entity)
                } else if EntityEffect.supports(identifier) {
                    let value = try IndividualTemplate.create(kind: .entity, identifier: identifier, dataVersion: MinecraftTarget.dataVersion).clipboard()
                    effect = try WorldEntity.read(.list(type: 10, value.entities ?? [])).first.flatMap { try EntityEffect.read($0) }
                } else {
                    effect = nil
                }
                let mesh =
                    effect == nil
                    ? try entity.map { try SurfaceMesh.build(entity: EntityTransform.aligned($0), materials: materials, check: check) }
                        ?? InventoryItemIcon.mesh(identifier, kind: kind, materials: materials) : nil
                guard (mesh?.faces.count ?? 0) <= 4096 else { throw WorldError.invalid("The preview exceeds its limit of 4,096 faces") }
                guard effect != nil || mesh?.faces.isEmpty == false else { return ([], false, nil) }
                let images = try (0..<count).map { frame in
                    try check()
                    let yaw = (kind == "entity" ? Float.pi : 0) + Float(0.64) + Float(frame) * 2 * Float.pi / Float(count)
                    if let effect { return EffectThumbnail.image(effect, yaw: yaw) }
                    return try OrthographicRaster.thumbnail(mesh!, materials: materials, side: resolution, yaw: yaw, fit: count == 1)
                }
                try check()
                return (OrthographicRaster.fitted(images), true, mesh?.limitations.isEmpty == false ? mesh?.limitations.joined(separator: "\n") : nil)
            }
            guard request == ticket, !Task.isCancelled, self.identifier == identifier else { return }
            frames = try prepared.images.map {
                guard let image = PixelImage.rgba(Data($0.pixels), width: $0.width, height: $0.height) else {
                    throw WorldError.invalid("The preview has invalid image data")
                }
                return image
            }
            isModel = prepared.model && !frames.isEmpty
            problem = prepared.problem
            self.prepared = content
        } catch is CancellationError {} catch {
            guard request == ticket, !Task.isCancelled else { return }
            frames = []
            isModel = false
            problem = error.localizedDescription
            prepared = nil
        }
    }
}

package struct CatalogThumbnail: View {
    package let image: CGImage?
    package let name: String
    package let frames: [CGImage]
    package let kind: String?
    package let smooth: Bool
    package let identifier: String?
    package let problem: String?
    @Environment(\.resourceIconFailure) private var failed
    @State private var started = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    package init(
        image: CGImage?, name: String, frames: [CGImage] = [], kind: String? = nil, smooth: Bool = false, identifier: String? = nil, problem: String? = nil
    ) {
        self.image = image
        self.name = name
        self.frames = frames
        self.kind = kind
        self.smooth = smooth
        self.identifier = identifier
        self.problem = problem
    }
    package var body: some View {
        content.overlay(alignment: .bottomTrailing) {
            if let problem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .font(.system(size: 12)).help("Preview failed: " + problem).accessibilityLabel("Preview failed: " + problem)
            }
        }.onChange(of: problem, initial: true) { _, problem in
            if let problem { failed(identifier ?? name, problem) }
        }
    }
    @ViewBuilder private var content: some View {
        if !frames.isEmpty {
            TimelineView(.animation(minimumInterval: 1 / 15, paused: frames.count < 2 || reduceMotion)) { context in
                picture(frames[reduceMotion ? 0 : max(0, Int(context.date.timeIntervalSince(started) * 15)) % frames.count])
            }
        } else if let image {
            picture(image)
        } else {
            Group {
                if let symbol = InventoryItemIcon.placeholder(identifier, kind: kind) {
                    Image(systemName: symbol).resizable().scaledToFit().padding(3)
                } else {
                    Image(
                        systemName: kind == "player"
                            ? "person"
                            : kind == "block" ? "cube" : kind == "entity" ? "pawprint" : kind == "effect" || kind == "worldEffect" ? "sparkles" : "shippingbox"
                    )
                    .resizable().scaledToFit().frame(maxWidth: 18, maxHeight: 18).padding(3)
                }
            }.font(.system(size: 18)).foregroundStyle(Appearance.secondaryInk)
                .accessibilityLabel(name + " · Type symbol; no default model").hoverHint(
                    name + "\nType symbol. A visible model may depend on this instance's saved contents.")
        }
    }
    @ViewBuilder private func picture(_ value: CGImage) -> some View {
        if smooth || !frames.isEmpty {
            Image(decorative: value, scale: 1).resizable().interpolation(smooth ? .high : .none).scaledToFit()
        } else {
            PixelArtImage(value)
        }
    }
}
