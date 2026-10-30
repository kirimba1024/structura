import Assets
import Foundation
import Minecraft
import WorldModel

package enum WolfPose {
    package static func active(_ data: NBT) -> Bool {
        data["id"]?.text == "minecraft:wolf" && (data["Sitting"]?.integer == 1 || tail(data).angle != nil)
    }

    package static func limitation(_ data: NBT) -> String? {
        tail(data).unavailable ? "Wolf tail pose is unavailable for the saved max-health attributes. The saved data is preserved." : nil
    }

    package static func transform(_ original: [Float],name: String,data: NBT) -> [Float] {
        guard data["id"]?.text == "minecraft:wolf",original.count == 9 else { return original }
        var t = original
        if data["Sitting"]?.integer == 1 {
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
        if name == "tail",let angle = tail(data).angle { t[3] = angle }
        return t
    }

    private static func tail(_ data: NBT) -> (angle: Float?,unavailable: Bool) {
        guard data["id"]?.text == "minecraft:wolf" else { return (nil,false) }
        if let anger = data["AngerTime"]?.integer,anger > 0,anger <= Int(Int32.max) { return (1.5393804,false) }
        let owner: Bool
        if case .ints(let value)? = data["Owner"] { owner = value.count == 4 }
        else { owner = data["Owner"]?.text.flatMap(UUID.init(uuidString:)) != nil }
        guard owner,data["Health"] != nil else { return (nil,false) }
        let saved = ResourceKnowledge.savedHealth(data)
        guard let health = saved.value else { return (nil,false) }
        guard let maximum = Self.maximum(saved.attribute) else { return (nil,true) }
        let limit = Float(max(1,min(1024,maximum))),value = Float(max(0,min(Double(limit),health)))
        return ((0.55-((limit-value)/limit)*0.4)*Float.pi,false)
    }

    private static func maximum(_ attribute: NBT?) -> Double? {
        guard let attribute else { return 8 }
        guard let base = (attribute["base"] ?? attribute["Base"])?.number,base.isFinite else { return nil }
        guard let stored = attribute["modifiers"] ?? attribute["Modifiers"] else { return base }
        guard case .list(let type,let modifiers) = stored,type == 10 || modifiers.isEmpty,modifiers.count <= 1024 else { return nil }
        var additions = 0.0,multipliers: [Double] = [],totals: [Double] = [],identities: Set<String> = []
        for modifier in modifiers {
            let identity: String
            if let id = modifier["id"]?.text,let canonical = modifierIdentity(id) { identity = canonical }
            else if case .ints(let value)? = modifier["UUID"],value.count == 4 { identity = value.map(String.init).joined(separator: ",") }
            else if let id = modifier["UUID"]?.text,let uuid = UUID(uuidString: id) { identity = uuid.uuidString }
            else { return nil }
            guard identities.insert(identity).inserted,let amount = (modifier["amount"] ?? modifier["Amount"])?.number,amount.isFinite else { return nil }
            let operation = modifier["operation"]?.text ?? modifier["Operation"]?.integer.flatMap { (0...2).contains($0) ? ["add_value","add_multiplied_base","add_multiplied_total"][$0] : nil }
            switch operation {
            case "add_value": additions += amount
            case "add_multiplied_base": multipliers.append(amount)
            case "add_multiplied_total": totals.append(amount)
            default: return nil
            }
        }
        let adjusted = base+additions
        var result = adjusted
        for amount in multipliers { result += adjusted*amount }
        for amount in totals { result *= 1+amount }
        return result.isFinite ? result : nil
    }

    private static func modifierIdentity(_ text: String) -> String? {
        guard text.utf8.count <= 1024 else { return nil }
        let id = ResourceIdentifier(text)
        func valid(_ value: String,path: Bool) -> Bool {
            !value.isEmpty && value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0) || path && $0 == 47 }
        }
        return valid(id.namespace,path: false) && valid(id.path,path: true) ? id.identifier : nil
    }
}
