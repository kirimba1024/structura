import Analysis
import PixelUI
import SwiftUI

struct ProjectionPanel: View {
    static let width = Appearance.panelWidth
    static let defaultPreviewHeight: CGFloat = 200
    static let noteHeight: CGFloat = 36
    static let height = Appearance.panelPadding * 2 + Appearance.controlHeight + defaultPreviewHeight + noteHeight + Appearance.grid * 4
    @Bindable var projections: ProjectionSession
    let session: DocumentSession
    var panelWidth: CGFloat = Self.width
    var previewHeight: CGFloat = defaultPreviewHeight
    var allowsExpansion = true
    var allowsRotation = true
    var compact = false
    var showsHeader = true
    var caption: AnyView? = nil
    var maximumHeight: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            if showsHeader, caption == nil {
                PixelActionGroup { controls }
            }
            ZStack {
                if projections.model != nil {
                    SelectionModelView(session: session, presentation: projections.presentation, allowsRotation: allowsRotation)
                } else if !projections.running {
                    Text(projections.status).font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 360).padding(12)
                }
            }.padding(.top, captionHeight)
                .frame(width: max(1, panelWidth - Appearance.panelPadding * 2), height: modelHeight + captionHeight).clipped().border(
                    Appearance.muted, width: 1
                )
                .hoverHint(projections.status)
                .overlay(alignment: .top) {
                    if let caption {
                        HStack(alignment: .top, spacing: Appearance.grid) {
                            caption.frame(maxWidth: .infinity, alignment: .leading)
                            controls.fixedSize(horizontal: true, vertical: false)
                        }.padding(Appearance.grid)
                    }
                }
                .overlay(alignment: caption == nil ? .topLeading : .bottomTrailing) {
                    if projections.running { ProgressView().controlSize(.mini).padding(Appearance.grid) }
                }
                .overlay(alignment: .bottomLeading) {
                    if compact, projections.model != nil, let failure = projections.failure {
                        Text(failure).font(Appearance.note).foregroundStyle(.red).lineLimit(2)
                            .padding(4).background(Appearance.paper).padding(Appearance.grid).hoverHint(failure)
                    } else if compact, caption == nil, projections.model != nil, !projections.status.isEmpty {
                        Text(projections.status.components(separatedBy: " · ").first ?? projections.status).font(.system(size: 10)).lineLimit(1)
                            .padding(2).background(Appearance.paper.opacity(0.9)).padding(Appearance.grid).allowsHitTesting(false)
                    }
                }
            if !compact {
                ScrollView {
                    if projections.model != nil || projections.running {
                        PanelNote(!allowsRotation ? "Scroll or pinch to zoom · Reset view restores the camera" : projections.status)
                    }
                }
                .frame(height: Self.noteHeight)
            }
        }.font(Appearance.body).padding(Appearance.panelPadding).frame(width: panelWidth, height: panelHeight, alignment: .leading)
            .background(Appearance.paper).onAppear { projections.mode = .model }
    }

    var controls: some View {
        ModelControls(
            presentation: projections.presentation,
            inspect: allowsExpansion && panelWidth <= Self.width ? { session.isolateSelection() } : nil,
            canInspect: session.canIsolateSelection)
    }

    private var panelHeight: CGFloat {
        modelHeight + chromeHeight
    }

    private var captionHeight: CGFloat { caption == nil ? 0 : Appearance.controlHeight + 18 }
    private var chromeHeight: CGFloat {
        Appearance.panelPadding * 2 + captionHeight + (showsHeader && caption == nil ? Appearance.controlHeight + Appearance.grid * 3 : 0)
            + (compact ? 0 : Self.noteHeight + Appearance.grid)
    }
    private var modelHeight: CGFloat { maximumHeight.map { max(64, min(previewHeight, $0 - chromeHeight)) } ?? previewHeight }
}

struct ModelControls: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var presentation: ModelPresentation
    var initialOrbit = ModelOrbit()
    var inspect: (() -> Void)? = nil
    var canInspect = true

    var body: some View {
        PixelActionLayout {
            if let inspect {
                Button {
                    presentation.rotationPaused = true
                    inspect()
                } label: {
                    ActionIcon("arrow.up.left.and.arrow.down.right")
                }
                .frame(width: Appearance.controlHeight).disabled(!canInspect)
                .hoverHint("Inspect in Isolate\nOpen an independent copy with its own Undo and Save. The source stays unchanged.")
                .accessibilityLabel("Inspect in Isolate")
            }
            Button {
                presentation.orbit = initialOrbit
            } label: {
                ActionIcon("arrow.triangle.2.circlepath")
            }
            .frame(width: Appearance.controlHeight).hoverHint("Reset view\nRestore the preview camera and zoom without changing the object.")
            .accessibilityLabel("Reset view")
            .disabled(presentation.model == nil)
            Button {
                presentation.rotationPaused.toggle()
            } label: {
                ActionIcon(presentation.rotationPaused || reduceMotion ? CommandIcon.resume.symbol : CommandIcon.pause.symbol)
            }
            .frame(width: Appearance.controlHeight).hoverHint(
                reduceMotion
                    ? "Automatic motion is off\nReduce Motion is enabled in macOS. Drag can still turn the preview by hand."
                    : presentation.rotationPaused
                        ? "Resume preview rotation\nTurn the preview automatically. The saved object stays unchanged."
                        : "Pause preview rotation\nKeep the preview still for inspection. Drag can still turn it by hand."
            )
            .accessibilityLabel(
                reduceMotion ? "Automatic motion is off with Reduce Motion" : presentation.rotationPaused ? "Resume rotation" : "Pause rotation"
            )
            .disabled(reduceMotion || presentation.model == nil)
        }.frame(height: Appearance.controlHeight)
    }
}
