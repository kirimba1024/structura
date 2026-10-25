import SwiftUI

private struct ControlDisabledReasonKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var controlDisabledReason: String? {
        get { self[ControlDisabledReasonKey.self] }
        set { self[ControlDisabledReasonKey.self] = newValue }
    }
}

private struct ControlAvailability: ViewModifier {
    let reason: String?
    @Environment(\.controlDisabledReason) private var inheritedReason

    func body(content: Content) -> some View {
        content.environment(\.controlDisabledReason, inheritedReason ?? reason)
            .disabled(reason != nil)
    }
}

extension View {
    package func disabled(reason: String?) -> some View {
        modifier(ControlAvailability(reason: reason))
    }
}
