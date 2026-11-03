import SwiftUI

package struct WorkspaceToolFramesKey: PreferenceKey {
    package static let coordinateSpace = "workspace-tools"
    package static let defaultValue: [String: CGRect] = [:]
    package static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

@MainActor final class WorkspaceToolFrameDelivery {
    private var generation = 0
    private var scheduled = false
    private var pending: [String: CGRect]?
    private var action: (@MainActor ([String: CGRect]) -> Void)?

    func send(_ frames: [String: CGRect], action: @escaping @MainActor ([String: CGRect]) -> Void) {
        pending = frames
        self.action = action
        guard !scheduled else { return }
        scheduled = true
        let generation = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == generation else { return }
            self.scheduled = false
            let frames = self.pending
            let action = self.action
            self.pending = nil
            self.action = nil
            if let frames { action?(frames) }
        }
    }

    func cancel() {
        generation &+= 1
        scheduled = false
        pending = nil
        action = nil
    }
}

@MainActor private struct WorkspaceToolFrameObserver: ViewModifier {
    let action: @MainActor ([String: CGRect]) -> Void
    @State private var delivery = WorkspaceToolFrameDelivery()

    func body(content: Content) -> some View {
        content.onPreferenceChange(WorkspaceToolFramesKey.self) { frames in delivery.send(frames, action: action) }
            .onDisappear { delivery.cancel() }
    }
}

private struct WorkspaceToolFrameScopeKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    package var workspaceToolFrameScope: String? {
        get { self[WorkspaceToolFrameScopeKey.self] }
        set { self[WorkspaceToolFrameScopeKey.self] = newValue }
    }
}

struct WorkspaceToolControlFrame: ViewModifier {
    @Environment(\.pixelOverlayControls) private var overlayControls
    @Environment(\.workspaceToolFrameScope) private var scope
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.workspaceToolFrame(overlayControls ? scope.map { $0 + id.uuidString } : nil)
    }
}

extension View {
    @MainActor package func onWorkspaceToolFramesChange(_ action: @escaping @MainActor ([String: CGRect]) -> Void) -> some View {
        modifier(WorkspaceToolFrameObserver(action: action))
    }

    package func workspaceToolControl() -> some View { modifier(WorkspaceToolControlFrame()) }

    package func workspaceToolFrame(_ name: String?) -> some View {
        background {
            if let name {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: WorkspaceToolFramesKey.self,
                        value: [name: geometry.frame(in: .named(WorkspaceToolFramesKey.coordinateSpace))]
                    )
                    .allowsHitTesting(false)
                }
            }
        }
    }
}
