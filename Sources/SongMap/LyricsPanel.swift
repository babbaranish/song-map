import SongMapCore
import SwiftUI

struct LyricsPanel: View {
    @Environment(Model.self) private var model
    var body: some View {
        Panel(title: "Lyrics", width: 380, close: { model.panel = nil }) {
            LyricsBody().id(model.playing)      // a new song starts at the top, following again
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct LyricsBody: View {
    @Environment(Model.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: Int?
    @State private var following = true

    /// Clip time starts at zero, lyrics are in song time.
    private var offset: Double {
        if case .looping(let clip) = model.clip { return clip.start }
        return 0
    }

    var body: some View {
        if model.lyrics.isEmpty {
            Text("This song has no lyrics in its file.").font(Look.font(16)).padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(model.lyrics.indices, id: \.self) { i in row(i).id(i) }
                        }
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onScrollPhaseChange { _, phase in
                        if phase == .tracking || phase == .interacting || phase == .decelerating { following = false }
                    }
                    if !following {
                        Button("Follow along") {
                            following = true
                            if let current { scroll(proxy, to: current) }
                        }
                        .buttonStyle(Block()).padding(.bottom, 14)
                    }
                }
                .onReceive(Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()) { _ in
                    let i = lineIndex(at: model.time + offset)
                    guard i != current else { return }
                    current = i
                    if following, let i { scroll(proxy, to: i) }
                }
            }
        }
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        let line = model.lyrics[i]
        if line.text.isEmpty {
            Color.clear.frame(height: 14)
        } else if let time = line.time {
            Button {
                following = true
                model.seek(time - offset)
            } label: {
                Text(line.text)
                    .font(i == current ? Look.font(19, "W8") : Look.font(17))
                    .foregroundStyle(i == current ? Look.ink : Look.ink.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(line.text)
        } else {
            Text(line.text).font(Look.font(16)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Last timed line that has started (0.15 s early). Binary search, the lines are sorted by time.
    private func lineIndex(at now: Double) -> Int? {
        var lo = 0, hi = model.lyrics.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if (model.lyrics[mid].time ?? .infinity) > now + 0.15 { hi = mid } else { lo = mid + 1 }
        }
        guard lo > 0, model.lyrics[lo - 1].time != nil else { return nil }
        return lo - 1
    }

    private func scroll(_ proxy: ScrollViewProxy, to i: Int) {
        withAnimation(reduceMotion ? nil : Look.move) { proxy.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 1.0 / 3)) }
    }
}
