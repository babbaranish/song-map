import AVFoundation
import Accelerate

/// What the audio itself says about a song. Raw numbers; Mood turns them into a place on the map.
public struct Features: Codable, Sendable {
    public var loudness: Float    // mean level, dB
    public var dynamics: Float    // spread of level over time, dB
    public var flux: Float        // how much the spectrum jumps between frames
    public var onsetRate: Float   // hits per second
    public var tempo: Float       // beats per minute
    public var pulse: Float       // how regular the beat is, 0...1
    public var centroid: Float    // brightness, log2 Hz
    public var highs: Float       // share of energy above 3 kHz
    public var lows: Float        // share of energy below 150 Hz
    public var major: Float       // best major key fit minus best minor key fit

    public var vector: [Float] { [loudness, dynamics, flux, onsetRate, tempo, pulse, centroid, highs, lows, major] }
    public static let names = ["loudness", "dynamics", "flux", "onsetRate", "tempo", "pulse", "centroid", "highs", "lows", "major"]
}

public enum Analyzer {
    /// Up to 90 s from a fifth of the way in: past the intro, long enough for key and tempo.
    static let seconds = 90.0

    public static func analyze(_ url: URL) throws -> Features {
        let (samples, rate) = try mono(url)
        guard samples.count > Int(rate) * 5 else { throw CocoaError(.fileReadCorruptFile) }
        return features(samples, rate: rate)
    }

