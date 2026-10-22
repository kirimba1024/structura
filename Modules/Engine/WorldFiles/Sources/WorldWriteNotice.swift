import WorldModel
import Foundation

package struct WorldWriteNotice: Sendable {
    package static let interval: TimeInterval = 300
    package static let status = "Recent world writes · Stop the server and synchronize this copy before saving · See Issues"
    package let files: [URL]
    package let issues: [FileReadIssue]
    package let saveNotice: String?

    package var message: String? {
        guard !files.isEmpty else { return nil }
        return "World files were recently modified (within 5 minutes) or have a future timestamp. A server may still be writing. "
            + "Stop the server and synchronize this copy before saving. A local session.lock cannot detect a remote server. "
            + "This check covers level.dat and regions within \(TerrainRange.blocks) blocks of the opening position.\n"
            + files.map(\.path).joined(separator: "\n")
    }

    package static func read(_ directory: WorldDirectory,position: SIMD3<Double>,now: Date = Date()) -> Self {
        var candidates: Set<URL> = [directory.root.appendingPathComponent("level.dat"),directory.profileRoot.appendingPathComponent("level.dat")]
        let x = Int(floor(position.x/16)),z = Int(floor(position.z/16))
        for rx in floorDiv(x-TerrainRange.chunks,32)...floorDiv(x+TerrainRange.chunks,32) {
            for rz in floorDiv(z-TerrainRange.chunks,32)...floorDiv(z+TerrainRange.chunks,32) {
                for folder in ["region","entities","poi"] {
                    candidates.insert(directory.dimension.storage.appendingPathComponent("\(folder)/r.\(rx).\(rz).mca"))
                }
            }
        }
        var files: [URL] = [],issues: [FileReadIssue] = []
        for file in candidates.sorted(by: { $0.path < $1.path }) {
            do {
                let values = try file.resourceValues(forKeys: [.isRegularFileKey,.contentModificationDateKey])
                guard values.isRegularFile == true else { continue }
                guard let date = values.contentModificationDate else {
                    issues.append(FileReadIssue(file: file,message: "Unable to check the world file modification date")); continue
                }
                if date >= now.addingTimeInterval(-interval) { files.append(file) }
            } catch CocoaError.fileReadNoSuchFile { continue }
            catch { issues.append(FileReadIssue(file: file,message: "Unable to check recent world writes: "+error.localizedDescription)) }
        }
        let saveNotice: String?
        do {
            let lease = try SaveLease(document: directory.root,isWorld: true)
            lease.release()
            saveNotice = nil
        } catch { saveNotice = error.localizedDescription }
        return Self(files: files,issues: issues,saveNotice: saveNotice)
    }
}
