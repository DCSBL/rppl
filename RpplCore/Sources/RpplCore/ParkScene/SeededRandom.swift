/// The same numbers for the same seed, on every device.
public struct SeededRandom: Sendable {
    private var state: UInt32

    public init(seed: UInt32) { state = seed }

    /// 0..<1
    public mutating func next() -> Double {
        state = (state ^ state >> 15) &* 2_246_822_519 &+ 3_266_489_917
        return Double((state ^ state >> 13) >> 8) / 16_777_216
    }
}
