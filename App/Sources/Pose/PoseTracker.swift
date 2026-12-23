import ARKit
import UIKit
import simd

/// What the tracker asks of the camera session: ARKit's own, or a stand-in that a test drives.
protocol CameraSession: AnyObject {
    /// Runs world tracking from scratch. The new run has a world frame of its own, whose heading is wherever the phone
    /// points when it starts.
    func runResettingTracking()
    func pause()
}

extension ARSession: CameraSession {
    func runResettingTracking() {
        run(ARWorldTrackingConfiguration(), options: [.resetTracking])
    }
}

/// What the tracker does about a camera session that failed, for the screen to say.
enum CameraFailure: Equatable {
    /// The tracker runs the session again by itself, after a short wait.
    case restarting
    /// No more restarts by itself. Leaving the operating screen or the app and coming back tries again.
    case gaveUp
    /// The system refuses the app the camera. Only the Settings app can change that.
    case notAllowed
}

/// Why the phone's position is not known, by what the operator can do about it.
enum TrackingTrouble: Equatable, Sendable {
    /// Tracking is starting, or finding its place again.
    case starting
    /// The back camera sees too little to go by: covered, too close, dark, or a bare surface.
    case tooLittleToSee
    /// The phone moves faster than the tracking can follow.
    case movingTooFast
}

extension TrackingTrouble {
    /// Nil while tracking is normal.
    init?(_ state: ARCamera.TrackingState) {
        switch state {
        case .normal: return nil
        case .limited(.insufficientFeatures): self = .tooLittleToSee
        case .limited(.excessiveMotion): self = .movingTooFast
        // A reason that a later iOS adds is told as starting: wait, and move slowly.
        case .notAvailable, .limited: self = .starting
        }
    }
}

/// What the camera saw in one frame, for the record: with few points, a dark frame and a long exposure point at a covered
/// lens or a dark room, ordinary light at a plain surface.
struct CameraView {
    /// Feature points ARKit found; nil when it gave none.
    var points: Int?
    /// ARKit's estimate of the scene's light in lumens, 1000 being a well lit room.
    var light: Double?
    var exposureMs: Double

    var words: String {
        "points=\(points.map(String.init) ?? "none") light=\(light.map { RecordNumber.fixed($0, 0) } ?? "none")"
            + " exposure_ms=\(RecordNumber.fixed(exposureMs, 1))"
    }
}

extension CameraView {
    init(_ frame: ARFrame) {
        self.init(
            points: frame.rawFeaturePoints?.points.count,
            light: frame.lightEstimate.map { Double($0.ambientIntensity) },
            exposureMs: frame.camera.exposureDuration * 1000)
    }
}

/// Phone pose from ARKit world tracking, as in COBALT. The session also keeps the camera in use,
/// which iOS requires before it sends volume-key capture events.
final class PoseTracker: NSObject, ARSessionDelegate {
    static let shared: PoseTracker = {
        let session = ARSession()
        let tracker = PoseTracker(
            session: session, isSupported: { ARWorldTrackingConfiguration.isSupported },
            cameraGranted: { AVCaptureDevice.authorizationStatus(for: .video) == .authorized },
            clock: { ProcessInfo.processInfo.systemUptime },
            appActive: { UIApplication.shared.applicationState == .active })
        session.delegate = tracker
        return tracker
    }()

    /// The waits before each restart after a failure. Their count is the most restarts in `restartWindowS`.
    static let restartDelaysS: [TimeInterval] = [1, 2, 4]
    static let restartWindowS: TimeInterval = 60

