import Assets
import Concurrency
import Document
import Formats
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import WorldModel

package struct ResourceIcon: View {
    package let identifier: String
    package let kind: String?
    package let materials: MaterialLibrary?
    package let entity: WorldEntity?
    package let side: CGFloat
    @State private var image: CGImage?
    private var request: ResourceIconImages.Key {
        let appearance = entity.flatMap { value in materials?.objects.flatMap { EntityIcons.key(value,models: $0) } }
        return ResourceIconImages.Key(identifier: identifier,kind: kind,appearance: appearance ?? "",content: appearance == nil ? entity?.data : nil,materials: materials?.fingerprint ?? Data())
    }

    package var body: some View {
        CatalogThumbnail(image: image,name: ObjectNames.display(identifier),kind: kind,identifier: identifier)
            .frame(width: side,height: side).accessibilityHidden(true)
            .task(id: request) {
                image = nil
                guard let materials else { return }
                let key = request
                let ready = await ResourceIconImages.image(key,materials: materials,entity: entity)
                guard !Task.isCancelled,request == key else { return }
                image = ready
            }
    }

    package init(_ identifier: String,kind: String? = nil,materials: MaterialLibrary?,entity: WorldEntity? = nil,side: CGFloat = 24) {
        self.identifier = identifier; self.kind = kind; self.materials = materials; self.entity = entity; self.side = side
    }
}

@MainActor private enum ResourceIconImages {
    struct Key: Hashable {
        let identifier: String
        let kind: String?
        let appearance: String
        let content: NBT?
        let materials: Data
    }
    private struct Entry { let image: CGImage?; var used: UInt64 }
    private static var values: [Key:Entry] = [:]
    private static var pending: [Key:Task<RasterImage?,Never>] = [:]
    private static var clock: UInt64 = 0
    private static var instanceWork = 0

    static func image(_ key: Key,materials: MaterialLibrary,entity: WorldEntity?) async -> CGImage? {
        if let entity,key.appearance.isEmpty {
            while instanceWork >= 4 {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return nil }
            }
            guard !Task.isCancelled else { return nil }
            instanceWork += 1
            defer { instanceWork -= 1 }
            let raster = try? await WorkPool.inventory.runCancellable { check in
                try check()
                return try InventoryItemIcon.entity(entity,materials: materials)
            }
            return raster.flatMap { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
        }
        clock &+= 1
        if let cached = values[key] { values[key]?.used = clock; return cached.image }
        while pending.count >= 32,pending[key] == nil {
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return nil }
            if let cached = values[key] { return cached.image }
        }
        guard !Task.isCancelled else { return nil }
        let work = pending[key] ?? Task {
            try? await WorkPool.inventory.run {
                if let entity { return try InventoryItemIcon.entity(entity,materials: materials) }
                let identifier = (try? BlockState(identifier: key.identifier))?.name ?? key.identifier
                return try InventoryItemIcon.catalog(identifier,kind: key.kind,materials: materials)
            }
        }
        pending[key] = work
        let raster = await work.value
        pending[key] = nil
        if let cached = values[key] { return cached.image }
        let image = raster.flatMap { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
        clock &+= 1
        values[key] = Entry(image: image,used: clock)
        if values.count > 256,let oldest = values.min(by: { $0.value.used < $1.value.used })?.key { values.removeValue(forKey: oldest) }
        return image
    }
}
