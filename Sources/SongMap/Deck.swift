import AVFoundation
import SongMapCore

/// Plays songs and blends one into the next. Knows files and time, nothing about moods or the screen.
@MainActor final class Deck {
    /// Called once per song when the next one should start: at the mix point, or at the end if it was too late to mix.
    var onNext: () -> Void = {}
    /// Called when the sound stops by itself: the song ended with nothing after it, or a fade-out finished.
    var onStop: () -> Void = {}
    private(set) var isPlaying = false
    private(set) var isLooping = false              // a reel clip is repeating
    var time: Double { (isLooping ? clipVoice : current)?.player.currentTime ?? 0 }    // of the song, or of the clip while looping
    var duration: Double { (isLooping ? clipVoice : current)?.player.duration ?? 0 }
    var volume: Float = 1 { didSet { for v in voices { apply(v) } } }                 // 0...1, applies at once, also in the middle of a fade
    /// Loudness right now, 0...1, for the party screen. Cheap enough to call every frame.
    var level: Float {
        var raw: Float = 0
        if let p = (isLooping ? clipVoice : current)?.player, p.isPlaying {
            p.updateMeters()
            raw = min(1, max(0, (p.averagePower(forChannel: 0) + 40) / 40))
        }
        meter += raw > meter ? (raw - meter) * 0.5 : (raw - meter) * 0.05
        return meter
    }

    enum Blending: String { case beat, fade, none }
    var blending = Blending.beat

    private var current: Voice?                     // the song you are on; the new one while a blend waits for its beat
    private var ready: [URL: AVAudioPlayer] = [:]   // opened ahead in the background
    private var clipVoice: Voice?
    private var leaving: [Voice] = []               // songs still audible and fading out
    private var waiting = false                     // `current` is set but has not started yet
    private var epoch = 0                           // bumped by play, load and pause so stale waits do nothing
    private var fadingOut = false
    private var songResume = false                  // the song was playing when the loop began
    private var meter: Float = 0
    private var watch: Timer?
    private var ramp: Timer?
    private lazy var songEnd: SongEnd = {
        let e = SongEnd()
        e.ended = { [weak self] p in self?.songEnded(p) }
        return e
    }()
    private var voices: [Voice] { [current, clipVoice].compactMap { $0 } + leaving }

    /// Put a song on without starting it.
    func load(_ url: URL) throws {
        let v = try voice(url)
        abandonWait()
        endClip()
        current?.player.stop()
        current = v
        isPlaying = false
        stopWatch()
        apply(v)
        analyse(v)
    }

    /// Opening a FLAC takes up to 0.1 s, which shows as a stutter. Do it here first and `play` starts at once.
    func prepare(_ url: URL) async {
        guard ready[url] == nil else { return }
        struct Box: @unchecked Sendable { let player: AVAudioPlayer? }
        let box = await Task.detached(priority: .userInitiated) { Box(player: try? Voice.open(url)) }.value
        if ready.count > 2 { ready = [:] }
        ready[url] = box.player
    }

    var url: URL? { current?.url }
    func forgetPrepared() { ready = [:] }

    private func voice(_ url: URL) throws -> Voice { Voice(url, try ready.removeValue(forKey: url) ?? Voice.open(url), songEnd) }

    /// Start a song. `blend`: overlap with the one playing (on the beat when tempos are close), otherwise a quick 0.3 s fade.
    func play(_ url: URL, blend: Bool) throws {
        let next = try voice(url)
        abandonWait()
        endClip()
        fadingOut = false
        let old = current
        current = next
        isPlaying = true
        apply(next)
        analyse(next)
        if let old, old.player.isPlaying {
            leaving.append(old)
            if blend, blending != .none {
                waiting = true
                if blending == .beat { startWhenReady(epoch, next) } else { begin(epoch, nil) }
            } else { fade(old, over: 0.3); next.player.play() }
        } else {
            old?.player.stop()
            next.player.play()
        }
        startWatch()
    }

    func pause() {
        epoch += 1
        waiting = false
        fadingOut = false
        for v in leaving { v.player.stop() }
        leaving = []
        let v = isLooping ? clipVoice : current
        v?.player.pause()
        restore(v)
        isPlaying = false
        stopWatch()
    }