    private let session: CameraSession
    private let supported: () -> Bool
    private let cameraGranted: () -> Bool
    private let clock: () -> TimeInterval
    private let appActive: () -> Bool
    /// Runs work after a delay and returns its cancel.
    private let later: (TimeInterval, @escaping () -> Void) -> () -> Void
    /// Whether the session runs now, as far as the tracker knows: false once it failed. Separate from what the screen
    /// wants, so a later camera grant can still start it.
    private var running = false
    /// What the screen asked for last, also while the session is stopped by a failure.
    private var wanted = false
    /// The uptime read just before the newest run.
    private var ranAt: TimeInterval = -.infinity
    /// When the tracker restarted the session by itself, within the window.
    private var restarts: [TimeInterval] = []
    private var cancelRestart: (() -> Void)?
    /// Set from a failure until the first frame of a later run, or until the screen no longer wants the session.
    private(set) var failure: CameraFailure?
    /// Latest camera pose in world space; nil until tracking is normal.
    private(set) var current: simd_float4x4?
    /// Why there is no pose while the session is meant to run, a failed one included. Nil while tracking is normal, and
    /// while the tracker is paused or cannot run, as in the simulator, which has no ARKit.
    private(set) var trouble: TrackingTrouble?
    /// Every frame: the camera pose while tracking is normal (nil otherwise), and the frame's timestamp on the
    /// uptime clock, the clock touches carry too.
    var onFrame: ((simd_float4x4?, TimeInterval) -> Void)?
    /// The system stopped the camera (true) or gave it back (false). While it is stopped the volume keys change the
    /// volume again and no pose arrives.
    var onInterruption: ((Bool) -> Void)?
    /// The tracker ran the session, with the uptime read just before it did. Every frame stamped after that time is
    /// from the new run, in its new world frame. A pause is not reported.
    var onRun: ((TimeInterval) -> Void)?
    /// The session failed and stopped, and `current` is nil already: every move must end now. Called at each failure.
    var onFailed: (() -> Void)?
    /// `failure` changed.
    var onFailureChanged: ((CameraFailure?) -> Void)?
    /// `trouble` changed.
    var onTrouble: ((TrackingTrouble?) -> Void)?
    var onRecord: ((String) -> Void)?
    /// What the camera session is in now and since when, for the record only. `reported`: ARKit named it; otherwise it
    /// is a run, an interruption or a failure that ARKit has named no state after.
    private var segment: (name: String, since: TimeInterval, reported: Bool)?
    /// When the record next wants what the camera sees; nil while it wants nothing.
    private var viewDueAt: TimeInterval?
    private var lastViewAt: TimeInterval?

    /// `shared` gives ARKit's session and the device's own answers; a test gives a stand-in session, its answers, its
    /// clock and its own way to wait. The caller makes the tracker the session's delegate.
    init(
        session: CameraSession, isSupported: @escaping () -> Bool, cameraGranted: @escaping () -> Bool,
        clock: @escaping () -> TimeInterval, appActive: @escaping () -> Bool = { true },
        later: @escaping (TimeInterval, @escaping () -> Void) -> () -> Void = AppModel.mainQueueLater
    ) {
        self.session = session
        supported = isSupported
        self.cameraGranted = cameraGranted
        self.clock = clock
        self.appActive = appActive
        self.later = later
        super.init()
    }

    var isSupported: Bool { supported() }

    /// Safe to call again (route change, back to the foreground): it only starts or stops on a change. After a failure
    /// the session does not run, so a call with true runs it at once, and after `gaveUp` or `notAllowed` counts its
    /// restarts anew.
    func setActive(_ active: Bool) {
        wanted = active
        if !active { forgetFailure() }
        let canRun = active && isSupported && cameraGranted()
        guard canRun != running else { return }
        if canRun {
            if failure != nil, failure != .restarting {
                restarts = []
                setFailure(.restarting)
            }
            run()
        } else {
            running = false
            session.pause()
            onRecord?("tracker pause" + closing())
            segment = nil
            viewDueAt = nil
            current = nil
            setTrouble(nil)
        }
    }

    private func run() {
        cancelRestart?()
        cancelRestart = nil
        running = true
        let stamp = clock()
        ranAt = stamp
        session.runResettingTracking()
        segment = ("run", stamp, false)
        viewDueAt = nil
        onRecord?("tracker run stamp=\(stamp)")
        onRun?(stamp)
        setTrouble(.starting)
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let state = frame.camera.trackingState
        frameArrived(
            frame.camera.transform, tracked: state.isNormal, trouble: TrackingTrouble(state),
            stampedAt: frame.timestamp)
        viewIfDue { CameraView(frame) }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        trackingChanged(to: camera.trackingState)
    }

