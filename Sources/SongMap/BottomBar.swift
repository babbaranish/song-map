import SongMapCore
import SwiftUI

struct BottomBar: View {
    @Environment(Model.self) private var model
    @State private var lastVolume: Float = 0    // 0 until muted here, so a launch at 0 unmutes to 0.8
    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                if model.travelling {
                    Text("Click the cover you want to end up at.")
                    Button("Cancel") { model.cancelTravel() }.buttonStyle(.plain).underline()
                } else if let n = model.notice {
                    Text(n.text)
                    if n.canUndo { Button("Undo") { model.undoMove() }.buttonStyle(.plain).underline() }
                } else if model.phase == .ready {
                    Text("Click a cover to play. Drag across covers to pick a group.")
                }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text("Sad").font(Look.font(20, "W8")).layoutPriority(1).accessibilityLabel("Bottom of the wall: sad songs")
            HStack(spacing: 10) {
                if let at = model.sleepAt { sleepButton(at) }
                Button {
                    if model.volume > 0 { lastVolume = model.volume; model.volume = 0 } else { model.volume = lastVolume > 0 ? lastVolume : 0.8 }
                } label: {
                    Image(systemName: speakerIcon(model.volume)).frame(width: 24, height: 24).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel(model.volume == 0 ? "Unmute" : "Mute").help(model.volume == 0 ? "Unmute" : "Mute")
                VolumeSlider(value: $model.volume)
                if model.phase == .ready { Text(model.shown.count == 1 ? "1 song" : "\(model.shown.count) songs").monospacedDigit() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(Look.font(12)).padding(.horizontal, 14).foregroundStyle(Look.ink)
        .frame(height: 36).background(Look.paper).overlay(alignment: .top) { Look.rule.frame(height: 1) }
    }

    private func sleepButton(_ at: Date) -> some View {
        Button { model.sleep(minutes: nil) } label: {
            TimelineView(.everyMinute) { t in
                Label("\(max(0, Int((at.timeIntervalSince(t.date) / 60).rounded(.up)))) min", systemImage: "moon.fill")
            }
            .monospacedDigit().frame(height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Sleep timer, click to cancel").help("Cancel the sleep timer")
    }

    private func speakerIcon(_ v: Float) -> String {
        v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}

/// Flat volume bar: 6 pt rule with an ink fill, 24 pt high so it is easy to hit.
private struct VolumeSlider: View {
    @Binding var value: Float
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Look.rule.frame(height: 6)
                Look.ink.frame(width: g.size.width * CGFloat(value), height: 6)
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value = Float(min(max($0.location.x / g.size.width, 0), 1)) })
        }
        .frame(width: 90, height: 24)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { value = min(max(value + ($0 == .increment ? 0.1 : -0.1), 0), 1) }
        .help("Volume")
    }
}
