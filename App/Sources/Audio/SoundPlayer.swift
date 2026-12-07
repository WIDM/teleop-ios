import AVFoundation
import TeleopCore

protocol SoundPlaying: AnyObject {
    func play(_ sound: Sound)
}

/// What `CueAudioSession` sets on the audio session: the device's own (`DeviceAudioSession`), or a test's.
protocol CueSessionSetting: AnyObject {
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws
    func setActive(_ active: Bool) throws
    /// Lets haptics and system sounds play while the microphone takes audio.
    func setAllowHapticsAndSystemSoundsDuringRecording(_ allow: Bool) throws
}

/// What the launch's choice of the recording category answers: whether recording was set, and whether haptics were let
/// play while recording (false when that call threw or was not made).
struct LaunchAudio: Equatable {
    var recording: Bool
    var hapticsWhileRecording: Bool
}

/// The device's shared audio session.
final class DeviceAudioSession: CueSessionSetting {
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        try AVAudioSession.sharedInstance().setCategory(category, mode: mode, options: options)
    }

    func setActive(_ active: Bool) throws {
        try AVAudioSession.sharedInstance().setActive(active)
    }

    func setAllowHapticsAndSystemSoundsDuringRecording(_ allow: Bool) throws {
        try AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(allow)
    }
}

/// The app's audio session: playback, so the ring switch on silent does not mute the cues, mixed with other audio.
/// Voice selection temporarily adds microphone input after explicit permission. With either voice switch (voice fine
/// control or the voice check's test switch) stored on at launch, the recording category instead (`recordAtLaunch`), or playback when that cannot be set.
/// Activating it can block, so it happens off the main queue, once, when the players are made at launch. With the cues
/// quiet (the unit-test host, any launch with `-quietCues YES`, as the UI tests do) no player is made, so nothing here
/// runs.
enum CueAudioSession {
    private static var configured = false
    private static let queue = DispatchQueue(label: "CueAudioSession")
    /// Set on the main queue, used on `queue`; every call of this type goes to it, `prepareRecording` and
    /// `reactivate` included.
    private static var session: CueSessionSetting = DeviceAudioSession()
    /// Set at launch before the players are made, when the voice check's switch is stored on. Main queue only.
    private static var recordingAnswer: ((LaunchAudio) -> Void)?

    static func activate() {
        guard !configured else { return }
        configured = true
        let session = session
        let answer = recordingAnswer
        recordingAnswer = nil
        queue.async {
            if let answer {
                var haptics = false
                do {
                    try session.setCategory(
                        .playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
                    // Without it the system may silence the haptics while the microphone takes audio. Only lets them
                    // play; a throw changes nothing else of the launch.
                    haptics = (try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)) != nil
                    try session.setActive(true)
                    let set = haptics
                    DispatchQueue.main.async { answer(LaunchAudio(recording: true, hapticsWhileRecording: set)) }
                    return
                } catch {
                    let set = haptics
                    DispatchQueue.main.async { answer(LaunchAudio(recording: false, hapticsWhileRecording: set)) }
                }
            }
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
    }

    /// A voice switch is stored on (voice fine control or the voice check's): the first `activate` sets the recording
    /// category (`.playAndRecord`, speaker as default output, as `prepareRecording`) with haptics let play while
    /// recording, and if that fails playback, as without a switch. `answer` runs on the main queue with whether
    /// recording was set and whether haptics were let play. Call it at launch, before the players are made.
    static func recordAtLaunch(_ answer: @escaping (LaunchAudio) -> Void) {
        recordingAnswer = answer
    }

    /// Tests: sets on `setting` from now on (nil: the device's session again), as before the first `activate`.
    /// Call it with no change pending (`afterPendingChanges`).
    static func useForTests(_ setting: CueSessionSetting?) {
        session = setting ?? DeviceAudioSession()
        configured = false
        recordingAnswer = nil
    }

    /// Tests: `done` runs on the main queue once every call asked for so far has been made.
    static func afterPendingChanges(_ done: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: done) }
    }

    static func prepareRecording(_ completion: @escaping (Bool) -> Void) {
        configured = true
        let session = session
        queue.async {
            let ready: Bool
            do {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
                try session.setActive(true)
                ready = true
            } catch { ready = false }
            DispatchQueue.main.async { completion(ready) }
        }
    }

    /// After an interruption (a call, Siri) the session is made active again; the sound engine restarts itself at
    /// the next sound.
    static func reactivate() {
        guard configured else { return }
        let session = session
        queue.async { try? session.setActive(true) }
    }
}

/// The voice check's one say in the audio session, behind a protocol so tests decide the answer.
protocol VoiceCheckAudioSession: AnyObject {
    /// Called once at launch, before the players are made, when the switch is stored on. `answer` runs on the main
    /// queue with whether the recording category was set (false means recording was unavailable and playback was
    /// attempted) and whether haptics were let play while recording.
    func recordAtLaunch(_ answer: @escaping (LaunchAudio) -> Void)
}

/// The device's session (`CueAudioSession`): the players' first `activate` sets the category.
final class CueAudioCategory: VoiceCheckAudioSession {
    func recordAtLaunch(_ answer: @escaping (LaunchAudio) -> Void) {
        CueAudioSession.recordAtLaunch(answer)
    }
}

/// With the cues quiet (the unit-test host, any launch with `-quietCues YES`, as the UI tests do) no player is made and
/// nothing sets the session; the recording answer is taken as set, so the check can be used there. No haptics option is
/// set, so none is reported.
final class QuietCueAudio: VoiceCheckAudioSession {
    func recordAtLaunch(_ answer: @escaping (LaunchAudio) -> Void) {
        answer(LaunchAudio(recording: true, hapticsWhileRecording: false))
    }
}

/// The three sounds, synthesised once as short tones (interaction specification §5.2).
final class SoundPlayer: SoundPlaying {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private lazy var buffers: [Sound: AVAudioPCMBuffer] = Dictionary(
        uniqueKeysWithValues: Sound.allCases.map { ($0, render($0)) })

    init() {
        CueAudioSession.activate()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func play(_ sound: Sound) {
        CueAudioSession.activate()
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning, let buffer = buffers[sound] else { return }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        node.play()
    }

    /// Notes as (frequency in hertz, milliseconds); a frequency of 0 is a gap.
    private static func notes(_ sound: Sound) -> [(Double, Int)] {
        let c5 = 523.25, g5 = 783.99
        switch sound {
        case .saved: return [(c5, 120), (g5, 120)]
        case .discarded: return [(g5, 120), (c5, 120)]
        case .linkLost: return [(330, 120), (0, 80), (330, 120), (0, 80), (330, 120)]
        }
    }

    private func render(_ sound: Sound) -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let notes = Self.notes(sound)
        let total = notes.reduce(0) { $0 + Int(rate * Double($1.1) / 1000) }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total))!
        buffer.frameLength = AVAudioFrameCount(total)
        let samples = buffer.floatChannelData![0]
        var index = 0
        // A 5 ms ramp at each end of a note keeps it from clicking.
        let ramp = Int(rate * 0.005)
        for (frequency, milliseconds) in notes {
            let count = Int(rate * Double(milliseconds) / 1000)
            for i in 0..<count {
                let edge = min(1, Double(min(i, count - 1 - i)) / Double(ramp))
                samples[index + i] =
                    frequency == 0 ? 0 : Float(0.5 * edge * sin(2 * .pi * frequency * Double(i) / rate))
            }
            index += count
        }
        return buffer
    }
}

final class NoSounds: SoundPlaying {
    func play(_ sound: Sound) {}
}
