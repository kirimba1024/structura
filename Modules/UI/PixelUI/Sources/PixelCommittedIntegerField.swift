import SwiftUI

package struct PixelCommittedIntegerField: View {
    private struct Snapshot: Equatable {
        let value: Int
        let identity: AnyHashable
    }

    private let title: String
    @Binding private var value: Int
    private let range: ClosedRange<Int>
    private let identity: () -> AnyHashable
    @State private var draft: String
    @State private var baseline: Snapshot
    @FocusState private var focused: Bool

    package init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, identity: @escaping () -> AnyHashable) {
        self.title = title
        _value = value
        self.range = range
        self.identity = identity
        _draft = State(initialValue: String(value.wrappedValue))
        _baseline = State(initialValue: Snapshot(value: value.wrappedValue, identity: identity()))
    }

    private var current: Snapshot { Snapshot(value: value, identity: identity()) }

    package var body: some View {
        TextField("", text: $draft).focused($focused).accessibilityLabel(title)
            .onChange(of: focused) { _, editing in
                if editing { baseline = current } else { restore() }
            }
            .onChange(of: current) { _, _ in if !focused { restore() } }
            .onSubmit {
                guard baseline == current else {
                    restore()
                    focused = false
                    return
                }
                guard let number = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)), range.contains(number) else { return }
                if number != value { value = number }
                focused = false
            }
            .onExitCommand {
                restore()
                focused = false
            }
    }

    private func restore() {
        draft = String(value)
        baseline = current
    }
}
