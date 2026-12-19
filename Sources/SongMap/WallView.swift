import AppKit
import SongMapCore
import SwiftUI

/// The covers. One Core Animation layer each, so moving a thousand of them is the graphics chip's job.
struct WallCovers: NSViewRepresentable {
    let wall: Wall
    let model: Model
    var covered: [CGRect] = []                      // where a panel lies over the covers
    func makeNSView(context: Context) -> WallView { WallView(model) }
    func updateNSView(_ v: WallView, context: Context) { v.covered = covered; v.show(wall, shown: model.shown, playing: model.playing, picked: model.picked, route: model.route, travelling: model.travelling) }
}

final class WallView: NSView {
    private let model: Model
    private var covers: [CALayer] = []
    private var paths: [String] = []                  // song paths the covers were built for
    private var frames: [(song: Int, rect: CGRect)] = []
    private var picked: Set<Int> = [], route: [Int] = [], bordered: [Int] = [], travelling = false
    private var generation = 0                        // a rebuild makes the older image loads stale
    private let top = CALayer(), shade = CALayer(), card = CALayer(), plate = CALayer(), label = CATextLayer(), box = CAShapeLayer()
    private var red = Look.red.cgColor
    private(set) var lit: Int?
    private var sides: (calm: CGRect, energetic: CGRect) = (.zero, .zero)      // drawn above the covers
    #if SELFTEST
    /// How far the name stands out from its plate, 0...1.
    var nameContrast: CGFloat {
        guard let text = label.string as? NSAttributedString, text.length > 0, let ink = text.attribute(.foregroundColor, at: 0, effectiveRange: nil),
              let i = NSColor(cgColor: ink as! CGColor)?.usingColorSpace(.sRGB), let p = plate.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB) else { return 0 }
        return abs(i.brightnessComponent - p.brightnessComponent)
    }
    #endif
    private var down: CGPoint?, dragging = false
    private var elements: [NSAccessibilityElement]?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    init(_ model: Model) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        quietly {
            top.zPosition = 10
            card.contentsGravity = .resizeAspectFill; card.masksToBounds = true; card.borderWidth = 2
            plate.borderWidth = 2
            label.truncationMode = .end
            box.lineWidth = 3
            shade.backgroundColor = NSColor.black.cgColor
            plate.addSublayer(label); top.addSublayer(card); top.addSublayer(plate); top.addSublayer(box)
            card.isHidden = true; plate.isHidden = true; box.isHidden = true
        }
        layer?.addSublayer(shade); layer?.addSublayer(top)
        build()
        tint()
        setAccessibilityRole(.group); setAccessibilityLabel("Songs by mood")
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    /// Arrow keys and space should work at once, not type into the search box.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(self) }
    }

    override func viewDidChangeEffectiveAppearance() { tint(); light(nil) }
    override func layout() { super.layout(); quietly { shade.frame = bounds } }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
    }

    /// CGColors do not follow light and dark by themselves, so resolve them in this view's appearance.
    private func tint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            red = Look.red.cgColor
            quietly {
                card.borderColor = red; plate.borderColor = red; box.strokeColor = red
                box.fillColor = Look.red.withAlphaComponent(0.16).cgColor
                plate.backgroundColor = NSColor(Look.paper).cgColor
                label.foregroundColor = NSColor(Look.ink).cgColor
                shade.opacity = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.18 : 0
                for i in bordered { covers[i].borderColor = red }
            }
        }
    }

    var covered: [CGRect] = []

    private func build() {
        // Covers already on screen keep their picture, so a new song does not make the whole wall blink.
        let had = Dictionary(zip(paths, covers.map(\.contents)), uniquingKeysWith: { a, _ in a })
        generation += 1
        let made = generation
        paths = model.songs.map(\.path)
        quietly {
            covers = model.songs.map { s in
                let l = CALayer()
                l.backgroundColor = CGColor(srgbRed: CGFloat(s.color[0]), green: CGFloat(s.color[1]), blue: CGFloat(s.color[2]), alpha: 1)
                l.contents = had[s.path] ?? nil
                l.isHidden = true; l.minificationFilter = .trilinear; l.isOpaque = true
                layer?.insertSublayer(l, below: shade)
                return l
            }
        }
        // 128 px is sharp at 64 pt, the size a tile has in a full-screen window. All of them take about 65 MB.
        let urls = paths.map { Library.shared.coverURL($0) }
        Task.detached(priority: .userInitiated) { [weak self] in
            for start in stride(from: 0, to: urls.count, by: 96) {
                let range = start..<min(start + 96, urls.count)
                let images = await withTaskGroup(of: (Int, CGImage?).self) { g in
                    for i in range { g.addTask { (i, (try? Data(contentsOf: urls[i])).flatMap { Library.thumbnail($0, 128) }) } }
                    return await g.reduce(into: [(Int, CGImage?)]()) { $0.append($1) }
                }
                await MainActor.run { [weak self] in
                    guard let self, made == self.generation else { return }
                    self.quietly { for (i, image) in images { self.covers[i].contents = image; self.crop(self.covers[i]) } }
                }
            }
        }
    }

    /// Centre-crop through contentsRect: cheaper than a mask on every layer.
    private func crop(_ l: CALayer) {
        guard let c = l.contents, l.bounds.height > 0 else { return }
        let image = c as! CGImage
        let want = l.bounds.width / l.bounds.height, have = CGFloat(image.width) / CGFloat(image.height)
        l.contentsRect = have > want
            ? CGRect(x: (1 - want / have) / 2, y: 0, width: want / have, height: 1)
            : CGRect(x: 0, y: (1 - have / want) / 2, width: 1, height: have / want)
    }

    func show(_ wall: Wall, shown: [Int], playing: Int?, picked: Set<Int>, route: [Int], travelling: Bool) {
        sides = (wall.calm, wall.energetic)
        if model.songs.map(\.path) != paths {
            covers.forEach { $0.removeFromSuperlayer() }; build()
            frames = []; self.route = []; bordered = []
        }
        let new = zip(shown, wall.tiles).filter { $0.0 != playing }.map { (song: $0.0, rect: $0.1) }
        let moved = new.count != frames.count || zip(new, frames).contains { $0.song != $1.song || $0.rect != $1.rect }
        let still = frames.isEmpty || inLiveResize || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if moved {
            frames = new; elements = nil; light(nil)
            let visible = Set(new.map(\.song))
            CATransaction.begin()
            CATransaction.setDisableActions(still)
            CATransaction.setAnimationDuration(Look.moveTime)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1))
            for (i, rect) in new {
                let l = covers[i]
                let place = { l.bounds = CGRect(x: 0, y: 0, width: max(1, rect.width - 1), height: max(1, rect.height - 1)); l.position = CGPoint(x: rect.midX, y: rect.midY); self.crop(l) }
                if l.isHidden { quietly { place(); l.isHidden = false } } else { place() }
            }
            quietly { for i in covers.indices where !visible.contains(i) { covers[i].isHidden = true } }
            CATransaction.commit()
        }
        if moved || picked != self.picked { dim(picked) }
        if route != self.route { self.route = route; outline() }
        if travelling != self.travelling { self.travelling = travelling; window?.invalidateCursorRects(for: self) }
        self.picked = picked
    }

    private func dim(_ keep: Set<Int>) {
        quietly { for (i, _) in frames { covers[i].opacity = keep.isEmpty || keep.contains(i) ? 1 : 0.28 } }
    }

    /// Songs on the way to the destination get a red border; the destination (last) gets the thicker one.
    private func outline() {
        quietly {
            for i in bordered { covers[i].borderWidth = 0 }
            for (k, i) in route.enumerated() { covers[i].borderWidth = k == route.count - 1 ? 5 : 3; covers[i].borderColor = red }
        }
        bordered = route
    }

    override func resetCursorRects() { if travelling { addCursorRect(bounds, cursor: .crosshair) } }

    // MARK: the lit cover (mouse or arrow keys)

    private func song(at p: CGPoint) -> Int? { frames.first { $0.rect.contains(p) }?.song }

    private func light(_ i: Int?) {
        guard i != lit || i == nil else { return }
        lit = i
        quietly {
            guard let i, let r = frames.first(where: { $0.song == i })?.rect else { card.isHidden = true; plate.isHidden = true; return }
            let side = max(112, r.height * 1.25)
            let y = min(max(0, r.midY - side / 2), bounds.height - side - 30)
            let band = CGRect(x: 0, y: y, width: bounds.width, height: side + 30)
            let left = band.intersects(sides.calm) ? sides.calm.maxX : 0, right = band.intersects(sides.energetic) ? sides.energetic.minX : bounds.width
            let c = CGRect(x: min(max(left, r.midX - side / 2), right - side), y: y, width: side, height: side)
            card.contents = covers[i].contents; card.backgroundColor = covers[i].backgroundColor; card.frame = c
            let s = model.songs[i], scale = window?.backingScaleFactor ?? 2
            let text = NSAttributedString(string: s.artist.isEmpty ? s.title : "\(s.title), \(s.artist)", attributes: [.font: Look.nsFont(13, "W6"), .foregroundColor: label.foregroundColor as Any])     // the layer's own colour does not reach attributed text
            let w = min(ceil(text.size().width) + 22, min(420, bounds.width))
            label.contentsScale = scale; label.string = text
            plate.frame = CGRect(x: min(max(left, c.midX - w / 2), right - w), y: c.maxY, width: w, height: 30)
            label.frame = CGRect(x: 10, y: 6, width: w - 20, height: 20)
            card.isHidden = false; plate.isHidden = false
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        light(model.party || covered.contains { $0.contains(p) } ? nil : song(at: p))
    }
    override func mouseExited(with e: NSEvent) { light(nil) }

    // MARK: click chooses, drag picks a group

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        down = convert(e.locationInWindow, from: nil); dragging = false
    }
    private func inBox(_ r: CGRect) -> Set<Int> { Set(frames.filter { $0.rect.intersects(r) }.map(\.song)) }
    private func rect(to p: CGPoint) -> CGRect {
        let d = down ?? p
        return CGRect(x: min(d.x, p.x), y: min(d.y, p.y), width: abs(d.x - p.x), height: abs(d.y - p.y))
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil), r = rect(to: p)
        guard !model.travelling, dragging || max(r.width, r.height) > 5 else { return }
        dragging = true
        light(nil); dim(inBox(r))
        quietly { box.path = CGPath(rect: r, transform: nil); box.isHidden = false }
    }
    override func mouseUp(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        quietly { box.isHidden = true }
        if dragging { picked = []; dim([]); model.picked = inBox(rect(to: p)); dim(model.picked) }
        else if let i = song(at: p) { model.choose(i) }
        down = nil; dragging = false
    }

    // MARK: keyboard

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 49: model.toggle()
        case 36, 76: if let lit { model.choose(lit) }
        case 53: if model.travelling { model.cancelTravel() } else { model.picked = []; light(nil) }
        case 123: step(-1, 0)
        case 124: step(1, 0)
        case 125: step(0, 1)
        case 126: step(0, -1)
        default: super.keyDown(with: e)
        }
    }
    private func step(_ dx: CGFloat, _ dy: CGFloat) {
        guard let from = frames.first(where: { $0.song == lit })?.rect else {
            light(frames.min { hypot($0.rect.midX - bounds.midX, $0.rect.midY - bounds.midY) < hypot($1.rect.midX - bounds.midX, $1.rect.midY - bounds.midY) }?.song); return
        }
        let ahead = frames.compactMap { f -> (Int, CGFloat)? in
            let x = f.rect.midX - from.midX, y = f.rect.midY - from.midY, along = x * dx + y * dy, off = abs(x * dy) + abs(y * dx)
            return along > 1 ? (f.song, along + 3 * off) : nil
        }
        if let n = ahead.min(by: { $0.1 < $1.1 })?.0 {
            light(n)
            AccessibilityNotification.Announcement("\(model.songs[n].title), \(model.songs[n].artist)").post()
        }
    }

    // MARK: VoiceOver

    private final class Cover: NSAccessibilityElement {
        var press: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { press(); return true }
    }
    override func accessibilityChildren() -> [Any]? {
        if let elements { return elements }
        let made = frames.map { f -> NSAccessibilityElement in
            let c = Cover(), s = model.songs[f.song]
            c.setAccessibilityRole(.button); c.setAccessibilityParent(self)
            c.setAccessibilityLabel(s.artist.isEmpty ? s.title : "\(s.title), \(s.artist)")
            c.setAccessibilityFrameInParentSpace(CGRect(x: f.rect.minX, y: bounds.height - f.rect.maxY, width: f.rect.width, height: f.rect.height))
            c.press = { [weak self] in self?.model.choose(f.song) }
            return c
        }
        elements = made
        return made
    }
}
