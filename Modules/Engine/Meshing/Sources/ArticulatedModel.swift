import Assets
import Foundation
import Voxel
import WorldModel
import simd

package enum ArticulatedModel {
    package struct Face {
        package let vertices: [[Float]]
        package let motion: EntityPartMotion?
    }
    private static func parameters(_ part: ModelPart, name: String, data: NBT, rootChild: Bool, inverted: Bool, riding: Bool, headYaw: Float, head: [Float]?)
        -> [Float]
    {
        let poseNames = ["head": "Head", "body": "Body", "left_arm": "LeftArm", "right_arm": "RightArm", "left_leg": "LeftLeg", "right_leg": "RightLeg"]
        let armorStand = data["id"]?.text == "minecraft:armor_stand"
        let original = rootChild && name == "hat" ? head ?? part.transform : part.transform
        var t = SavedAnimalPose.transform(original, name: name, data: data)
        t = ArmadilloPose.transform(t, name: name, data: data)
        t = WolfPose.transform(t, name: name, data: data)
        t = CamelPose.transform(t, name: name, data: data)
        t = BreezePose.transform(t, name: name, data: data)
        if riding { t = RidingPose.transform(t, name: name, data: data) }
        t = EndermanPose.transform(t, name: name, data: data, riding: riding)
        t = ShulkerPose.transform(t, name: name, data: data)
        t = WitherPose.transform(t, name: name, data: data)
        if EntityModelParts.isSpider(data), name.hasSuffix("_leg") {
            let left = name.hasPrefix("left_")
            let middle = name.contains("_middle_")
            let front = name.contains("_front_")
            t[4] = (left == front ? 1 : -1) * (middle ? .pi / 8 : .pi / 4)
            t[5] = (left ? 1 : -1) * (middle ? 0.58119464 : .pi / 4)
        }
        let poseName = rootChild && EntityModelParts.followsHeadPose(name, data: data) ? "head" : name
        if poseName == (EntityModelParts.isHorse(data) ? "head_parts" : "head") {
            t[4] = EntityHeadPose.yaw(t[4], data: data, relative: headYaw, inverted: inverted)
        }
        t = HumanoidPose.transform(t, name: poseName, data: data)
        if armorStand, let key = poseNames[poseName] {
            let values = data["Pose"]?[key]?.items.compactMap(\.number) ?? []
            if values.count == 3, values.allSatisfy({ $0.isFinite && abs($0) < 36000 }) {
                for i in 0..<3 { t[3 + i] = Float(values[i]) * .pi / 180 }
            } else if name == "left_arm" {
                t[3] = -10 * .pi / 180
                t[5] = -10 * .pi / 180
            } else if name == "right_arm" {
                t[3] = -15 * .pi / 180
                t[5] = 10 * .pi / 180
            } else if name == "left_leg" {
                t[5] = -1 * .pi / 180
            } else if name == "right_leg" {
                t[5] = 1 * .pi / 180
            }
        } else if EntityModelParts.isZombie(data), ["left_arm", "right_arm", "left_sleeve", "right_sleeve"].contains(name) {
            let left = name.hasPrefix("left")
            t[3] = -.pi / 2.25
            t[4] = left ? 0.1 : -0.1
            t[5] = left ? -0.1 : 0.1
        } else if !EndermanPose.carrying(data) && ["left_arm", "right_arm", "left_sleeve", "right_sleeve"].contains(name) {
            let left = name.hasPrefix("left")
            if HumanoidPose.itemArm(data, left: left) { t[3] = t[3] * 0.5 - Float.pi / 10 }
        } else if poseName == (EntityModelParts.isHorse(data) ? "head_parts" : "head") {
            t[3] = EntityHeadPose.rotation(t[3], data: data, inverted: inverted)
        }
        return t
    }

    private static func local(_ part: ModelPart, name: String, data: NBT, rootChild: Bool, inverted: Bool, riding: Bool, headYaw: Float, head: [Float]?)
        -> simd_float4x4
    {
        EntityPartTransform.local(
            parameters(part, name: name, data: data, rootChild: rootChild, inverted: inverted, riding: riding, headYaw: headYaw, head: head))
    }

    package static func anchor(_ root: ModelPart, name target: String, data: NBT, riding: Bool = false, headYaw: Float = 0) -> simd_float4x4? {
        let inverted = NamedEntityPose.invertsLook(data)
        let head = root.children["head"]?.transform
        func visit(_ part: ModelPart, name: String, parent: simd_float4x4, depth: Int) -> simd_float4x4? {
            guard part.transform.count == 9, depth <= 32 else { return nil }
            let matrix = parent * local(part, name: name, data: data, rootChild: depth == 1, inverted: inverted, riding: riding, headYaw: headYaw, head: head)
            if name == target { return matrix }
            for (name, child) in part.children.sorted(by: { $0.key < $1.key }) {
                if let found = visit(child, name: name, parent: matrix, depth: depth + 1) { return found }
            }
            return nil
        }
        return visit(root, name: "", parent: matrix_identity_float4x4, depth: 0)
    }

    package static func faces(_ root: ModelPart, data: NBT, only: Set<String>? = nil) -> [[[Float]]] {
        geometry(root, data: data, only: only, animate: false).map(\.vertices)
    }

    package static func motion(
        _ root: ModelPart, name: String, data: NBT, animations: [String: EntityAnimationDefinition] = [:], supportsReaction: Bool = true, riding: Bool = false,
        headYaw: Float = 0
    ) -> EntityPartMotion? {
        let inverted = NamedEntityPose.invertsLook(data)
        let head = root.children["head"]?.transform
        func visit(_ part: ModelPart, key: String, parent: simd_float4x4, depth: Int, inherited: EntityPartMotion?) -> EntityPartMotion? {
            guard depth <= 32, part.transform.count == 9 else { return nil }
            let values = parameters(part, name: key, data: data, rootChild: depth == 1, inverted: inverted, riding: riding, headYaw: headYaw, head: head)
            let motion = EntityIdleMotion.append(
                parent: parent, rest: values, name: key, data: data, inherited: inherited, animations: animations,
                animationRest: part.transform, bone: depth == 0 && part.children["root"] == nil ? "root" : key, supportsReaction: supportsReaction,
                riding: riding)
            if key == name { return motion }
            let matrix = parent * EntityPartTransform.local(values)
            for (key, child) in part.children.sorted(by: { $0.key < $1.key }) {
                if let result = visit(child, key: key, parent: matrix, depth: depth + 1, inherited: motion) { return result }
            }
            return nil
        }
        return visit(root, key: "", parent: matrix_identity_float4x4, depth: 0, inherited: nil)
    }

    package static func geometry(
        _ root: ModelPart, data: NBT, only: Set<String>? = nil, hiddenParts: Set<String> = [], animate: Bool,
        animations: [String: EntityAnimationDefinition] = [:], supportsReaction: Bool = true, riding: Bool = false, headYaw: Float = 0
    ) -> [Face] {
        let armorStand = data["id"]?.text == "minecraft:armor_stand"
        let inverted = NamedEntityPose.invertsLook(data)
        let head = root.children["head"]?.transform
        var result: [Face] = []
        func visit(_ part: ModelPart, name: String, parent: simd_float4x4, depth: Int, included: Bool, inherited: EntityPartMotion?) {
            let kind = data["id"]?.text
            let visibility: EntityPartMotion.Visibility? =
                kind == "minecraft:frog" && name == "croaking_body"
                ? .frogCroak
                : kind == "minecraft:armadillo" && name == "cube"
                    ? .armadilloShell
                    : kind == "minecraft:armadillo" && ["left_hind_leg", "right_hind_leg", "tail"].contains(name) ? .armadilloRear : nil
            let savedVisible = part.visible != false && EntityModelParts.visible(name, data: data)
            let expanded = animate && !animations.isEmpty
            guard depth <= 32, part.transform.count == 9, !hiddenParts.contains(name), savedVisible || expanded && visibility != nil else {
                return
            }
            let values = parameters(part, name: name, data: data, rootChild: depth == 1, inverted: inverted, riding: riding, headYaw: headYaw, head: head)
            let matrix = parent * EntityPartTransform.local(values)
            let motion =
                animate
                ? EntityIdleMotion.append(
                    parent: parent, rest: values, name: name, data: data, inherited: inherited, animations: animations,
                    animationRest: part.transform, bone: depth == 0 && part.children["root"] == nil ? "root" : name, supportsReaction: supportsReaction,
                    riding: riding) : nil
            let selected = only == nil || included || only!.contains(name)
            let hidden =
                !ArmadilloPose.drawsCubes(name, data: data)
                || armorStand
                    && ((name == "left_arm" || name == "right_arm") && data["ShowArms"]?.integer != 1
                        || name == "base_plate" && data["NoBasePlate"]?.integer == 1)
            if selected && (!hidden || expanded && kind == "minecraft:armadillo" && name == "body") {
                let rule: EntityPartMotion.Visibility? = kind == "minecraft:armadillo" && name == "body" ? .armadilloBody : visibility
                let faceMotion = rule.flatMap { motion?.visibility($0, saved: savedVisible && !hidden) } ?? motion
                for cube in part.cubes {
                    for face in cube.quads where face.count == 4 && face.allSatisfy({ $0.count == 5 }) {
                        let vertices = face.map { vertex in
                            let p = matrix * SIMD4(vertex[0], vertex[1], vertex[2], 1)
                            return [p.x, p.y, p.z, vertex[3], vertex[4]]
                        }
                        result.append(Face(vertices: vertices, motion: faceMotion))
                    }
                }
            }
            for (key, child) in part.children.sorted(by: { $0.key < $1.key }) {
                visit(child, name: key, parent: matrix, depth: depth + 1, included: selected && only != nil, inherited: motion)
            }
        }
        visit(root, name: "", parent: matrix_identity_float4x4, depth: 0, included: false, inherited: nil)
        return result
    }
}
