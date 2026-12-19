import ImageIO
import SongMapCore
import SwiftUI

/// The whole window while the party screen is on: the song's cover in the middle, similar covers drifting behind it.
struct PartyView: View {
    @Environment(Model.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var motion = Motion()
    @State private var keep = Keep()
    @State private var controlsShown = true
    @State private var moved = Date()                   // last mouse move, restarts the hide timer

    var body: some View {
        TimelineView(.animation(paused: !model.isPlaying)) { tl in
            let frame = advance(to: tl.date)
            ZStack {
                if let i = model.playing {
                    let song = model.songs[i]
                    Picture(info: song, pulse: frame.pulse, drift: frame.drift).id(song.path).transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: model.playing.map { model.songs[$0].path })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .overlay(alignment: .bottom) { controls }
        .environment(\.colorScheme, .dark)              // ink is the soft off-white here, whatever the system mode
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.space) { model.toggle(); return .handled }
        .onKeyPress(.leftArrow) { model.previous(); return .handled }
        .onKeyPress(.rightArrow) { if !model.upNext.isEmpty { model.next() }; return .handled }
        .onKeyPress(.escape) { model.party = false; return .handled }
        .onContinuousHover { if case .active = $0 { controlsShown = true; moved = Date() } }
        .task(id: moved) {
            guard (try? await Task.sleep(for: .seconds(2.5))) != nil else { return }
            controlsShown = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        .background(WindowGrab { window in
            keep.window = window
            if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil); keep.fullScreened = true }
        })
        .onAppear {
            focused = true
            keep.sleepLock = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Party screen")
        }
        .onDisappear {
            if keep.fullScreened, keep.window?.styleMask.contains(.fullScreen) == true { keep.window?.toggleFullScreen(nil) }
            keep.fullScreened = false
            if let lock = keep.sleepLock { ProcessInfo.processInfo.endActivity(lock) }
            keep.sleepLock = nil
        }
        .onChange(of: model.playing) { _, now in if now == nil { model.party = false } }
        .onChange(of: model.isPlaying) { _, on in if !on { motion.level = 0 } }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            icon("backward.fill", "Previous song") { model.previous() }
            Button { model.toggle() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Look.onRed)
                    .frame(width: 48, height: 48).background(Color(Look.red)).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(model.isPlaying ? "Pause" : "Play").help(model.isPlaying ? "Pause" : "Play")
            icon("forward.fill", "Next song") { model.next() }.disabled(model.upNext.isEmpty)
            Progress().frame(width: 360).padding(.horizontal, 8)
            icon("xmark", "Close") { model.party = false }
        }
        .foregroundStyle(Look.ink).padding(.bottom, 28)
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in moved = Date() })     // a drag is not a hover: keep the controls up
        .opacity(controlsShown ? 1 : 0).allowsHitTesting(controlsShown)
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 15, weight: .bold)).frame(width: 40, height: 40).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    /// Advances the smoothed loudness and the drift by the time since the last frame. Returns the cover scale and drift offset.
    private func advance(to date: Date) -> (pulse: CGFloat, drift: CGFloat) {
        let dt = min(0.1, date.timeIntervalSince(motion.last ?? date))
        motion.last = date
        motion.phase += dt
        guard !reduceMotion else { return (1, 0) }
        let target = Double(min(1, max(0, model.level)))
        motion.level += (target - motion.level) * (1 - exp(-dt / (target > motion.level ? 0.03 : 0.3)))    // fast up, slow down
        return (CGFloat(1 + 0.06 * motion.level), CGFloat(motion.phase * 6))
    }
}

/// One song's picture. Rebuilt for each song, so the cross-fade is the old one leaving while the new one arrives.
private struct Picture: View {
    // The song itself, not its place in the list: the leaving picture may outlive its song.
    let info: Song, pulse: CGFloat, drift: CGFloat
    @Environment(Model.self) private var model
    @State private var covers: [CGImage] = []

