import CoreServices
import Foundation

/// Tells when songs or playlists in the Music folder change, however deep. Waits for a quiet moment, so a running download counts once.
public final class Watch {
    private var stream: FSEventStreamRef?
    private let changed: (_ songs: Bool, _ playlists: Bool) -> Void

    /// `changed` is called on the main queue.
    public init(_ library: Library, quiet: Double = 4, changed: @escaping (_ songs: Bool, _ playlists: Bool) -> Void) {
        self.changed = changed
        self.quiet = quiet
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            Unmanaged<Watch>.fromOpaque(info!).takeUnretainedValue().tell(zip(paths, UnsafeBufferPointer(start: flags, count: count)).map { ($0, $1 & UInt32(kFSEventStreamEventFlagItemIsDir) != 0) })
        }, &context, [library.music.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), quiet, UInt32(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
    }

    private let quiet: Double
    private var waiting: Set<String> = [], songs = false, playlists = false

    private func tell(_ events: [(path: String, folder: Bool)]) {
        // Apple Music keeps writing to its own database; our clips are not songs.
        for e in events where !e.path.contains(".musiclibrary") && !e.path.contains("/Reel Clips") {
            let kind = URL(fileURLWithPath: e.path).pathExtension.lowercased()
            if Library.kinds.contains(kind) { waiting.insert(e.path); songs = true }
            if e.folder { songs = true }            // came, went or was renamed, with everything in it
            if kind == "m3u" { playlists = true }
        }
        settle()
    }

    /// Tells, unless one of the files is still being written: then looks again a little later.
    private func settle() {
        guard songs || playlists else { return }
        let growing = waiting.contains { path in
            let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
            return date.map { abs($0.timeIntervalSinceNow) < quiet * 0.75 } ?? false
        }
        if growing { DispatchQueue.main.asyncAfter(deadline: .now() + quiet) { [weak self] in self?.settle() }; return }
        let (s, p) = (songs, playlists)
        waiting = []; songs = false; playlists = false
        changed(s, p)
    }
}
