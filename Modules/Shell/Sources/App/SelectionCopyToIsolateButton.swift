import PixelUI
import SwiftUI

struct SelectionCopyToIsolateButton: View {
    @Bindable var session: DocumentSession
    private let title = "Copy to Isolate"
    private let detail =
        "Open an independent copy of this selected object or region in Isolate, selected and ready to edit. The source stays unchanged. Existing room changes are reviewed before replacement."
    var disabledReason: String? { session.isolateSelectionUnavailable }

    var body: some View {
        IconActionButton(CommandIcon.copyToIsolate.symbol, title: title, detail: detail, disabledReason: disabledReason, action: perform)
    }

    func perform() {
        guard disabledReason == nil else { return }
        session.isolateSelection()
    }
}
