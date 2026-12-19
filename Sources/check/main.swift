import Foundation
import SongMapCore

// Self-check: `swift run check`. Works in a throwaway folder; never touches the real library.
func expect(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { exit(1) } }

let tmp = FileManager.default.temporaryDirectory.appending(path: "songmap-check-\(UUID().uuidString)")
let music = tmp.appending(path: "Music")
try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

/// Mono 16-bit WAV from a formula.
func wav(_ name: String, seconds: Int, _ f: (Double) -> Double) throws {
    let rate = 44100, n = rate * seconds
    var d = Data("RIFF".utf8)
    func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    u32(36 + n * 2); d.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
    d.append(Data("data".utf8)); u32(n * 2)
    for i in 0..<n { withUnsafeBytes(of: Int16(max(-1, min(1, f(Double(i) / Double(rate)))) * 32000).littleEndian) { d.append(contentsOf: $0) } }
    try d.write(to: music.appending(path: name))
}
func chord(_ t: Double, _ midi: [Double]) -> Double { midi.reduce(0) { $0 + sin(2 * .pi * 440 * pow(2, ($1 - 69) / 12) * t) } * 0.1 }
try wav("soft.wav", seconds: 60) { chord($0, [57, 60, 64]) * 0.4 }                    // quiet A minor pad
try wav("loud.wav", seconds: 60) { t in                                              // 120 bpm noise hits over C major
    let beat = t.truncatingRemainder(dividingBy: 0.5)
    return chord(t, [60, 64, 67]) + exp(-beat * 30) * Double.random(in: -0.8...0.8)
}
try wav("note.wav", seconds: 5) { chord($0, [60]) }
try Data("not audio".utf8).write(to: music.appending(path: "broken.flac"))

let lib = Library(music: music, store: tmp.appending(path: "store"))
let songs = lib.load { _, _ in }
expect(songs.map(\.title).sorted() == ["loud", "soft"], "finds songs, skips short and broken files")
let loud = songs.first { $0.title == "loud" }!, soft = songs.first { $0.title == "soft" }!
expect(abs(loud.features.tempo - 120) < 4, "tempo of a 120 bpm beat (\(loud.features.tempo))")
expect(loud.features.major > 0 && soft.features.major < 0, "major and minor keys")
expect(Mood.raw(loud.features).energy > Mood.raw(soft.features).energy, "loud beat is more energetic than a soft pad")
nonisolated(unsafe) var redone = 0
expect(lib.load { _, n in redone = n }.count == 2 && redone == 0, "second load uses the cache")
expect(Mood.spread([5, 1, 3]) == [1, 0, 0.5], "spread keeps order and fills 0...1")

let a = try lib.savePlaylist("Night/Drive", songs), b = try lib.savePlaylist("Night/Drive", [soft])
expect(a.lastPathComponent == "Night-Drive.m3u" && b.lastPathComponent == "Night-Drive 2.m3u", "never overwrites a playlist")
let text = try String(contentsOf: a, encoding: .utf8)
expect(text.hasPrefix("#EXTM3U\n#EXTINF:60,loud\n../loud.wav\n"), "playlist format matches the existing ones")
try lib.save(corrections: [soft.path: [0.2, 0.9]])
expect(lib.corrections()[soft.path] == [0.2, 0.9], "corrections survive")

// The wall: every size and count must place every song once, inside the window, with no overlap and no hole.
for (w, h, n) in [(1440.0, 840.0, 987), (900, 560, 987), (2560, 1380, 987), (1440, 840, 29), (1440, 840, 1), (1100, 700, 300)] {
    let mood = (0..<n).map { _ in SIMD2<Float>(.random(in: 0...1), .random(in: 0...1)) }
    let wall = Wall(size: CGSize(width: w, height: h), mood: mood, playing: 0)
    let boxes = wall.tiles.dropFirst() + [wall.playing, wall.calm, wall.energetic]
    let inside = boxes.allSatisfy { $0.width > 0 && $0.minX > -0.01 && $0.minY > -0.01 && $0.maxX < w + 0.01 && $0.maxY < h + 0.01 }
    let list = Array(boxes)
    var clash = false
    for i in list.indices { for j in (i + 1)..<list.endIndex where list[i].insetBy(dx: 0.1, dy: 0.1).intersects(list[j].insetBy(dx: 0.1, dy: 0.1)) { clash = true } }
    let filled = list.reduce(0) { $0 + $1.width * $1.height } / (w * h)
    let t = wall.tiles.last!
    expect(inside && !clash && (n < 30 || filled > 0.97), "wall \(Int(w))x\(Int(h)) with \(n): \(Int(filled * 100))% filled, covers \(Int(t.width))x\(Int(t.height))")
}
let line: [SIMD2<Float>] = [[0, 0], [0.5, 0], [0.1, 0], [0.2, 0]]
expect(journey(from: 0, mood: line, heard: [2], count: 5) == [3, 1], "next songs are the nearest unheard ones")

