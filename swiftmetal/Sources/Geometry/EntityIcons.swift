import Foundation
import simd

struct EntityIcon: Equatable, Sendable {
    let width: Int
    let height: Int
    let pixels: [UInt8]
}

enum EntityIcons {
    private struct View: Sendable {
        var part: String? = "head"
        var posed = false
        var yaw: Double = -20
        var pitch: Double = 10
        var height = Double.infinity
        var without: Set<String> = []
        var spread: (prefix: String,pitch: Float,scale: Float)? = nil
    }
    private struct Face {
        let points: [SIMD3<Double>]
        let uv: [SIMD2<Double>]
    }
    private static let limit = 24.0
    private static let views: [String: View] = {
        let top = View(part: nil,pitch: 90),side = View(part: nil,yaw: 90),profile = View(yaw: 90)
        let horse = View(part: "head_parts",posed: true,yaw: -90,pitch: 35),llama = View(height: 10)
        let piglin = View(without: ["left_ear","right_ear"]),squid = View(part: nil,spread: ("tentacle",0.7,0.35))
        return ["armadillo": top,"endermite": top,"phantom": top,"silverfish": top,"turtle": top,
                "bee": View(part: nil,yaw: -35,pitch: 20),"parrot": View(part: nil,yaw: -90),"shulker": View(part: nil),
                "camel": profile,"dolphin": profile,"llama": llama,"trader_llama": llama,
                "horse": horse,"donkey": horse,"mule": horse,"skeleton_horse": horse,"zombie_horse": horse,
                "cod": side,"salmon": side,"tadpole": side,"tropical_fish": side,
                "ghast": View(part: "body"),"strider": View(part: "body"),
                "piglin": piglin,"piglin_brute": piglin,"zombified_piglin": piglin,
                "ravager": View(without: ["left_horn","right_horn"]),"warden": View(without: ["left_tendril","right_tendril"]),
                "wither": View(part: nil,without: ["ribcage","tail"]),"squid": squid,"glow_squid": squid]
    }()

    static func key(_ entity: WorldEntity,models: ObjectModels) -> String? {
        let kind = entity.id.minecraftPath
        guard models.creatures[kind] != nil,let appearance = EntityAppearance(entity,models: models) else { return nil }
        return "\(kind)|\(appearance.layer)|\(appearance.texture)|\(appearance.exactBaby)"
    }

