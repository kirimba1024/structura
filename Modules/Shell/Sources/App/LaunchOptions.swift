import Assets
import Batch
import Concurrency
import Foundation
import Meshing
import Voxel
import WorldModel

struct LaunchOptions: Sendable {
    var batch: BatchRequest?
    var world: URL?
    var assets: URL?
    var packs: [URL] = []
    var cacheDirectory: URL? = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Structura/NativeTerrain")
    var diagnosticsDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Structura/Logs")
    var cameraPitch: Double?
    var heightOffset: Double?
    var diagnostics = DiagnosticMode.normal

    init(_ args: [String] = Array(CommandLine.arguments.dropFirst())) throws {
        if args.first == "--batch" {
            batch = try BatchRequest(Array(args.dropFirst()))
            return
        }
        var index = 0
        while index < args.count {
            let arg = args[index]
            index += 1
            if arg == "--no-cache" {
                cacheDirectory = nil
                continue
            }
            if arg.hasPrefix("-NS") || arg == "-ApplePersistenceIgnoreState" {
                index += 1
                continue
            }
            guard index < args.count else { throw WorldError.invalid("Missing value for \(arg)") }
            let value = args[index]
            index += 1
            switch arg {
            case "--diagnostics":
                guard let mode = DiagnosticMode(rawValue: value) else { throw WorldError.invalid("Diagnostics must be off, normal or profile") }
                diagnostics = mode
            case "--logs": diagnosticsDirectory = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--cache": cacheDirectory = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--world": world = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--pack": packs.append(URL(fileURLWithPath: NSString(string: value).expandingTildeInPath))
            case "--assets": assets = URL(fileURLWithPath: NSString(string: value).expandingTildeInPath)
            case "--pitch":
                guard let n = Double(value), n.isFinite, (-89...89).contains(n) else { throw WorldError.invalid("Pitch must be −89…89") }
                cameraPitch = n
            case "--height-offset":
                guard let n = Double(value), n.isFinite, (-2048...2048).contains(n) else { throw WorldError.invalid("Height offset must be −2048…2048") }
                heightOffset = n
            default: throw WorldError.invalid("Unknown option: \(arg)")
            }
        }
    }

    func assetURL() throws -> URL {
        guard let url = assets ?? MinecraftClient.automatic() else { throw WorldError.invalid(MinecraftClient.missing) }
        return url
    }
}
