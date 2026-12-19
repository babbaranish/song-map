import AppKit
import AVFoundation
import MediaPlayer
import SongMapCore
import SwiftUI

@MainActor @Observable final class Model {
    enum Phase: Equatable { case scanning(Int, Int), ready, empty }

    private(set) var phase = Phase.scanning(0, 0)
    private(set) var songs: [Song] = []
    private(set) var mood: [SIMD2<Float>] = []      // (energy, happy), 0...1
    private(set) var shown: [Int] = []              // songs on the wall after search and folder
    private(set) var playing: Int?
    private(set) var isPlaying = false
    private(set) var upNext: [Int] = []
    private(set) var artwork: CGImage?
    private(set) var notice: Notice?
    var picked: Set<Int> = []
    var query = "" { didSet { if query != oldValue { refilter() } } }
    var source = Source.everything { didSet { if source != oldValue { refilter() } } }

    /// What the wall shows before searching.
    enum Source: Hashable { case everything, favourites, playlist(String), folder(String) }
    enum Panel: Hashable { case lyrics, month, health }

    // ---- CONTRACT: the views are written against exactly these. ----
    var panel: Panel?                                   // one sheet at a time
    var party = false
    var volume: Float = 1 { didSet { applyVolume(); UserDefaults.standard.set(volume, forKey: "volume") } }   // 0...1; remembered between launches
    private(set) var playlists: [String] = []           // names, sorted
    private(set) var favourites: Set<String> = []       // song paths
    private(set) var duration = 0.0                     // of what is on the deck (the clip while looping)
    /// Reel clip of the playing song.
    enum ClipState: Equatable { case none, finding, looping(Clip), tooShort }
    private(set) var clip = ClipState.none
    private(set) var travelling = false                 // waiting for the owner to click a destination
    private(set) var route: [Int] = []                  // songs still to come on the way there, destination last
    private(set) var sleepAt: Date?
    private(set) var lyrics: [LyricLine] = []           // of the playing song, loaded in the background; empty = none
    enum HealthState: Sendable { case idle, checking(Int, Int), done(Health) }
    private(set) var health = HealthState.idle

