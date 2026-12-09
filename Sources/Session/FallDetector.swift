import Foundation

/// Finds the phone falling off the bed in one window's accel envelope: free fall, then an impact.
/// A port of `fall_landing` in `analysis/somnya_analyze/autostop.py`; change the two together.
///
/// The envelope is gravity-removed, so a phone in free fall reads about 1 g (it isn't feeling
/// gravity) and a landing reads several g. Lifting or rolling the phone never holds near 1 g,
/// which is why the free-fall stage is required and not just the spike: on 37 nights (Nov–Dec
/// 2026) the pair fired only on the one real fall. The barometer was tried for the height lost
/// and drifted more within two minutes than a bed is high.
enum FallDetector {
    /// Free fall: the envelope at or above this…
    static let freeFallG = 0.8
    /// …for this many samples in a row (0.125 s at 32 Hz, a 7 cm drop). A fall off the bed held
    /// it for about 0.3 s.
    static let freeFallSamples = 4
    /// Impact: a sample at or above this…
    static let impactG = 2.5
    /// …within this many samples after free fall was seen (0.5 s at 32 Hz). The two recorded
    /// landings were 6.4 g and 12.9 g.
    static let impactWithinSamples = 16

    /// Seconds into the window where the phone landed, or nil if it didn't fall.
    static func landing(in envelope: [Double], hz: Double) -> Double? {
        guard hz > 0 else { return nil }
        var run = 0
        for (i, v) in envelope.enumerated() {
            run = v >= freeFallG ? run + 1 : 0
            guard run >= freeFallSamples else { continue }
            let end = min(envelope.count, i + 1 + impactWithinSamples)
            if let hit = envelope[i..<end].firstIndex(where: { $0 >= impactG }) {
                return Double(hit) / hz
            }
        }
        return nil
    }
}
