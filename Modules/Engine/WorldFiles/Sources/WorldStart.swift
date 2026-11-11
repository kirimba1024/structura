import Foundation
import Minecraft
import Voxel
import WorldModel

package struct WorldStart: Sendable {
    package let location: WorldLocation
    package let issues: [FileReadIssue]
    package let environment: WorldEnvironment
    package var dayTime: Int? { environment.dayTime }

    package init(world: URL) throws {
        let directoryInfo = try WorldDirectory(world)
        let regions = world.appendingPathComponent("region")
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: regions.path, isDirectory: &directory), directory.boolValue else {
            throw WorldError.invalid("Choose a generated Java dimension with a region folder")
        }
        let file = directoryInfo.root.appendingPathComponent("level.dat")
        let root = try WorldMetadata.read(file)
        guard let data = root["Data"], case .compound = data else { throw WorldError.invalid("level.dat has no Data compound") }
        let (environment, environmentIssues) = WorldEnvironmentReader.read(directoryInfo, data: data)
        self.environment = environment
        let localID = try WorldMetadata.singleplayerID(root)
        var player: NBT?
        var readIssues = environmentIssues
        do {
            player = try WorldMetadata.localPlayer(directoryInfo, level: root)
            if localID != nil {
                let values = player?["Pos"]?.items.compactMap(\.number) ?? []
                let rotation = player?["Rotation"]?.items.compactMap(\.number) ?? []
                guard values.count == 3, values.allSatisfy(\.isFinite), abs(values[0]) <= Double(WorldLimits.horizontal.upperBound),
                    abs(values[2]) <= Double(WorldLimits.horizontal.upperBound),
                    values[1] >= -2048, values[1] + 1.62 < 2048, rotation.count == 2, rotation.allSatisfy(\.isFinite)
                else {
                    throw WorldError.invalid("Invalid local player Pos or Rotation in its profile")
                }
            }
        } catch {
            guard let localID else { throw error }
            let file = WorldMetadata.playerDirectory(directoryInfo, level: root).appendingPathComponent(localID + ".dat")
            readIssues.append(FileReadIssue(file: file, message: error.localizedDescription))
            player = nil
        }
        let position = player?["Pos"]?.items.compactMap(\.number) ?? []
        let rotation = player?["Rotation"]?.items.compactMap(\.number) ?? []
        let spawn: SIMD3<Double>
        let spawnDimension: String
        let spawnYaw: Double
        let spawnPitch: Double
        if let value = data["spawn"] {
            guard case .ints(let position)? = value["pos"], position.count == 3, let dimension = value["dimension"]?.text,
                let yaw = value["yaw"]?.number, let pitch = value["pitch"]?.number, yaw.isFinite, pitch.isFinite, abs(yaw) <= 180, abs(pitch) <= 90
            else {
                throw WorldError.invalid("Invalid world spawn in level.dat")
            }
            spawn = SIMD3(Double(position[0]), Double(position[1]), Double(position[2]))
            spawnDimension = dimension
            spawnYaw = yaw
            spawnPitch = pitch
        } else {
            spawn = SIMD3(data["SpawnX"]?.number ?? 0, data["SpawnY"]?.number ?? 96, data["SpawnZ"]?.number ?? 0)
            spawnDimension = "minecraft:overworld"
            spawnYaw = 135
            spawnPitch = 20
        }
        let playerDimension =
            player?["Dimension"]?.text ?? [0: "minecraft:overworld", -1: "minecraft:the_nether", 1: "minecraft:the_end"][player?["Dimension"]?.integer ?? 0]
        let overworld = playerDimension == directoryInfo.dimension.id
        let usePlayer = overworld && position.count == 3
        let useSpawn = directoryInfo.dimension.id == spawnDimension
        let point = usePlayer ? SIMD3<Double>(position[0], position[1] + 1.62, position[2]) : (useSpawn ? spawn + SIMD3(0, 8, 0) : SIMD3(0, 80, 0))
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite, abs(point.x) < WorldLimits.serializedMagnitudeExclusive,
            abs(point.z) < WorldLimits.serializedMagnitudeExclusive, abs(point.y) < 2048, rotation.allSatisfy(\.isFinite)
        else {
            throw WorldError.invalid("Invalid player or spawn coordinates")
        }
        let yaw = usePlayer ? rotation.first ?? 135 : (useSpawn ? spawnYaw : 135)
        let pitch = usePlayer && rotation.count == 2 ? rotation[1] : (useSpawn ? spawnPitch : 20)
        location = WorldLocation(
            position: point, yaw: yaw, pitch: min(89, max(-89, pitch)),
            name: (data["LevelName"]?.text ?? directoryInfo.root.lastPathComponent)
                + (directoryInfo.dimension.id == "minecraft:overworld" ? "" : " / " + directoryInfo.dimension.name))
        issues = readIssues
    }
}
