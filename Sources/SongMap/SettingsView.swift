import SongMapCore
import SwiftUI

/// What the owner can choose. Everything applies at once and is remembered.
struct SettingsView: View {
    @Environment(Model.self) private var model
    @State private var clearing = false

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            row("Appearance", nil) {
                Picker("Appearance", selection: $model.appearance) {
                    Text("Like my Mac").tag(Model.Appearance.system)
                    Text("Light").tag(Model.Appearance.light)
                    Text("Dark").tag(Model.Appearance.dark)
                }.pickerStyle(.segmented).labelsHidden()
            }
            row("Between songs", between) {
                Picker("Between songs", selection: $model.blending) {
                    Text("Mix on the beat").tag(Deck.Blending.beat)
                    Text("Fade").tag(Deck.Blending.fade)
                    Text("Play to the end").tag(Deck.Blending.none)
                }.pickerStyle(.segmented).labelsHidden()
            }
            row("Music folder", "Song Map only reads your songs here. Playlists and reel clips are saved inside it.") {
                Text(model.musicFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(Look.font(13)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Choose…", action: choose).buttonStyle(Block(filled: false))
                    if model.musicFolder != Library.usualMusic { Button("Use my Music folder") { model.useMusicFolder(Library.usualMusic) }.buttonStyle(Block(filled: false)) }
                }
                .disabled(model.scanning)
            }
            row("Listening history", "Used for your month and for Right now. It never leaves this Mac.", last: true) {
                Toggle("Remember what I play", isOn: $model.keepsHistory).toggleStyle(.switch).font(Look.font(13))
                Button("Clear history…") { clearing = true }.buttonStyle(Block(filled: false)).disabled(!model.hasHistory)
            }
        }
        .frame(width: 560)
        .background(Look.paper).foregroundStyle(Look.ink).tint(Color(Look.red))
        .confirmationDialog("Clear your listening history?", isPresented: $clearing) {
            Button("Clear history", role: .destructive) { model.clearHistory() }
        } message: { Text("Your month starts empty again, and Right now forgets your habits. This cannot be undone.") }
    }

    private var between: String {
        switch model.blending {
        case .beat: "Songs with a close tempo are mixed on the beat. The others fade."
        case .fade: "The old song fades out over 3 seconds while the next one starts."
        case .none: "Every song plays until its last second."
        }
    }

    private func row(_ title: String, _ help: String?, last: Bool = false, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 20) {
            Text(title).font(Look.font(13, "W8")).frame(width: 130, alignment: .leading).padding(.top, 4)
            VStack(alignment: .leading, spacing: 10) {
                control()
                if let help { Text(help).font(Look.font(12)).opacity(0.72).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .overlay(alignment: .bottom) { if !last { Look.rule.frame(height: 1) } }
        .accessibilityElement(children: .contain)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.directoryURL = model.musicFolder
        panel.prompt = "Use this folder"
        if panel.runModal() == .OK, let url = panel.url { model.useMusicFolder(url) }
    }
}
