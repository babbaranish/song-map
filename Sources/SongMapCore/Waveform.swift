import Accelerate
import AVFoundation
import Foundation

/// How loud the song is along its length, in `steps` equal parts, 0...1. Reads it in small pieces: a whole song decoded is over 100 MB.
public func waveform(_ url: URL, steps: Int = 1000) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let length = Int(file.length)
    guard length > steps, let piece = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65536) else { return [] }
    var sum = [Float](repeating: 0, count: steps), frames = sum, at = 0
    while at < length {
        try Task.checkCancellation()
        try file.read(into: piece)
        let n = Int(piece.frameLength)
        guard n > 0, let channels = piece.floatChannelData else { break }
        var k = 0
        while k < n {
            let step = min(steps - 1, (at + k) * steps / length)
            let end = step == steps - 1 ? n : min(n, max(k + 1, ((step + 1) * length + steps - 1) / steps - at))
            for c in 0..<Int(piece.format.channelCount) {
                var power: Float = 0
                vDSP_svesq(channels[c] + k, 1, &power, vDSP_Length(end - k))
                sum[step] += power
            }
            frames[step] += Float(end - k)
            k = end
        }
        at += n
    }
    // Power, against the loud parts rather than the single loudest moment: drops and quiet bits really differ.
    let power = zip(sum, frames).map { $1 > 0 ? $0 / $1 : 0 }
    let loud = max(power.sorted()[steps * 98 / 100], 1e-12)
    return power.map { min(1, $0 / loud) }
}

/// The part between two fractions of the song, redrawn as `count` bars.
public func bars(_ wave: [Float], from: Double, to: Double, count: Int) -> [Float] {
    guard !wave.isEmpty, count > 0, to > from else { return [] }
    return (0..<count).map { k in
        let a = from + (to - from) * Double(k) / Double(count), b = from + (to - from) * Double(k + 1) / Double(count)
        let i = min(wave.count - 1, max(0, Int(a * Double(wave.count)))), j = min(wave.count, max(i + 1, Int(b * Double(wave.count))))
        return wave[i..<j].reduce(0, +) / Float(j - i)
    }
}
