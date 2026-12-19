import SongMapCore
import SwiftUI

/// Small floating window: cover, title, controls and a progress line along the bottom.
struct MiniPlayer: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false
    @State private var scrub: Double?                   // 0...1 while the progress line is dragged

    var body: some View {
        HStack(spacing: 0) {
            cover
            if let i = model.playing { info(i) } else { nothing }
        }
        .frame(width: 340, height: 96)
        .background(Look.paper)
        .overlay { Rectangle().strokeBorder(Look.rule, lineWidth: 1) }
        .overlay(alignment: .bottom) { if model.playing != nil { progress } }
        .foregroundStyle(Look.ink)
        .ignoresSafeArea()
        .background(WindowChrome(showClose: hovering))
        .gesture(WindowDragGesture())
        .onHover { hovering = $0 }
    }

    private var cover: some View {
        Group {
            if let art = model.artwork {
                Image(decorative: art, scale: 1).resizable()
            } else if let i = model.playing {
                let c = model.songs[i].color
                Rectangle().fill(Color(.sRGB, red: Double(c[0]), green: Double(c[1]), blue: Double(c[2])))
            } else {
                Look.paper
            }
        }
        .frame(width: 96, height: 96)
    }

    private func info(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.songs[i].title).font(Look.font(15, "W8")).lineLimit(1)
            Text(model.songs[i].artist).font(Look.font(12)).lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                icon("backward.fill", "Previous song") { model.previous() }
                Button { model.toggle() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Look.onRed)
                        .frame(width: 32, height: 32).background(Color(Look.red)).contentShape(.rect)
                }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play").help(model.isPlaying ? "Pause" : "Play")
                icon("forward.fill", "Next song") { model.next() }
                let fav = model.isFavourite(i)
                icon(fav ? "heart.fill" : "heart", fav ? "Remove from favourites" : "Add to favourites") { model.toggleFavourite() }
                Spacer(minLength: 0)
                openWall
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(width: 244, height: 96, alignment: .leading)
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing playing").font(Look.font(15, "W8"))
            Spacer(minLength: 0)
            HStack {
                Button("Play something") { model.toggle() }.buttonStyle(Block()).keyboardShortcut(.space, modifiers: [])
                Spacer(minLength: 0)
                openWall
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(width: 244, height: 96, alignment: .leading)
    }

    /// Thin line along the bottom; the 12 pt strip under it is the hit area for seeking.
    private var progress: some View {
        TimelineView(.animation(minimumInterval: 0.5, paused: !model.isPlaying)) { _ in
            GeometryReader { g in
                let fraction = scrub ?? (model.duration > 0 ? min(1, model.time / model.duration) : 0)
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(Look.rule).frame(height: 2)
                    Rectangle().fill(Look.ink).frame(width: g.size.width * fraction, height: 2)
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { scrub = min(1, max(0, $0.location.x / g.size.width)) }
                        .onEnded { _ in
                            if let s = scrub, model.duration > 0 { model.seek(s * model.duration) }
                            scrub = nil
                        }
                )
            }
        }
        .frame(height: 12)
        .accessibilityLabel("Playback position")
    }

    private var openWall: some View {
        icon("square.grid.3x3", "Open the wall") { openWindow(id: "main"); NSApp.activate() }
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 32).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}

/// Window settings SwiftUI cannot set: all Spaces and full screen, and only the close button, shown on hover.
private struct WindowChrome: NSViewRepresentable {
    let showClose: Bool
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.showClose = showClose; view.apply() }

    final class Probe: NSView {
        var showClose = false
        override func viewDidMoveToWindow() { apply() }
        func apply() {
            guard let w = window else { return }
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.standardWindowButton(.miniaturizeButton)?.isHidden = true
            w.standardWindowButton(.zoomButton)?.isHidden = true
            w.standardWindowButton(.closeButton)?.isHidden = !showClose
        }
    }
}
