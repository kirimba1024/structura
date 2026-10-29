import Foundation
import Minecraft
import WorldModel

package struct EntityStatus: Sendable {
    package enum Tone: Equatable,Sendable { case helpful,harmful,neutral }
    package struct State: Sendable {
        package let name: String
        package let symbol: String
        package let tone: Tone
    }
    package struct Effect: Sendable {
        package let identifier: String?
        package let name: String
        package let level: Int?
        package let duration: Int?
        package let tone: Tone
        package var title: String { name+(level.map { $0 > 1 ? " \($0)" : "" } ?? "") }
        package var detail: String {
            let time = duration.map { $0 == -1 ? "Infinite saved duration" : "Saved duration: \($0) ticks" } ?? "Saved duration unavailable"
            return [identifier ?? "Unidentified saved effect",time].joined(separator: "\n")
        }
    }
    package let name: String
    package let health: Double?
    package let maximumHealth: Double?
    package let states: [State]
    package let effects: [Effect]
    package let unpreparedEffects: Int
    package static let effectLimit = 32
    package var detailCount: Int { max(0,states.count-1)+max(0,effects.count-2)+unpreparedEffects }

    package init(entity: WorldEntity,name: String,guide: ResourceGuide? = nil,belowSurface: Int? = nil) {
        self.name = !entity.id.hasPrefix("minecraft:") && guide?.entry(entity.id)?.kinds.contains("entity") != true && !name.contains(entity.id)
            ? name+" · "+entity.id : name
        let information = ResourceKnowledge.entity(entity),data = entity.data
        health = information.health; maximumHealth = information.maximumHealth
        var states: [State] = []
        if let fire = data["Fire"]?.integer,fire > 0 { states.append(.init(name: "On fire",symbol: "flame.fill",tone: .harmful)) }
        if entity.id == "minecraft:player",let mode = data["playerGameType"]?.integer,(0...3).contains(mode) {
            states.append(.init(name: ["Survival","Creative","Adventure","Spectator"][Int(mode)],symbol: "person.fill",tone: .neutral))
        }
        if let belowSurface,belowSurface > 0 {
            states.append(.init(name: "\(belowSurface) block\(belowSurface == 1 ? "" : "s") below surface",symbol: "arrow.down",tone: .neutral))
        }
        for (field,name,symbol) in [("Invulnerable","Invulnerable","shield.fill"),("NoAI","No AI","pause.fill"),
            ("NoGravity","No gravity","arrow.up"),("Silent","Silent","speaker.slash.fill")] where data[field]?.integer == 1 {
            states.append(.init(name: name,symbol: symbol,tone: .neutral))
        }
        if data["IsBaby"]?.integer == 1 || (entity.id != "minecraft:item" && (data["Age"]?.integer ?? 0) < 0) {
            states.append(.init(name: "Baby",symbol: "pawprint.fill",tone: .neutral))
        }
        self.states = states
        let stored = (data["active_effects"] ?? data["ActiveEffects"])?.items ?? []
        unpreparedEffects = max(0,stored.count-Self.effectLimit)
        let effects = stored.prefix(Self.effectLimit).compactMap { value -> Effect? in
            let duration = (value["duration"] ?? value["Duration"])?.integer
            if let duration,duration <= 0,duration != -1 { return nil }
            let raw = (value["id"] ?? value["Id"])?.text
            let identifier = raw.flatMap { $0.utf8.count <= 256 && !$0.isEmpty ? ResourceIdentifier($0).identifier : nil }
            let legacy = (value["Id"] ?? value["id"])?.integer
            let entry = identifier.flatMap { guide?.entry($0) }
            let title = entry?.kinds.contains("effect") == true ? entry!.name : identifier ?? legacy.map { "Effect #\($0)" } ?? "Unidentified effect"
            let amplifier = (value["amplifier"] ?? value["Amplifier"])?.integer
            let level = amplifier.flatMap { $0 >= 0 && $0 < Int.max ? $0+1 : nil }
            return Effect(identifier: identifier,name: title,level: level,duration: duration,tone: identifier.map(Self.tone) ?? .neutral)
        }
        self.effects = effects.filter { $0.tone == .harmful }+effects.filter { $0.tone == .helpful }+effects.filter { $0.tone == .neutral }
    }

    private static func tone(_ identifier: String) -> Tone {
        if harmful.contains(identifier) { return .harmful }
        if helpful.contains(identifier) { return .helpful }
        return .neutral
    }
    private static let harmful: Set<String> = ["blindness","darkness","hunger","infested","instant_damage","levitation",
        "mining_fatigue","nausea","oozing","poison","slowness","unluck","weakness","weaving","wind_charged","wither"].reduce(into: []) { $0.insert("minecraft:"+$1) }
    private static let helpful: Set<String> = ["absorption","conduit_power","dolphins_grace","fire_resistance","haste","health_boost",
        "hero_of_the_village","instant_health","invisibility","jump_boost","luck","night_vision","regeneration","resistance",
        "saturation","slow_falling","speed","strength","water_breathing"].reduce(into: []) { $0.insert("minecraft:"+$1) }
}
