import SongMapCore
import SwiftUI

struct TopBar: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var searching: FocusState<Bool>.Binding
    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            HStack(spacing: 16) {
                sourceMenu
                ViewThatFits {
                    rightNowButton(Label("Right now", systemImage: dayIcon))
                    rightNowButton(Label("Right now", systemImage: dayIcon).labelStyle(.iconOnly))
                }
            }
            .padding(.leading, 88).padding(.trailing, 24).frame(maxWidth: .infinity, alignment: .leading)
            Text("Happy").font(Look.font(22, "W8")).lineLimit(1).layoutPriority(1).accessibilityLabel("Top of the wall: happy songs")
            HStack(spacing: 8) {
                moreMenu
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                    TextField("Find a song", text: $model.query, prompt: Text(""))
                        .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).focused(searching)
                        .background(alignment: .leading) { if model.query.isEmpty { Text("Find a song").font(.system(size: 13, weight: .semibold)).opacity(0.7).accessibilityHidden(true) } }
                        .onSubmit { if let i = model.shown.first, !model.query.isEmpty { model.play(i) } }
                        .onExitCommand { model.query = ""; searching.wrappedValue = false }
                    if !model.query.isEmpty {
                        Button { model.query = "" } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 26).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .foregroundStyle(Look.ink).padding(.horizontal, 9).frame(width: 250, height: 30).background(Look.paper)
                .overlay { Rectangle().strokeBorder(searching.wrappedValue ? Look.ink : Look.rule, lineWidth: searching.wrappedValue ? 2 : 1) }
            }
            .padding(.leading, 24).padding(.trailing, 7).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(Look.ink).frame(height: 44).background { Look.paper.gesture(WindowDragGesture()) }
        .overlay(alignment: .bottom) { Look.rule.frame(height: 1) }
    }

    private var dayIcon: String { (6..<18).contains(Calendar.current.component(.hour, from: .now)) ? "sun.max" : "moon" }

    private func rightNowButton(_ label: some View) -> some View {
        Button { model.playForNow() } label: {
            label.font(Look.font(13)).lineLimit(1).frame(height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Right now").help("Play something that fits this time of day")
    }

    private var sourceName: String {
        switch model.source {
        case .everything: "Everything"
        case .favourites: "Favourites"
        case .playlist(let name), .folder(let name): name
        }
    }

    /// The label hugs its text (up to 220 pt) so the next control sits right after it.
    private var sourceNameWidth: CGFloat {
        min(220, ceil((sourceName as NSString).size(withAttributes: [.font: Look.nsFont(13, "W6")]).width))
    }

    private var sourceMenu: some View {
        Menu {
            pick("Everything", .everything)
            pick("Favourites (\(model.favouriteCount))", .favourites)
            if !model.playlists.isEmpty {
                Divider()
                Section("Playlists") { ForEach(model.playlists, id: \.self) { pick($0, .playlist($0)) } }
            }
            if !model.folders.isEmpty {
                Divider()
                Section("Folders") { ForEach(model.folders, id: \.name) { pick("\($0.name) (\($0.count))", .folder($0.name)) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(sourceName).lineLimit(1).frame(maxWidth: sourceNameWidth, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .font(Look.font(13)).frame(height: 30).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func pick(_ title: String, _ source: Model.Source) -> some View {
        Button { model.source = source } label: {
            if model.source == source { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Mini player") { openWindow(id: "mini") }
            Button("Party screen") { model.party = true }.disabled(model.playing == nil)
            Button("Your month") { model.panel = .month }
            Button("Library check") { model.panel = .health }
            Divider()
            Menu("Sleep timer") {
                ForEach([15, 30, 45, 60, 90], id: \.self) { m in Button("\(m) minutes") { model.sleep(minutes: m) } }
                if model.sleepAt != nil {
                    Divider()
                    Button("Turn off") { model.sleep(minutes: nil) }
                }
            }
            Divider()
            Button("Settings…") { openSettings() }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).frame(width: 28, height: 30).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("More").help("More")
    }
}
