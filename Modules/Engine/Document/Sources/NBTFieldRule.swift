import Foundation
import Minecraft
import Voxel
import WorldModel

package struct NBTFieldRule {
    package let minimum: Double?
    package let maximum: Double?
    package var maximumExclusive = false
    package let choices: [(value: String, label: String)]
    package let hint: String

    package static func player(_ path: [NBTPath.Component]) -> Self? {
        if path == [.key("Rotation"), .index(1)] {
            return Self(minimum: -90, maximum: 90, choices: [], hint: "Pitch −90° up … 90° down")
        }
        if path.count == 2, path[0] == .key("Pos"), case .index(let axis) = path[1], (0...2).contains(axis) {
            return Self(
                minimum: axis == 1 ? -2048 : Double(WorldLimits.horizontal.lowerBound), maximum: axis == 1 ? 2048 : Double(WorldLimits.horizontal.upperBound),
                maximumExclusive: axis == 1,
                choices: [], hint: axis == 1 ? "−2048 ≤ Y < 2048" : "−30,000,000 … 30,000,000")
        }
        guard path.count == 1, case .key(let key) = path[0] else { return nil }
        if ["OnGround", "Invulnerable", "FallFlying", "seenCredits"].contains(key) {
            return Self(minimum: 0, maximum: 1, choices: [("0", "False"), ("1", "True")], hint: "False / True")
        }
        switch key {
        case "playerGameType", "previousPlayerGameType":
            var choices = [("0", "Survival"), ("1", "Creative"), ("2", "Adventure"), ("3", "Spectator")]
            if key == "previousPlayerGameType" { choices.insert(("-1", "Unspecified"), at: 0) }
            return Self(minimum: key == "previousPlayerGameType" ? -1 : 0, maximum: 3, choices: choices, hint: "Choose a game mode")
        case "SelectedItemSlot": return Self(minimum: 0, maximum: 8, choices: [], hint: "Hotbar slot 0 … 8")
        case "foodLevel": return Self(minimum: 0, maximum: 20, choices: [], hint: "0 … 20")
        case "XpP": return Self(minimum: 0, maximum: 1, choices: [], hint: "Progress 0 … 1")
        case "Health": return Self(minimum: 0, maximum: nil, choices: [], hint: "0 or higher · maximum health depends on attributes")
        case "XpLevel", "XpTotal", "foodSaturationLevel", "foodExhaustionLevel", "AbsorptionAmount", "FallDistance":
            return Self(minimum: 0, maximum: nil, choices: [], hint: "0 or higher")
        default: return nil
        }
    }

    package func validate(_ value: NBT) throws {
        guard let number = value.number, number.isFinite,
            minimum.map({ number >= $0 }) ?? true, maximum.map({ maximumExclusive ? number < $0 : number <= $0 }) ?? true
        else {
            throw WorldError.invalid("Allowed value: " + hint)
        }
        if !choices.isEmpty, !choices.contains(where: { Double($0.value) == number }) {
            throw WorldError.invalid("Choose one of the listed values")
        }
    }

    package static func typeHint(_ tag: UInt8) -> String {
        switch tag {
        case 1: "−128 … 127"
        case 2: "−32,768 … 32,767"
        case 3: "−2,147,483,648 … 2,147,483,647"
        case 4: "−9,223,372,036,854,775,808 … 9,223,372,036,854,775,807"
        case 5, 6: "Finite number · keeps its NBT type"
        default: "Text · Enter to accept · Esc to cancel"
        }
    }
    package init(minimum: Double?, maximum: Double?, maximumExclusive: Bool = false, choices: [(value: String, label: String)], hint: String) {
        self.minimum = minimum
        self.maximum = maximum
        self.maximumExclusive = maximumExclusive
        self.choices = choices
        self.hint = hint
    }
}