    static func icon(_ entity: WorldEntity,models: ObjectModels) -> EntityIcon? {
        let kind = entity.id.minecraftPath
        guard models.creatures[kind] != nil,let appearance = EntityAppearance(entity,models: models),
              let root = models.parts[appearance.layer+(appearance.exactBaby ? "_BABY" : "")],
              let tile = models.atlas.tiles[appearance.texture] else { return nil }
        let view = views[kind] ?? View()
        guard let node = iconRoot(root,view: view) else { return nil }
        let atlas = models.atlas,size = SIMD2(Double(tile.size.x),Double(tile.size.y))
        let width = Int(tile.size.x),height = Int(tile.size.y),originX = Int(tile.origin.x),originY = Int(tile.origin.y)
        func texel(_ column: Int,_ row: Int) -> Int { ((originY+row)*atlas.width+originX+column)*4 }
        func visible(_ uv: [SIMD2<Double>]) -> Bool {
            let left = max(0,Int(floor(uv.map(\.x).min()!+1e-6))),top = max(0,Int(floor(uv.map(\.y).min()!+1e-6)))
            let right = min(width,Int(ceil(uv.map(\.x).max()!-1e-6))),bottom = min(height,Int(ceil(uv.map(\.y).max()!-1e-6)))
            guard left < right,top < bottom else { return false }
            for row in top..<bottom { for column in left..<right where atlas.pixels[texel(column,row)+3] > 0 { return true } }
            return false
        }
        let rotation = viewMatrix(pitch: view.pitch,yaw: view.yaw)
        var faces: [Face] = []
        func collect(_ part: ModelPart,parent: simd_double4x4) {
            guard part.transform.count == 9 else { return }
            let matrix = parent*partMatrix(part.transform)
            for cube in part.cubes { for quad in cube.quads where quad.count == 4 && quad.allSatisfy({ $0.count == 5 }) {
                let uv = quad.map { SIMD2(Double($0[3]),Double($0[4]))*size }
                guard visible(uv) else { continue }
                let points = texelQuad(quad.map { SIMD3(Double($0[0]),Double($0[1]),Double($0[2])) },uv: uv).map { p -> SIMD3<Double> in
                    let world = matrix*SIMD4(p,1)
                    return rotation*SIMD3(world.x,world.y,world.z)
                }
                if simd_cross(points[1]-points[0],points[2]-points[0]).z < -1e-5 { faces.append(Face(points: points,uv: uv)) }
            } }
            for name in part.children.keys.sorted() { collect(part.children[name]!,parent: matrix) }
        }
        collect(node,parent: matrix_identity_double4x4)
        guard !faces.isEmpty else { return nil }
        let flat = faces.flatMap { $0.points.map { SIMD2($0.x,$0.y) } }
        let low = SIMD2(flat.map(\.x).min()!,flat.map(\.y).min()!)
        var high = SIMD2(flat.map(\.x).max()!,flat.map(\.y).max()!)
        high.y = min(high.y,low.y+view.height)
        let extent = max(high.x-low.x,high.y-low.y),scale = extent <= limit/2 ? 2 : 1/ceil(extent/limit)
        let screens = faces.map { face in face.points.map { SIMD2(floor(($0.x-low.x)*scale+0.5)+1,floor(($0.y-low.y)*scale+0.5)+1) } }
        let canvasWidth = Int(screens.flatMap { $0.map(\.x) }.max()!)+2,canvasHeight = Int(screens.flatMap { $0.map(\.y) }.max()!)+2
        guard canvasWidth <= 256,canvasHeight <= 256 else { return nil }
        var canvas = [SIMD4<Double>](repeating: .zero,count: canvasWidth*canvasHeight)
        let order = faces.indices.sorted { faces[$0].points.map(\.z).reduce(0,+) > faces[$1].points.map(\.z).reduce(0,+) }
        for index in order {
            let corners = screens[index],uv = faces[index].uv
            let e1 = corners[1]-corners[0],e2 = corners[3]-corners[0],determinant = e1.x*e2.y-e1.y*e2.x
            guard abs(determinant) >= 1e-6 else { continue }
            let left = max(0,Int(floor(corners.map(\.x).min()!))),top = max(0,Int(floor(corners.map(\.y).min()!)))
            let right = min(canvasWidth,Int(ceil(corners.map(\.x).max()!))),bottom = min(canvasHeight,Int(ceil(corners.map(\.y).max()!)))
            guard left < right,top < bottom else { continue }
            for y in top..<bottom { for x in left..<right {
                let d = SIMD2(Double(x)+0.5,Double(y)+0.5)-corners[0]
                let u = (d.x*e2.y-d.y*e2.x)/determinant,v = (e1.x*d.y-e1.y*d.x)/determinant
                guard u >= 0,u < 1,v >= 0,v < 1 else { continue }
                let point = uv[0]+(uv[1]-uv[0])*u+(uv[3]-uv[0])*v
                let offset = texel(min(width-1,max(0,Int(floor(point.x)))),min(height-1,max(0,Int(floor(point.y)))))
                let color = SIMD4(Double(atlas.pixels[offset]),Double(atlas.pixels[offset+1]),Double(atlas.pixels[offset+2]),Double(atlas.pixels[offset+3]))/255
                let alpha = color.w,previous = canvas[x+y*canvasWidth]
                canvas[x+y*canvasWidth] = SIMD4(SIMD3(color.x,color.y,color.z)*alpha+SIMD3(previous.x,previous.y,previous.z)*(1-alpha),alpha+previous.w*(1-alpha))
            } }
        }
        let cut = Int(floor((high.y-low.y)*scale+0.5))+1
        if cut < canvasHeight { for i in (cut*canvasWidth)..<canvas.count { canvas[i] = .zero } }
        return cropped(canvas,width: canvasWidth,height: canvasHeight)
    }

    private static func iconRoot(_ root: ModelPart,view: View) -> ModelPart? {
        guard let part = view.part else { return trimmed(root,without: view.without,spread: view.spread) }
        guard let found = find(root,names: part == "head" ? ["head","main_head"] : [part]) else {
            return part == "head" ? trimmed(root,without: view.without,spread: view.spread) : nil
        }
        guard found.transform.count == 9 else { return nil }
        let rotation = view.posed ? Array(found.transform[3..<6]) : [0,0,0]
        let placed = ModelPart(transform: [0,0,0]+rotation+Array(found.transform[6..<9]),cubes: found.cubes,children: found.children,visible: found.visible)
        return trimmed(placed,without: view.without,spread: view.spread)
    }

    private static func find(_ node: ModelPart,names: Set<String>) -> ModelPart? {
        let keys = node.children.keys.sorted()
        for name in keys where names.contains(name) {
            guard let head = node.children[name],head.transform.count == 9 else { return nil }
            let attachments: Set<String> = ["beak","wattle","nose","mouth","left_ear","right_ear","left_horn","right_horn"]
            var children = head.children
            for key in keys where attachments.contains(key) {
                guard let part = node.children[key],part.transform.count == 9 else { continue }
                var transform = part.transform
                for axis in 0..<3 { transform[axis] -= head.transform[axis] }
                children[key] = ModelPart(transform: transform,cubes: part.cubes,children: part.children,visible: part.visible)
            }
            return ModelPart(transform: head.transform,cubes: head.cubes,children: children,visible: head.visible)
        }
        for name in keys { if let found = find(node.children[name]!,names: names) { return found } }
        return nil
    }