    /// A cover was clicked: plays it, or sets it as the destination while `travelling`.
    func choose(_ i: Int) {
        let travel = travelling
        travelling = false
        guard travel, let playing else { return play(i) }
        guard i != playing else { return }
        let candidates = Array(Set(shown + [playing]).subtracting(broken))
        guard let from = candidates.firstIndex(of: playing), let to = candidates.firstIndex(of: i) else {
            return say(Notice(text: "No way there from here."))
        }
        let way = SongMapCore.route(from: from, to: to, mood: candidates.map { mood[$0] }).map { candidates[$0] }
        route = way
        planNext()
        say(Notice(text: "On the way to “\(songs[i].title)”, \(way.count) songs."))
    }
    func toggleFavourite() {                            // the playing song
        guard let playing else { return }
        let song = songs[playing], old = favourites
        let copies = library.hiddenCopies.filter { $0.value == song.path }.map(\.key)
        favourites = old.contains(song.path) ? old.subtracting([song.path] + copies) : old.union([song.path])
        let added = favourites.contains(song.path)
        do {
            try library.save(favourites: favourites)
            say(Notice(text: added ? "Added “\(song.title)” to your favourites." : "Removed “\(song.title)” from your favourites."))
        } catch {
            favourites = old
            say(Notice(text: "Favourites could not be saved: \(error.localizedDescription)"))
        }
        if source == .favourites { recount() }
    }
    var favouriteCount: Int { songs.count { favourites.contains($0.path) } }
    func isFavourite(_ i: Int) -> Bool { songs.indices.contains(i) && favourites.contains(songs[i].path) }
    /// Finds the best loop of the playing song and starts looping it.
    func findClip() {
        guard let playing else { return }
        releaseClip()
        clip = .finding
        let wasPlaying = isPlaying
        let song = songs[playing], url = song.url
        clipJob = Task {
            let made = await Task.detached { () -> Result<(Clip, URL)?, Error> in
                Result {
                    guard let found = try Clip.find(url) else { return nil }
                    let temp = FileManager.default.temporaryDirectory.appending(path: "SongMap clip \(UUID().uuidString).wav")
                    try found.write(from: url, to: temp)
                    return (found, temp)
                }
            }.value
            guard !Task.isCancelled else {                  // the song changed while searching
                if case .success(let pair?) = made { try? FileManager.default.removeItem(at: pair.1) }
                return
            }
            switch made {
            case .failure(let error):
                clip = .none
                say(Notice(text: "The clip could not be made: \(error.localizedDescription)"))
            case .success(nil):
                clip = .tooShort
                say(Notice(text: "“\(song.title)” is too short for a reel clip."))
            case .success(let pair?):
                guard isPlaying || !wasPlaying else {           // paused while we were searching: stay quiet
                    try? FileManager.default.removeItem(at: pair.1)
                    clip = .none
                    return
                }
                do {
                    try deck.loop(pair.1)
                    clipFile = pair.1
                    clip = .looping(pair.0)
                    duration = deck.duration
                    sync()
                } catch {
                    try? FileManager.default.removeItem(at: pair.1)
                    clip = .none
                    say(Notice(text: "The clip could not be played: \(error.localizedDescription)"))
                }
            }
        }
    }
    /// Back to the full song.
    func endClip() { releaseClip(); sync() }
    /// Keeps a copy of the clip in Music, Reel Clips and shows it in Finder.
    func saveClip() {
        guard let clipFile, let playing else { return }
        do {
            let url = try library.keepClip(clipFile, of: songs[playing])
            say(Notice(text: "Saved in Music, Reel Clips."))
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            say(Notice(text: "The clip could not be saved: \(error.localizedDescription)"))
        }
    }
    func startTravel() { travelling = playing != nil }
    func cancelTravel() { travelling = false }
    /// A song that fits this time of day, then similar ones.
    func playForNow() {
        let hour = Calendar.current.component(.hour, from: .now)
        let target = SongMapCore.moodNow(hour: hour, plays: plays, mood: moodByPath)
        var pool = shown.filter { !heard.contains($0) && !broken.contains($0) }
        if pool.isEmpty { pool = songs.indices.filter { !broken.contains($0) } }
        func distance(_ i: Int) -> Float { let d = mood[i] - target; return (d * d).sum() }
        guard let pick = pool.sorted(by: { distance($0) < distance($1) }).prefix(12).randomElement() else { return }
        play(pick)
        say(Notice(text: "Something for right now: \(feeling(target))."))
    }
    /// Stops the music after `minutes`, fading out over the last 20 s. nil cancels.
    func sleep(minutes: Int?) {
        sleepTask?.cancel()
        deck.cancelFadeOut()
        guard let minutes else {
            if sleepAt != nil { say(Notice(text: "Sleep timer cancelled.")) }
            sleepAt = nil
            return
        }
        let at = Date.now.addingTimeInterval(Double(minutes) * 60)
        sleepAt = at
        say(Notice(text: "Sleep timer set for \(minutes) min."))
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(max(0, at.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            sleepAt = nil
            deck.fadeOut(over: 20)                              // onStop brings the screen up to date
        }
    }
    func month(_ date: Date) -> Month { SongMapCore.month(of: date, plays: plays, mood: moodByPath) }
    func mood(_ i: Int) -> SIMD2<Float> { mood.indices.contains(i) ? mood[i] : .zero }
    /// Runs the library check in the background and reports progress.
    func checkHealth() {
        let songs = songs, library = library
        health = .checking(0, songs.count)
        Task.detached(priority: .utility) {
            let result = library.checkHealth(songs) { done, total in
                Task { @MainActor in if case .checking = self.health { self.health = .checking(done, total) } }
            }
            await MainActor.run { self.health = .done(result) }
        }
    }
    func index(of path: String) -> Int? { indexByPath[path] }
    func showInFinder(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    var level: Float { deck.level }                     // loudness now, 0...1
    private(set) var wave: [Float] = []                 // loudness along the playing song, 1,000 steps of 0...1; empty until ready
    // ---- end of contract ----

    struct Notice: Equatable { var text: String; var canUndo = false }

    private let library = Library.shared
    private let deck = Deck()
    private var corrections: [String: [Float]] = [:]
    private var undo: (path: String, old: [Float]?)?
    private var heard: Set<Int> = []
    private var broken: Set<Int> = []
    private var history: [Int] = []
    private var group: [Int]?                       // set while a picked group is playing
    private var noticeTask: Task<Void, Never>?
    private var indexByPath: [String: Int] = [:]
    private var moodByPath: [String: SIMD2<Float>] = [:]
    private var clipFile: URL?                      // temp copy of the clip that is looping
    private var clipJob: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var listenStart: Date?                  // first moment of the current song's listen
    private var listened: TimeInterval = 0          // real playing time of the current song so far
    private var listenedSince: Date?                // when the clock last started, nil while paused
    private var plays: [Play] = []
    private var canSavePlays = true

    // MARK: settings

    enum Appearance: String { case system, light, dark }
    var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance"); showAppearance() }
    }
    func showAppearance() { NSApp.appearance = appearance == .system ? nil : NSAppearance(named: appearance == .dark ? .darkAqua : .aqua) }
    var blending = Deck.Blending(rawValue: UserDefaults.standard.string(forKey: "blending") ?? "") ?? .beat {
        didSet { UserDefaults.standard.set(blending.rawValue, forKey: "blending"); deck.blending = blending }
    }
    var keepsHistory = !UserDefaults.standard.bool(forKey: "noHistory") { didSet { UserDefaults.standard.set(!keepsHistory, forKey: "noHistory") } }
    var hasHistory: Bool { !plays.isEmpty }
    func clearHistory() { plays = []; savePlays() }

    private(set) var musicFolder = Library.shared.music
    func useMusicFolder(_ url: URL) {
        guard !scanning else { return }
        setPlaying(false); releaseClip(); endListen()
        watch = nil
        library.use(music: url)
        musicFolder = library.music
        if musicFolder == Library.usualMusic { UserDefaults.standard.removeObject(forKey: "music") } else { UserDefaults.standard.set(musicFolder.path, forKey: "music") }
        query = ""; source = .everything; panel = nil; party = false; health = .idle
        scan()
        startWatching()
    }

    private func startWatching() {
        watch = Watch(library) { [weak self] songs, playlists in
            guard let self else { return }
            if playlists {
                self.playlists = library.playlists()
                if case .playlist = source { recount() }
            }
            if songs { scan(quietly: true) }
        }
    }
    private let diaryQueue = DispatchQueue(label: "SongMap.diary")      // serial, so saves land in order

    init() {
        volume = UserDefaults.standard.object(forKey: "volume") == nil ? 0.8 : min(1, max(0, UserDefaults.standard.float(forKey: "volume")))
        applyVolume()
        deck.blending = blending
        plays = openPlays()
        favourites = library.favourites()
        playlists = library.playlists()
        deck.onNext = { [weak self] in if let self, !(route.isEmpty && upNext.isEmpty) { next() } }      // nothing queued: let the song finish
        deck.onStop = { [weak self] in self?.sync() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.endListen()
                self?.diaryQueue.sync {}            // waits for the save just queued
            }
        }
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        c.playCommand.addTarget { [weak self] _ in self?.setPlaying(true); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.setPlaying(false); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(e.positionTime); return .success
        }
        scan()
        startWatching()
    }

