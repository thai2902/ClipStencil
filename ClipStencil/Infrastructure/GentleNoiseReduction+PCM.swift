import AVFoundation

extension GentleNoiseReduction {
    mutating func apply(to buffer: AVAudioPCMBuffer) {
        if let samples = buffer.floatChannelData {
            apply(samples, buffer: buffer, normalized: { $0 }, attenuated: { $0 * $1 })
        } else if let samples = buffer.int16ChannelData {
            apply(samples, buffer: buffer, normalized: { Float($0) / 32_768 },
                  attenuated: { Int16(Double($0) * Double($1)) })
        } else if let samples = buffer.int32ChannelData {
            apply(samples, buffer: buffer, normalized: { Float($0) / 2_147_483_648 },
                  attenuated: { Int32(Double($0) * Double($1)) })
        }
    }

    private mutating func apply<Sample>(
        _ samples: UnsafePointer<UnsafeMutablePointer<Sample>>,
        buffer: AVAudioPCMBuffer,
        normalized: (Sample) -> Float,
        attenuated: (Sample, Float) -> Sample
    ) {
        let channels = Int(buffer.format.channelCount)
        let stride = buffer.stride
        for frame in 0..<Int(buffer.frameLength) {
            let index = frame * stride
            var peak: Float = 0
            for channel in 0..<channels {
                let sample = normalized(samples[channel][index])
                if sample.isFinite { peak = max(peak, abs(sample)) }
            }
            let gain = gain(forPeak: peak)
            if gain < 1 {
                for channel in 0..<channels {
                    samples[channel][index] = attenuated(samples[channel][index], gain)
                }
            }
        }
    }
}
