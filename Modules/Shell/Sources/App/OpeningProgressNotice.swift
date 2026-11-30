import PixelUI
import SwiftUI

struct OpeningProgressNotice: View {
    let session: DocumentSession
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let progress = session.loading?.snapshot
            VStack(alignment: .leading, spacing: 8) {
                Text("Opening " + session.openingName).font(Appearance.body).lineLimit(2)
                HStack {
                    Text(progress?.step.title ?? "Preparing structure…").font(Appearance.note).lineLimit(1)
                    Spacer(minLength: 4)
                    if let fraction = progress?.step.fraction {
                        Text("\(Int(min(1,max(0,fraction))*100))%").font(Appearance.note).monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                PixelProgressBar(value: progress?.step.fraction, height: 5)
                IconActionButton(CommandIcon.stop.symbol, title: "Cancel opening · Esc", detail: "Keep the previous document and discard the pending opening.")
                {
                    session.cancelOpening()
                }
            }.padding(12).background(Appearance.input, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
