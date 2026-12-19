import Foundation

/// Turns features into calm...energetic and sad...happy, both roughly 0...1.
/// The weights were fitted to the owner's own playlists (party, sad, lofi, gym, techno), so
/// "happy" means what they mean by it. Held-out check: party above sad 92%, party above techno 88%.
public enum Mood {
    static let mean: [Float] = [-14.1139, 11.4231, 0.0318, 2.3340, 119.8206, 0.5943, 11.0269, 0.0498, 0.4217, -0.0158]
    static let spread: [Float] = [4.1361, 5.8064, 0.0146, 0.5176, 26.7613, 0.1677, 0.5732, 0.0373, 0.1543, 0.1465]
    static let energyWeights: [Float] = [-0.0394, 0.0638, 0.2418, 0.0031, 0.0141, 0.0356, 0.0316, -0.0199, 0.0142, 0.0116, 0.5420]
    static let happyWeights: [Float] = [-0.0453, 0.0408, 0.1177, 0.0110, -0.0218, -0.0390, -0.0064, 0.0262, -0.0226, -0.0300, -0.0239, 0.0348, 0.0155, 0.0151, -0.0606, -0.0737, -0.0284, -0.0344, -0.0033, -0.0033, 0.0016, 0.5097]

    public static func raw(_ f: Features) -> (energy: Float, happy: Float) {
        let z = zip(f.vector, zip(mean, spread)).map { max(-3, min(3, ($0 - $1.0) / $1.1)) }
        let curved = z + [2, 6, 7, 8, 1].map { z[$0] * z[$0] }
            + [(2, 7), (2, 8), (2, 5), (5, 8), (2, 0), (9, 2)].map { z[$0.0] * z[$0.1] } + [1]
        return (dot(z + [1], energyWeights), dot(curved, happyWeights))
    }

    /// Places within this library: mostly rank, so 1,000 songs fill the map instead of piling up in the middle.
    public static func spread(_ v: [Float]) -> [Float] {
        guard v.count > 1 else { return v.map { _ in 0.5 } }
        let lo = v.min()!, range = max(v.max()! - lo, 1e-6)
        var out = v
        for (rank, i) in v.indices.sorted(by: { v[$0] < v[$1] }).enumerated() {
            out[i] = 0.75 * Float(rank) / Float(v.count - 1) + 0.25 * (v[i] - lo) / range
        }
        return out
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
}
