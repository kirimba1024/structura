import Foundation

package struct OperationTicket: Equatable, Sendable {
    private let id = UUID()
    package let generation: UInt64

    package init(generation: UInt64) {
        self.generation = generation
    }
}