    private static func trimmed(_ node: ModelPart,without: Set<String>,spread: (prefix: String,pitch: Float,scale: Float)?) -> ModelPart {
        var children: [String: ModelPart] = [:]
        for (name,child) in node.children where !without.contains(name) {
            var value = trimmed(child,without: without,spread: spread)
            if let spread,name.hasPrefix(spread.prefix),value.transform.count == 9 {
                var transform = value.transform
                transform[3] = spread.pitch; transform[7] = spread.scale
                value = ModelPart(transform: transform,cubes: value.cubes,children: value.children,visible: value.visible)
            }
            children[name] = value
        }
        return ModelPart(transform: node.transform,cubes: node.cubes,children: children,visible: node.visible)
    }

    private static func partMatrix(_ t: [Float]) -> simd_double4x4 {
        let v = t.map(Double.init)
        let (cx,sx,cy,sy,cz,sz) = (cos(v[3]),sin(v[3]),cos(v[4]),sin(v[4]),cos(v[5]),sin(v[5]))
        let translate = simd_double4x4(rows: [SIMD4(1,0,0,v[0]),SIMD4(0,1,0,v[1]),SIMD4(0,0,1,v[2]),SIMD4(0,0,0,1)])
        let rx = simd_double4x4(rows: [SIMD4(1,0,0,0),SIMD4(0,cx,-sx,0),SIMD4(0,sx,cx,0),SIMD4(0,0,0,1)])
        let ry = simd_double4x4(rows: [SIMD4(cy,0,sy,0),SIMD4(0,1,0,0),SIMD4(-sy,0,cy,0),SIMD4(0,0,0,1)])
        let rz = simd_double4x4(rows: [SIMD4(cz,-sz,0,0),SIMD4(sz,cz,0,0),SIMD4(0,0,1,0),SIMD4(0,0,0,1)])
        let scale = simd_double4x4(diagonal: SIMD4(v[6],v[7],v[8],1))
        return translate*rz*ry*rx*scale
    }

    private static func viewMatrix(pitch: Double,yaw: Double) -> simd_double3x3 {
        let p = pitch * .pi/180,y = yaw * .pi/180
        let turn = simd_double3x3(rows: [SIMD3(cos(y),0,sin(y)),SIMD3(0,1,0),SIMD3(-sin(y),0,cos(y))])
        let tilt = simd_double3x3(rows: [SIMD3(1,0,0),SIMD3(0,cos(p),-sin(p)),SIMD3(0,sin(p),cos(p))])
        return tilt*turn
    }

    private static func texelQuad(_ points: [SIMD3<Double>],uv: [SIMD2<Double>]) -> [SIMD3<Double>] {
        let center = points.reduce(SIMD3<Double>.zero,+)/4
        var offsets = points.map { $0-center }
        for (edge,texels) in [(points[1]-points[0],simd_length(uv[1]-uv[0])),(points[3]-points[0],simd_length(uv[3]-uv[0]))] {
            let length = simd_length(edge)
            guard texels < length,length <= texels+1.01 else { continue }
            let direction = edge/length,factor = texels/length-1
            offsets = offsets.map { $0+direction*simd_dot($0,direction)*factor }
        }
        return offsets.map { center+$0 }
    }

    private static func cropped(_ canvas: [SIMD4<Double>],width: Int,height: Int) -> EntityIcon? {
        let solid = canvas.map { $0.w > 0.1 }
        let rows = (0..<height).filter { y in (0..<width).contains { solid[$0+y*width] } }
        let columns = (0..<width).filter { x in (0..<height).contains { solid[x+$0*width] } }
        guard let top = rows.first,let bottom = rows.last,let left = columns.first,let right = columns.last else { return nil }
        var pixels: [UInt8] = []
        pixels.reserveCapacity((bottom-top+1)*(right-left+1)*4)
        for y in top...bottom { for x in left...right {
            let i = x+y*width
            let sample = canvas[i]
            let value = sample.w > 0 ? SIMD4(sample.x/sample.w,sample.y/sample.w,sample.z/sample.w,sample.w)*255 : .zero
            pixels += [value.x,value.y,value.z,value.w].map { UInt8(max(0,min(255,$0.rounded()))) }
        } }
        return EntityIcon(width: right-left+1,height: bottom-top+1,pixels: pixels)
    }
}
