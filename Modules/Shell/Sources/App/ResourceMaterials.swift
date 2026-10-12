import Assets
import Concurrency
import Darwin
import Foundation
import WorldModel

private struct ResourceStamp: Equatable, Sendable {
    let path: String
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init(_ url: URL) throws {
        path = url.standardizedFileURL.resolvingSymlinksInPath().path
        var value = stat()
        guard Darwin.lstat(path, &value) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
        }
        guard value.st_mode & S_IFMT == S_IFREG else { throw WorldError.invalid("Resource archives must be regular files") }
        device = value.st_dev
        inode = value.st_ino
        size = value.st_size
        modifiedSeconds = value.st_mtimespec.tv_sec
        modifiedNanoseconds = value.st_mtimespec.tv_nsec
        changedSeconds = value.st_ctimespec.tv_sec
        changedNanoseconds = value.st_ctimespec.tv_nsec
    }
}

@MainActor final class ResourceMaterials {
    private var cached: (inputs: [ResourceStamp], materials: MaterialLibrary)?

    func load(from jar: URL, packs: [URL], using pool: WorkPool, progress: @escaping @Sendable (LoadingStep) throws -> Void = { _ in }) async throws
        -> MaterialLibrary
    {
        guard packs.count <= 8 else { throw WorldError.invalid("Use at most eight resource packs") }
        let files = [jar] + packs
        let inputs = try await pool.run { try files.map(ResourceStamp.init) }
        try Task.checkCancellation()
        if let cached, cached.inputs == inputs {
            try progress(LoadingStep(title: "Reusing textures and models"))
            return cached.materials
        }
        let materials = try await pool.runCancellable { check in
            let materials = try MaterialLibrary.load(from: jar, packs: packs) { step in
                try check()
                try progress(step)
            }
            try check()
            guard try files.map(ResourceStamp.init) == inputs else {
                throw WorldError.invalid("Resource files changed while loading; open the document again")
            }
            return materials
        }
        try Task.checkCancellation()
        cached = (inputs, materials)
        return materials
    }
}
