import Assets
import FileIO
import Formats
import Foundation
import WorldModel

package enum TestResources {
    package static func repositoryURL(_ relative: String) throws -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) {
            let parent = directory.deletingLastPathComponent()
            guard parent != directory else { throw WorldError.invalid("Test repository is unavailable") }
            directory = parent
        }
        return directory.appendingPathComponent(relative)
    }

    private static func clientURL() throws -> URL {
        guard let url = MinecraftClient.automatic() else { throw WorldError.invalid(MinecraftClient.missing) }
        return url
    }

    private static let assets = Result { try MaterialLibrary.load(from: clientURL()) }
    private static let java1211 = Result { () throws -> MaterialLibrary in
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        if jar.standardizedFileURL == (try clientURL()).standardizedFileURL { return try assets.get() }
        return try MaterialLibrary.load(from: jar)
    }

    package static func materials() throws -> MaterialLibrary { try assets.get() }
    package static func java1211Materials() throws -> MaterialLibrary { try java1211.get() }

    package static func archive(_ files: [(String, Data)]) throws -> ZipArchive {
        var data = Data()
        var directory = Data()
        for (name, bytes) in files {
            let filename = Data(name.utf8)
            let offset = UInt32(data.count)
            let crc = Inflater.checksum(bytes)
            data.appendLittleEndian(UInt32(0x0403_4b50))
            for value: UInt16 in [20, 0, 0, 0, 0] { data.appendLittleEndian(value) }
            for value in [crc, UInt32(bytes.count), UInt32(bytes.count)] { data.appendLittleEndian(value) }
            data.appendLittleEndian(UInt16(filename.count))
            data.appendLittleEndian(UInt16(0))
            data.append(filename)
            data.append(bytes)
            directory.appendLittleEndian(UInt32(0x0201_4b50))
            for value: UInt16 in [20, 20, 0, 0, 0, 0] { directory.appendLittleEndian(value) }
            for value in [crc, UInt32(bytes.count), UInt32(bytes.count)] { directory.appendLittleEndian(value) }
            for value: UInt16 in [UInt16(filename.count), 0, 0, 0, 0] { directory.appendLittleEndian(value) }
            directory.appendLittleEndian(UInt32(0))
            directory.appendLittleEndian(offset)
            directory.append(filename)
        }
        let offset = UInt32(data.count)
        data.append(directory)
        data.appendLittleEndian(UInt32(0x0605_4b50))
        for value: UInt16 in [0, 0, UInt16(files.count), UInt16(files.count)] { data.appendLittleEndian(value) }
        data.appendLittleEndian(UInt32(directory.count))
        data.appendLittleEndian(offset)
        data.appendLittleEndian(UInt16(0))
        return try ZipArchive(data: data)
    }
}
