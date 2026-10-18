import PixelUI
import Rendering
import SwiftUI

struct SceneLightingControls: View {
    @Bindable var session: DocumentSession
    @State private var shown = false
    private var time: Int { session.sceneViewOptions.dayTime ?? session.worldDayTime ?? 6000 }
    private var isWorld: Bool { session.viewOptions.useWorldTime == true && session.worldDayTime != nil }
    private var isEditor: Bool { session.sceneViewOptions.dayTime == nil }

    var body: some View {
        Button { shown.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: isEditor || DaylightPreview(time: time).brightness > 0.4 ? "sun.max" : "moon")
                Text(isEditor ? "Lighting" : DaylightPreview(time: time).clock).font(Appearance.note).monospacedDigit()
            }
        }.help("Viewport lighting and time of day")
            .popover(isPresented: $shown,arrowEdge: .bottom) { controls }
    }

    private var controls: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Text("Viewport lighting")
                Spacer(minLength: 0)
                PanelHelp("World uses saved time, sky light and block light. Preview changes time and weather around the camera without editing the world. The biome and altitude choose rain or snow. Missing or edited light uses editor lighting; light is never calculated.")
            }
            HStack(spacing: 4) {
                Button("Editor") { session.viewOptions.dayTime = nil; session.viewOptions.useWorldTime = nil; session.viewOptions.savedLighting = false }
                    .buttonStyle(PixelButtonStyle(expands: true,selected: isEditor))
                Button("World") { session.viewOptions.useWorldTime = true; session.viewOptions.savedLighting = true }
                    .buttonStyle(PixelButtonStyle(expands: true,selected: isWorld)).disabled(session.worldDayTime == nil)
                    .help(session.worldDayTime == nil ? "This document has no saved world time" : "Use the saved time of this world")
                Button("Preview") { setTime(time) }
                    .buttonStyle(PixelButtonStyle(expands: true,selected: !isEditor && !isWorld))
            }
            HStack {
                Text(isWorld ? "Saved time" : "Time of day").font(Appearance.note)
                Spacer(minLength: 0)
                Text(DaylightPreview(time: time).clock).monospacedDigit()
            }
            Slider(value: Binding(get: { Double(time) },set: { setTime(Int($0)) }),in: 0...23999,step: 1)
                .tint(Appearance.accent).accessibilityLabel("Time of day").accessibilityValue(DaylightPreview(time: time).clock)
            HStack(spacing: 4) {
                preset("Dawn","sunrise",0)
                preset("Noon","sun.max",6000)
                preset("Dusk","sunset",12000)
                preset("Night","moon.stars",18000)
            }
            Toggle("Saved world light",isOn: Binding(get: { session.sceneViewOptions.savedLighting == true },set: { session.viewOptions.savedLighting = $0 }))
                .help("Read saved sky and block light. Light is never calculated or propagated.")
            HStack {
                Text("Brightness").font(Appearance.note)
                Spacer(minLength: 0)
                Text("\(Int((session.viewOptions.brightness ?? 0.5)*100))%").monospacedDigit()
            }
            Slider(value: Binding(get: { Double(session.viewOptions.brightness ?? 0.5) },set: { session.viewOptions.brightness = Float($0) }),in: 0...1,step: 0.01)
                .tint(Appearance.accent).accessibilityLabel("World light brightness").disabled(session.sceneViewOptions.savedLighting != true)
            PixelPicker(title: "Weather",selection: Binding(get: { session.viewOptions.effectiveWeather },set: { session.viewOptions.weatherMode = $0 }),values: WeatherPreview.allCases)
                .help("Preview around the camera. Rain becomes snow in cold biomes; dry biomes have no precipitation. World restores saved weather.")
            if let biome = session.environment.biome(at: session.camera.position) {
                Text("At camera · "+biome.minecraftPath.replacingOccurrences(of: "_",with: " ")).font(Appearance.note).lineLimit(1)
            }
            Toggle("Clouds",isOn: Binding(get: { session.viewOptions.clouds != false },set: { session.viewOptions.clouds = $0 }))
        }.padding(12).frame(width: 304).font(Appearance.body).foregroundStyle(Appearance.ink).background(Appearance.paper)
    }

    private func preset(_ title: String,_ symbol: String,_ time: Int) -> some View {
        Button { setTime(time) } label: { Image(systemName: symbol).frame(maxWidth: .infinity) }
            .buttonStyle(PixelButtonStyle(expands: true)).help(title+" · "+DaylightPreview(time: time).clock).accessibilityLabel(title)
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
