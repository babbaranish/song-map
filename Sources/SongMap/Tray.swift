import SongMapCore
import SwiftUI

struct Tray: View {
    @Environment(Model.self) private var model
    @State private var name = ""
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 10) {
            Text(model.picked.count == 1 ? "1 song" : "\(model.picked.count) songs").font(Look.font(18, "W8")).monospacedDigit().fixedSize()
            Button("Play these") { model.playPicked() }.buttonStyle(Block(filled: false))
            TextField("Playlist name", text: $name, prompt: Text("")).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                .background(alignment: .leading) { if name.isEmpty { Text("Playlist name").font(.system(size: 13, weight: .semibold)).opacity(0.7).accessibilityHidden(true) } }
                .padding(.horizontal, 10).frame(width: 210, height: 32).overlay { Rectangle().strokeBorder(typing ? Look.ink : Look.rule, lineWidth: 2) }
                .focused($typing).onSubmit(save)
            Button("Save playlist", action: save).buttonStyle(Block()).disabled(blank)
            Button { model.picked = [] } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 32).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityLabel("Let go of this group").keyboardShortcut(.cancelAction)
        }
        .padding(12).background(Look.paper).overlay { Rectangle().strokeBorder(Color(Look.red), lineWidth: 3) }
        .fixedSize()
    }
    private var blank: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty }
    private func save() { if !blank, model.savePlaylist(name) { name = "" } }
}
