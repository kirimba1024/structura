import Assets
import Concurrency
import Document
import Formats
import Meshing
import Minecraft
import PixelUI
import Voxel
import WorldModel
import CoreGraphics
import Observation
import SwiftUI

@MainActor @Observable package final class CatalogPreview {
    package private(set) var identifier: String?
    package private(set) var frames: [CGImage] = []
    private let worker = WorkPool.inventory
    private var request = UUID()
    package init() {}

    package func load(_ identifier: String?,kind: String?,materials: MaterialLibrary?,motion: Bool = true,views: Int = 1,entity: WorldEntity? = nil,iconOnly: Bool = false,side: Int = 64) async {
        let ticket = UUID(); request = ticket
        if self.identifier != identifier { frames = [] }
        self.identifier = identifier
        guard let identifier,let materials else { frames = []; return }
        do {
            try await Task.sleep(for: .milliseconds(120))
            let images = try await worker.runCancellable { check in
                if entity == nil,kind == "effect" || InventoryItemIcon.typeSymbol(identifier,kind: kind) != nil {
                    return try InventoryItemIcon.catalog(identifier,kind: kind,materials: materials).map { [$0] } ?? []
                }
                if iconOnly,kind == "entity",let objects = materials.objects {
                    let selected = try entity ?? WorldEntity.read(.list(type: 10,IndividualTemplate.create(kind: .entity,identifier: identifier,dataVersion: MinecraftTarget.dataVersion).clipboard().entities ?? [])).first
                    if let selected,let icon = EntityIcons.icon(selected,models: objects) {
                        return [RasterImage(width: icon.width,height: icon.height,pixels: icon.pixels)]
                    }
                }
                let effect: EntityEffect?
                if let entity { effect = try EntityEffect.read(entity) }
                else if EntityEffect.supports(identifier) {
                    let value = try IndividualTemplate.create(kind: .entity,identifier: identifier,dataVersion: MinecraftTarget.dataVersion).clipboard()
                    effect = try WorldEntity.read(.list(type: 10,value.entities ?? [])).first.flatMap { try EntityEffect.read($0) }
                } else { effect = nil }
                let mesh = effect == nil ? try entity.map { try SurfaceMesh.build(entity: EntityTransform.aligned($0),materials: materials,check: check) }
                    ?? InventoryItemIcon.mesh(identifier,kind: kind,materials: materials) : nil
                guard (mesh?.faces.count ?? 0) <= 4096,effect != nil || mesh?.faces.isEmpty == false else { return [] as [RasterImage] }
                let count = motion ? 72 : max(1,min(8,views))
                return try (0..<count).map { frame in
                    try check()
                    let yaw = (kind == "entity" ? Float.pi : 0)+Float(0.64)+Float(frame)*2*Float.pi/Float(count)
                    if let effect { return EffectThumbnail.image(effect,yaw: yaw) }
                    return try OrthographicRaster.thumbnail(mesh!,materials: materials,side: min(256,max(32,side)),yaw: yaw,fit: kind == "entity" && !motion && count == 1)
                }
            }
            guard request == ticket,!Task.isCancelled,self.identifier == identifier else { return }
            frames = images.compactMap { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
        } catch {}
    }
}

package struct CatalogThumbnail: View {
    package let image: CGImage?
    package let name: String
    package let frames: [CGImage]
    package let kind: String?
    package let smooth: Bool
    @State private var started = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    package init(image: CGImage?,name: String,frames: [CGImage] = [],kind: String? = nil,smooth: Bool = false) { self.image = image; self.name = name; self.frames = frames; self.kind = kind; self.smooth = smooth }
    package var body: some View {
        if !frames.isEmpty {
            TimelineView(.animation(minimumInterval: 1/15,paused: frames.count < 2 || reduceMotion)) { context in
                picture(frames[reduceMotion ? 0 : max(0,Int(context.date.timeIntervalSince(started)*15))%frames.count])
            }
        } else if let image { picture(image) }
        else {
            ActionIcon(kind == "player" ? "person" : kind == "block" ? "cube" : kind == "entity" ? "pawprint" : kind == "item" ? "structura.items" : "questionmark.square.dashed")
                .font(.system(size: 18)).foregroundStyle(Appearance.secondaryInk)
                .accessibilityLabel(name+" · Preview unavailable").hoverHint(name+" · Preview unavailable")
        }
    }
    @ViewBuilder private func picture(_ value: CGImage) -> some View {
        if smooth || !frames.isEmpty { Image(decorative: value,scale: 1).resizable().interpolation(smooth ? .high : .none).scaledToFit() }
        else {
            GeometryReader { space in
                let fit = min(space.size.width/CGFloat(value.width),space.size.height/CGFloat(value.height))
                let scale = fit >= 1 ? floor(fit) : fit > 0 ? pow(2,floor(log2(fit))) : 0
                Image(decorative: value,scale: 1).resizable().interpolation(.none)
                    .frame(width: CGFloat(value.width)*scale,height: CGFloat(value.height)*scale)
                    .position(x: space.size.width/2,y: space.size.height/2)
            }
        }
    }
}