    func sessionWasInterrupted(_ session: ARSession) { interrupted() }

    func sessionInterruptionEnded(_ session: ARSession) { interruptionEnded() }

    func session(_ session: ARSession, didFailWithError error: Error) { failed(error) }

    /// A frame: its camera pose, whether tracking was normal for it, why not when it was not, and its timestamp.
    func frameArrived(
        _ transform: simd_float4x4, tracked: Bool, trouble: TrackingTrouble? = nil, stampedAt stamp: TimeInterval
    ) {
        if failure != nil {
            // One captured before the failure, handed over late: its pose must not come back.
            guard running, stamp > ranAt else { return }
            setFailure(nil)
        }
        current = tracked ? transform : nil
        // Before the frame is handed on: it may clear the camera mark, and what shows next needs the reason.
        setTrouble(tracked ? nil : trouble ?? .starting)
        onFrame?(current, stamp)
    }

    func interrupted() {
        onRecord?("tracker interrupted" + closing())
        segment = ("interrupted", clock(), false)
        viewDueAt = nil
        current = nil
        setTrouble(.starting)
        onInterruption?(true)
    }

    func interruptionEnded() {
        onRecord?("tracker interruption ended")
        // A failed session does not run, whatever ended: only a run and its first frame show that the camera is back.
        if failure != nil, !running { return }
        onInterruption?(false)
    }

    /// The session failed; ARKit has paused it and reports nothing more until it is run again.
    func failed(_ error: Error) {
        let error = error as NSError
        current = nil
        guard wanted, running else {
            // Handed over after a pause, or a second report of one failure.
            onRecord?("tracker failed \(Self.words(error, next: "ignored"))")
            return
        }
        running = false
        let now = clock()
        restarts.removeAll { now - $0 >= Self.restartWindowS }
        let next = Self.next(after: error, restarts: restarts.count)
        let delay = next == .restarting ? Self.restartDelaysS[restarts.count] : nil
        let plan: String
        switch next {
        case .restarting:
            plan = "restart in_s=\(delay ?? 0) attempt=\(restarts.count + 1)/\(Self.restartDelaysS.count)"
        case .gaveUp: plan = "gave_up"
        case .notAllowed: plan = "not_allowed"
        }
        onRecord?("tracker failed \(Self.words(error, next: plan, ended: closing()))")
        segment = ("failed", now, false)
        viewDueAt = nil
        onFailed?()
        setFailure(next)
        setTrouble(.starting)
        if let delay { cancelRestart = later(delay) { [weak self] in self?.restart() } }
    }

    private func restart(waited: Bool = false) {
        cancelRestart = nil
        guard wanted, !running, failure == .restarting else { return }
        guard isSupported, cameraGranted() else {
            onRecord?("tracker restart given up: no camera access")
            setFailure(.notAllowed)
            return
        }
        guard appActive() else {
            // Not counted as a restart. Coming back to the app runs the session at once (`setActive`).
            if !waited { onRecord?("tracker restart waits for the app to be active") }
            cancelRestart = later(Self.restartDelaysS[0]) { [weak self] in self?.restart(waited: true) }
            return
        }
        restarts.append(clock())
        run()
    }

    /// Without camera access or support for world tracking another run fails the same way.
    private static func next(after error: NSError, restarts: Int) -> CameraFailure {
        if error.domain == ARErrorDomain {
            switch error.code {
            case ARError.Code.cameraUnauthorized.rawValue: return .notAllowed
            case ARError.Code.unsupportedConfiguration.rawValue: return .gaveUp
            default: break
            }
        }
        return restarts < restartDelaysS.count ? .restarting : .gaveUp
    }

