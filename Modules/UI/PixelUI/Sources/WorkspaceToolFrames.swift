import SwiftUI

package struct WorkspaceToolFramesKey: PreferenceKey {
    package static let coordinateSpace = "workspace-tools"
    package static let defaultValue: [String: CGRect] = [:]
    package static func reduce(value: inout [String: CGRect],nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _,new in new }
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
        content.workspaceToolFrame(overlayControls ? scope.map { $0+id.uuidString } : nil)
    }
}

extension View {
    package func workspaceToolControl() -> some View { modifier(WorkspaceToolControlFrame()) }

    package func workspaceToolFrame(_ name: String?) -> some View {
        background {
            if let name {
                GeometryReader { geometry in
                    Color.clear.preference(key: WorkspaceToolFramesKey.self,
                        value: [name: geometry.frame(in: .named(WorkspaceToolFramesKey.coordinateSpace))])
                        .allowsHitTesting(false)
                }
            }
        }
    }
}
