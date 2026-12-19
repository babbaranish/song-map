import Foundation

/// Where the beats fall in one stretch of a song, precisely enough to lay another song on top.
public struct Beat: Equatable, Sendable {
    public var bpm: Double, first: Double       // first beat, seconds from the start of the song
    public var sure: Double                     // 0...1; below 0.35 there is no beat worth matching

    public init(bpm: Double, first: Double, sure: Double) { self.bpm = bpm; self.first = first; self.sure = sure }

    public static func find(_ url: URL, at start: Double, seconds: Double = 24) throws -> Beat {
        let (x, rate) = try Analyzer.mono(url, from: start, seconds: seconds)
        let hop = 128, fps = Double(rate) / Double(hop)
        var onset: [Float] = [], last = [Float](repeating: 0, count: 256)
        Spectrogram(size: 512).each(x, hop: hop) { mag in
            var rise: Float = 0
            for i in 1..<256 { let v = log1p(100 * mag[i]); rise += max(0, v - last[i]); last[i] = v }
            onset.append(rise)
        }
        guard onset.count > Int(fps * 6) else { return Beat(bpm: 0, first: start, sure: 0) }
        onset[0] = 0
        let mean = onset.reduce(0, +) / Float(onset.count)
        let o = onset.map { max(0, $0 - mean) }
        let (rough, pulse) = Analyzer.beat(onset, fps: Float(fps))
        guard rough > 0 else { return Beat(bpm: 0, first: start, sure: 0) }
        // Slide a comb over the hits: try tempos near the rough one, and every phase.
        func comb(_ bpm: Double, _ phase: Double) -> Float {
            let step = 60 / bpm * fps
            var t = phase, sum: Float = 0, n: Float = 0
            while Int(t) + 1 < o.count { let i = Int(t), f = Float(t) - Float(i); sum += o[i] * (1 - f) + o[i + 1] * f; n += 1; t += step }
            return sum / max(1, n)
        }
        var best: (Float, Double, Double) = (-1, Double(rough), 0)
        for k in -80...80 {
            let bpm = Double(rough) * (1 + Double(k) * 0.0005)
            for p in stride(from: 0, to: 60 / bpm * fps, by: 2) { let s = comb(bpm, p); if s > best.0 { best = (s, bpm, p) } }
        }
        for k in -10...10 {
            let bpm = best.1 * (1 + Double(k) * 0.00005)
            for p in stride(from: max(0, best.2 - 3), through: best.2 + 3, by: 0.5) { let s = comb(bpm, p); if s > best.0 { best = (s, bpm, p) } }
        }
        // A hit shows up in the first frame whose window reaches it, about 3/4 of a window early.
        return Beat(bpm: best.1, first: start + best.2 / fps + 384 / Double(rate), sure: Double(pulse))
    }

    public func next(after t: Double) -> Double {
        let gap = 60 / bpm
        return first + max(0, ((t - first) / gap).rounded(.up)) * gap
    }

    /// Speed for `other` so its beats fall on ours, if that needs no more than 8% (half and double time count). Nil: just fade.
    public func speed(for other: Beat) -> Double? {
        guard sure > 0.35, other.sure > 0.35, other.bpm > 0 else { return nil }
        return [0.5, 1, 2].map { bpm * $0 / other.bpm }.filter { abs($0 - 1) <= 0.08 }.min { abs($0 - 1) < abs($1 - 1) }
    }
}
