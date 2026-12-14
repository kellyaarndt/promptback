import Foundation

/// Makes speech louder than it was generated, for the volume slider's range above 100%.
public enum Loudness {
    /// Multiplies `samples` by `gain`. Peaks that would pass the knee are rounded off
    /// smoothly toward full scale instead of clipping, which would crackle.
    public static func boost(_ samples: [Float], gain: Float, knee: Float = 0.85) -> [Float] {
        guard gain > 1 else { return samples }
        let room = 1 - knee
        return samples.map { s in
            let v = s * gain
            let a = abs(v)
            guard a > knee else { return v }
            let limited = knee + room * Float(tanh(Double((a - knee) / room)))
            return v < 0 ? -limited : limited
        }
    }
}
