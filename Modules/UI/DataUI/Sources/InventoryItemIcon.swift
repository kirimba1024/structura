import PixelUI
import Voxel
import Meshing
import MapsCore
import Minecraft
import Formats
import Assets
import WorldModel
import Foundation

package enum InventoryItemIcon {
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