    /// The error for the record, on one line. `ended` is the tracking state it ended (`closing`); the system's own text
    /// comes last, as it has spaces.
    private static func words(_ error: NSError, next: String, ended: String = "") -> String {
        var words = "domain=\(error.domain) code=\(error.code) next=\(next)"
        if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            words += " underlying=\(cause.domain)/\(cause.code)"
        }
        let text = error.localizedDescription.split(whereSeparator: \.isNewline).joined(separator: " ")
        return words + ended + " text=\(text.prefix(200))"
    }

    private func setFailure(_ new: CameraFailure?) {
        guard failure != new else { return }
        failure = new
        onFailureChanged?(new)
    }

    private func forgetFailure() {
        cancelRestart?()
        cancelRestart = nil
        restarts = []
        setFailure(nil)
        setTrouble(nil)
    }

    private func setTrouble(_ new: TrackingTrouble?) {
        // A frame or an interruption may still be handed over after a pause.
        let new = running || failure != nil ? new : nil
        guard trouble != new else { return }
        trouble = new
        onTrouble?(new)
    }

    /// ARKit named a new tracking state. For the record only: what the app does goes by each frame's own state.
    func trackingChanged(to state: ARCamera.TrackingState) {
        let now = clock()
        onRecord?("tracker tracking \(state.words)" + (segment.map { Self.ended($0, at: now) } ?? ""))
        segment = (state.name, now, true)
        // A second after the last one at the soonest, however fast the states change.
        viewDueAt = max(now, lastViewAt.map { $0 + 1 } ?? now)
    }

    /// Records what the camera sees when it is due: once when tracking turns normal, to compare with; otherwise as the
    /// state begins, every second for its first ten, then every ten. `view` is read only then.
    func viewIfDue(_ view: () -> CameraView) {
        guard let viewDueAt, let segment, let onRecord else { return }
        let now = clock()
        guard now >= viewDueAt else { return }
        let lasted = now - segment.since
        onRecord("tracker view \(view().words) state=\(segment.name) for_s=\(RecordNumber.fixed(lasted, 3))")
        lastViewAt = now
        let isNormal = segment.name == ARCamera.TrackingState.normal.name
        self.viewDueAt = isNormal ? nil : now + (lasted < 10 ? 1 : 10)
    }

    /// ` was=<state> for_s=<seconds>` for the state that ends now; empty unless ARKit named it.
    private func closing() -> String {
        guard let segment, segment.reported else { return "" }
        return Self.ended(segment, at: clock())
    }

    private static func ended(_ segment: (name: String, since: TimeInterval, reported: Bool), at now: TimeInterval)
        -> String
    {
        " was=\(segment.name) for_s=\(RecordNumber.fixed(now - segment.since, 3))"
    }
}

extension ARCamera.TrackingState {
    fileprivate var isNormal: Bool {
        if case .normal = self { return true }
        return false
    }

    /// The state as the record's line starts with it.
    fileprivate var words: String {
        switch self {
        case .normal: return "normal"
        case .notAvailable: return "not available"
        case .limited(let reason): return "limited \(reason)"
        }
    }

    /// The state as one word, for a `key=value` field.
    fileprivate var name: String {
        switch self {
        case .normal: return "normal"
        case .notAvailable: return "not_available"
        case .limited(let reason): return "limited(\(reason))"
        }
    }
}

/// What one hold moved the phone by, for the debug log until the real link sends pose updates.
struct PoseDelta: Equatable {
    let translationCm: SIMD3<Float>
    let rotationDegrees: Float

    init(from start: simd_float4x4, to end: simd_float4x4) {
        let move = end.columns.3 - start.columns.3
        translationCm = SIMD3(move.x, move.y, move.z) * 100
        let relative = simd_quatf(start).inverse * simd_quatf(end)
        // A quaternion and its negation are the same turn, so `angle` can read 358° for a 2° turn.
        let angle = relative.angle
        rotationDegrees = min(angle, 2 * .pi - angle) * 180 / .pi
    }

    var logLine: String {
        String(
            format: "pose Δ x %.1f y %.1f z %.1f cm, %.0f°",
            translationCm.x, translationCm.y, translationCm.z, rotationDegrees)
    }
}
