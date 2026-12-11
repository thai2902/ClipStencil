import Foundation

struct GentleNoiseReduction {
    let sampleRate: Double
    private let detectorDecay: Float
    private let gainDecay: Float
    private let minimumGain: Float = 0.63
    private var envelope: Float = 0
    private var gain: Float = 1

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        detectorDecay = Float(exp(-1 / (0.04 * sampleRate)))
        gainDecay = Float(exp(-1 / (0.09 * sampleRate)))
    }

    mutating func gain(forPeak peak: Float) -> Float {
        envelope = max(peak, envelope * detectorDecay)
        // Leave speech transients at unity and gently turn down only low-level sound.
        let activity = min(1, max(0, (envelope - 0.0012) / (0.006 - 0.0012)))
        let target = minimumGain + (1 - minimumGain) * activity * activity * (3 - 2 * activity)
        gain = target >= gain ? target : target + (gain - target) * gainDecay
        return gain
    }
}
