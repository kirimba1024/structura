import Document
import Formats
import Foundation
import WorldModel

package struct PlayerSupportRequest: Equatable, Sendable {
    package let scope: UUID
    package let playerID: String
    package let text: String
    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scope == rhs.scope && lhs.playerID == rhs.playerID && lhs.text.utf8.elementsEqual(rhs.text.utf8)
    }
}

package struct PlayerSupportSnapshot: Sendable {
    package let position: SIMD3<Double>?
    package let dimension: String?
    package let death: PlayerDestination?
    package let deathIssue: String?

    init(text: String, player: PlayerData?, check: () throws -> Void) throws {
        let root = try SNBT.decode(text, check: check)
        let current = player?.replacing(root)
        position = current?.position
        dimension = current?.dimension
        do {
            death = try PlayerSupport.deathLocation(root)
            deathIssue = nil
        } catch {
            death = nil
            deathIssue = error.localizedDescription
        }
    }
}

extension PlayerSession {
    package func supportRequest(for id: String) -> PlayerSupportRequest {
        PlayerSupportRequest(scope: scopeID, playerID: id, text: documentText(for: id) ?? "")
    }

    package func supportSnapshot(_ request: PlayerSupportRequest) async throws -> PlayerSupportSnapshot {
        try Task.checkCancellation()
        guard chosen == request.playerID, request == supportRequest(for: request.playerID), documentText(for: request.playerID) != nil else {
            throw CancellationError()
        }
        let player = documentData(for: request.playerID)
        do {
            let snapshot = try await worker.runCancellable { check in try PlayerSupportSnapshot(text: request.text, player: player, check: check) }
            try Task.checkCancellation()
            guard chosen == request.playerID, request == supportRequest(for: request.playerID) else { throw CancellationError() }
            return snapshot
        } catch {
            guard !Task.isCancelled, chosen == request.playerID, request == supportRequest(for: request.playerID) else { throw CancellationError() }
            throw error
        }
    }
}
