import FileIO
import Foundation
import Meshing
import Voxel
import WorldModel

package enum USDConversion {
    package static func binary(_ source: URL, to destination: URL) throws -> Bool {
        let executable = URL(fileURLWithPath: "/usr/bin/usdcat")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return false }
        let process = Process()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = [source.path, "--out", destination.path]
        process.currentDirectoryURL = source.deletingLastPathComponent()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        var message = Data()
        while let bytes = try errors.fileHandleForReading.read(upToCount: 4096), !bytes.isEmpty {
            if message.count < 65536 { message.append(bytes.prefix(65536 - message.count)) }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: destination.path) else {
            throw WorldError.invalid("USDC conversion failed: " + String(decoding: message, as: UTF8.self))
        }
        let file = try FileHandle(forReadingFrom: destination)
        defer { try? file.close() }
        guard try file.read(upToCount: 8) == Data("PXR-USDC".utf8) else { throw WorldError.invalid("USDC conversion produced an invalid file") }
        try DurableFile.synchronize(destination)
        return true
    }
}
