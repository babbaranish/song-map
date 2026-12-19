import Accelerate
import AVFoundation

/// A stretch of a song whose end runs back into its start without a bump: what a looping reel needs.
public struct Clip: Equatable, Sendable {
    public var start: Double, length: Double        // seconds
    public var end: Double { start + length }

    /// Finds the best loop of 15 to 22 s. Nil when the song is too short.
    public static func find(_ url: URL) throws -> Clip? {
        let (x, rate) = try Analyzer.mono(url, whole: true)
        let hop = 512, fps = Double(rate) / Double(hop)
        // 24 log-spaced bands per frame, scaled so a dot product of two frames says how alike they sound.
        let edges = (0...24).map { Int(40 * pow(7000.0 / 40, Double($0) / 24) / Double(rate) * 2048) }
        var bands = [[Float]](repeating: [], count: 24), level: [Float] = [], onset: [Float] = [], last = [Float](repeating: 0, count: 24)
        Spectrogram(size: 2048).each(x, hop: hop) { mag in
            var v = (0..<24).map { b -> Float in log1p(200 * mag[edges[b]...max(edges[b], edges[b + 1] - 1)].max()!) }
            level.append(v.reduce(0, +) / 24)
            onset.append(zip(v, last).reduce(0) { $0 + max(0, $1.0 - $1.1) }); last = v
            let mean = v.reduce(0, +) / 24
            v = v.map { $0 - mean }
            let size = sqrt(v.reduce(0) { $0 + $1 * $1 }) + 1e-6
            for b in 0..<24 { bands[b].append(v[b] / size) }
        }
        let n = level.count, w = Int(1.5 * fps)             // compare 1.5 s either side of the seam
        let shortest = Int(15 * fps), longest = Int(22 * fps)
        guard n > longest + 4 * w else { return nil }
        let usual = level.reduce(0, +) / Float(n), topOnset = max(onset.sorted()[n * 99 / 100], 1e-6)
        var sums: [Float] = [0]
        for l in level { sums.append(sums.last! + l) }

        var best: (score: Float, start: Int, lag: Int) = (-.infinity, 0, 0)
        var alike = [Float](repeating: 0, count: n)
        for lag in shortest...longest {
            let m = n - lag
            vDSP_vclr(&alike, 1, vDSP_Length(n))
            for b in bands { b.withUnsafeBufferPointer { vDSP_vma($0.baseAddress!, 1, $0.baseAddress! + lag, 1, alike, 1, &alike, 1, vDSP_Length(m)) } }
            var seam = alike[0..<(2 * w)].reduce(0, +)
            for t in w..<(m - w) {
                if t > w { seam += alike[t + w - 1] - alike[t - w - 1] }
                let loud = (sums[t + lag] - sums[t]) / Float(lag) / max(usual, 1e-6) - 1
                // Alike at the seam first; then the fuller part of the song, starting on a hit.
                let score = seam / Float(2 * w) + 0.35 * min(0.4, loud) + 0.08 * min(1, onset[t] / topOnset)
                if score > best.score { best = (score, t, lag) }
            }
        }
        // Frames are 23 ms apart: line the two ends up to the sample.
        let a = best.start * hop, reach = 2 * hop, span = Int(rate / 4)
        var fit: (Float, Int) = (-.infinity, 0)
        x.withUnsafeBufferPointer { p in
            for d in -reach...reach where a - span >= 0 && a + best.lag * hop + d + span < x.count && a + best.lag * hop + d - span >= 0 {
                var r: Float = 0, e: Float = 0
                vDSP_dotpr(p.baseAddress! + a - span, 1, p.baseAddress! + a + best.lag * hop + d - span, 1, &r, vDSP_Length(2 * span))
                vDSP_svesq(p.baseAddress! + a + best.lag * hop + d - span, 1, &e, vDSP_Length(2 * span))
                let score = r / sqrt(e + 1e-6)
                if score > fit.0 { fit = (score, d) }
            }
        }
        return Clip(start: Double(a) / Double(rate), length: Double(best.lag * hop + fit.1) / Double(rate))
    }

    /// Writes just this stretch as WAV: exact to the sample, so it loops where MP3 or AAC would leave a gap.
    public func write(from source: URL, to target: URL) throws {
        let file = try AVAudioFile(forReading: source), format = file.processingFormat
        let first = AVAudioFramePosition(start * format.sampleRate), count = AVAudioFrameCount(length * format.sampleRate)
        guard first + Int64(count) <= file.length, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { throw CocoaError(.fileReadCorruptFile) }
        file.framePosition = first
        try file.read(into: buf, frameCount: count)
        let out = try AVAudioFile(forWriting: target, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ])
        try out.write(from: buf)
    }
}
