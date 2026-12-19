import AVFoundation
import AppKit

public struct Song: Codable, Identifiable, Sendable {
    public var path: String
    public var modified: Double
    public var title: String
    public var artist: String
    public var folder: String
    public var seconds: Double
    public var features: Features
    public var color: [Float]        // main cover colour, 0...1 rgb
    public var accent: [Float]
    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }
}

/// The analysed library, cached as one JSON file. Music files are only ever read.
public final class Library: @unchecked Sendable {
    public static let usualMusic = canonical(FileManager.default.homeDirectoryForCurrentUser.appending(path: "Music"))
    public static let shared = Library(
        music: UserDefaults.standard.string(forKey: "music").map { URL(fileURLWithPath: $0) } ?? usualMusic,
        store: URL.applicationSupportDirectory.appending(path: "SongMap"))

    public private(set) var music: URL
    let store: URL
    /// Canonical, because the file enumerator reports canonical paths and playlists need relative ones.
    private static func canonical(_ url: URL) -> URL {
        (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath).map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: url.path)
    }
    /// Another folder from now on. Not while a scan is running.
    public func use(music url: URL) { music = Self.canonical(url) }

    public init(music: URL, store: URL) {
        self.music = Self.canonical(music)
        self.store = store
        try? FileManager.default.createDirectory(at: store.appending(path: "covers"), withIntermediateDirectories: true)
    }

    static let kinds: Set<String> = ["flac", "wav", "mp3", "m4a", "aac", "aiff", "aif"]
    static let shortest = 45.0       // voice notes and samples are not songs

    public func files() -> [URL] {
        var skip: Set<String> = ["Playlists", "Reel Clips"]            // playlists, our clips
        if music == Self.usualMusic { skip.insert("Music") }            // Apple Music's own database
        guard let e = FileManager.default.enumerator(at: music, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let u as URL in e {
            if e.level == 1, skip.contains(u.lastPathComponent) { e.skipDescendants(); continue }
            if Self.kinds.contains(u.pathExtension.lowercased()) { out.append(u) }
        }
        return out
    }

    // Skipped files are remembered by path and date so a bad file is not retried on every launch.
    struct Cache: Codable { var version = 1; var songs: [Song] = []; var skipped: [String: Double] = [:] }
    var cacheURL: URL { store.appending(path: "songs.json") }

    /// Returns every song, analysing only new or changed files. `progress` gets (done, total).
    public func load(progress: @escaping @Sendable (Int, Int) -> Void) -> [Song] {
        var cache = (try? JSONDecoder().decode(Cache.self, from: Data(contentsOf: cacheURL))) ?? Cache()
        let known = Dictionary(cache.songs.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var keep: [Song] = [], todo: [(URL, Double)] = [], skipped: [String: Double] = [:]
        for u in files() {
            let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
            if let s = known[u.path], s.modified == date { keep.append(s) }
            else if cache.skipped[u.path] == date { skipped[u.path] = date }
            else { todo.append((u, date)) }
        }
        let lock = NSLock()
        var done = 0
        if !todo.isEmpty {
            progress(0, todo.count)
            DispatchQueue.concurrentPerform(iterations: todo.count) { i in
                let song = autoreleasepool { try? self.read(todo[i].0, modified: todo[i].1) }
                lock.withLock {
                    if let song { keep.append(song) } else { skipped[todo[i].0.path] = todo[i].1 }
                    done += 1
                    progress(done, todo.count)
                }
            }
        }
        // Songs of another music folder stay known, so switching back is quick and a disk that is unplugged loses nothing.
        let away = known.values.filter { !$0.path.hasPrefix(music.path + "/") || !FileManager.default.fileExists(atPath: music.path) }
        cache.songs = keep + away; cache.skipped = skipped
        sharedLock.withLock { _skipped = Array(skipped.keys) }
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: cacheURL, options: .atomic) }
        return unique(keep.sorted { $0.path < $1.path })
    }

    /// The same track often sits in several folders; show it once.
    func unique(_ songs: [Song]) -> [Song] {
        var seen: [String: String] = [:]
        var twins: [String: String] = [:]
        defer { sharedLock.withLock { _twins = twins } }
        return songs.filter { s in
            let key = "\(s.title.lowercased())|\(s.artist.lowercased())|\(Int(s.seconds / 3))"
            if let first = seen[key] { twins[s.path] = first; return false }
            seen[key] = s.path
            return true
        }
    }
    /// Hidden copy -> the copy on the wall, so playlists that name the hidden one still work.
    // Written by a scan in the background, read by the screen.
    private let sharedLock = NSLock()
    private var _twins: [String: String] = [:]
    private var _skipped: [String] = []
    public var hiddenCopies: [String: String] { sharedLock.withLock { _twins } }
    var skippedFiles: [String] { sharedLock.withLock { _skipped } }

    func read(_ url: URL, modified: Double) throws -> Song {
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        guard seconds >= Self.shortest else { throw CocoaError(.fileReadUnsupportedScheme) }
        let tags = Tags.read(url)
        let image = tags.cover.flatMap { Self.thumbnail($0) }
        if let image, let jpg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
            try? jpg.write(to: coverURL(url.path), options: .atomic)
        }
        let (color, accent) = image.map(Self.palette) ?? ([0.95, 0.75, 0.3], [0.15, 0.13, 0.2])
        let parent = url.deletingLastPathComponent()
        let folder = [music.path, music.appending(path: "spotDL").path].contains(parent.path) ? "Singles" : parent.lastPathComponent
        return Song(path: url.path, modified: modified,
                    title: tags.title ?? url.deletingPathExtension().lastPathComponent, artist: tags.artist ?? "",
                    folder: folder, seconds: seconds, features: try Analyzer.analyze(url), color: color, accent: accent)
    }

    public func coverURL(_ path: String) -> URL {
        var h: UInt64 = 0xcbf29ce484222325          // FNV-1a: stable between launches, unlike hashValue
        for b in path.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return store.appending(path: "covers/\(String(h, radix: 16)).jpg")
    }

    /// Full-size cover for the playing song, straight from the file; the cached one is only 360 px.
    public func artwork(_ song: Song) -> CGImage? {
        Tags.read(song.url).cover.flatMap { Self.thumbnail($0, 1000) } ?? Self.thumbnail((try? Data(contentsOf: coverURL(song.path))) ?? Data())
    }

    public static func thumbnail(_ data: Data, _ side: Int = 360) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Most vivid colour on the cover, and the one furthest from it.
    static func palette(_ image: CGImage) -> ([Float], [Float]) {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return ([0.9, 0.7, 0.3], [0.1, 0.1, 0.2]) }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let colors = stride(from: 0, to: px.count, by: 4).map { i in (0..<3).map { Float(px[i + $0]) / 255 } }
        func vivid(_ c: [Float]) -> Float { let hi = c.max()!, lo = c.min()!; return (hi - lo) + 0.25 * hi }
        let main = colors.max { vivid($0) < vivid($1) }!
        func far(_ c: [Float]) -> Float { zip(c, main).reduce(0) { $0 + abs($1.0 - $1.1) } }
        return (main, colors.max { far($0) < far($1) }!)
    }

    // MARK: corrections

    /// Songs the owner dragged: path -> [energy, happy]. Kept apart from the cache so a rescan never loses them.
    public func corrections() -> [String: [Float]] {
        own("moved") ?? [:]
    }
    public func save(corrections: [String: [Float]]) throws {
        try save(corrections, "moved")
    }

    public func plays() -> [Play] {
        (try? JSONDecoder().decode([Play].self, from: Data(contentsOf: store.appending(path: "plays.json")))) ?? []
    }
    public func save(plays: [Play]) throws {
        try JSONEncoder().encode(plays).write(to: store.appending(path: "plays.json"), options: .atomic)
    }

    /// Lyrics stored in the file, or in an .lrc next to it.
    public func lyrics(_ song: Song) -> [LyricLine] {
        let lrc = try? String(contentsOf: song.url.deletingPathExtension().appendingPathExtension("lrc"), encoding: .utf8)
        return (lrc ?? Tags.read(song.url).lyrics).map(lyricLines) ?? []
    }

    public func favourites() -> Set<String> {
        own("favourites") ?? []
    }

    /// What the owner made by hand. A file that cannot be read is put aside, never written over.
    private func own<T: Decodable>(_ name: String) -> T? {
        let url = store.appending(path: name + ".json")
        locked.remove(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        do { try FileManager.default.moveItem(at: url, to: store.appending(path: "\(name)-unreadable-\(UUID().uuidString.prefix(8)).json")) }
        catch { locked.insert(name) }
        return nil
    }
    private var locked: Set<String> = []            // could not be read or put aside: saving would destroy it
    private func save<T: Encodable>(_ value: T, _ name: String) throws {
        guard !locked.contains(name) else { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(value).write(to: store.appending(path: name + ".json"), options: .atomic)
    }
    public func save(favourites: Set<String>) throws {
        try save(favourites, "favourites")
    }

    // MARK: reel clips

    /// Copies a finished clip into Music/Reel Clips under a free name.
    public func keepClip(_ temp: URL, of song: Song) throws -> URL {
        let folder = music.appending(path: "Reel Clips")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Self.fileName("\(song.title) - loop")
        for n in 1...999 {
            let url = folder.appending(path: n == 1 ? "\(name).wav" : "\(name) \(n).wav")
            do { try FileManager.default.copyItem(at: temp, to: url); return url }      // refuses to replace a file
            catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    static func fileName(_ name: String) -> String {
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r")).joined(separator: "-").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return clean.isEmpty ? "Song Map" : String(clean.prefix(100))
    }

    // MARK: playlists

    public func playlists() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: music.appending(path: "Playlists").path)) ?? [])
            .filter { $0.hasSuffix(".m3u") && !$0.hasPrefix(".") }.map { String($0.dropLast(4)) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Paths of a playlist's songs as they appear on the wall.
    public func songs(inPlaylist name: String) -> Set<String> {
        let folder = music.appending(path: "Playlists")
        guard let data = try? Data(contentsOf: folder.appending(path: name + ".m3u")) else { return [] }
        let twins = hiddenCopies
        return Set(String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.map {
            // By hand: standardizedFileURL also rewrites /private, and then nothing matches.
            var parts: [Substring] = []
            for p in ($0.hasPrefix("/") ? String($0) : folder.path + "/" + $0).split(separator: "/") { if p == ".." { _ = parts.popLast() } else if p != "." { parts.append(p) } }
            let path = "/" + parts.joined(separator: "/")
            return twins[path] ?? path
        })
    }

    /// Writes a new .m3u in the same form as the existing ones. Never replaces a playlist: picks "Name 2" instead.
    public func savePlaylist(_ name: String, _ songs: [Song]) throws -> URL {
        let folder = music.appending(path: "Playlists")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clean = Self.fileName(name)
        var text = "#EXTM3U\n"
        for s in songs {
            let path = s.path.hasPrefix(music.path + "/") ? "../" + s.path.dropFirst(music.path.count + 1) : s.path
            let label = (s.artist.isEmpty ? s.title : "\(s.artist) - \(s.title)").replacingOccurrences(of: "\n", with: " ")
            text += "#EXTINF:\(Int(s.seconds)),\(label)\n\(path)\n"
        }
        for n in 1...999 {
            let url = folder.appending(path: n == 1 ? "\(clean).m3u" : "\(clean) \(n).m3u")
            do { try Data(text.utf8).write(to: url, options: .withoutOverwriting); return url }
            catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

/// Title, artist and cover. FLAC is parsed here (AVFoundation skips its artwork); the rest goes through AVFoundation.
struct Tags {
    var title: String?, artist: String?, cover: Data?, lyrics: String?

    static func read(_ url: URL) -> Tags {
        url.pathExtension.lowercased() == "flac" ? flac(url) : common(url)
    }

    static func flac(_ url: URL) -> Tags {
        var t = Tags()
        guard let f = try? FileHandle(forReadingFrom: url) else { return t }
        defer { try? f.close() }
        guard (try? f.read(upToCount: 4)) == Data("fLaC".utf8) else { return t }
        while let head = try? f.read(upToCount: 4), head.count == 4 {
            let size = Int(head[1]) << 16 | Int(head[2]) << 8 | Int(head[3]), kind = head[0] & 0x7f
            if kind == 4 || kind == 6 {
                guard let body = try? f.read(upToCount: size), body.count == size else { break }
                var r = Reader(body)
                if kind == 4 {
                    _ = r.take(r.little())
                    for _ in 0..<min(r.little(), 2000) {
                        guard let line = r.take(r.little()) else { break }
                        let pair = String(decoding: line, as: UTF8.self).split(separator: "=", maxSplits: 1).map(String.init)
                        guard pair.count == 2, !pair[1].isEmpty else { continue }
                        if pair[0].uppercased() == "TITLE", t.title == nil { t.title = pair[1] }
                        if ["LYRICS", "UNSYNCEDLYRICS", "SYNCEDLYRICS"].contains(pair[0].uppercased()), t.lyrics == nil { t.lyrics = pair[1] }
                        if pair[0].uppercased() == "ARTIST" { t.artist = t.artist.map { "\($0), \(pair[1])" } ?? pair[1] }
                    }
                } else if t.cover == nil {
                    _ = r.big(); _ = r.take(r.big()); _ = r.take(r.big()); _ = r.take(16)
                    t.cover = r.take(r.big())
                }
            } else { try? f.seek(toOffset: f.offsetInFile + UInt64(size)) }
            if head[0] & 0x80 != 0 { break }
        }
        return t
    }

    static func common(_ url: URL) -> Tags {
        final class Box: @unchecked Sendable { var t = Tags() }
        let box = Box(), wait = DispatchSemaphore(value: 0)
        Task.detached {
            for item in (try? await AVURLAsset(url: url).load(.commonMetadata)) ?? [] {
                switch item.commonKey {
                case .commonKeyTitle: box.t.title = try? await item.load(.stringValue)
                case .commonKeyArtist: box.t.artist = try? await item.load(.stringValue)
                case .commonKeyArtwork: box.t.cover = try? await item.load(.dataValue)
                default: break
                }
            }
            wait.signal()
        }
        return wait.wait(timeout: .now() + 5) == .success ? box.t : Tags()
    }

    /// Bounds-checked byte reader: a damaged file gives nil, never a crash.
    struct Reader {
        let d: Data; var i: Int
        init(_ d: Data) { self.d = d; i = d.startIndex }
        mutating func take(_ n: Int) -> Data? {
            guard n >= 0, n <= d.endIndex - i else { i = d.endIndex; return nil }
            defer { i += n }
            return d[i..<(i + n)]
        }
        mutating func little() -> Int { take(4).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } } ?? -1 }
        mutating func big() -> Int { take(4).map { $0.reduce(0) { $0 << 8 | Int($1) } } ?? -1 }
    }
}