    // MARK: library

    /// `quietly`: the wall stays up and only changes when there is something new.
    func scan(quietly: Bool = false) {
        guard !scanning else { scanAgain = scanAgain || quietly; return }
        scanning = true
        if !quietly { phase = .scanning(0, 0) }
        let library = library
        Task.detached(priority: .userInitiated) {
            let songs = library.load { done, total in
                if done % 5 == 0 || done == total { Task { @MainActor in self.progress(done, total) } }
            }
            await self.loaded(songs, quietly: quietly)
        }
    }

    private func progress(_ done: Int, _ total: Int) {
        if case .scanning(let seen, _) = phase, done >= seen { phase = .scanning(done, total) }
    }

    private func loaded(_ new: [Song], quietly: Bool) {
        scanning = false
        if scanAgain { scanAgain = false; scan(quietly: true) }
        if quietly {
            let known = Dictionary(songs.map { ($0.path, $0.modified) }, uniquingKeysWith: { a, _ in a })
            let added = new.filter { known[$0.path] == nil }
            if new.count == songs.count, new.allSatisfy({ known[$0.path] == $0.modified }) { return }
            if let one = added.first { say(Notice(text: added.count == 1 ? "New on the wall: “\(one.title)”." : "\(added.count) new songs on the wall.")) }
        }
        let old = songs, copies = library.hiddenCopies
        var at = Dictionary(new.indices.map { (new[$0].path, $0) }, uniquingKeysWith: { a, _ in a })
        // Of two copies only one is on the wall. What belonged to the other one (playing, heart, place) goes to it.
        for (copy, kept) in copies { at[copy] = at[kept] }
        func moved(_ i: Int) -> Int? { old.indices.contains(i) ? at[old[i].path] : nil }
        if let p = playing, moved(p) == nil { endListen() }     // removed from the library: its listen ends here, the deck keeps it playing
        songs = new
        // Indices change on a rescan: follow each song by its path.
        playing = playing.flatMap(moved)
        if playing == nil, let on = deck.url { playing = at[on.path] }     // the file was away for a moment and is back
        deck.forgetPrepared()                       // may be from files that changed
        history = history.compactMap(moved)
        heard = Set(heard.compactMap(moved))
        broken = []                                 // give repaired files another chance
        playlists = library.playlists()
        picked = Set(picked.compactMap(moved))
        route = route.compactMap(moved)
        group = group.map { $0.compactMap(moved) }.flatMap { $0.isEmpty ? nil : $0 }
        corrections = library.corrections()
        favourites = library.favourites()
        for (copy, kept) in copies {
            if corrections[kept] == nil { corrections[kept] = corrections[copy] }
            if favourites.contains(copy) { favourites.insert(kept) }
        }
        place()
        recount()
        phase = songs.isEmpty ? .empty : .ready
        if playing == nil, !deck.isPlaying, let last = UserDefaults.standard.string(forKey: "last").flatMap({ at[$0] }) { load(last, play: false) }
    }

