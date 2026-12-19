import SongMapCore
import SwiftUI

struct NowPlaying: View {
    @Environment(Model.self) private var model
    // `s` is handed over with its place: after a rescan this may be drawn once more with the old place.
    let song: Int, s: Song, wall: Wall, ids: [Int]
    @State private var pull: CGSize?
    @State private var overCover = false

    var body: some View {
        let rows = min(4, max(0, Int((wall.playing.height - 168) / 29)))      // title 92 + tools 36 + transport 40
        HStack(spacing: 0) {
            Rectangle().fill(Color(.sRGB, red: Double(s.color[0]), green: Double(s.color[1]), blue: Double(s.color[2])))
                .overlay { if let a = model.artwork { Image(decorative: a, scale: 1).resizable().interpolation(.high).scaledToFill() } }
                .frame(width: wall.playing.height, height: wall.playing.height).clipped()
                .overlay(alignment: .bottom) {
                    if overCover, pull == nil {
                        Text("Wrong mood? Drag me where I belong").font(Look.font(12)).foregroundStyle(Look.ink)
                            .frame(maxWidth: .infinity).padding(.vertical, 7).background(Look.paper)
                    }
                }
                .scaleEffect(pull == nil ? 1 : 0.45).offset(pull ?? .zero).zIndex(2)
                .onHover { overCover = $0 }
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("wall"))
                    .onChanged { pull = $0.translation }
                    .onEnded { drop($0.location) })
                .accessibilityLabel("Cover of \(s.title)")
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(Look.font(22, "W8")).lineLimit(2).minimumScaleFactor(0.65).help(s.title)
                    if !s.artist.isEmpty { Text(s.artist).font(Look.font(13)).lineLimit(1).opacity(0.8) }
                }
                .padding(.horizontal, 12).padding(.top, 11).frame(height: 92, alignment: .topLeading)
                strip.padding(.horizontal, 12).frame(height: 36)
                HStack(spacing: 4) {
                    icon("backward.end.fill", "Previous song") { model.previous() }
                    Button { model.toggle() } label: { Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .bold)).frame(width: 16).foregroundStyle(Look.onRed) }
                        .buttonStyle(Block()).accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                    icon("forward.end.fill", "Next song") { model.next() }.disabled(model.upNext.isEmpty)
                    Progress().padding(.leading, 4)
                }
                .padding(.horizontal, 10).padding(.bottom, 8).frame(height: 40, alignment: .top)
                Spacer(minLength: 0)
                ForEach(model.upNext.prefix(rows), id: \.self) { i in NextRow(i: i, s: model.songs[i]) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Look.paper)
        }
        .overlay { Rectangle().strokeBorder(Color(Look.red), lineWidth: 2).allowsHitTesting(false) }
        .contentShape(.rect)
    }

    /// Tools for the playing song, or the clip controls while a reel clip is being found or looped.
    @ViewBuilder private var strip: some View {
        switch model.clip {
        case .finding:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Listening for the best loop").font(Look.font(12)).lineLimit(1)
                Spacer(minLength: 0)
            }
        case .looping(let clip):
            HStack(spacing: 4) {
                Text("Loop \(clock(clip.start)) to \(clock(clip.end))").font(Look.font(12)).monospacedDigit().lineLimit(1)
                Button { model.saveClip() } label: { Text("Save clip") }.buttonStyle(Block())
                Button { model.endClip() } label: { Text("Full song") }.buttonStyle(Tool())
            }
        case .none, .tooShort:
            HStack(spacing: 4) {
                Button { model.toggleFavourite() } label: { Image(systemName: model.isFavourite(song) ? "heart.fill" : "heart").font(.system(size: 12, weight: .bold)) }
                    .buttonStyle(Tool()).accessibilityLabel(model.isFavourite(song) ? "Remove from favourites" : "Add to favourites")
                    .help(model.isFavourite(song) ? "Remove from favourites" : "Add to favourites")
                Button { model.findClip() } label: { Text("Reel clip") }.buttonStyle(Tool())
                    .help("Find the best 15 to 22 second part that loops cleanly")
                Button {
                    if model.travelling { model.cancelTravel() } else { model.startTravel() }
                } label: { Text(model.travelling ? "Cancel" : "Travel") }.buttonStyle(Tool())
                    .help("Pick another cover and the music moves there song by song")
                if !model.lyrics.isEmpty {
                    Button { model.panel = model.panel == .lyrics ? nil : .lyrics } label: { Text("Lyrics") }
                        .buttonStyle(Tool(on: model.panel == .lyrics))
                        .accessibilityAddTraits(model.panel == .lyrics ? .isSelected : [])
                }
            }
        }
    }

    private func icon(_ name: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: name).font(.system(size: 13, weight: .bold)).frame(width: 30, height: 32).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    private func drop(_ p: CGPoint) {
        pull = nil
        guard !wall.playing.contains(p) else { return }
        let near = zip(ids, wall.tiles).filter { $0.0 != song && $0.1.width > 0 }
            .min { hypot($0.1.midX - p.x, $0.1.midY - p.y) < hypot($1.1.midX - p.x, $1.1.midY - p.y) }
        if let near { model.move(song, nextTo: near.0) }
    }
}

