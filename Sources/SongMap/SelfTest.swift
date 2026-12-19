#if SELFTEST
import AppKit
import SongMapCore
import SwiftUI

/// Drives the real window of the test build with real events. Only compiled with -DSELFTEST, run by selftest.sh.
@MainActor enum SelfTest {
    private static var started = false
    private static var failed = 0
    private static var window: NSWindow?

    private static let realHome = String(cString: getpwuid(getuid()).pointee.pw_dir)

    static func run(_ model: Model) {
        guard !started else { return }
        started = true
        // The test binary must never touch the owner's settings or files: it runs under a cloned home, with its own name.
        guard !FileManager.default.homeDirectoryForCurrentUser.path.hasPrefix(realHome + "/Music"), Library.shared.music.path != realHome + "/Music" else {
            print("FAIL home is not the cloned test home"); exit(3)
        }
        guard Bundle.main.bundleIdentifier != "local.songmap", ProcessInfo.processInfo.processName == "SongMapSelfTest" else {
            print("FAIL not the test binary"); exit(3)
        }
        Task { await main(model) }
    }

    private static func main(_ model: Model) async {
        NSApp.setActivationPolicy(.accessory)
        check(await wait(10) { NSApp.windows.contains { $0.title == "Song Map" } }, "main window exists")
        guard let w = NSApp.windows.first(where: { $0.title == "Song Map" }) else { finish(model) }
        window = w
        w.orderBack(nil)

        check(await wait(90) { model.phase == .ready }, "library ready")
        guard model.phase == .ready else { finish(model) }
        // As after a relaunch: the last song is shown, and Play must really play it.
        check(model.playing != nil && !model.isPlaying && model.duration > 30, "last song is back, paused, with its length")
        model.toggle(); await pause(1.5)
        check(model.isPlaying && model.time > 0.5, "Play works right after a relaunch")
        model.toggle()
        await shoot("ready", main: true)

        // Click a cover, then space.
        let before = model.playing
        if let c = covers().first { click(c) } else { check(false, "covers on the wall") }
        check(await wait(3) { model.playing != before && model.isPlaying }, "click a cover plays it")
        let wasPlaying = model.isPlaying
        focusWall(); key(49, " ")
        await pause(0.3)
        check(model.isPlaying != wasPlaying, "space toggles play")

        // Drag a box over the first covers, then Esc.
        let c = covers()
        if c.count >= 6 {
            let u = c.prefix(6).reduce(c[0]) { $0.union($1) }
            let start = NSPoint(x: u.minX + 2, y: u.maxY - 2), end = NSPoint(x: u.maxX - 2, y: u.minY + 2)
            send(.leftMouseDown, start)
            for k in 1...8 {
                let t = CGFloat(k) / 8
                send(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            }
            send(.leftMouseUp, end)
            check(!model.picked.isEmpty, "drag a box picks covers")
            await shoot("picked", main: true)
            focusWall(); key(53, "\u{1b}")
            check(model.picked.isEmpty, "Esc clears the picked covers")
        } else { check(false, "enough covers for a drag") }

        // Search: type, then clear.
        await smoothness("typing a search") {
            for n in 1...4 { model.query = String("love".prefix(n)); await pause(0.15) }
        }
        check(model.shown.allSatisfy { i in (model.songs[i].title + " " + model.songs[i].artist).localizedStandardContains("love") }, "search 'love' shows only matches")
        model.clearFilters()
        check(model.shown.count == model.songs.count, "clear search shows every song")

        // Favourites.
        if let p = model.playing {
            let path = model.songs[p].path, was = model.favourites.contains(path)
            model.toggleFavourite()
            check(model.favourites.contains(path) != was, "favourite on or off: first toggle")
            model.toggleFavourite()
            check(model.favourites.contains(path) == was, "favourite toggled back")
        } else { check(false, "favourites: nothing playing") }
        model.source = .favourites
        check(model.shown.allSatisfy { model.favourites.contains(model.songs[$0].path) }, "favourites source shows only favourites")
        model.clearFilters()

        // Playlist from the picked covers, then the playlist source.
        let name = "SelfTest \(Int(Date().timeIntervalSince1970))"
        model.picked = Set(model.shown.prefix(3))
        let saved = model.savePlaylist(name)
        let file = Library.shared.music.appending(path: "Playlists").appending(path: name + ".m3u")
        check(saved && FileManager.default.fileExists(atPath: file.path) && !file.path.hasPrefix(realHome + "/Music"), "playlist saved in the test home")
        model.source = .playlist(name)
        check(Set(model.shown.map { model.songs[$0].path }) == Library.shared.songs(inPlaylist: name), "playlist source shows its songs")
        model.clearFilters()

        // Volume.
        model.volume = 0.4
        check(model.volume == 0.4, "volume changes")
        model.volume = 1

        // Travel to the song furthest away in mood.
        if let from = model.playing, let far = farthest(from, model) {
            model.startTravel()
            check(model.travelling, "travel mode on")
            model.choose(far)
            check(await wait(5) { model.route.last == far }, "travel route ends at the chosen song")
            model.cancelTravel()
            check(!model.travelling, "cancel travel")
        } else { check(false, "travel: nothing playing") }

        // Reel clip: find and loop, then back to the full song. saveClip is left out: it opens Finder.
        model.findClip()
        check(await wait(60) { isLooping(model) }, "find clip starts looping")
        model.endClip()
        check(await wait(5) { isNone(model) }, "end clip returns to the full song")

        // Lyrics on a song that has them.
        if let i = model.songs.indices.prefix(200).first(where: { !Library.shared.lyrics(model.songs[$0]).isEmpty }) {
            model.play(i)
            check(await wait(10) { !model.lyrics.isEmpty }, "lyrics load for a song with lyrics")
            model.panel = .lyrics
            await pause(0.5)
            await shoot("lyrics", main: true)
            model.panel = nil
        } else { check(false, "a song with lyrics in the first 200") }

        // Month and health.
        model.panel = .month
        await pause(0.5)
        await shoot("month", main: true)
        model.panel = nil
        model.panel = .health
        model.checkHealth()
        check(await wait(150) { isDone(model) }, "health check finishes")
        await shoot("health", main: true)
        model.panel = nil

        // Party screen on, then off.
        model.party = true
        await pause(0.5)
        check(model.party, "party screen on")
        await shoot("party", main: false)
        if let width = window?.contentView?.bounds.width {
            // previous 40, play 48, next 40, bar 360 + 2 x 8, close 40, 6 apart; the time takes the bar's last 38
            model.party = false; await pause(0.8); model.party = true; await pause(0.8)      // fresh, so its controls have not hidden yet
            let spot = NSPoint(x: (width - 568) / 2 + 154 + 161, y: 52)
            // Drags only count in the front window, so come forward for a moment.
            let front = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil); await pause(0.5)
            send(.leftMouseDown, spot); await pause(0.1); send(.leftMouseUp, spot); await pause(0.3)
            front?.activate()
            check(abs(model.time / max(model.duration, 1) - 0.5) < 0.03, "the party screen's bar seeks (to \(Int(100 * model.time / max(model.duration, 1))) %)")
        }
        model.party = false
        check(!model.party, "party screen off")

        // Move a song next to another, then undo.
        if model.shown.count >= 2 {
            let a = model.shown[0], b = model.shown[1], before = model.mood(a)
            model.move(a, nextTo: b)
            check(model.mood(a) == model.mood(b), "move puts a song next to another")
            model.undoMove()
            check(model.mood(a) == before, "undo puts the song back")
        } else { check(false, "move: fewer than two songs") }

        // Bugs found in review. Next in the middle of a song must be heard at once, not minutes later.
        for _ in 0..<3 {
            await pause(2.5); model.next(); await pause(2.5)
            check(model.isPlaying && model.time > 0.8, String(format: "next in mid-song plays at once (%.1f s in)", model.time))
        }
        // A single song plays to its end, stops honestly, and can be played again.
        if let only = model.playing {
            model.query = model.songs[only].title + " " + model.songs[only].artist
            if model.upNext.isEmpty {
                model.seek(model.duration - 4); await pause(2)
                check(model.isPlaying, "a last song is not cut short")
                await pause(3.5)
                check(!model.isPlaying, "stops when nothing follows")
                model.toggle(); await pause(1.5)
                check(model.isPlaying && model.time > 0.5 && model.time < 4, "and plays again from the start")
            }
            model.clearFilters()
        }
        // Leaving a loop by playing something else must not bring the old song back.
        model.findClip()
        _ = await wait(20) { if case .looping = model.clip { true } else { false } }
        model.next(); await pause(1)
        check(model.clip == .none && model.isPlaying && model.time < 3, "next leaves the loop")

        // The mini player in a window of its own.
        let mini = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 340, height: 96), styleMask: [.borderless], backing: .buffered, defer: false)
        mini.isReleasedWhenClosed = false
        mini.contentView = NSHostingView(rootView: MiniPlayer().environment(model))
        mini.orderBack(nil); await pause(1)
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l", "\(mini.windowNumber)", (ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp") + "/mini.png"]
        try? shot.run(); shot.waitUntilExit()
        mini.close()

        // Covers beside the open lyrics still react to the mouse; covers under the panel do not.
        model.clearFilters(); model.panel = .lyrics; await pause(1.2)
        if let v = wallView(), let w = window {
            func over(_ p: CGPoint) -> Int? {
                let at = v.convert(p, to: nil)
                if let e = NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { v.mouseMoved(with: e) }
                return v.lit
            }
            let row = stride(from: 8.0, to: v.bounds.width, by: 24).map { CGPoint(x: $0, y: 60) }
            let free = row.filter { p in !v.covered.contains { $0.contains(p) } }, under = row.filter { p in v.covered.contains { $0.contains(p) } }
            check(free.count > 20 && free.filter { over($0) != nil }.count > free.count / 2, "hover works beside the lyrics (\(free.count) places)")
            check(under.count > 5 && under.allSatisfy { over($0) == nil }, "no hover under the lyrics (\(under.count) places)")
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                NSApp.appearance = NSAppearance(named: look); await pause(0.4)
                let spot = free.first { over($0) != nil }
                check(spot != nil && v.nameContrast > 0.5, "the hovered song's name is readable (\(look == .aqua ? "light" : "dark"))")
                if look == .darkAqua { await hoverShot(v, spot) }
            }
            _ = over(CGPoint(x: -50, y: -50))
        }
        model.panel = nil

        // The seek bar gets the song's shape.
        check(await wait(15) { model.wave.count == 1000 }, "waveform is ready")
        check((model.wave.max() ?? 0) > 0.9 && (model.wave.min() ?? 1) < 0.5, "waveform has loud and quiet parts")
        await shoot("wave", main: true)

        // A song that leaves the folder leaves the wall, and returns with it, while the music goes on.
        let copies = Library.shared.hiddenCopies
        if let gone = model.songs.indices.last(where: { i in i != model.playing && !copies.contains { $0.key == model.songs[i].path || $0.value == model.songs[i].path } }) {
            let from = model.songs[gone].url, away = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), count = model.songs.count
            if !model.isPlaying { model.toggle() }
            let path = model.playing.map { model.songs[$0].path }
            try? FileManager.default.moveItem(at: from, to: away)
            check(await wait(20) { model.songs.count == count - 1 }, "a removed song leaves the wall by itself")
            try? FileManager.default.moveItem(at: away, to: from)
            var blinked = false
            check(await wait(20) { if model.phase != .ready { blinked = true }; return model.songs.count == count }, "a new song appears by itself")
            check(!blinked && model.isPlaying && model.playing.map { model.songs[$0].path } == path, "without a loading screen, and the music goes on")
            check(model.notice?.text.hasPrefix("New on the wall") == true, "and says which one")
            await shoot("new-song", main: false)
        } else { check(false, "a song to remove") }

        // The last song plays on the party screen while another one is removed: its old place no longer exists.
        let fm = FileManager.default, hidden = Library.shared.hiddenCopies
        if let first = model.songs.indices.first(where: { i in !hidden.contains { $0.value == model.songs[i].path } }), let end = model.songs.indices.last, first < end {
            let path = model.songs[end].path, from = model.songs[first].url, away = fm.temporaryDirectory.appending(path: UUID().uuidString), count = model.songs.count
            model.play(end); model.party = true
            check(await wait(5) { model.playing == end }, "last song plays")
            await pause(1)
            try? fm.moveItem(at: from, to: away)
            check(await wait(20) { model.songs.count == count - 1 }, "a song leaves during the party")
            await pause(1)
            check(model.playing.map { model.songs[$0].path } == path && model.isPlaying, "and the party goes on")
            try? fm.moveItem(at: away, to: from)
            _ = await wait(20) { model.songs.count == count }
            model.party = false

            // A second copy of the playing song takes its place on the wall: heart and music stay.
            let liked = model.playing.map(model.isFavourite) ?? false
            if !liked { model.toggleFavourite() }
            let folder = Library.shared.music.appending(path: "00 SelfTest"), copy = folder.appending(path: URL(fileURLWithPath: path).lastPathComponent)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fm.copyItem(atPath: path, toPath: copy.path)
            check(await wait(20) { model.songs.contains { $0.path.contains("/00 SelfTest/") } }, "a second copy is found")
            check(model.playing.map { model.songs[$0].path.contains("/00 SelfTest/") && model.isFavourite($0) } == true && model.isPlaying, "heart and music stay with the song")
            try? fm.removeItem(at: folder)
            check(await wait(20) { !model.songs.contains { $0.path.contains("/00 SelfTest/") } }, "and the copy goes again")
            check(model.playing.map(model.isFavourite) == true, "with the heart still there")
            if !liked { model.toggleFavourite() }
            check(model.playing.map(model.isFavourite) == liked, "heart off removes it from every copy")
        }

        // Settings.
        model.blending = .fade
        for look in [Model.Appearance.light, .dark] {
            model.appearance = look
            let win = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 560, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.title = "Settings"
            win.contentView = NSHostingView(rootView: SettingsView().environment(model))
            win.orderBack(nil); await pause(1)
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", "\(win.windowNumber)", (ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp") + "/settings-\(look.rawValue).png"]
            try? shot.run(); shot.waitUntilExit()
            win.close()
        }
        check(window?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, "dark setting reaches the main window")
        model.appearance = .system

        model.clearFilters()
        if !model.isPlaying { model.toggle() }
        for (how, left) in [(Deck.Blending.none, 3.0), (.fade, 5.0)] {
            model.blending = how
            await pause(1)
            let before = model.playing
            model.seek(model.duration - left); await pause(left - 1)
            if how == .none { check(model.playing == before && model.isPlaying, "play to the end: no early change") }
            else { check(model.playing != before && model.isPlaying, "a 3 s fade starts 3 s before the end") }
            await pause(2.5)
            check(model.playing != before && model.isPlaying && model.time > 0.2, "the next song plays (\(how.rawValue))")
        }
        model.blending = .beat

        model.keepsHistory = false
        await pause(2.5); model.clearHistory(); model.next(); await pause(2.5); model.next()
        check(!model.hasHistory, "no history while it is off")
        model.keepsHistory = true; await pause(2.5); model.next()
        check(model.hasHistory, "history again when it is on")

        // Another music folder with three songs, and back.
        let all = model.songs.count, other = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: other.appending(path: "Music"), withIntermediateDirectories: true)
        for (n, s) in model.songs.suffix(3).enumerated() { try? FileManager.default.copyItem(at: s.url, to: other.appending(path: n == 0 ? "Music" : "").appending(path: s.url.lastPathComponent)) }
        model.useMusicFolder(other)
        check(await wait(20) { model.phase == .ready && !model.scanning }, "another folder is read")
        check(model.songs.count == 3 && model.playing == nil && !model.isPlaying, "only its songs are on the wall, also from a folder called Music")
        model.toggle(); check(await wait(5) { model.isPlaying && model.time > 0.3 }, "and they play")
        let back = Date()
        model.useMusicFolder(Library.usualMusic)
        check(await wait(30) { model.phase == .ready && !model.scanning && model.songs.count == all }, "back in the usual folder")
        check(Date().timeIntervalSince(back) < 4, "without analysing everything again")
        try? FileManager.default.removeItem(at: other)
        if !model.isPlaying { model.toggle() }

        // Sleep timer on, then cancel.
        model.sleep(minutes: 30)
        check(model.sleepAt.map { abs($0.timeIntervalSinceNow - 1800) < 5 } ?? false, "sleep timer set for 30 minutes")
        model.sleep(minutes: nil)
        check(model.sleepAt == nil, "sleep timer cancelled")

        // Next five times, quickly.
        let start = model.playing
        for _ in 0..<5 { model.next() }
        await pause(0.5)
        check(model.playing != start, "next five times changes the song")

        // Clicking through 10 songs, measured.
        await smoothness("clicking 10 songs") {
            for k in 0..<10 {
                let c = covers()                    // builds 1,000 accessibility elements, which is the test's cost, not the app's
                await pause(0.05)
                let t = Date()
                if !c.isEmpty { click(c[k * 7 % c.count]) }
                let clicked = Date().timeIntervalSince(t) * 1000
                await Task.yield()
                print(String(format: "   click %.1f ms, then drawing %.1f ms", clicked, Date().timeIntervalSince(t) * 1000 - clicked))
                await pause(0.3)
            }
        }
        check(model.phase == .ready, "still on the wall after all of it")

        finish(model)
    }

    // MARK: steps

    private static func check(_ ok: Bool, _ what: String) {
        print("\(ok ? "ok" : "FAIL") \(what)")
        if !ok { failed += 1 }
    }

    private static func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return false }
            await pause(0.05)
        }
        return true
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private static func isLooping(_ m: Model) -> Bool { if case .looping = m.clip { return true }; return false }
    private static func isNone(_ m: Model) -> Bool { if case .none = m.clip { return true }; return false }
    private static func isDone(_ m: Model) -> Bool { if case .done = m.health { return true }; return false }

    /// The song whose mood is furthest from `i`.
    private static func farthest(_ i: Int, _ model: Model) -> Int? {
        let m = model.mood(i)
        return model.songs.indices.max { a, b in
            let da = model.mood(a) - m, db = model.mood(b) - m
            return da.x * da.x + da.y * da.y < db.x * db.x + db.y * db.y
        }
    }

    /// Times the display frames while `body` runs and prints the median and worst gap.
    private static func smoothness(_ label: String, _ body: () async -> Void) async {
        guard let view = window?.contentView else { return check(false, "smoothness: no window") }
        let t = FrameTicker()
        let l = view.displayLink(target: t, selector: #selector(FrameTicker.tick(_:)))
        l.add(to: .main, forMode: .common)
        await body()
        l.invalidate()
        let gaps = t.gaps.sorted()
        guard !gaps.isEmpty else { return check(false, "smoothness \(label): no frames") }
        print(String(format: "ok smoothness %@: %d gaps, median %.1f ms, worst %.1f ms", label, gaps.count, gaps[gaps.count / 2], gaps.last ?? 0))
    }

    // MARK: window and events

    private static func hoverShot(_ v: WallView, _ spot: CGPoint?) async {
        guard let w = window, let spot, let dir = ProcessInfo.processInfo.environment["SHOTS"],
              let e = NSEvent.mouseEvent(with: .mouseMoved, location: v.convert(CGPoint(x: spot.x, y: 300), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        v.mouseMoved(with: e); await pause(0.3)
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); shot.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", dir + "/hover.png"]
        try? shot.run(); shot.waitUntilExit()
    }

    private static func wallView() -> WallView? {
        func find(_ v: NSView) -> WallView? {
            if let w = v as? WallView { return w }
            return v.subviews.lazy.compactMap(find).first
        }
        return window?.contentView.flatMap(find)
    }

    /// Cover rectangles in window coordinates, from the wall's accessibility elements.
    private static func covers() -> [NSRect] {
        guard let w = window, let kids = wallView()?.accessibilityChildren() else { return [] }
        return kids.compactMap { ($0 as? NSAccessibilityElement).map { w.convertFromScreen($0.accessibilityFrame()) } }
    }

    private static func focusWall() {
        guard let w = window, let v = wallView() else { return }
        w.makeFirstResponder(v)
    }

    private static func click(_ r: NSRect) {
        let p = NSPoint(x: r.midX, y: r.midY)
        send(.leftMouseDown, p)
        send(.leftMouseUp, p)
    }

    private static func send(_ type: NSEvent.EventType, _ p: NSPoint) {
        guard let w = window, let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        w.sendEvent(e)
    }

    private static func key(_ code: UInt16, _ chars: String) {
        guard let w = window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        w.sendEvent(e)
    }

    /// Pictures of the window itself, in dark (and light for the main view), at two sizes.
    private static func shoot(_ name: String, main: Bool) async {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"], let w = window else { return }
        for size in [NSSize(width: 1440, height: 900), NSSize(width: 900, height: 600)] {
            w.setContentSize(size)
            await pause(0.6)
            for look in (main ? [NSAppearance.Name.darkAqua, .aqua] : [.darkAqua]) {
                NSApp.appearance = NSAppearance(named: look)
                await pause(0.3)
                let file = "\(name)-\(look == .aqua ? "light" : "dark")-\(Int(size.width))x\(Int(size.height)).png"
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", "\(dir)/\(file)"]
                var ok = false
                if (try? p.run()) != nil { p.waitUntilExit(); ok = p.terminationStatus == 0 }
                check(ok && FileManager.default.fileExists(atPath: "\(dir)/\(file)"), "picture \(file)")
            }
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        w.setContentSize(NSSize(width: 1440, height: 900))
        await pause(0.4)
    }

    // MARK: end

    private static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }

    private static func finish(_ model: Model) -> Never {
        print(String(format: "ok memory: %.0f MB resident", residentMB()))
        print(failed == 0 ? "all passed" : "\(failed) FAILED")
        exit(failed == 0 ? 0 : 1)
    }
}

/// Counts display frames. A plain class so the display link can call it.
private final class FrameTicker: NSObject {
    var last = 0.0
    var gaps: [Double] = []
    @objc func tick(_ link: CADisplayLink) {
        if last > 0 { gaps.append((link.timestamp - last) * 1000) }
        last = link.timestamp
    }
}
#endif
