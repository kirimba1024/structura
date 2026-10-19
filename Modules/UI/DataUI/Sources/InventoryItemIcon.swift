import Meshing
import Minecraft
import Formats
import Assets
import WorldModel
import Document
import Foundation

package enum InventoryItemIcon {
    package static func catalog(_ id: String,kind: String?,materials: MaterialLibrary,models: Bool = false) throws -> RasterImage? {
        if kind == "entity",EntityEffect.supports(id),let entity = try? IndividualTemplate.create(kind: .entity,identifier: id,dataVersion: MinecraftTarget.dataVersion).clipboard().entities?.first,
           let world = try WorldEntity.read(.list(type: 10,[entity])).first,let effect = try EntityEffect.read(world) {
            return EffectThumbnail.image(effect)
        }
        guard models else { return try image(id,materials: materials) }
        guard let mesh = try mesh(id,kind: kind,materials: materials),!mesh.faces.isEmpty else { return try image(id,materials: materials) }
        return try OrthographicRaster.thumbnail(mesh,materials: materials,side: 64,yaw: 0.64)
    }

    package static func mesh(_ id: String,kind: String?,materials: MaterialLibrary) throws -> SurfaceMesh? {
        if kind == "item",try BlockCatalog.shared.get().blocks[id] == nil {
            guard let models = materials.objects,
                  let quads = EntityItems(library: models,materials: materials).stack(.compound(["id":.string(id)])),!quads.isEmpty else { return nil }
            return SurfaceMesh(faces: quads.map { SurfaceMesh.unpack($0,offset: .zero) },limitations: [])
        }
        let kind: IndividualKind = kind == "entity" ? .entity : .block
        let value = try IndividualTemplate.create(kind: kind,identifier: id,dataVersion: MinecraftTarget.dataVersion).clipboard()
        let mesh = try SurfaceMesh.build(value,materials: materials)
        return kind == .entity && mesh.limitations.contains(MeshApproximation.entity(id)) ? nil : mesh
    }

    package static func image(_ id: String,materials: MaterialLibrary) throws -> RasterImage? {
        if let models = materials.objects,models.creatures[id.minecraftPath] != nil {
            let node: NBT = .compound(["id":.string(id),"Pos":.list(type: 6,[.double(0),.double(0),.double(0)])])
            if let entity = try WorldEntity.read(.list(type: 10,[node])).first,let icon = EntityIcons.icon(entity,models: models) {
                return RasterImage(width: icon.width,height: icon.height,pixels: icon.pixels)
            }
        }
        if let atlas = materials.objects?.atlas,let tile = atlas.tiles["item/"+id.minecraftPath] {
            let width = Int(tile.size.x),height = Int(tile.size.y)
            guard width > 0,height > 0,width <= 256,height <= 256 else { return nil }
            var pixels = [UInt8](repeating: 0,count: width*height*4)
            for y in 0..<height {
                let start = (Int(tile.origin.x)+(Int(tile.origin.y)+y)*atlas.width)*4
                pixels.replaceSubrange(y*width*4..<(y+1)*width*4,with: atlas.pixels[start..<start+width*4])
            }
            return RasterImage(width: width,height: height,pixels: pixels)
        }
        guard let definition = try BlockCatalog.shared.get().blocks[id] else { return nil }
        let state = BlockState(name: id,properties: definition.defaults)
        let clipboard = BlockClipboard(dataVersion: MinecraftTarget.dataVersion,size: SIMD3(1,1,1),palette: [state],indices: [0],objects: [])
        let mesh = try SurfaceMesh.build(clipboard,materials: materials)
        return try OrthographicRaster.thumbnail(mesh,materials: materials,side: 32)
    }
}
