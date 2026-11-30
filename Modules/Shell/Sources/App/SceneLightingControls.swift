import Assets
import PixelUI
import Rendering
import SwiftUI

struct SceneLightingControls: View {
    @Bindable var session: DocumentSession
    var acceptsAction: () -> Bool = { true }
    @State private var savedLightInfoShown = false
    private var time: Int { session.sceneViewOptions.dayTime ?? session.worldDayTime ?? 6000 }
    private var isWorld: Bool { session.sceneViewOptions.isWorldLighting }
    private var isEditor: Bool { !isWorld }
    private var dimension: DimensionAtmosphere {
        session.editing?.exportMaterials?.atmosphere.dimensions[session.sceneDimension] ?? .builtin(session.sceneDimension)
    }
    private var hasWeather: Bool { dimension.sky != .nether && dimension.sky != .end }
    private var hasClouds: Bool { dimension.cloudHeight != nil }
    private var incompleteLight: Bool { isWorld && session.missingLightColumns > 0 && session.sceneViewOptions.savedLighting == true }
    private var brightnessPercent: Int { Int(((session.viewOptions.brightness ?? 0.5) * 100).rounded()) }
    private var savedLightInfo: String {
        incompleteLight
            ? "Saved light is incomplete in \(session.missingLightColumns) visible columns. Only unavailable blocks use working light; other chunks keep their saved lighting."
            : "Read saved sky and block light. Light is never calculated or propagated. These settings only change the view."
    }

    var body: some View {
        IconActionButton(
            CommandIcon.lighting.symbol, title: "Lighting",
            detail: (isEditor ? "Editor working light." : "World light · " + DaylightPreview(time: time).clock + ".")
                + " Adjust viewport lighting, time and weather without changing the document.", selected: session.lightingShown
        ) {
            guard acceptsAction() else { return }
            session.toggleLighting()
        }.frame(width: Appearance.controlHeight)
            .hintPopover(isPresented: $session.lightingShown, arrowEdge: .bottom) { controls }
    }

