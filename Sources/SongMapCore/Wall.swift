import CoreGraphics

/// Packs covers edge to edge. Rows run happiest to saddest; inside a row, calm to energetic.
/// Blocks (now playing, side labels) are snapped to whole rows and the covers flow around them.
public struct Wall {
    public var tiles: [CGRect] = []       // same order as the songs passed in
    public var playing: CGRect = .zero
    public var calm: CGRect = .zero
    public var energetic: CGRect = .zero

    public init() {}

    /// `mood` is (energy, happy) per song. `playing` is the index shown as the big block, not as a tile.
    public init(size: CGSize, mood: [SIMD2<Float>], playing current: Int?) {
        tiles = Array(repeating: .zero, count: mood.count)
        let others = mood.indices.filter { $0 != current }
        guard size.width > 300, size.height > 200 else { return }

        // Fewest rows (largest covers) that still fit everyone.
        var rows = max(1, Int((size.height / 150).rounded(.up)))
        var spans: [[ClosedRange<CGFloat>]] = []
        while true {
            let h = size.height / CGFloat(rows)
            place(size, h, rows, current.map { mood[$0] })
            spans = (0..<rows).map { free(row: $0, h, size.width) }
            let room = spans.joined().reduce(0) { $0 + Int(($1.upperBound - $1.lowerBound) / h) }
            if room >= others.count || h < 12 { break }
            rows += 1
        }

        let h = size.height / CGFloat(rows)
        let flat = spans.enumerated().flatMap { r, s in s.map { (row: r, span: $0) } }
        let total = flat.reduce(0) { $0 + $1.span.upperBound - $1.span.lowerBound }
        let order = others.sorted { (mood[$0].y, $0) > (mood[$1].y, $1) }
        var taken = 0, width: CGFloat = 0, next = 0
        for r in 0..<rows {
            var counts: [(ClosedRange<CGFloat>, Int)] = []
            for (_, span) in flat[next...].prefix(while: { $0.row == r }) {
                width += span.upperBound - span.lowerBound
                let until = Int((CGFloat(order.count) * width / total).rounded())
                counts.append((span, until - taken)); taken = until; next += 1
            }
            let n = counts.reduce(0) { $0 + $1.1 }
            var row = order[(taken - n)..<taken].sorted { (mood[$0].x, $0) < (mood[$1].x, $1) }[...]
            for (span, n) in counts where n > 0 {
                let w = (span.upperBound - span.lowerBound) / CGFloat(n)
                for k in 0..<n { tiles[row.removeFirst()] = CGRect(x: span.lowerBound + CGFloat(k) * w, y: CGFloat(r) * h, width: w, height: h) }
            }
        }
    }

    private mutating func place(_ size: CGSize, _ h: CGFloat, _ rows: Int, _ mood: SIMD2<Float>?) {
        let side: CGFloat = 46
        let tall = CGFloat(min(rows, max(1, Int((210 / h).rounded(.up))))) * h
        let top = (CGFloat(rows) * h - tall) / 2
        let y = (top / h).rounded() * h
        calm = CGRect(x: 0, y: y, width: side, height: tall)
        energetic = CGRect(x: size.width - side, y: y, width: side, height: tall)
        guard let mood else { playing = .zero; return }
        let high = CGFloat(min(rows, max(1, Int((270 / h).rounded(.up))))) * h
        let wide = min(high + 320, size.width - 2 * side)
        let x = side + (size.width - 2 * side - wide) * CGFloat(mood.x)
        let row = ((CGFloat(rows) * h - high) / h * CGFloat(1 - mood.y)).rounded()
        playing = CGRect(x: x, y: row * h, width: wide, height: high)
    }

    private func free(row: Int, _ h: CGFloat, _ width: CGFloat) -> [ClosedRange<CGFloat>] {
        let mid = (CGFloat(row) + 0.5) * h
        var out: [ClosedRange<CGFloat>] = [], x: CGFloat = 0
        for b in [calm, playing, energetic] where b.width > 0 && b.minY < mid && b.maxY > mid {
            if b.minX - x >= h * 0.6 { out.append(x...b.minX) }
            x = b.maxX
        }
        if width - x >= h * 0.6 { out.append(x...width) }
        return out
    }
}

/// What plays next: the closest song not heard yet, then the closest to that one, and so on.
public func journey(from start: Int, mood: [SIMD2<Float>], heard: Set<Int>, count: Int) -> [Int] {
    var heard = heard.union([start]), at = start, out: [Int] = []
    while out.count < count {
        guard let n = mood.indices.lazy.filter({ !heard.contains($0) }).min(by: { gap(mood[$0], mood[at]) < gap(mood[$1], mood[at]) }) else { break }
        out.append(n); heard.insert(n); at = n
    }
    return out
}
/// A way from one mood to another: evenly spaced stops, each the nearest song not used yet. Ends on `to`.
public func route(from: Int, to: Int, mood: [SIMD2<Float>]) -> [Int] {
    guard from != to else { return [] }
    let far = gap(mood[from], mood[to]).squareRoot()
    let steps = min(mood.count - 1, max(3, Int((far * 12).rounded())))
    var used: Set<Int> = [from, to], out: [Int] = []
    for k in 1..<max(1, steps) {
        let at = mood[from] + (mood[to] - mood[from]) * Float(k) / Float(steps)
        guard let n = mood.indices.lazy.filter({ !used.contains($0) }).min(by: { gap(mood[$0], at) < gap(mood[$1], at) }) else { break }
        used.insert(n); out.append(n)
    }
    return out + [to]
}

private func gap(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { let d = a - b; return (d * d).sum() }
