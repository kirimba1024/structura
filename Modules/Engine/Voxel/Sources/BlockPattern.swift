import WorldModel

package struct BlockPattern: Sendable {
    package struct Entry: Sendable {
        package let state: BlockState
        package let retainsWater: Bool
        package let fixedConnections: Set<String>
        package init(state: BlockState, retainsWater: Bool = false, fixedConnections: Set<String> = []) {
            self.state = state
            self.retainsWater = retainsWater
            self.fixedConnections = fixedConnections
        }
    }
    package let base: Entry
    package var overrides: [BlockPosition: Entry]?

    package init(_ base: Entry) { self.base = base }
    package func state(at point: BlockPosition) -> BlockState { entry(at: point).state }
    package func entry(at point: BlockPosition) -> Entry { overrides?[point] ?? base }
}