    var controls: some View {
        VStack(spacing: 0) {
            lightingHeader.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: 480) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        PixelIconToggle(
                            CommandIcon.savedTime.symbol, title: "Saved time",
                            detail: "Follow the world's saved time. Moving the time slider switches to a local preview without changing world files.",
                            isOn: Binding(
                                get: { session.viewOptions.useWorldTime == true },
                                set: {
                                    session.viewOptions.useWorldTime = $0
                                    session.viewOptions.dayTime = time
                                })
                        ).frame(width: Appearance.controlHeight)
                            .disabled(isEditor || session.worldDayTime == nil)
                        Spacer(minLength: 4)
                        Text(DaylightPreview(time: time).clock).monospacedDigit()
                    }
                    Slider(value: Binding(get: { Double(time) }, set: { setTime(Int($0.rounded())) }), in: 0...23999)
                        .tint(Appearance.accent).accessibilityLabel("Time of day").accessibilityValue(DaylightPreview(time: time).clock)
                        .hoverHint("Time of day\nPreview the sky and sunlight at the shown time. World files stay unchanged.")
                        .disabled(isEditor)
                    PixelActionGroup {
                        preset("Dawn", CommandIcon.dawn.symbol, 0)
                        preset("Noon", CommandIcon.lightingNoon.symbol, 6000)
                        preset("Dusk", CommandIcon.dusk.symbol, 12000)
                        preset("Night", CommandIcon.night.symbol, 18000)
                    }.disabled(isEditor)
                    HStack(spacing: 4) {
                        PixelIconToggle(
                            CommandIcon.savedLight.symbol, title: "Saved light", detail: savedLightInfo,
                            isOn: Binding(get: { session.sceneViewOptions.savedLighting == true }, set: { session.viewOptions.savedLighting = $0 })
                        ).frame(width: Appearance.controlHeight).disabled(isEditor)
                        Spacer(minLength: 4)
                        Text("Brightness \(brightnessPercent)%").monospacedDigit()
                    }.font(Appearance.note)
                    Slider(
                        value: Binding(
                            get: { Double(session.viewOptions.brightness ?? 0.5) }, set: { session.viewOptions.brightness = Float(($0 * 100).rounded() / 100) }),
                        in: 0...1
                    )
                    .tint(Appearance.accent).accessibilityLabel("World light brightness").disabled(session.sceneViewOptions.savedLighting != true)
                    .accessibilityValue("\(brightnessPercent) percent")
                    .hoverHint(
                        "Brightness · \(brightnessPercent)%\nAdjust the shown percentage of working brightness for saved world light. World files stay unchanged."
                    )
                    if hasWeather {
                        PixelPicker(
                            title: "Weather", selection: Binding(get: { session.viewOptions.effectiveWeather }, set: { session.viewOptions.weatherMode = $0 }),
                            values: WeatherPreview.allCases, label: { $0.title }
                        )
                        .hoverHint(
                            "Preview around the camera. Rain becomes snow in cold biomes; dry biomes have no precipitation. World restores saved weather."
                        )
                        .disabled(isEditor)
                    } else {
                        Text("No rain, snow or thunderstorms here.").font(Appearance.note).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(
                        "At camera · "
                            + (session.environment.biome(at: session.camera.position)?.minecraftPath.replacingOccurrences(of: "_", with: " ")
                                ?? "biome unavailable")
                    )
                    .font(Appearance.note).lineLimit(1)
                    PixelActionGroup {
                        PixelIconToggle(
                            CommandIcon.clouds.symbol, title: "Clouds", detail: "Show clouds in the world lighting preview. World files stay unchanged.",
                            isOn: Binding(get: { hasClouds && session.viewOptions.clouds != false }, set: { session.viewOptions.clouds = $0 })
                        ).disabled(
                            reason: !hasClouds ? "Clouds are unavailable in this dimension." : isEditor ? "Switch to World lighting to show clouds." : nil)
                        PixelIconToggle(
                            CommandIcon.distanceFog.symbol, title: "Distance fog", detail: "Fade distant terrain into the sky in the world lighting preview.",
                            isOn: Binding(get: { session.viewOptions.distanceFog != false }, set: { session.viewOptions.distanceFog = $0 })
                        ).disabled(isEditor)
                        PixelIconToggle(
                            CommandIcon.underwaterFog.symbol, title: "Underwater fog", detail: "Show water fog when the camera is underwater.",
                            isOn: Binding(get: { session.viewOptions.waterFogEnabled }, set: { session.viewOptions.setWaterFog($0) }))
                        PixelIconToggle(
                            CommandIcon.lavaFog.symbol, title: "Lava fog", detail: "Show lava fog when the camera is inside lava.",
                            isOn: Binding(get: { session.viewOptions.lavaFogEnabled }, set: { session.viewOptions.setLavaFog($0) }))
                        PixelIconToggle(
                            CommandIcon.effectPreviews.symbol, title: "Effect previews",
                            detail: "Show saved world effects in the viewport. This does not simulate or change the world.",
                            isOn: Binding(get: { session.viewOptions.effectPreviews != false }, set: { session.viewOptions.effectPreviews = $0 }))
                    }
                    if savedLightInfoShown {
                        Text(
                            "Editor provides clear working light without weather. World shows the saved sky and lighting, with local time and weather overrides. These settings change the view only.\n\n"
                                + savedLightInfo
                        )
                        .font(Appearance.note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }.padding(Appearance.panelPadding)
            }
        }.frame(width: 328).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
            .disabled(reason: session.editing?.navigatingHistory == true ? "Wait for history navigation to finish." : nil)
    }

    private var lightingHeader: some View {
        HStack(spacing: 4) {
            Text("Viewport lighting")
            Spacer(minLength: 4)
            PixelChoiceToggle(
                selection: Binding(
                    get: { isEditor },
                    set: { editor in
                        session.viewOptions.dayTime = editor ? nil : time
                        session.viewOptions.useWorldTime = editor ? nil : session.worldDayTime != nil
                        session.viewOptions.savedLighting = !editor
                    }), values: (true, false), symbol: { $0 ? "sun.max" : "globe" },
                title: { $0 ? "Editor lighting" : "World lighting" },
                detail: {
                    $0
                        ? "Use clear working light without weather. Saved world lighting stays unchanged."
                        : "Show the world's sky and saved lighting with the selected time and weather. World files stay unchanged."
                })
            IconActionButton(
                CommandIcon.info.symbol, title: "About viewport lighting", detail: "Show lighting and saved-light details in this panel.",
                selected: savedLightInfoShown
            ) {
                savedLightInfoShown.toggle()
            }
        }
    }

    private func preset(_ title: String, _ symbol: String, _ time: Int) -> some View {
        IconActionButton(symbol, title: title, detail: "Preview " + DaylightPreview(time: time).clock + ". Saved world time stays unchanged.") { setTime(time) }
    }

    private func setTime(_ time: Int) {
        let savedLighting = session.sceneViewOptions.savedLighting
        session.viewOptions.useWorldTime = nil
        session.viewOptions.dayTime = time
        session.viewOptions.savedLighting = savedLighting
    }
}

extension DocumentSession {
    func toggleLighting() {
        guard !isLocalWorkspace, commandContext == .document, canNavigateWorkspace, sheet == nil else { return }
        releaseInput()
        lightingShown.toggle()
    }

    var sceneViewOptions: ViewOptions {
        var options = viewOptions
        if options.useWorldTime == true { options.dayTime = worldDayTime }
        if options.savedLighting == nil { options.savedLighting = options.dayTime != nil }
        return options
    }
}