    var body: some View {
        let ground = ground(info.color)
        let line = model.lyrics.contains { $0.time != nil } ? model.lyrics.last { ($0.time ?? .infinity) <= model.time } : nil
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, side = h * 0.52
            ZStack(alignment: .top) {
                Canvas { ctx, size in
                    let cell = size.width / 8
                    ctx.opacity = 0.35
                    for r in 0..<3 where covers.count > r * 8 {
                        let row = Array(covers[r * 8 ..< min(r * 8 + 8, covers.count)])
                        let period = CGFloat(row.count) * cell
                        let shift = (r % 2 == 0 ? 1 : -1) * drift              // neighbouring rows drift the other way
                        let y = (CGFloat(r) + 0.5) * size.height / 3 - cell / 2
                        for k in row.indices {
                            var x = wrap(CGFloat(k) * cell + shift, period) - period
                            while x < size.width {
                                ctx.draw(Image(decorative: row[k], scale: 1), in: CGRect(x: x, y: y, width: cell, height: cell))
                                x += period
                            }
                        }
                    }
                }
                Group {
                    if let art = model.artwork {
                        Image(decorative: art, scale: 1).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(Look.rule)
                    }
                }
                .frame(width: side, height: side).clipped().scaleEffect(pulse).padding(.top, (h - side) / 2)
                VStack(spacing: 6) {
                    Text(info.title).font(Look.font(64, "W8")).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.4)
                    Text(info.artist).font(Look.font(20)).lineLimit(1)
                    if let line { Text(line.text).font(Look.font(18)).multilineTextAlignment(.center).lineLimit(2) }
                }
                .foregroundStyle(Look.ink).padding(.vertical, 8)
                .frame(width: w * 0.8).background(ground.opacity(0.8))
                .padding(.top, (h + side) / 2 + 18)
            }
            .frame(width: w, height: h, alignment: .top)
        }
        .background(ground)
        .task {
            guard let song = model.songs.firstIndex(where: { $0.path == info.path }) else { return }
            let near = nearest(to: song)
            let urls = near.map { Library.shared.coverURL(model.songs[$0].path) }
            covers = await Task.detached { urls.compactMap(decodeCover) }.value
        }
    }

    /// Song colour scaled so its brightest channel is at most 0.16.
    private func ground(_ rgb: [Float]) -> Color {
        let c = rgb.map { Double($0) }
        guard c.count == 3 else { return .black }
        let k = min(1, 0.16 / max(c.max() ?? 0, 0.0001))
        return Color(red: c[0] * k, green: c[1] * k, blue: c[2] * k)
    }

    /// The 24 other songs closest in mood.
    private func nearest(to i: Int) -> [Int] {
        let here = model.mood(i)
        func gap(_ j: Int) -> Float { let d = model.mood(j) - here; return d.x * d.x + d.y * d.y }
        return Array(model.songs.indices.filter { $0 != i }.sorted { gap($0) < gap($1) }.prefix(24))
    }
}

/// Position in 0..<period, for offsets that may be negative.
private func wrap(_ v: CGFloat, _ period: CGFloat) -> CGFloat {
    let r = v.truncatingRemainder(dividingBy: period)
    return r < 0 ? r + period : r
}

/// Thumbnail at most 400 px. The caller runs it off the main thread.
private func decodeCover(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 400] as CFDictionary)
}

/// Per-frame state, kept outside SwiftUI state so the frame loop does not re-render itself.
private final class Motion {
    var last: Date?
    var phase = 0.0                                     // seconds of drift
    var level = 0.0                                     // smoothed loudness, 0...1
}

/// What the appear and disappear hooks hand each other.
private final class Keep {
    var window: NSWindow?
    var fullScreened = false                            // we made the window full screen, so we leave it again
    var sleepLock: NSObjectProtocol?
}

/// Hands the hosting NSWindow over once the view is in one.
private struct WindowGrab: NSViewRepresentable {
    let found: (NSWindow) -> Void
    func makeNSView(context: Context) -> Probe { Probe(found: found) }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() { if let window { found(window) } }
    }
}
