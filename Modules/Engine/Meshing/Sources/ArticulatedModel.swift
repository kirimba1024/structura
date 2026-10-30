import Voxel
import Assets
import WorldModel
import Foundation
import simd

package enum ArticulatedModel {
    package struct Face {
        package let vertices: [[Float]]
        package let motion: EntityPartMotion?
    }
    private static func local(_ part: ModelPart,name: String,data: NBT,rootChild: Bool,inverted: Bool) -> simd_float4x4 {
        let poseNames = ["head":"Head","body":"Body","left_arm":"LeftArm","right_arm":"RightArm","left_leg":"LeftLeg","right_leg":"RightLeg"]
        let armorStand = data["id"]?.text == "minecraft:armor_stand"
        var t = SavedAnimalPose.transform(part.transform,name: name,data: data)
        t = ArmadilloPose.transform(t,name: name,data: data,inverted: inverted)
        t = EndermanPose.transform(t,name: name,data: data)
        t = ShulkerPose.transform(t,name: name,data: data)
        let poseName = name == "hat" && rootChild ? "head" : name
        if data["id"]?.text == "minecraft:wolf",data["Sitting"]?.integer == 1 {
            switch name {
            case "upper_body": t[0] = -1; t[1] = 16; t[2] = -3; t[3] = 1.2566371; t[4] = 0
            case "body": t[0] = 0; t[1] = 18; t[2] = 0; t[3] = 0.7853982
            case "tail": t[0] = -1; t[1] = 21; t[2] = 6
            case "right_hind_leg": t[0] = -2.5; t[1] = 22.7; t[2] = 2; t[3] = 4.712389
            case "left_hind_leg": t[0] = 0.5; t[1] = 22.7; t[2] = 2; t[3] = 4.712389
            case "right_front_leg": t[0] = -2.49; t[1] = 17; t[2] = -4; t[3] = 5.811947
            case "left_front_leg": t[0] = 0.51; t[1] = 17; t[2] = -4; t[3] = 5.811947
            default: break
            }
        }
        if armorStand,let key = poseNames[poseName] {
            let values = data["Pose"]?[key]?.items.compactMap(\.number) ?? []
            if values.count == 3,values.allSatisfy({ $0.isFinite && abs($0) < 36000 }) { for i in 0..<3 { t[3+i] = Float(values[i]) * .pi/180 } }
            else if name == "left_arm" { t[3] = -10 * .pi/180; t[5] = -10 * .pi/180 }
            else if name == "right_arm" { t[3] = -15 * .pi/180; t[5] = 10 * .pi/180 }
            else if name == "left_leg" { t[5] = -1 * .pi/180 }
            else if name == "right_leg" { t[5] = 1 * .pi/180 }
        } else if EntityModelParts.isZombie(data),["left_arm","right_arm","left_sleeve","right_sleeve"].contains(name) {
            let left = name.hasPrefix("left")
            t[3] = -.pi/2.25; t[4] = left ? 0.1 : -0.1; t[5] = left ? -0.1 : 0.1
        } else if !EndermanPose.carrying(data) && ["left_arm","right_arm","left_sleeve","right_sleeve"].contains(name) {
            let left = name.hasPrefix("left"),equipment = EntityEquipment(data)
            let slot = left == (data["LeftHanded"]?.integer != 1) ? 1 : 0
            if equipment.hands.indices.contains(slot),let id = equipment.hands[slot]["id"]?.text,id != "minecraft:air" { t[3] = t[3]*0.5 - Float.pi/10 }
        } else if !SavedAnimalPose.locksHead(data),!ArmadilloPose.active(data),poseName == (EntityModelParts.isHorse(data) ? "head_parts" : "head"),let pitch = data["Rotation"]?.items.dropFirst().first?.number,pitch.isFinite {
            t[3] += Float(max(-90,min(90,pitch))) * (inverted ? -1 : 1) * .pi/180
        }
        let rx = simd_float4x4(simd_quatf(angle: t[3],axis: SIMD3(1,0,0)))
        let ry = simd_float4x4(simd_quatf(angle: t[4],axis: SIMD3(0,1,0)))
        let rz = simd_float4x4(simd_quatf(angle: t[5],axis: SIMD3(0,0,1)))
        var translation = matrix_identity_float4x4; translation.columns.3 = SIMD4(t[0],t[1],t[2],1)
        var scale = matrix_identity_float4x4; scale.columns.0.x = t[6]; scale.columns.1.y = t[7]; scale.columns.2.z = t[8]
        return translation*rz*ry*rx*scale
    }

    package static func anchor(_ root: ModelPart,name target: String,data: NBT) -> simd_float4x4? {
        let inverted = NamedEntityPose.active(data)
        func visit(_ part: ModelPart,name: String,parent: simd_float4x4,depth: Int) -> simd_float4x4? {
            guard part.transform.count == 9,depth <= 32 else { return nil }
            let matrix = parent*local(part,name: name,data: data,rootChild: depth == 1,inverted: inverted)
            if name == target { return matrix }
            for (name,child) in part.children.sorted(by: { $0.key < $1.key }) {
                if let found = visit(child,name: name,parent: matrix,depth: depth+1) { return found }
            }
            return nil
        }
        return visit(root,name: "",parent: matrix_identity_float4x4,depth: 0)
    }

    package static func faces(_ root: ModelPart,data: NBT,only: Set<String>? = nil) -> [[[Float]]] {
        geometry(root,data: data,only: only,animate: false).map(\.vertices)
    }

    package static func motion(_ root: ModelPart,name: String,data: NBT) -> EntityPartMotion? {
        guard data["id"]?.text != "minecraft:armor_stand",!EndermanPose.carrying(data),let matrix = anchor(root,name: name,data: data) else { return nil }
        return motion(matrix,name: name)
    }

    private static func motion(_ matrix: simd_float4x4,name: String) -> EntityPartMotion? {
        guard ["left_arm","right_arm","left_sleeve","right_sleeve"].contains(name) else { return nil }
        let pivot = matrix.columns.3,axis = matrix.columns.0
        return EntityPartMotion(pivot: SIMD3(pivot.x,pivot.y,pivot.z),axis: SIMD3(axis.x,axis.y,axis.z),amplitude: name.hasPrefix("left") ? -0.05 : 0.05)
    }

    package static func geometry(_ root: ModelPart,data: NBT,only: Set<String>? = nil,hiddenParts: Set<String> = [],animate: Bool) -> [Face] {
        let armorStand = data["id"]?.text == "minecraft:armor_stand", inverted = NamedEntityPose.active(data)
        var result: [Face] = []
        func visit(_ part: ModelPart,name: String,parent: simd_float4x4,depth: Int,included: Bool,inherited: EntityPartMotion?) {
            guard depth <= 32,part.transform.count == 9,part.visible != false,!hiddenParts.contains(name),EntityModelParts.visible(name,data: data) else { return }
            let matrix = parent*local(part,name: name,data: data,rootChild: depth == 1,inverted: inverted)
            let motion = animate && !armorStand && !EndermanPose.carrying(data) ? Self.motion(matrix,name: name) ?? inherited : nil
            let selected = only == nil || included || only!.contains(name)
            let hidden = !ArmadilloPose.drawsCubes(name,data: data) || armorStand && ((name == "left_arm" || name == "right_arm") && data["ShowArms"]?.integer != 1 || name == "base_plate" && data["NoBasePlate"]?.integer == 1)
            if selected && !hidden {
                for cube in part.cubes { for face in cube.quads where face.count == 4 && face.allSatisfy({ $0.count == 5 }) {
                    let vertices = face.map { vertex in
                        let p = matrix*SIMD4(vertex[0],vertex[1],vertex[2],1)
                        return [p.x,p.y,p.z,vertex[3],vertex[4]]
                    }
                    result.append(Face(vertices: vertices,motion: motion))
                } }
            }
            for (key,child) in part.children.sorted(by: { $0.key < $1.key }) { visit(child,name: key,parent: matrix,depth: depth+1,included: selected && only != nil,inherited: motion) }
        }
        visit(root,name: "",parent: matrix_identity_float4x4,depth: 0,included: false,inherited: nil)
        return result
    }
}