let path: [SIMD2<Float>] = (0...20).map { [Float($0) / 20, 0.5] } + [[0.5, 1]]
let trip = route(from: 0, to: 20, mood: path)
expect(trip.last == 20 && trip == trip.sorted() && Set(trip).count == trip.count && trip.count >= 8, "travel goes steadily to the chosen song (\(trip.count) songs)")

expect(lib.songs(inPlaylist: "Night-Drive") == Set(songs.map(\.path)) && lib.playlists() == ["Night-Drive", "Night-Drive 2"], "reads playlists back")
// A tune that repeats every 4 s, under a slowly changing one-off intro: the loop must be whole repeats.
let notes = [57.0, 60, 64, 69, 62, 65, 67, 71]
try wav("riff.wav", seconds: 70) { t in
    let k = Int(t * 2) % 8, into = t.truncatingRemainder(dividingBy: 0.5)
    return chord(t, [notes[k], notes[k] + 7]) * 2 * exp(-into * 4) * (t < 12 ? 0.2 : 1)
}
let riff = music.appending(path: "riff.wav"), clip = try Clip.find(riff)!
let repeats = clip.length / 4
expect(abs(repeats - repeats.rounded()) * 4 < 0.004 && clip.start > 10, "loop is whole repeats: \(clip.start) s + \(clip.length) s")
let cut = tmp.appending(path: "cut.wav")
try clip.write(from: riff, to: cut)
let kept = try lib.keepClip(cut, of: loud), again = try lib.keepClip(cut, of: loud)
expect(kept.lastPathComponent == "loud - loop.wav" && again.lastPathComponent == "loud - loop 2.wav", "clips are saved without overwriting")
try lib.save(favourites: [soft.path])
expect(lib.favourites() == [soft.path], "favourites survive")
try Data("broken".utf8).write(to: tmp.appending(path: "store/favourites.json"))
let ignored = lib.favourites().isEmpty, left = try FileManager.default.contentsOfDirectory(atPath: tmp.appending(path: "store").path)
expect(ignored && left.contains { $0.hasPrefix("favourites-unreadable") }, "an unreadable file is put aside, not overwritten")

// A file that can neither be read nor put aside must survive the next save.
let storeDir = tmp.appending(path: "store")
try Data("broken".utf8).write(to: storeDir.appending(path: "favourites.json"))
try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: storeDir.path)
_ = lib.favourites()
try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storeDir.path)
expect((try? lib.save(favourites: [soft.path])) == nil && (try? Data(contentsOf: storeDir.appending(path: "favourites.json"))) == Data("broken".utf8), "never saves over favourites it could not read")
_ = lib.favourites()

// Two click tracks: the beat finder must be good enough to mix by.
for (name, bpm, lead) in [("a", 128.0, 0.31), ("b", 135.5, 0.1), ("c", 93.3, 0.47)] {
    let file = music.appending(path: "click \(name).wav")
    try wav("click \(name).wav", seconds: 50) { t in
        let into = (t - lead).truncatingRemainder(dividingBy: 60 / bpm)
        return t < lead ? 0 : exp(-into * 40) * sin(2 * .pi * 90 * into) * 0.9 + chord(t, [57, 64]) * 0.2
    }
    let b = try Beat.find(file, at: 20), off = abs(b.next(after: 30) - lead - ((30 - lead) / (60 / bpm)).rounded(.up) * 60 / bpm)
    expect(abs(b.bpm - bpm) < 0.1 && min(off, 60 / bpm - off) < 0.02, "beats of \(bpm) bpm: \(b.bpm), off by \(Int(min(off, 60 / bpm - off) * 1000)) ms")
}
let fast = Beat(bpm: 128, first: 0, sure: 1)
expect(fast.speed(for: Beat(bpm: 125, first: 0, sure: 1))! == 1.024 && fast.speed(for: Beat(bpm: 64, first: 0, sure: 1)) == 1 && fast.speed(for: Beat(bpm: 100, first: 0, sure: 1)) == nil, "only close tempos are matched")

expect(lyricLines("[ar:X]\n[00:12.50]two\n[00:01.00][00:20.00]one\n") == [LyricLine(time: 1, text: "one"), LyricLine(time: 12.5, text: "two"), LyricLine(time: 20, text: "one")], "reads timed lyrics")
expect(lyricLines("a\n\nb\n").map(\.text) == ["a", "", "b"], "reads plain lyrics")

