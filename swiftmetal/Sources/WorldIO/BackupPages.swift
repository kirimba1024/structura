import Foundation
import CryptoKit

struct BackupPages: Codable,Sendable {
    static let pageBytes = 64 << 10
    let size: Int
    let pages: [String]
    let mode: Int

    func validate() throws {
        guard size > 0,size <= 2 << 30,mode >= 0,mode <= 0o7777,
              pages.count == (size+Self.pageBytes-1)/Self.pageBytes,
              pages.allSatisfy({ $0.count == 64 && $0.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }) else {
            throw WorldError.invalid("Invalid backup page record")
        }
    }

    func read(at folder: URL,to destination: URL? = nil) throws -> Data {
        try validate()
        let output: FileHandle?
        if let destination {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: destination.path,contents: nil) else {
                throw WorldError.invalid("Unable to prepare restored backup pages")
            }
            output = try FileHandle(forWritingTo: destination)
        } else { output = nil }
        defer { try? output?.close() }
        var digest = SHA256(),remaining = size
        for page in pages {
            let source = folder.appendingPathComponent(page)
            guard source.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path+"/") else {
                throw WorldError.invalid("Backup page escaped its directory")
            }
            let input = try FileHandle(forReadingFrom: source)
            let data: Data
            do { data = try input.read(upToCount: Self.pageBytes+1) ?? Data(); try input.close() }
            catch { try? input.close(); throw error }
            guard data.count == min(remaining,Self.pageBytes),
                  SHA256.hash(data: data).map({ String(format: "%02x",$0) }).joined() == page else {
                throw WorldError.invalid("Backup page no longer matches its recorded hash")
            }
            digest.update(data: data)
            try output?.write(contentsOf: data)
            remaining -= data.count
        }
        if let destination { try FileManager.default.setAttributes([.posixPermissions: mode],ofItemAtPath: destination.path) }
        return Data(digest.finalize())
    }
}

struct PythonBackupManifest: Decodable {
    let schema_version: Int
    let kind: String
    let phase: String
    let files: [String: String?]
    let after: [String: String?]
    let chunks: [String: BackupPages]?
}
