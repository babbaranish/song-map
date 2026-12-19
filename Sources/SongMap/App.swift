import SongMapCore
import SwiftUI

@main struct SongMapApp: App {
    @State private var model = Model()
    @FocusState private var searching: Bool
    var body: some Scene {
        Window("Song Map", id: "main") {
            Screen(searching: $searching).environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .tint(Color(Look.red))
                .onAppear { model.showAppearance() }
                #if SELFTEST
                .onAppear { SelfTest.run(model) }
                #endif
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .textEditing) { Button("Find a Song") { searching = true }.keyboardShortcut("f") }
            CommandMenu("Playback") {
                Button(model.isPlaying ? "Pause" : "Play") { model.toggle() }.keyboardShortcut("p")
                Button("Next Song") { model.next() }.keyboardShortcut(.rightArrow).disabled(model.upNext.isEmpty)
                Button("Previous Song") { model.previous() }.keyboardShortcut(.leftArrow).disabled(model.playing == nil)
                Divider()
                Button("Louder") { model.volume = min(1, model.volume + 0.1) }.keyboardShortcut(.upArrow)
                Button("Quieter") { model.volume = max(0, model.volume - 0.1) }.keyboardShortcut(.downArrow)
                Divider()
                Button("Add to Favourites or Remove") { model.toggleFavourite() }.keyboardShortcut("l").disabled(model.playing == nil)
                Button("Play Something for Right Now") { model.playForNow() }.keyboardShortcut("n")
                Button("Party Screen") { model.party.toggle() }.keyboardShortcut("g").disabled(model.playing == nil)
                Button("Look for New Songs") { model.scan() }.keyboardShortcut("r")
            }
        }
        Settings { SettingsView().environment(model) }
        Window("Mini Player", id: "mini") { MiniPlayer().environment(model).tint(Color(Look.red)) }
            .windowStyle(.hiddenTitleBar).windowResizability(.contentSize).windowLevel(.floating)
            .defaultPosition(.bottomTrailing).defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
    }
}

struct Screen: View {
    @Environment(Model.self) private var model
    var searching: FocusState<Bool>.Binding
    var body: some View {
        VStack(spacing: 0) {
            TopBar(searching: searching)
            Group {
                switch model.phase {
                case .scanning(let done, let total): Scanning(done: done, total: total)
                case .empty: Nothing(title: "No songs yet", text: "Put some music in the folder “\(model.musicFolder.lastPathComponent)”, or choose another folder in Settings.", action: "Look again") { model.scan() }
                case .ready: WallArea()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomBar()
        }
        .background(Look.paper)
        .foregroundStyle(Look.ink)
        .overlay { if model.party { PartyView() } }
        .ignoresSafeArea()
    }
}

struct Scanning: View {
    let done: Int, total: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(total == 0 ? "Opening your music" : "Listening to your music").font(Look.font(34, "W8"))
            if total > 0 {
                Text("\(done) of \(total) songs. This happens once; later only new songs are heard.").font(Look.font(14)).monospacedDigit()
                GeometryReader { g in
                    Rectangle().fill(Look.rule)
                    Rectangle().fill(Color(Look.red)).frame(width: g.size.width * CGFloat(done) / CGFloat(total))
                }.frame(height: 12)
            }
        }
        .frame(width: 560).accessibilityElement(children: .combine)
    }
}

struct Nothing: View {
    let title: String, text: String, action: String, perform: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Look.font(34, "W8")).lineLimit(2)
            Text(text).font(Look.font(14))
            Button(action, action: perform).buttonStyle(Block()).padding(.top, 6)
        }.frame(maxWidth: 560, alignment: .leading).padding(40)
    }
}

struct WallArea: View {
    @Environment(Model.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var panelFrame = CGRect.zero
    @State private var trayFrame = CGRect.zero
    var body: some View {
        GeometryReader { g in
            let here = model.playing.flatMap { model.shown.firstIndex(of: $0) }
            // A playing song that the search hides still keeps its block.
            let ids = here == nil ? model.shown + (model.playing.map { [$0] } ?? []) : model.shown
            let wall = Wall(size: g.size, mood: ids.map { model.mood[$0] }, playing: here ?? (model.playing == nil ? nil : ids.count - 1))
            ZStack(alignment: .topLeading) {
                WallCovers(wall: wall, model: model, covered: (model.panel == nil ? [] : [panelFrame]) + (model.picked.isEmpty ? [] : [trayFrame]))
                Side(text: "Calm", turn: -90).place(wall.calm)
                Side(text: "Energetic", turn: 90).place(wall.energetic)
                if let p = model.playing {
                    NowPlaying(song: p, s: model.songs[p], wall: wall, ids: ids).place(wall.playing).animation(still ? nil : Look.move, value: wall.playing)
                }
                if model.shown.isEmpty {
                    Nothing(title: "No match", text: model.query.isEmpty ? (model.source == .favourites ? "No favourites yet. Press the heart on a song you love." : "There are no songs in here.") : "Nothing called “\(model.query)” in here.", action: "Show every song") { model.clearFilters() }
                        .background(Look.paper).overlay { Rectangle().strokeBorder(Look.rule, lineWidth: 2) }
                        .fixedSize().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wall.playing.midY > g.size.height / 2 ? .top : .bottom).padding(24)
                }
                if !model.picked.isEmpty {
                    Tray().onGeometryChange(for: CGRect.self) { $0.frame(in: .named("wall")) } action: { trayFrame = $0 }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: trayEdge(wall, ids, g.size)).padding(18)
                }
                if let panel = model.panel {
                    Group {
                        switch panel {
                        case .lyrics: LyricsPanel()
                        case .month: MonthPanel()
                        case .health: HealthPanel()
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("wall")) } action: { panelFrame = $0 }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panel == .lyrics ? (wall.playing.midX > g.size.width / 2 ? .leading : .trailing) : .center)
                    .padding(panel == .lyrics ? 0 : 24)
                }
            }
            .coordinateSpace(.named("wall"))
        }
    }

    /// Keep the tray off the playing card, and otherwise off the covers that were just picked.
    private func trayEdge(_ wall: Wall, _ ids: [Int], _ size: CGSize) -> Alignment {
        if wall.playing.maxY > size.height - 90 { return .top }
        if wall.playing.height > 0, wall.playing.minY < 90 { return .bottom }
        let ys = zip(ids, wall.tiles).filter { model.picked.contains($0.0) }.map { $0.1.midY }
        return ys.reduce(0, +) / CGFloat(max(1, ys.count)) > size.height / 2 ? .top : .bottom
    }
}

extension View {
    func place(_ r: CGRect) -> some View { frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY) }
}

struct Side: View {
    let text: String, turn: Double
    var body: some View {
        Look.paper.overlay { Text(text).font(Look.font(20, "W8")).foregroundStyle(Look.ink).fixedSize().rotationEffect(.degrees(turn)) }
            .accessibilityElement().accessibilityLabel(text == "Calm" ? "Left side: calm songs" : "Right side: energetic songs")
    }
}