    func resume() {
        guard let v = isLooping ? clipVoice : current else { return }
        fadingOut = false
        restore(v)
        v.player.play()
        isPlaying = true
        if !isLooping { startWatch() }
    }

    func seek(_ t: Double) {
        guard let v = isLooping ? clipVoice : current else { return }
        v.player.currentTime = min(max(0, t), v.player.duration)
        if !isLooping && v.player.currentTime < v.player.duration - lead(v) { v.fired = false }
    }

    /// Repeat a short clip file without a gap; the song keeps its place underneath.
    func loop(_ clip: URL) throws {
        let v = try voice(clip)
        if !isLooping { songResume = isPlaying }
        endClip()
        pause()
        v.player.numberOfLoops = -1
        clipVoice = v
        isLooping = true
        apply(v)
        v.player.play()
        isPlaying = true
    }

    /// Drop the clip and carry on with the song where it was.
    func endLoop() {
        guard isLooping else { return }
        endClip()
        isPlaying = songResume && isPlaying && current != nil
        if isPlaying, let c = current { c.player.play(); startWatch() }
    }

    /// Fade to silence, then pause with the volume restored for next time.
    func fadeOut(over seconds: Double) {
        if waiting { begin(epoch, nil) }
        guard let v = isLooping ? clipVoice : current, v.player.isPlaying else { return }
        fadingOut = true
        v.fade = Ramp(start: Date(), length: max(seconds, 0.01), from: v.gain, to: 0)
        ensureRamp()
    }

    func cancelFadeOut() {
        guard fadingOut else { return }
        fadingOut = false
        restore(isLooping ? clipVoice : current)
    }

    // MARK: Blending

    /// Opening and ending beats, found in the background. Results land on the song's voice.
    private func analyse(_ v: Voice) {
        let url = v.url, tail = max(0, v.player.duration - 40)
        v.opening = Task.detached { try? Beat.find(url, at: 0) }
        Task { v.ending = await Task.detached { try? Beat.find(url, at: tail) }.value }
    }

    /// Wait for the incoming opening beat, but never more than about 1 s.
    private func startWhenReady(_ e: Int, _ inc: Voice) {
        let found = inc.opening
        Task { self.begin(e, await found?.value) }
        Task { try? await Task.sleep(for: .seconds(1)); self.begin(e, nil) }
    }

    private func begin(_ e: Int, _ opening: Beat?) {
        guard waiting, e == epoch, let inc = current, let old = leaving.last else { return }
        waiting = false
        // `ending` only knows the last 40 s: after a skip in mid-song there is nothing to match, so just fade.
        if let ob = old.ending, old.player.currentTime >= ob.first, let ib = opening, let r = ob.speed(for: ib), old.player.isPlaying {
            let now = old.player.currentTime, clock = inc.player.deviceCurrentTime
            let outRate = Double(old.player.rate), gap = 60 / ob.bpm / outRate
            // Incoming's first beat lands on the outgoing song's next beat, at the rate it will play at.
            var start = clock + (ob.next(after: now) - now) / outRate - ib.first / r
            while start < clock + 0.05 { start += gap }
            inc.player.rate = Float(r)
            inc.glide = Ramp(start: Date().addingTimeInterval(6), length: 8, from: Float(r), to: 1)
            fade(old, over: 6)
            inc.player.play(atTime: start)
        } else {
            fade(old, over: blending == .fade ? 3 : 2.5)
            inc.player.play()
        }
    }

    /// A play, load or pause arrived before the beat was found: the old song carries on as it was.
    private func abandonWait() {
        epoch += 1
        guard waiting else { return }
        waiting = false
        current?.player.stop()
        if let old = leaving.popLast() { current = old; restore(old) }
    }

    private func fade(_ v: Voice, over seconds: Double) {
        v.fade = Ramp(start: Date(), length: seconds, from: v.gain, to: 0)
        v.stopAtZero = true
        ensureRamp()
    }

    private func endClip() {
        clipVoice?.player.stop()
        clipVoice = nil
        isLooping = false
    }

    private func restore(_ v: Voice?) {
        guard let v else { return }
        v.fade = nil
        v.glide = nil
        v.gain = 1
        v.player.rate = 1
        apply(v)
    }

