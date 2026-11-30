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
        let directory = try WorldDirectory(world)
        try self.init(directory: directory, level: WorldMetadata.read(directory.root.appendingPathComponent("level.dat")))
    }

    init(directory directoryInfo: WorldDirectory, level readLevel: @autoclosure () throws -> NBT) throws {
        let regions = directoryInfo.dimension.storage.appendingPathComponent("region")
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: regions.path, isDirectory: &directory), directory.boolValue else {
            throw WorldError.invalid("Choose a generated Java dimension with a region folder")
        }
        let root = try readLevel()
        guard let data = root["Data"], case .compound = data else { throw WorldError.invalid("level.dat has no Data compound") }
        let (environment, environmentIssues) = WorldEnvironmentReader.read(directoryInfo, data: data)
        self.environment = environment
        let localID = try WorldMetadata.singleplayerID(root)
        let playerEyeHeight = 1.62
        let defaultYaw = 135.0
        let defaultPitch = 20.0
        var player: NBT?
        var readIssues = environmentIssues
        do {
            player = try WorldMetadata.localPlayer(directoryInfo, level: root)
            if localID != nil {
                let values = player?["Pos"]?.items.compactMap(\.number) ?? []
                let rotation = player?["Rotation"]?.items.compactMap(\.number) ?? []
                guard values.count == 3, values.allSatisfy(\.isFinite), abs(values[0]) <= Double(WorldLimits.horizontal.upperBound),
                    abs(values[2]) <= Double(WorldLimits.horizontal.upperBound),
                    values[1] >= -2048, values[1] + playerEyeHeight < 2048, rotation.count == 2, rotation.allSatisfy(\.isFinite)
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
            spawnYaw = defaultYaw
            spawnPitch = defaultPitch
        }
        let playerDimension =
            player?["Dimension"]?.text ?? [0: "minecraft:overworld", -1: "minecraft:the_nether", 1: "minecraft:the_end"][player?["Dimension"]?.integer ?? 0]
        let usePlayer = playerDimension == directoryInfo.dimension.id && position.count == 3
        let spawnInDimension = directoryInfo.dimension.id == spawnDimension
        let point: SIMD3<Double>
        let yaw: Double
        if usePlayer {
            point = SIMD3(position[0], position[1] + playerEyeHeight, position[2])
            yaw = rotation.first ?? defaultYaw
        } else if spawnInDimension {
            let spawnClearance = 8.0
            point = spawn + SIMD3(0, spawnClearance, 0)
            yaw = spawnYaw
        } else {
            point = SIMD3(0, 80, 0)
            yaw = defaultYaw
        }
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite, abs(point.x) < WorldLimits.serializedMagnitudeExclusive,
            abs(point.z) < WorldLimits.serializedMagnitudeExclusive, abs(point.y) < 2048, rotation.allSatisfy(\.isFinite)
        else {
            throw WorldError.invalid("Invalid player or spawn coordinates")
        }
        let pitch: Double
        if usePlayer && rotation.count == 2 {
            pitch = rotation[1]
        } else if spawnInDimension {
            pitch = spawnPitch
        } else {
            pitch = defaultPitch
        }
        location = WorldLocation(
            position: point, yaw: yaw, pitch: min(89, max(-89, pitch)),
            name: (data["LevelName"]?.text ?? directoryInfo.root.lastPathComponent)
                + (directoryInfo.dimension.id == "minecraft:overworld" ? "" : " / " + directoryInfo.dimension.name))
        issues = readIssues
    }
}
