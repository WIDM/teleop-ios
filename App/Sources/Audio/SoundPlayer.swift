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
}

/// The app's audio session: playback, so the ring switch on silent does not mute the cues, mixed with other audio.
/// Voice selection temporarily adds microphone input after explicit permission. The voice check keeps the recording
/// category while its test switch is on and ready, and asks for playback again when the switch goes off.
/// Activating it can block, so it happens off the main queue, once, when the players are made at launch.
enum CueAudioSession {
    /// Main queue only.
    private static var configured = false
    /// While the voice check's switch is on, the voice check alone changes the category, through its own rule (only
    /// while no cue audio plays): `activate` then sets nothing, also after a failed change. Main queue only.
    static var heldByVoiceCheck = false
    private static let queue = DispatchQueue(label: "CueAudioSession")
    /// Set on the main queue, used on `queue`.
    private static var session: CueSessionSetting = DeviceAudioSession()

    static func activate() {
        guard !configured, !heldByVoiceCheck else { return }
        configured = true
        let session = session
        queue.async {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)
        }
    }

    /// Tests: sets on `setting` from now on (nil: the device's session again), as before the first `activate`.
    /// Call it with no change pending (`afterPendingChanges`).
    static func useForTests(_ setting: CueSessionSetting?) {
        session = setting ?? DeviceAudioSession()
        configured = false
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

    /// The voice check's category: recording (`.playAndRecord` with the speaker as default output, as
    /// `prepareRecording` sets it) or playback, as at launch. The voice check asks only while none of the app's cue
    /// audio plays. `completion` runs on the main queue with nil once the category is set, or with what failed; after
    /// a failure `activate` sets playback again only once the voice check no longer holds the session
    /// (`heldByVoiceCheck`).
    static func setVoiceCheckCategory(recording: Bool, _ completion: @escaping (String?) -> Void) {
        configured = true
        let session = session
        queue.async {
            var failure: String?
            do {
                if recording {
                    try session.setCategory(
                        .playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
                } else {
                    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                }
                try session.setActive(true)
            } catch {
                failure = String(describing: error)
            }
            DispatchQueue.main.async {
                if failure != nil { configured = false }
                completion(failure)
            }
        }
    }

    /// Tests: `done` runs on the main queue once every change asked for so far has been applied and answered.
    static func afterPendingChanges(_ done: @escaping () -> Void) {
        queue.async { DispatchQueue.main.async(execute: done) }
    }

    /// After an interruption (a call, Siri) the session is made active again; the sound engine restarts itself at
    /// the next sound.
    static func reactivate() {
        guard configured else { return }
        let session = session
        queue.async { try? session.setActive(true) }
    }
}

/// The voice check's hold on the session's category, behind a protocol so tests decide the answers.
protocol VoiceCheckAudioSession: AnyObject {
    /// Sets recording or playback; `completion` runs on the main queue with nil, or with what failed.
    func setCategory(recording: Bool, _ completion: @escaping (String?) -> Void)
    /// True while the switch is on: then only the voice check changes the category, and the players set none when
    /// they play. False: the players set playback when they play, as without the voice check.
    func hold(_ held: Bool)
}

/// The device's session (`CueAudioSession`).
final class CueAudioCategory: VoiceCheckAudioSession {
    func setCategory(recording: Bool, _ completion: @escaping (String?) -> Void) {
        CueAudioSession.setVoiceCheckCategory(recording: recording, completion)
    }

    func hold(_ held: Bool) {
        CueAudioSession.heldByVoiceCheck = held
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
