import Foundation
import WorldModel

package enum WorldEnvironmentReader {
    package static func read(_ directory: WorldDirectory, data: NBT) -> (WorldEnvironment, [FileReadIssue]) {
        var issues: [FileReadIssue] = []
        func external(_ name: String) -> NBT? {
            let file = directory.root.appendingPathComponent("data/minecraft/" + name + ".dat")
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            do {
                let root = try WorldMetadata.read(file)
                guard case .compound? = root["data"] else { throw WorldError.invalid(name + ".dat has no data compound") }
                return root["data"]
            } catch {
                issues.append(FileReadIssue(file: file, message: error.localizedDescription))
                return .compound([:])
            }
        }
        let clocks = external("world_clocks") ?? data["world_clocks"]
        let time = clocks?["minecraft:overworld"]?["total_ticks"]?.integer ?? (clocks == nil ? data["DayTime"]?.integer ?? data["day_time"]?.integer : nil)
        if clocks != nil, time == nil, !issues.contains(where: { $0.file.lastPathComponent == "world_clocks.dat" }) {
            issues.append(
                FileReadIssue(
                    file: directory.root.appendingPathComponent("data/minecraft/world_clocks.dat"),
                    message: "Saved Overworld clock has no valid total_ticks; world time is unavailable"))
        }
        let weather = external("weather") ?? data
        func flag(_ name: String) -> Bool? {
            guard let value = weather[name] else { return nil }
            guard let number = value.integer, number == 0 || number == 1 else {
                issues.append(
                    FileReadIssue(
                        file: directory.root.appendingPathComponent("level.dat"), message: "Invalid saved " + name + " weather flag; weather is unavailable"))
                return nil
            }
            return number == 1
        }
        let raining = flag("raining")
        let thundering = flag("thundering")
        return (WorldEnvironment(time: time.map(Int64.init), raining: raining, thundering: thundering), issues)
    }
}
