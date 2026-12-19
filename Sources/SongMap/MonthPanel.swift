import SongMapCore
import SwiftUI

struct MonthPanel: View {
    @Environment(Model.self) private var model
    @State private var date = Date()
    @State private var month = Month()

    @State private var tall: CGFloat = 460

    var body: some View {
        Panel(title: date.formatted(.dateTime.month(.wide).year()), width: 520, close: { model.panel = nil }) {
            VStack(spacing: 0) {
                // Content-sized up to 460 pt; longer lists scroll.
                ScrollView { list.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 } }
                .frame(height: min(tall, 460))
                Text("This stays on this Mac.").font(Look.font(12)).opacity(0.72)
                    .padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { month = model.month(date) }
    }

    private var list: some View {
        let isNow = Calendar.current.isDate(date, equalTo: .now, toGranularity: .month)
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 4) {
                Button { step(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel("Previous month").help("Previous month")
                Button { step(1) } label: { Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30).contentShape(.rect) }
                    .buttonStyle(.plain).disabled(isNow).accessibilityLabel("Next month").help("Next month")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if month.songs == 0 {
                Text("Nothing played in this month yet.").font(Look.font(14))
            } else {
                Text(summary).font(Look.font(14))
                VStack(spacing: 12) {
                    ForEach(month.top.indices, id: \.self) { n in
                        let top = month.top[n]
                        if let i = model.index(of: top.path) { song(i, times: top.times) }
                    }
                }
                if let mood = month.mood { moodGrid(mood) }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ n: Int) {
        date = Calendar.current.date(byAdding: .month, value: n, to: date) ?? date
        month = model.month(date)
    }

    private var summary: String {
        let time = month.seconds >= 7200 ? count(Int((month.seconds / 3600).rounded()), "hour") : count(Int((month.seconds / 60).rounded()), "minute")
        var words: [String] = []
        if let e = month.mood?.x { if e < 0.4 { words.append("calm") } else if e > 0.6 { words.append("energetic") } }
        if let h = month.mood?.y { if h > 0.6 { words.append("happy") } else if h < 0.4 { words.append("sad") } }
        return "You listened for \(time) to \(count(month.songs, "song"))" + (words.isEmpty ? "." : ", mostly \(words.joined(separator: " and ")).")
    }

    private func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    private func song(_ i: Int, times: Int) -> some View {
        Button { model.play(i) } label: {
            HStack(spacing: 12) {
                AsyncImage(url: Library.shared.coverURL(model.songs[i].path)) { image in image.resizable().scaledToFill() } placeholder: { Look.rule }
                    .frame(width: 40, height: 40).clipped()
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.songs[i].title).font(Look.font(14)).lineLimit(1)
                    Text(model.songs[i].artist).font(Look.font(12)).opacity(0.72).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(count(times, "time")).font(Look.font(12))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Calm is left, energetic right, happy at the top, sad at the bottom.
    private func moodGrid(_ mood: SIMD2<Float>) -> some View {
        let col = min(4, max(0, Int((mood.x * 4).rounded())))
        let row = min(4, max(0, 4 - Int((mood.y * 4).rounded())))
        return VStack(spacing: 6) {
            Text("Happy").font(Look.font(12))
            HStack(spacing: 8) {
                Text("Calm").font(Look.font(12)).frame(width: 70, alignment: .trailing)
                VStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { r in
                        HStack(spacing: 4) {
                            ForEach(0..<5, id: \.self) { c in
                                Rectangle().fill(r == row && c == col ? Color(Look.red) : Look.rule).frame(width: 20, height: 20)
                            }
                        }
                    }
                }
                Text("Energetic").font(Look.font(12)).frame(width: 70, alignment: .leading)
            }
            Text("Sad").font(Look.font(12))
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}
