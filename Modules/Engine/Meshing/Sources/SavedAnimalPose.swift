import WorldModel

package enum SavedAnimalPose {
    package static func active(_ data: NBT) -> Bool {
        switch data["id"]?.text {
        case "minecraft:fox": ["Sitting", "Sleeping", "Crouching"].contains { data[$0]?.integer == 1 }
        case "minecraft:cat", "minecraft:ocelot", "minecraft:rabbit", "minecraft:ravager", "minecraft:hoglin", "minecraft:zoglin", "minecraft:strider",
            "minecraft:parrot", "minecraft:bat":
            true
        default: false
        }
    }

    package static func locksHead(_ data: NBT) -> Bool {
        restingBat(data) || data["id"]?.text == "minecraft:fox" && (data["Sleeping"]?.integer == 1 || data["Crouching"]?.integer == 1)
    }

    private static func restingBat(_ data: NBT) -> Bool {
        data["id"]?.text == "minecraft:bat" && (data["BatFlags"]?.integer ?? 0) & 1 != 0
    }

    package static func visible(_ name: String, data: NBT) -> Bool {
        !(data["id"]?.text == "minecraft:fox" && data["Sleeping"]?.integer == 1 && data["Crouching"]?.integer != 1
            && ["left_front_leg", "right_front_leg", "left_hind_leg", "right_hind_leg"].contains(name))
    }

    package static func transform(_ original: [Float], name: String, data: NBT) -> [Float] {
        if EntityModelParts.isHorse(data) {
            var result = original
            if name.contains("_front_") && name.hasSuffix("_leg") { result[2] = -10 }
            return result
        }
        guard active(data) else { return original }
        var t = original
        switch data["id"]?.text {
        case "minecraft:ocelot":
            if name == "tail2" { t[3] = 1.7278761 }
        case "minecraft:rabbit":
            if name.hasSuffix("_haunch") { t[3] = -21 * .pi / 180 }
            if name.hasSuffix("_front_leg") { t[3] = -11 * .pi / 180 }
        case "minecraft:ravager":
            if name == "mouth" { t[3] = .pi * 0.01 }
        case "minecraft:hoglin", "minecraft:zoglin":
            if name == "mane" { t[2] = EntityAppearance.isBaby(data) ? -3 : -7 }
        case "minecraft:strider":
            if name == "body" { t[1] = 2 }
        case "minecraft:bat":
            if !restingBat(data) {
                switch name {
                case "body", "head":
                    t[1] = 15.672
                    t[3] = name == "body" ? 0.7705629 : 0.23177972
                case "feet": t[3] = -0.18762289
                case "left_wing", "right_wing": t[4] = name == "left_wing" ? 0.13892823 : -0.13892823
                case "left_wing_tip", "right_wing_tip": t[4] = name == "left_wing_tip" ? -0.27569598 : 0.27569598
                default: break
                }
                return t
            }
            switch name {
            case "head", "body":
                t[1] = 16.5
                t[3] = 3.1415927
            case "feet": t[3] = 0
            case "left_wing", "right_wing":
                t[2] = 1
                t[4] = name == "left_wing" ? 0.17453292 : -0.17453292
            case "left_wing_tip", "right_wing_tip": t[4] = name == "left_wing_tip" ? 2.0943952 : -2.0943952
            default: break
            }
        case "minecraft:cat":
            if data["Sitting"]?.integer != 1 {
                if name == "tail2" { t[3] = 1.7278761 }
                return t
            }
            switch name {
            case "body":
                t[1] = 8
                t[2] = -5
                t[3] = 0.7853982
            case "head":
                t[1] = 11.7
                t[2] = -8
            case "tail1":
                t[1] = 23
                t[2] = 6
                t[3] = 1.7278761
            case "tail2":
                t[1] = 22
                t[2] = 13.2
                t[3] = 2.670354
            case "left_front_leg", "right_front_leg":
                t[1] = 16.1
                t[2] = -7
                t[3] = -0.15707964
            case "left_hind_leg", "right_hind_leg":
                t[1] = 21
                t[2] = 1
                t[3] = -1.5707964
            default: break
            }
        case "minecraft:parrot":
            let sitting = data["Sitting"]?.integer == 1
            switch name {
            case "head": if sitting { t[1] = 17.59 }
            case "body":
                if sitting { t[1] = 18.4 }
                t[3] = 0.4937
            case "tail":
                if sitting { t[1] = 22.97 }
                t[3] = sitting ? 1.5388988 : 1.015
            case "left_wing", "right_wing":
                if sitting { t[1] = 18.84 }
                t[3] = -0.6981
                t[4] = -3.1415927
                t[5] = name == "left_wing" ? -0.0873 : 0.0873
            case "left_leg", "right_leg":
                if sitting { t[1] = 23.9 }
                t[3] = sitting ? 1.5408964 : -0.0299
                t[5] = 0
            case "feather": t[3] = -0.2214
            default: break
            }
        case "minecraft:fox":
            let baby = EntityAppearance.isBaby(data)
            if data["Crouching"]?.integer == 1 {
                switch name {
                case "body":
                    t[1] = 19
                    t[3] = 1.6755161
                    t[4] = 0.01
                case "head":
                    t[1] = 19.5
                    t[3] = 0
                    t[4] = data["Sleeping"]?.integer == 1 ? -2.0943952 : 0
                    t[5] = data["Sleeping"]?.integer == 1 ? 1 / 22 : 0
                case "left_hind_leg", "right_hind_leg": t[5] = 0.01
                case "left_front_leg", "right_front_leg": t[5] = 0.005
                default: break
                }
            } else if data["Sleeping"]?.integer == 1 {
                switch name {
                case "body":
                    t[1] = 21
                    t[2] = baby ? -2 : -6
                    t[3] = 1.5707964
                    t[5] = -1.5707964
                case "tail": t[3] = baby ? -2.1816616 : -2.6179938
                case "head":
                    t[0] = 1
                    t[1] = 19.49
                    t[2] = -3
                    t[3] = 0
                    t[4] = -2.0943952
                    t[5] = 0.045454547
                default: break
                }
            } else {
                switch name {
                case "body":
                    t[1] = 9
                    t[2] = -3
                    t[3] = 0.5235988
                case "tail":
                    t[0] = -4
                    t[1] = 15
                    t[2] = -2
                    t[3] = 0.7853982
                case "head":
                    t[1] = baby ? 13 : 10
                    t[2] = baby ? -3.75 : -0.25
                    t[3] = 0
                    t[4] = 0
                case "left_hind_leg", "right_hind_leg":
                    t[1] = 21.5
                    t[2] = 6.75
                    t[3] = -1.3089969
                case "left_front_leg", "right_front_leg": t[3] = -0.2617994
                default: break
                }
            }
        default: break
        }
        return t
    }
}
