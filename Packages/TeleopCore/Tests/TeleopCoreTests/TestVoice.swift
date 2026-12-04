@testable import TeleopCore

/// The spoken-move numbers the rule tests run with. A test names one here, never a literal of its own.
enum TestVoice {
    /// The SO-101 in the S4 simulator, the numbers of `so101-s4-sim.json`.
    static let so101 = VoiceProfile(
        littleM: 0.01, againM: 0.005, maxStepM: 0.03, arriveToleranceM: 0.002, timeFactor: 3, unmeasuredWaitS: 0.5,
        nearTargetM: 0.1, closeLimitS: 6, openLimitS: 4, jawStill: 0.5, jawStillS: 0.6)

    /// Bench arm B, the numbers of `bench-arm-b.json` and of the format tests' sample: "a little" is 1.5 cm there.
    static let benchB = VoiceProfile(
        littleM: 0.015, againM: 0.01, maxStepM: 0.04, arriveToleranceM: 0.003, timeFactor: 2.5,
        unmeasuredWaitS: 0.6, nearTargetM: 0.08, closeLimitS: 5, openLimitS: 3, jawStill: 0.3, jawStillS: 0.5)

    static let all: [(name: String, voice: VoiceProfile)] = [("SO-101", so101), ("bench arm B", benchB)]
}