struct NextRow: View {
    @Environment(Model.self) private var model
    let i: Int, s: Song
    @State private var over = false
    var body: some View {
        Button { model.play(i) } label: {
            HStack(spacing: 8) {
                AsyncImage(url: Library.shared.coverURL(s.path)) { $0.resizable().scaledToFill() } placeholder: { Look.rule }
                    .frame(width: 22, height: 22).clipped()
                if model.route.contains(i) {
                    Image(systemName: i == model.route.last ? "flag" : "arrow.right").font(.system(size: 10, weight: .bold))
                }
                Text(s.title).lineLimit(1).layoutPriority(1)
                Text(s.artist).lineLimit(1).opacity(0.72)
                Spacer(minLength: 0)
            }
            .font(Look.font(12)).padding(.horizontal, 8).frame(height: 29)
            .foregroundStyle(Look.ink).background(over ? Look.rule : Look.paper)
            .overlay(alignment: .top) { Look.rule.frame(height: 1) }.contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel("Up next: \(s.title), \(s.artist)")
    }
}

/// The song's shape, to see the drops and quiet parts. Click or drag to go there.
struct Progress: View {
    @Environment(Model.self) private var model
    @State private var drag: Double?
    @State private var hover: Double?

    var body: some View {
        let whole = max(model.duration, 0.1)
        TimelineView(.periodic(from: .now, by: model.isPlaying ? 0.25 : 60)) { _ in
            let at = min(1, max(0, drag ?? model.time / whole))
            HStack(spacing: 8) {
                GeometryReader { g in
                    let count = max(1, Int(g.size.width / 3)), shape = shape(count)
                    Canvas { c, size in
                        for k in 0..<count {
                            let h = shape.isEmpty ? 6 : max(2, CGFloat(shape[k]) * size.height)
                            let bar = Path(CGRect(x: CGFloat(k) * 3, y: (size.height - h) / 2, width: 2, height: h))
                            c.fill(bar, with: .color(Double(k) / Double(count) < at ? Look.ink : Look.ink.opacity(0.32)))
                        }
                        if let hover { c.fill(Path(CGRect(x: hover * size.width - 1, y: 0, width: 2, height: size.height)), with: .color(Color(Look.red))) }
                    }
                    .contentShape(.rect)
                    .onContinuousHover { if case .active(let p) = $0 { hover = min(1, max(0, p.x / g.size.width)) } else { hover = nil } }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag = min(1, max(0, $0.location.x / g.size.width)) }
                        .onEnded { model.seek(min(1, max(0, $0.location.x / g.size.width)) * model.duration); drag = nil })
                }
                // While pointing at the bars: the time a click would go to.
                Text(clock((drag ?? hover ?? at) * model.duration)).font(Look.font(11)).monospacedDigit().frame(minWidth: 30, alignment: .trailing)
            }
        }
        .frame(height: 32)
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue("\(clock(model.time)) of \(clock(model.duration))")
        .accessibilityAdjustableAction { model.seek(model.time + ($0 == .increment ? 10 : -10)) }
    }

    /// While a reel clip loops, the bar shows just that stretch.
    private func shape(_ count: Int) -> [Float] {
        guard case .looping(let clip) = model.clip, let i = model.playing, model.songs[i].seconds > 0 else { return bars(model.wave, from: 0, to: 1, count: count) }
        let all = model.songs[i].seconds
        return bars(model.wave, from: clip.start / all, to: clip.end / all, count: count)
    }
}

/// Compact outline button for the tools strip (Block is too tall and wide for it).
private struct Tool: ButtonStyle {
    var on = false
    func makeBody(configuration c: Configuration) -> some View { Face(c: c, on: on) }
    struct Face: View {
        let c: Configuration, on: Bool
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            c.label.font(Look.font(12)).lineLimit(1).fixedSize().padding(.horizontal, 8).frame(height: 28)
                .foregroundStyle(Look.ink).background(on ? Look.rule : Look.paper)
                .overlay { Rectangle().strokeBorder(over || on ? Look.ink : Look.rule, lineWidth: 2) }
                .overlay { Color.black.opacity(c.isPressed ? 0.25 : 0) }
                .opacity(enabled ? 1 : 0.45).contentShape(.rect).onHover { over = $0 }
        }
    }
}

/// m:ss, for the progress bar and the clip's start and end.
private func clock(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