    private func place() {
        let raw = songs.map { Mood.raw($0.features) }
        let e = Mood.spread(raw.map(\.energy)), h = Mood.spread(raw.map(\.happy))
        mood = songs.indices.map { i in
            if let c = corrections[songs[i].path], c.count == 2 { return [c[0], c[1]] }
            return [e[i], h[i]]
        }
        indexByPath = Dictionary(songs.indices.map { (songs[$0].path, $0) }, uniquingKeysWith: { a, _ in a })
        moodByPath = Dictionary(songs.indices.map { (songs[$0].path, mood[$0]) }, uniquingKeysWith: { a, _ in a })
    }

    var folders: [(name: String, count: Int)] {
        Dictionary(grouping: songs, by: \.folder).map { ($0.key, $0.value.count) }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    private func refilter() { picked = []; recount() }

    /// The wall: the source (everything, favourites, a playlist or a folder), then the search words.
    private func recount() {
        let words = query.split(separator: " ")
        let pool: [Int]
        switch source {
        case .everything: pool = Array(songs.indices)
        case .favourites: pool = songs.indices.filter { favourites.contains(songs[$0].path) }
        case .playlist(let name):
            let paths = library.songs(inPlaylist: name)
            pool = songs.indices.filter { paths.contains(songs[$0].path) }
        case .folder(let name): pool = songs.indices.filter { songs[$0].folder == name }
        }
        shown = pool.filter { i in
            words.allSatisfy { (songs[i].title + " " + songs[i].artist).localizedStandardContains($0) }
        }
        planNext()
    }

    func clearFilters() { query = ""; source = .everything }

    /// The owner says a song belongs next to another one.
    func move(_ i: Int, nextTo j: Int) {
        guard i != j else { return }
        let path = songs[i].path
        undo = (path, corrections[path])
        corrections[path] = [mood[j].x, mood[j].y]
        saveCorrections(then: Notice(text: "Moved “\(songs[i].title)”. It will stay here.", canUndo: true))
    }

    func undoMove() {
        guard let undo else { return }
        corrections[undo.path] = undo.old
        self.undo = nil
        saveCorrections(then: Notice(text: "Put back."))
    }

    private func saveCorrections(then n: Notice) {
        place(); planNext()
        do { try library.save(corrections: corrections); say(n) }
        catch { say(Notice(text: "Moved for now, but it could not be saved: \(error.localizedDescription)")) }
    }

    /// Returns true when the playlist was written.
    func savePlaylist(_ name: String) -> Bool {
        do {
            let url = try library.savePlaylist(name, picked.sorted { mood[$0].x < mood[$1].x }.map { songs[$0] })
            say(Notice(text: "Saved “\(url.deletingPathExtension().lastPathComponent)” in Music, Playlists."))
            picked = []
            playlists = library.playlists()
            return true
        } catch {
            say(Notice(text: "The playlist was not saved: \(error.localizedDescription)"))
            return false
        }
    }

    private func say(_ n: Notice) {
        notice = n
        AccessibilityNotification.Announcement(n.text).post()
        noticeTask?.cancel()
        noticeTask = Task { try? await Task.sleep(for: .seconds(n.canUndo ? 10 : 6)); if !Task.isCancelled { notice = nil } }
    }

    // MARK: playing

    var time: TimeInterval { deck.time }

    func play(_ i: Int) {
        guard songs.indices.contains(i) else { return }
        open(i) { [self] i in
            group = nil; picked = []; route = []
            start(i, blend: false)
        }
    }

    /// Opens the file in the background, then runs `then` unless another song was asked for meanwhile.
    private func open(_ i: Int, then: @escaping (Int) -> Void) {
        wanted += 1
        let mine = wanted, path = songs[i].path, url = songs[i].url
        Task {
            await deck.prepare(url)
            if mine == wanted, let i = index(of: path) { then(i) }
        }
    }

    func playPicked() {
        let ids = picked.subtracting(broken).sorted { mood[$0].x < mood[$1].x }, paths = ids.map { songs[$0].path }
        guard let first = ids.first else { return }
        open(first) { [self] i in
            let ids = paths.compactMap(index(of:))      // a rescan may have moved them meanwhile
            picked = []; group = ids; heard.subtract(ids); route = []
            start(i, blend: false)
        }
    }

    func toggle() {
        if playing == nil, !isPlaying, let i = shown.filter({ !broken.contains($0) }).randomElement() { play(i) } else { setPlaying(!isPlaying) }
    }

    /// The way to a chosen destination first, then the mood journey.
    func next() {
        if !route.isEmpty { start(route.removeFirst(), blend: true) }
        else if let n = upNext.first { start(n, blend: true) }
        else { setPlaying(false) }
    }

    func previous() {
        if time > 4 || history.isEmpty { seek(0) } else { route = []; load(history.removeLast(), play: true) }
    }

    func seek(_ t: TimeInterval) { deck.seek(max(0, min(t, duration - 0.2))); tellSystem() }

    private var waveTask: Task<Void, Never>?
    private func show(_ shape: [Float], for path: String) { if isCurrent(path) { wave = shape } }
    private var wanted = 0
    private(set) var scanning = false
    private var scanAgain = false                   // files changed during a scan
    private var watch: Watch?

    private func start(_ i: Int, blend: Bool) {
        if let playing, playing != i, history.last != playing { history = history.suffix(200) + [playing] }
        load(i, play: true, blend: blend)
    }

    /// Puts song i on the deck, starting it when `play`. A song that cannot be opened is dropped from the pool.
    private func load(_ i: Int, play: Bool, blend: Bool = false) {
        endListen()
        do {
            if play { try deck.play(songs[i].url, blend: blend) } else { try deck.load(songs[i].url) }
        } catch {
            releaseClip()
            broken.insert(i)
            say(Notice(text: "“\(songs[i].title)” could not be opened. Was it moved or deleted?"))
            planNext()
            if play { next() }                     // ends: every failure leaves the pool
            return
        }
        releaseClip()                                // after play, which drops the loop without restarting the old song
        playing = i; heard.insert(i); artwork = nil; lyrics = []; wave = []
        UserDefaults.standard.set(songs[i].path, forKey: "last")
        duration = deck.duration
        planNext()
        sync()
        let song = songs[i], library = library
        Task {
            let image = await Task.detached { library.artwork(song) }.value
            if isCurrent(song.path) { artwork = image; tellSystem() }
        }
        Task {
            let lines = await Task.detached { library.lyrics(song) }.value
            if isCurrent(song.path) { lyrics = lines }
        }
        waveTask?.cancel()
        waveTask = Task.detached(priority: .utility) { [weak self] in
            // Skipping quickly through songs should not read every one of them.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let shape = try? waveform(song.url) else { return }
            await self?.show(shape, for: song.path)
        }
    }

    private func isCurrent(_ path: String) -> Bool { playing.map { songs[$0].path } == path }

    private func setPlaying(_ on: Bool) {
        if !on { deck.pause() } else if playing != nil { deck.resume() }
        sync()
    }

    /// Keeps isPlaying, the diary clock and the system info in step with the deck.
    private func sync() {
        isPlaying = deck.isPlaying
        clock(isPlaying)
        tellSystem()
    }

    private func applyVolume() { deck.volume = UserDefaults.standard.bool(forKey: "mute") ? 0 : volume }     // `open --args -mute YES`, for testing

    private func planNext() {
        guard let playing else { upNext = []; return }
        let pool = (group ?? (shown.isEmpty ? Array(songs.indices) : shown)).filter { $0 != playing && !broken.contains($0) }
        if !pool.isEmpty, heard.isSuperset(of: pool) { heard = [playing] }      // all heard: go round again
        let from = route.last ?? playing
        var ids = [playing] + pool
        if !ids.contains(from) { ids.append(from) }
        let queued = Array(route.prefix(4))
        let done = Set(ids.indices.filter { heard.contains(ids[$0]) || queued.contains(ids[$0]) })
        let rest = journey(from: ids.firstIndex(of: from) ?? 0, mood: ids.map { mood[$0] }, heard: done, count: 4 - queued.count).map { ids[$0] }
        upNext = queued + rest
        if let n = upNext.first { let url = songs[n].url; Task { await deck.prepare(url) } }
    }

    private func tellSystem() {
        guard let playing else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: songs[playing].title, MPMediaItemPropertyArtist: songs[playing].artist,
            MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = mediaArtwork(artwork) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    /// Drops the clip, its file and any search still running, and lets the song play on.
    private func releaseClip() {
        clipJob?.cancel(); clipJob = nil
        if deck.isLooping { deck.endLoop() }
        if let clipFile { try? FileManager.default.removeItem(at: clipFile) }
        clipFile = nil
        clip = .none
        duration = deck.duration
    }

    // MARK: diary

    /// Counts the real playing time of the current song, not its position.
    private func clock(_ running: Bool) {
        if running, listenedSince == nil { let now = Date(); listenedSince = now; listenStart = listenStart ?? now }
        if !running, let since = listenedSince { listened += Date().timeIntervalSince(since); listenedSince = nil }
    }

    /// Writes the song that is leaving to the history, if it was heard for at least 2 s.
    private func endListen() {
        clock(false)
        guard let playing, let started = listenStart else { return }
        let seconds = listened
        listenStart = nil; listened = 0
        guard seconds >= 2, keepsHistory else { return }
        let song = songs[playing]
        plays.append(Play(path: song.path, at: started, heard: seconds, skipped: seconds < 30 && seconds < song.seconds / 2))
        if plays.count > 20_000 { plays.removeFirst(plays.count - 20_000) }
        savePlays()
    }

    /// A history file that cannot be read is moved aside, never written over.
    private func openPlays() -> [Play] {
        let url = URL.applicationSupportDirectory.appending(path: "SongMap/plays.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if let data = try? Data(contentsOf: url), let plays = try? JSONDecoder().decode([Play].self, from: data) { return plays }
        do { try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: "plays-unreadable-\(Int(Date.now.timeIntervalSince1970)).json")) }
        catch { canSavePlays = false }
        return []
    }

    private func savePlays() {
        guard canSavePlays else { return }
        let library = library, snapshot = plays
        diaryQueue.async { [weak self] in
            do { try library.save(plays: snapshot) }
            catch { Task { @MainActor in self?.say(Notice(text: "The listening history could not be saved: \(error.localizedDescription)")) } }
        }
    }

    /// Something for right now, in plain words.
    private func feeling(_ m: SIMD2<Float>) -> String {
        let energy = m.x < 0.35 ? "calm" : m.x < 0.65 ? "easy-going" : "energetic"
        let happy = m.y < 0.3 ? "sad" : m.y < 0.5 ? "a little sad" : m.y < 0.7 ? "content" : "happy"
        return "\(energy) and \(happy)"
    }

}

/// Outside the main actor: the system asks for the picture on its own queue.
private func mediaArtwork(_ image: CGImage) -> MPMediaItemArtwork {
    let size = CGSize(width: image.width, height: image.height)
    return MPMediaItemArtwork(boundsSize: size) { @Sendable _ in NSImage(cgImage: image, size: size) }
}
