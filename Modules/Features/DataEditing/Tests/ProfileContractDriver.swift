import Concurrency
import DataEditing
import Formats
import Foundation
import WorldFiles
import WorldModel
import XCTest

struct ProfileContractState: Equatable {
    let player: String?
    let text: String
    let status: String
    let loading: Bool
    let dirty: Bool
    let issues: [String]
}

@MainActor final class ProfileContractDriver {
    private let world: URL
    private let session: PlayerSession
    private let a = ProfileContractGate(name: "Profile A read is pending")
    private let b = ProfileContractGate(name: "Profile B read is pending")
    private let nextA = ProfileContractGate(name: "Returned profile A read is pending")
    private let ids = (0..<3).map { String(format: "00000000-0000-0000-0000-%012x", $0) }

    init(delayingB: Bool, delayingSecondA: Bool = false) throws {
        world = FileManager.default.temporaryDirectory.appendingPathComponent("structura-profile-contract-" + UUID().uuidString)
        let directory = world.appendingPathComponent("playerdata")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let root: NBT = .compound([
            "DataVersion": .int(3955), "ContractToken": .long(42),
            "Pos": .list(type: 6, [.double(1), .double(2), .double(3)]), "Inventory": .list(type: 10, []),
        ])
        let bytes = try Deflater.encode(NBTWriter.encode(root), gzip: true)
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        for id in ids { try bytes.write(to: directory.appendingPathComponent(id + ".dat")) }
        let names = zip(ids, ["Base player", "Player A", "Player B"]).map { ["uuid": $0.0, "name": $0.1] }
        try JSONSerialization.data(withJSONObject: names).write(to: world.appendingPathComponent("usercache.json"))
        let a = a
        let b = b
        let nextA = nextA
        let reads = ProfileContractReads()
        let ids = ids
        let worker = WorkPool(name: "Contract profile read", count: 1)
        session = PlayerSession(readProfile: { reference in
            if reference.id == ids[1] {
                switch await reads.nextA() {
                case 1: try await a.hold()
                case 2 where delayingSecondA: try await nextA.hold()
                default: break
                }
            }
            if reference.id == ids[2], delayingB { try await b.hold() }
            return try await worker.run { try PlayerStorage.load(reference) }
        })
        session.world = world
    }

    var state: ProfileContractState {
        ProfileContractState(
            player: session.selected?.name, text: session.text, status: session.status, loading: session.busy,
            dirty: session.hasUnsavedChanges, issues: session.readIssues.map(\.description))
    }

    func open() async throws {
        guard await session.reload() else { throw WorldError.invalid(session.status) }
    }

    func selectA() -> Task<Bool, Never> {
        let session = session
        let id = ids[1]
        return Task { await session.choose(id) }
    }
    func selectB() -> Task<Bool, Never> {
        let session = session
        let id = ids[2]
        return Task { await session.choose(id) }
    }
    func enter(_ text: String) { session.text = text }
    func waitForA() async throws { try await wait(a.started) }
    func waitForB() async throws { try await wait(b.started) }
    func waitForSecondA() async throws { try await wait(nextA.started) }
    func finishA(failing: Bool = false) async { await a.release(failing: failing) }
    func finishB() async { await b.release() }
    func finishSecondA() async { await nextA.release() }

    func remove() {
        session.reset()
        let a = a
        let b = b
        let nextA = nextA
        Task {
            await a.release()
            await b.release()
            await nextA.release()
        }
        try? FileManager.default.removeItem(at: world)
    }

    private func wait(_ event: XCTestExpectation) async throws {
        guard await XCTWaiter.fulfillment(of: [event], timeout: 5) == .completed else {
            throw WorldError.invalid("A contract read did not reach its gate")
        }
    }
}

private actor ProfileContractReads {
    private var count = 0
    func nextA() -> Int {
        count += 1
        return count
    }
}

private actor ProfileContractGate {
    let started: XCTestExpectation
    private var pending: CheckedContinuation<Void, Error>?

    init(name: String) { started = XCTestExpectation(description: name) }

    func hold() async throws {
        try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            started.fulfill()
        }
    }

    func release(failing: Bool = false) {
        let continuation = pending
        pending = nil
        if failing { continuation?.resume(throwing: WorldError.invalid("Old profile A failed")) } else { continuation?.resume() }
    }
}
