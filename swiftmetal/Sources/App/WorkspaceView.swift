import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var session: EditorSession
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Open world…") { session.chooseWorld() }
                Text(session.title).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(session.lookMode ? "Look · Tab for cursor" : "Cursor · Tab to look")
            }.padding(8).background(Color(red: 0.94,green: 0.93,blue: 0.84))
            ZStack(alignment: .topLeading) {
                ViewportHost(session: session)
                VStack(alignment: .leading,spacing: 4) {
                    VStack(alignment: .leading,spacing: 4) {
                        Text("WASD · E/Q up/down · +/− speed")
                        Text(session.coordinates)
                    }.font(.custom("Monocraft",size: 12)).padding(8)
                        .background(Color(red: 0.94,green: 0.93,blue: 0.84).opacity(0.9)).allowsHitTesting(false)
                    if let editing = session.editing {
                        ScrollView { EditingPanel(editing: editing) }.frame(width: 344).fixedSize(horizontal: true,vertical: false)
                    }
                }.padding(8)
                if session.editing != nil {
                    GeometryReader { geometry in
                        VStack { HStack { Spacer(); MapPanel(session: session,available: geometry.size) }; Spacer() }.padding(8)
                    }
                }
            }
            VStack(alignment: .leading,spacing: 4) {
                Button("Retry terrain") { Task { await session.coordinator?.retry() } }
                ProgressView(value: session.progress).tint(Color(red: 0.26,green: 0.44,blue: 0.32))
                Text(session.status).lineLimit(1)
                if !session.details.isEmpty { Text(session.details).font(.system(size: 11)).lineLimit(1).help(session.details).textSelection(.enabled) }
            }.frame(maxWidth: .infinity,alignment: .leading).padding(8).background(Color(red: 0.94,green: 0.93,blue: 0.84))
        }.font(.custom("Monocraft",size: 13)).foregroundStyle(Color(red: 0.13,green: 0.24,blue: 0.2)).preferredColorScheme(.light)
    }
}
