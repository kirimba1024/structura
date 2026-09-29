import Foundation
import simd

struct ModelPart: Decodable,Sendable {
    struct Cube: Decodable,Sendable { let quads: [[[Float]]] }
    let transform: [Float]
    let cubes: [Cube]
    let children: [String: ModelPart]
    var visible: Bool? = nil
}

enum ArticulatedModel {
    private static func local(_ part: ModelPart,name: String,data: NBT) -> simd_float4x4 {
        let poseNames = ["head":"Head","body":"Body","left_arm":"LeftArm","right_arm":"RightArm","left_leg":"LeftLeg","right_leg":"RightLeg"]
        let armorStand = data["id"]?.text == "minecraft:armor_stand"
        var t = part.transform
        if armorStand,let key = poseNames[name] {
            let values = data["Pose"]?[key]?.items.compactMap(\.number) ?? []
            if values.count == 3,values.allSatisfy({ $0.isFinite && abs($0) < 36000 }) { for i in 0..<3 { t[3+i] = Float(values[i]) * .pi/180 } }
            else if name == "left_arm" { t[3] = -10 * .pi/180; t[5] = -10 * .pi/180 }
            else if name == "right_arm" { t[3] = -15 * .pi/180; t[5] = 10 * .pi/180 }
            else if name == "left_leg" { t[5] = -1 * .pi/180 }
            else if name == "right_leg" { t[5] = 1 * .pi/180 }
        } else if name == "head",let pitch = data["Rotation"]?.items.dropFirst().first?.number,pitch.isFinite {
            t[3] += Float(max(-90,min(90,pitch))) * .pi/180
        }
        let rx = simd_float4x4(simd_quatf(angle: t[3],axis: SIMD3(1,0,0)))
        let ry = simd_float4x4(simd_quatf(angle: t[4],axis: SIMD3(0,1,0)))
        let rz = simd_float4x4(simd_quatf(angle: t[5],axis: SIMD3(0,0,1)))
        var translation = matrix_identity_float4x4; translation.columns.3 = SIMD4(t[0],t[1],t[2],1)
        var scale = matrix_identity_float4x4; scale.columns.0.x = t[6]; scale.columns.1.y = t[7]; scale.columns.2.z = t[8]
        return translation*rz*ry*rx*scale
    }

    static func anchor(_ root: ModelPart,name target: String,data: NBT) -> simd_float4x4? {
        func visit(_ part: ModelPart,name: String,parent: simd_float4x4,depth: Int) -> simd_float4x4? {
            guard part.transform.count == 9,depth <= 32 else { return nil }
            let matrix = parent*local(part,name: name,data: data)
            if name == target { return matrix }
            for (name,child) in part.children.sorted(by: { $0.key < $1.key }) {
                if let found = visit(child,name: name,parent: matrix,depth: depth+1) { return found }
            }
            return nil
        }
        return visit(root,name: "",parent: matrix_identity_float4x4,depth: 0)
    }

    static func faces(_ root: ModelPart,data: NBT,only: Set<String>? = nil) -> [[[Float]]] {
        let armorStand = data["id"]?.text == "minecraft:armor_stand"
        var result: [[[Float]]] = []
        func visit(_ part: ModelPart,name: String,parent: simd_float4x4,depth: Int,included: Bool) {
            guard depth <= 32,part.transform.count == 9,part.visible != false else { return }
            let matrix = parent*local(part,name: name,data: data)
            let selected = only == nil || included || only!.contains(name)
            let hidden = armorStand && ((name == "left_arm" || name == "right_arm") && data["ShowArms"]?.integer != 1 || name == "base_plate" && data["NoBasePlate"]?.integer == 1)
            if selected && !hidden {
                for cube in part.cubes { for face in cube.quads where face.count == 4 && face.allSatisfy({ $0.count == 5 }) {
                    result.append(face.map { vertex in
                        let p = matrix*SIMD4(vertex[0],vertex[1],vertex[2],1)
                        return [p.x,p.y,p.z,vertex[3],vertex[4]]
                    })
                } }
            }
            for (key,child) in part.children.sorted(by: { $0.key < $1.key }) { visit(child,name: key,parent: matrix,depth: depth+1,included: selected && only != nil) }
        }
        visit(root,name: "",parent: matrix_identity_float4x4,depth: 0,included: false)
        return result
    }
}
