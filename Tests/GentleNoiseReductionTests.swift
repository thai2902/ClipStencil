import Foundation

@main
struct GentleNoiseReductionTests {
    static func main() {
        for sampleRate in [16_000.0, 44_100.0, 48_000.0] {
            var filter = GentleNoiseReduction(sampleRate: sampleRate)
            let quiet = Float(0.0008)
            for _ in 0..<Int(sampleRate) {
                let gain = filter.gain(forPeak: quiet)
                precondition(gain >= 0.63 && gain <= 1)
            }
            let noiseGain = filter.gain(forPeak: quiet)
            precondition(noiseGain >= 0.63 && noiseGain < 0.67)

            for amplitude: Float in [0.007, 0.025, 0.12, 0.8, 1] {
                precondition(filter.gain(forPeak: amplitude) == 1)
            }

            let next = filter.gain(forPeak: quiet)
            precondition(next > 0.99)
            for _ in 0..<Int(sampleRate / 10) {
                _ = filter.gain(forPeak: quiet)
            }
            precondition(filter.gain(forPeak: quiet) > 0.63)
            precondition(filter.gain(forPeak: 0.025) == 1)
        }
        print("PASS: bounded noise attenuation, unchanged speech peaks, and smooth gain recovery")
    }
}
