import Foundation

/// One listen. Kept only on this Mac.
public struct Play: Codable, Equatable, Sendable {
    public var path: String, at: Date, heard: Double, skipped: Bool
    public init(path: String, at: Date, heard: Double, skipped: Bool) { self.path = path; self.at = at; self.heard = heard; self.skipped = skipped }
}

public struct Month: Equatable, Sendable {
    public var seconds = 0.0, songs = 0
    public var top: [(path: String, times: Int)] = []
    public var mood: SIMD2<Float>?
    public init() {}
    public static func == (a: Month, b: Month) -> Bool { a.seconds == b.seconds && a.songs == b.songs && a.mood == b.mood && a.top.map(\.path) == b.top.map(\.path) }
}

public func month(of date: Date, plays: [Play], mood: [String: SIMD2<Float>]) -> Month {
    let cal = Calendar.current, mine = plays.filter { cal.isDate($0.at, equalTo: date, toGranularity: .month) }
    var m = Month()
    m.seconds = mine.reduce(0) { $0 + $1.heard }
    let liked = mine.filter { !$0.skipped }
    m.songs = Set(liked.map(\.path)).count
    m.top = Dictionary(grouping: liked, by: \.path).map { ($0.key, $0.value.count) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(8).map { (path: $0.0, times: $0.1) }
    let felt = liked.compactMap { mood[$0.path] }
    if !felt.isEmpty { m.mood = felt.reduce(.zero, +) / Float(felt.count) }
    return m
}

/// The mood for this hour: a sensible guess, pulled towards what was really enjoyed around this time and away from what was skipped.
public func moodNow(hour: Int, plays: [Play], mood: [String: SIMD2<Float>]) -> SIMD2<Float> {
    let guess: SIMD2<Float>
    switch hour {
    case 0..<5: guess = [0.12, 0.3]
    case 5..<9: guess = [0.45, 0.7]
    case 9..<13: guess = [0.6, 0.65]
    case 13..<17: guess = [0.5, 0.55]
    case 17..<21: guess = [0.72, 0.8]
    default: guess = [0.3, 0.45]
    }
    var sum = guess * 6, weight: Float = 6          // the guess counts as six listens
    for p in plays.suffix(2000) {
        guard let m = mood[p.path] else { continue }
        let apart = abs(Calendar.current.component(.hour, from: p.at) - hour)
        guard min(apart, 24 - apart) <= 1 else { continue }
        if p.skipped { sum += (guess * 2 - m) * 0.3; weight += 0.3 } else { sum += m; weight += 1 }
    }
    return (sum / weight).clamped(lowerBound: .zero, upperBound: .one)
}

public struct LyricLine: Equatable, Sendable {
    public var time: Double?, text: String
    public init(time: Double?, text: String) { self.time = time; self.text = text }
}

/// Plain lyrics, or LRC with [mm:ss.xx] times.
public func lyricLines(_ raw: String) -> [LyricLine] {
    let stamp = #/\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\]/#
    var out: [LyricLine] = []
    for line in raw.split(separator: "\n", omittingEmptySubsequences: false).prefix(2000) {
        let text = line.replacing(stamp, with: "").trimmingCharacters(in: .whitespaces)
        let times = line.matches(of: stamp).compactMap { m in Double(m.1).flatMap { a in Double(m.2).map { a * 60 + $0 } } }
        if times.isEmpty {
            if text.range(of: #"^\[[a-zA-Z#]+:.*\]$"#, options: .regularExpression) == nil { out.append(LyricLine(time: nil, text: text)) }   // skip [ar:...] headers
        } else { out += times.map { LyricLine(time: $0, text: text) } }
    }
    if out.contains(where: { $0.time != nil }) { out = out.filter { $0.time != nil }.sorted { $0.time! < $1.time! } }
    while out.last?.text.isEmpty == true { out.removeLast() }
    return out
}