let night = Calendar.current.date(bySettingHour: 2, minute: 0, second: 0, of: .now)!
let log = [Play(path: "x", at: night, heard: 200, skipped: false), Play(path: "x", at: night, heard: 200, skipped: false), Play(path: "y", at: night, heard: 5, skipped: true)]
let feel: [String: SIMD2<Float>] = ["x": [0.9, 0.9], "y": [0, 0]]
let mo = month(of: .now, plays: log, mood: feel)
expect(mo.songs == 1 && mo.seconds == 405 && mo.top.first?.times == 2 && mo.mood == [0.9, 0.9], "month adds up and leaves out skips")
expect(moodNow(hour: 2, plays: log, mood: feel).x > moodNow(hour: 2, plays: [], mood: feel).x && moodNow(hour: 14, plays: log, mood: feel) == moodNow(hour: 14, plays: [], mood: feel), "time-of-day mood learns, per hour")

// The bar shape: quiet first half, loud second half.
try wav("half.wav", seconds: 60) { chord($0, [57, 60, 64]) * ($0 < 30 ? 0.2 : 2) }
let shape = try waveform(music.appending(path: "half.wav")), few = bars(shape, from: 0, to: 1, count: 10)
expect(shape.count == 1000 && few.prefix(4).max()! < 0.1 && few.suffix(4).min()! > 0.7, "waveform shows quiet and loud parts")
expect(bars(shape, from: 0.6, to: 0.9, count: 5).allSatisfy { $0 > 0.7 } && bars([], from: 0, to: 1, count: 5).isEmpty, "part of a waveform")

// A file dropped into a subfolder is noticed; Apple Music's own files are not.
var seen: [(Bool, Bool)] = []
let watch = Watch(lib, quiet: 0.3) { seen.append(($0, $1)) }
RunLoop.main.run(until: .now + 1.5); seen = []
let sub = music.appending(path: "New folder/Music Library.musiclibrary")
try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
RunLoop.main.run(until: .now + 1.5); seen = []
try Data("x".utf8).write(to: sub.appending(path: "db.wav")); RunLoop.main.run(until: .now + 1.5)
expect(seen.isEmpty, "ignores Apple Music's database")
try FileManager.default.copyItem(at: music.appending(path: "soft.wav"), to: music.appending(path: "New folder/fresh.wav"))
RunLoop.main.run(until: .now + 2)
expect(seen.contains { $0.0 }, "notices a new song"); seen = []
let dotted = music.appending(path: "Vol.2"), outside = tmp.appending(path: "Vol.2")
try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
try FileManager.default.copyItem(at: music.appending(path: "soft.wav"), to: outside.appending(path: "more.wav"))
try FileManager.default.moveItem(at: outside, to: dotted); RunLoop.main.run(until: .now + 2)
expect(seen.contains { $0.0 }, "notices a folder with a dot in its name"); seen = []
// A slow download: told once, after the last piece.
let slow = music.appending(path: "slow.wav"); FileManager.default.createFile(atPath: slow.path, contents: nil)
let pen = try FileHandle(forWritingTo: slow)
for _ in 0..<15 { try pen.write(contentsOf: Data(count: 1000)); RunLoop.main.run(until: .now + 0.1) }
expect(seen.isEmpty, "waits while a file is still growing")
try pen.close(); RunLoop.main.run(until: .now + 2)
expect(seen.count == 1, "then tells once"); seen = []
_ = try lib.savePlaylist("Watched", [soft]); RunLoop.main.run(until: .now + 2)
expect(seen.contains { $0.1 }, "notices a new playlist")
_ = watch

if CommandLine.arguments.contains("lyrics") {
    let all = Library.shared.load(progress: { _, _ in }), with = all.map { Library.shared.lyrics($0) }.filter { !$0.isEmpty }
    print("lyrics: \(with.count) of \(all.count), timed \(with.filter { $0[0].time != nil }.count)")
    let t = Date(), h = Library.shared.checkHealth(all) { _, _ in }
    print("health: \(h.copies.count) songs stored twice, \(h.broken.count) broken, \(h.muffled.count) muffled, \(Int(Date().timeIntervalSince(t))) s", h.muffled.prefix(4).map { ($0.path.split(separator: "/").last!, Int($0.top)) }, h.broken.prefix(3))
}
if CommandLine.arguments.contains("clips") {
    for s in Library.shared.load(progress: { _, _ in }).shuffled().prefix(8) { let t = Date(); let c = try Clip.find(s.url); print(s.title.prefix(40), c.map { String(format: "%.1f + %.2f s", $0.start, $0.length) } ?? "none", "of \(Int(s.seconds)) s, took", String(format: "%.1f", Date().timeIntervalSince(t))) }
}
if CommandLine.arguments.contains("real") {
    let start = Date(), all = Library.shared.load { _, _ in }
    print("real library: \(all.count) songs, \(all.filter { $0.artist.isEmpty }.count) without artist, \(all.filter { !FileManager.default.fileExists(atPath: Library.shared.coverURL($0.path).path) }.count) without cover, \(Int(Date().timeIntervalSince(start))) s")
}
print("all good")