    private func apply(_ v: Voice) {
        v.player.volume = UserDefaults.standard.bool(forKey: "mute") ? 0 : volume * volume * v.gain
    }

    // MARK: Timers

    /// Mix point: fires once per song, from a 0.25 s timer that runs while playing.
    /// Seconds before the end when onNext fires. With `.none` the song ends first.
    private func lead(_ v: Voice) -> Double {
        switch blending {
        case .beat: v.lead
        case .fade: 3.3
        case .none: 0
        }
    }

    private func check() {
        guard isPlaying, !isLooping, !waiting, !fadingOut, let v = current, !v.fired else { return }
        if v.player.duration - v.player.currentTime < lead(v) { v.fired = true; onNext() }
    }

    private func songEnded(_ p: AVAudioPlayer) {
        guard !isLooping, let v = current, v.player === p else { return }
        isPlaying = false
        stopWatch()
        v.fired = false                             // it may be played again
        if !fadingOut { onNext() }
        fadingOut = false
        if !isPlaying { onStop() }
    }

    private func startWatch() {
        guard watch == nil else { return }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(t, forMode: .common)
        watch = t
    }

    private func stopWatch() {
        watch?.invalidate()
        watch = nil
    }

    private func ensureRamp() {
        guard ramp == nil else { return }
        let t = Timer(timeInterval: 1.0 / 40, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        RunLoop.main.add(t, forMode: .common)
        ramp = t
    }

    /// Moves every fade and rate glide along by wall-clock time, so a late tick does not stretch them.
    private func step() {
        let now = Date()
        var fadeOutDone = false
        for v in voices {
            if let r = v.fade {
                v.gain = r.value(now)
                if r.done(now) {
                    v.fade = nil
                    if v.stopAtZero { v.player.stop() } else if fadingOut { fadeOutDone = true }
                }
            }
            if let g = v.glide {
                v.player.rate = g.value(now)
                if g.done(now) { v.glide = nil }
            }
            apply(v)
        }
        if !waiting { leaving.removeAll { !$0.player.isPlaying } }      // a waiting blend still needs the one it follows
        if fadeOutDone { pause(); onStop() }
        if !voices.contains(where: { $0.fade != nil || $0.glide != nil }) { ramp?.invalidate(); ramp = nil }
    }
}

/// One audio file: its player, and the ramps and analysis that belong to it.
@MainActor private final class Voice {
    let url: URL
    let player: AVAudioPlayer
    var gain: Float = 1                             // fade gain, stepped by the ramp timer
    var fade: Ramp?
    var glide: Ramp?                                // rate back to 1 after a matched blend
    var stopAtZero = false                          // a fade that ends in stop, not pause
    var fired = false                               // onNext has been called for this song
    var opening: Task<Beat?, Never>?
    var ending: Beat?

    init(_ url: URL, _ player: AVAudioPlayer, _ songEnd: SongEnd) {
        self.url = url
        self.player = player
        player.delegate = songEnd
    }

    nonisolated static func open(_ url: URL) throws -> AVAudioPlayer {
        let player = try AVAudioPlayer(contentsOf: url)
        player.enableRate = true
        player.isMeteringEnabled = true
        player.prepareToPlay()
        return player
    }

    /// Seconds before the end when onNext fires: a sure beat at the end gets 8 s to line up, otherwise 2.8 s.
    var lead: Double { (ending?.sure ?? 0) > 0.35 ? 8 : 2.8 }
}

/// A value that moves from `from` to `to` over `length` seconds, starting at `start`. Before `start` it stays at `from`.
private struct Ramp {
    var start: Date, length: Double, from: Float, to: Float

    func value(_ now: Date) -> Float {
        from + (to - from) * Float(min(1, max(0, now.timeIntervalSince(start) / length)))
    }

    func done(_ now: Date) -> Bool { now.timeIntervalSince(start) >= length }
}

/// AVAudioPlayer calls its delegate on any thread. This hops the end-of-song call to the main actor.
private final class SongEnd: NSObject, AVAudioPlayerDelegate {
    var ended: @MainActor (AVAudioPlayer) -> Void = { _ in }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.ended(player) } }
    }
}
