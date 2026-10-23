import PixelUI
import Rendering
import SwiftUI

struct SceneLightingControls: View {
    @Bindable var session: DocumentSession
    @State private var savedLightInfoShown = false
    private var time: Int { session.sceneViewOptions.dayTime ?? session.worldDayTime ?? 6000 }
    private var isWorld: Bool { session.sceneViewOptions.isWorldLighting }
    private var isEditor: Bool { !isWorld }
    private var incompleteLight: Bool { isWorld && session.missingLightColumns > 0 && session.sceneViewOptions.savedLighting == true }
    private var savedLightInfo: String {
        incompleteLight ? "Saved light is incomplete in \(session.missingLightColumns) visible columns. Only unavailable blocks use working light; other chunks keep their saved lighting."
            : "Read saved sky and block light. Light is never calculated or propagated. These settings only change the view."
    }

    var body: some View {
        IconActionButton(isEditor || DaylightPreview(time: time).brightness > 0.4 ? "sun.max" : "moon",title: "Lighting",
                         detail: (isEditor ? "Editor working light." : "World light · "+DaylightPreview(time: time).clock+".")+" Adjust viewport lighting, time and weather without changing the document.",selected: session.lightingShown) {
            session.lightingShown.toggle()
        }.frame(width: Appearance.controlHeight)
            .hintPopover(isPresented: $session.lightingShown,arrowEdge: .bottom) { controls }
    }

    var controls: some View {
        ScrollView {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Text("Viewport lighting")
                Spacer(minLength: 0)
                PanelHelp("Editor provides clear working light without weather. World shows the sky and saved lighting, with optional time and weather overrides. These settings only change the view. The biome and altitude choose rain or snow. Light is never calculated.")
            }
            HStack(spacing: 4) {
                IconActionButton("sun.max",title: "Editor lighting",detail: "Use clear working light without weather. Saved world lighting stays unchanged.",selected: isEditor) { session.viewOptions.dayTime = nil; session.viewOptions.useWorldTime = nil; session.viewOptions.savedLighting = false }
                IconActionButton("globe",title: "World lighting",detail: "Show the world's sky and saved lighting with the selected time and weather. World files stay unchanged.",selected: isWorld) { session.viewOptions.dayTime = time; session.viewOptions.useWorldTime = session.worldDayTime != nil; session.viewOptions.savedLighting = true }
            }
            Toggle("Use saved time",isOn: Binding(get: { session.viewOptions.useWorldTime == true },set: { session.viewOptions.useWorldTime = $0; session.viewOptions.dayTime = time }))
                .disabled(isEditor || session.worldDayTime == nil)
            HStack {
                Text(session.viewOptions.useWorldTime == true ? "Saved time" : "Time of day").font(Appearance.note)
                Spacer(minLength: 0)
                Text(DaylightPreview(time: time).clock).monospacedDigit()
            }
            Slider(value: Binding(get: { Double(time) },set: { setTime(Int($0.rounded())) }),in: 0...23999)
                .tint(Appearance.accent).accessibilityLabel("Time of day").accessibilityValue(DaylightPreview(time: time).clock)
                .disabled(isEditor)
            HStack(spacing: 4) {
                preset("Dawn","sunrise",0)
                preset("Noon","sun.max",6000)
                preset("Dusk","sunset",12000)
                preset("Night","moon.stars",18000)
            }.disabled(isEditor)
            HStack(spacing: 4) {
                Toggle("Saved world light",isOn: Binding(get: { session.sceneViewOptions.savedLighting == true },set: { session.viewOptions.savedLighting = $0 })).disabled(isEditor)
                Spacer(minLength: 0)
                Button { savedLightInfoShown.toggle() } label: { Image(systemName: incompleteLight ? "exclamationmark.triangle" : "info.circle") }
                    .frame(width: 28).hoverHint(savedLightInfo).accessibilityLabel(incompleteLight ? "Incomplete saved light" : "About saved world light")
                    .hintPopover(isPresented: $savedLightInfoShown) { Text(savedLightInfo).font(Appearance.note).padding(12).frame(width: 280).background(Appearance.paper) }
            }
            HStack {
                Text("Brightness").font(Appearance.note)
                Spacer(minLength: 0)
                Text("\(Int((session.viewOptions.brightness ?? 0.5)*100))%").monospacedDigit()
            }
            Slider(value: Binding(get: { Double(session.viewOptions.brightness ?? 0.5) },set: { session.viewOptions.brightness = Float(($0*100).rounded()/100) }),in: 0...1)
                .tint(Appearance.accent).accessibilityLabel("World light brightness").disabled(session.sceneViewOptions.savedLighting != true)
            PixelPicker(title: "Weather",selection: Binding(get: { session.viewOptions.effectiveWeather },set: { session.viewOptions.weatherMode = $0 }),values: WeatherPreview.allCases,label: { $0.title })
                .hoverHint("Preview around the camera. Rain becomes snow in cold biomes; dry biomes have no precipitation. World restores saved weather.")
                .disabled(isEditor)
            Text("At camera · "+(session.environment.biome(at: session.camera.position)?.minecraftPath.replacingOccurrences(of: "_",with: " ") ?? "biome unavailable"))
                .font(Appearance.note).lineLimit(1)
            Toggle("Clouds",isOn: Binding(get: { session.viewOptions.clouds != false },set: { session.viewOptions.clouds = $0 }))
                .disabled(isEditor)
            Toggle("Distance fog",isOn: Binding(get: { session.viewOptions.distanceFog != false },set: { session.viewOptions.distanceFog = $0 }))
                .disabled(isEditor)
            Toggle("Underwater fog",isOn: Binding(get: { session.viewOptions.waterFogEnabled },set: { session.viewOptions.setWaterFog($0) }))
            Toggle("Lava fog",isOn: Binding(get: { session.viewOptions.lavaFogEnabled },set: { session.viewOptions.setLavaFog($0) }))
            Toggle("Effect previews",isOn: Binding(get: { session.viewOptions.effectPreviews != false },set: { session.viewOptions.effectPreviews = $0 }))
        }.padding(12)
        }.frame(width: 328,height: 540).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func preset(_ title: String,_ symbol: String,_ time: Int) -> some View {
        Button { setTime(time) } label: { Image(systemName: symbol).frame(maxWidth: .infinity) }
            .buttonStyle(PixelButtonStyle(expands: true)).hoverHint(title+" · "+DaylightPreview(time: time).clock).accessibilityLabel(title)
    }

    private func setTime(_ time: Int) { session.viewOptions.useWorldTime = nil; session.viewOptions.dayTime = time; session.viewOptions.savedLighting = true }
}

extension DocumentSession {
    var sceneViewOptions: ViewOptions {
        var options = viewOptions
        if options.useWorldTime == true { options.dayTime = worldDayTime }
        if options.savedLighting == nil { options.savedLighting = options.dayTime != nil }
        return options
    }
}