    static func mono(_ url: URL, whole: Bool = false, from: Double? = nil, seconds: Double = Analyzer.seconds) throws -> ([Float], Float) {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let want = whole ? min(file.length, AVAudioFramePosition(900 * rate)) : min(file.length, AVAudioFramePosition(seconds * rate))
        file.framePosition = whole ? 0 : min(AVAudioFramePosition(Double(file.length) * 0.2), file.length - want)
        if let from { file.framePosition = max(0, min(AVAudioFramePosition(from * rate), file.length - want)) }
        guard want > 0, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(want)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: buf, frameCount: AVAudioFrameCount(want))
        let n = Int(buf.frameLength), channels = Int(file.processingFormat.channelCount)
        guard n > 0, let data = buf.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        var mix = [Float](repeating: 0, count: n)
        for c in 0..<channels { vDSP_vadd(mix, 1, data[c], 1, &mix, 1, vDSP_Length(n)) }
        var scale = 1 / Float(channels)
        vDSP_vsmul(mix, 1, &scale, &mix, 1, vDSP_Length(n))
        // Down to about 22 to 24 kHz; the averaging filter is enough, nothing here needs clean highs.
        let k = max(1, Int((rate / 22050).rounded()))
        guard k > 1 else { return (mix, Float(rate)) }
        let m = (n - k) / k
        guard m > 0 else { throw CocoaError(.fileReadCorruptFile) }
        var out = [Float](repeating: 0, count: m)
        vDSP_desamp(mix, vDSP_Stride(k), [Float](repeating: 1 / Float(k), count: k), &out, vDSP_Length(m), vDSP_Length(k))
        return (out, Float(rate) / Float(k))
    }

    static func features(_ x: [Float], rate: Float) -> Features {
        let hop = 512
        let spec = Spectrogram(size: 2048)
        let bins = 1024, hz = rate / 2048
        var prev = [Float](repeating: 0, count: bins), onset: [Float] = [], level: [Float] = []
        var sumC: Float = 0, sumHi: Float = 0, sumLo: Float = 0, used: Float = 0
        let freqs = (0..<bins).map { Float($0) * hz }
        let hiBin = min(bins - 1, Int(3000 / hz)), loBin = max(1, Int(150 / hz))
        spec.each(x, hop: hop) { mag in
            var power = [Float](repeating: 0, count: bins), total: Float = 0, hi: Float = 0, lo: Float = 0, weighted: Float = 0
            vDSP_vsq(mag, 1, &power, 1, vDSP_Length(bins))
            vDSP_sve(power, 1, &total, vDSP_Length(bins))
            level.append(10 * log10(total + 1e-9))
            var logMag = mag
            for i in 0..<bins { logMag[i] = log1p(100 * mag[i]) }
            var rise: Float = 0
            for i in 1..<bins { rise += max(0, logMag[i] - prev[i]) }
            onset.append(rise / Float(bins))
            prev = logMag
            guard total > 1e-6 else { return }
            power.withUnsafeBufferPointer { p in
                vDSP_sve(p.baseAddress! + hiBin, 1, &hi, vDSP_Length(bins - hiBin))
                vDSP_sve(p.baseAddress!, 1, &lo, vDSP_Length(loBin))
            }
            var magSum: Float = 0
            vDSP_sve(mag, 1, &magSum, vDSP_Length(bins))
            vDSP_dotpr(mag, 1, freqs, 1, &weighted, vDSP_Length(bins))
            sumC += weighted / max(magSum, 1e-9); sumHi += hi / total; sumLo += lo / total; used += 1
        }
        if !onset.isEmpty { onset[0] = 0 }
        used = max(used, 1)
        let fps = rate / Float(hop)
        let sorted = level.sorted()
        let (tempo, pulse) = beat(onset, fps: fps)
        return Features(
            loudness: level.reduce(0, +) / Float(max(level.count, 1)),
            dynamics: sorted.isEmpty ? 0 : sorted[sorted.count * 9 / 10] - sorted[sorted.count / 10],
            flux: onset.reduce(0, +) / Float(max(onset.count, 1)),
            onsetRate: Float(peaks(onset)) / (Float(onset.count) / fps),
            tempo: tempo, pulse: pulse,
            centroid: log2(max(sumC / used, 1)), highs: sumHi / used, lows: sumLo / used,
            major: majorness(x, rate: rate))
    }

    static func peaks(_ o: [Float]) -> Int {
        let w = 10
        guard o.count > 2 * w else { return 0 }
        var n = 0
        for i in w..<(o.count - w) {
            let around = o[(i - w)...(i + w)]
            if o[i] == around.max()!, o[i] > 1.5 * around.reduce(0, +) / Float(around.count) { n += 1 }
        }
        return n
    }

    /// Autocorrelation of the onset curve, leaning gently towards 120 bpm to settle half/double time.
    static func beat(_ onset: [Float], fps: Float) -> (Float, Float) {
        let mean = onset.reduce(0, +) / Float(max(onset.count, 1))
        let o = onset.map { $0 - mean }
        let zero = o.reduce(0) { $0 + $1 * $1 }
        guard zero > 0 else { return (0, 0) }
        var best: (score: Float, bpm: Float, r: Float) = (-.infinity, 0, 0)
        for lag in Int(fps * 60 / 200)...Int(fps * 60 / 55) where lag < o.count {
            var r: Float = 0
            o.withUnsafeBufferPointer { vDSP_dotpr($0.baseAddress!, 1, $0.baseAddress! + lag, 1, &r, vDSP_Length(o.count - lag)) }
            r /= zero
            let bpm = 60 * fps / Float(lag), lean = exp(-0.5 * pow(log2(bpm / 120) / 0.9, 2))
            if r * lean > best.score { best = (r * lean, bpm, r) }
        }
        return (best.bpm, max(0, min(1, best.r)))
    }

    /// Krumhansl key profiles against the song's pitch-class content.
    static func majorness(_ x: [Float], rate: Float) -> Float {
        let maj: [Float] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let min: [Float] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        var chroma = [Float](repeating: 0, count: 12)
        let hz = rate / 8192
        let pitch: [(bin: Int, pc: Int)] = (Int(110 / hz)...Int(2000 / hz)).map { b in
            let midi = 69 + 12 * log2(Float(b) * hz / 440)
            return (b, ((Int(midi.rounded()) % 12) + 12) % 12)
        }
        Spectrogram(size: 8192).each(x, hop: 4096) { mag in
            var frame = [Float](repeating: 0, count: 12)
            // Only local peaks: drums and noise are broad, notes are narrow.
            for (b, pc) in pitch where mag[b] > mag[b - 1] && mag[b] > mag[b + 1] { frame[pc] += mag[b] }
            let top = frame.max()!
            if top > 0 { for i in 0..<12 { chroma[i] += frame[i] / top } }
        }
        func fit(_ p: [Float]) -> Float { (0..<12).map { k in correlation(chroma, (0..<12).map { p[($0 - k + 12) % 12] }) }.max()! }
        return fit(maj) - fit(min)
    }

    static func correlation(_ a: [Float], _ b: [Float]) -> Float {
        let ma = a.reduce(0, +) / Float(a.count), mb = b.reduce(0, +) / Float(b.count)
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for (x, y) in zip(a, b) { ab += (x - ma) * (y - mb); aa += (x - ma) * (x - ma); bb += (y - mb) * (y - mb) }
        return aa * bb > 0 ? ab / sqrt(aa * bb) : 0
    }
}

/// Magnitude spectra of overlapping windows.
final class Spectrogram {
    let size: Int, fft: vDSP.FFT<DSPSplitComplex>, window: [Float]
    init(size: Int) {
        self.size = size
        fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(size))), radix: .radix2, ofType: DSPSplitComplex.self)!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    }
    func each(_ x: [Float], hop: Int, _ body: ([Float]) -> Void) {
        let half = size / 2
        var re = [Float](repeating: 0, count: half), im = re, mag = re, frame = [Float](repeating: 0, count: size)
        var start = 0
        while start + size <= x.count {
            x.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + start, 1, window, 1, &frame, 1, vDSP_Length(size)) }
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    frame.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half)) }
                    fft.forward(input: split, output: &split)
                    split.imagp[0] = 0
                    vDSP_zvabs(&split, 1, &mag, 1, vDSP_Length(half))
                }
            }
            var scale = 1 / Float(size)
            vDSP_vsmul(mag, 1, &scale, &mag, 1, vDSP_Length(half))
            body(mag)
            start += hop
        }
    }
}
