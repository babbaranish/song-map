import Accelerate
import AVFoundation

/// What looks wrong in the library. Only ever reports.
public struct Health: Sendable {
    public var copies: [[String]] = []          // each group is one song stored more than once
    public var broken: [String] = []
    public var muffled: [(path: String, top: Double)] = []      // nothing above `top` Hz although the file could hold it
}

extension Library {
    public func checkHealth(_ songs: [Song], progress: @escaping @Sendable (Int, Int) -> Void) -> Health {
        var h = Health()
        h.copies = Dictionary(grouping: hiddenCopies, by: \.value).map { [$0.key] + $0.value.map(\.key).sorted() }.sorted { $0[0] < $1[0] }
        h.broken = skippedFiles.filter { (try? AVAudioFile(forReading: URL(fileURLWithPath: $0))) == nil }.sorted()
        let lock = NSLock()
        var done = 0, found: [(path: String, top: Double)] = []
        DispatchQueue.concurrentPerform(iterations: songs.count) { i in
            let top = autoreleasepool { try? Self.ceiling(songs[i].url) }
            lock.withLock {
                if let top, top < 14_500 { found.append((songs[i].path, top)) }
                done += 1
                if done % 10 == 0 || done == songs.count { progress(done, songs.count) }
            }
        }
        h.muffled = found.sorted { $0.top < $1.top }
        return h
    }

    /// Highest pitch with real sound in it, over 12 s from the middle. Cheap lossy sources stop dead well under 16 kHz.
    static func ceiling(_ url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url), rate = file.processingFormat.sampleRate
        let want = min(file.length, AVAudioFramePosition(12 * rate))
        file.framePosition = (file.length - want) / 2
        guard want > 4096, let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(want)) else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: buf, frameCount: AVAudioFrameCount(want))
        guard let data = buf.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        var sum = [Float](repeating: 0, count: 1024)
        Spectrogram(size: 2048).each(Array(UnsafeBufferPointer(start: data[0], count: Int(buf.frameLength))), hop: 2048) { vDSP_vadd(sum, 1, $0, 1, &sum, 1, 1024) }
        let floor = sum.max()! * 0.00003           // 90 dB under the loudest
        let top = sum.lastIndex { $0 > floor } ?? 0
        return Double(top) * rate / 2048
    }
}
