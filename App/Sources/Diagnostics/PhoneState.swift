import UIKit

/// The fold's state as the system reports it, for the phone's record only: nothing the app decides reads it.
enum HingeReading: Equatable, Sendable {
    /// The system has no such report (before iOS 27.1, or built with an older SDK), or none has come yet.
    case unknown
    /// The system reports that the view is in no hierarchy with a hinge.
    case absent
    case state(String, degrees: Double)

    var status: String {
        switch self {
        case .unknown: return "unknown"
        case .absent: return "none"
        case .state(let name, _): return name
        }
    }

    /// The angle in degrees, or `none`.
    var degreesWords: String {
        guard case .state(_, let degrees) = self else { return "none" }
        return RecordNumber.fixed(degrees, 1)
    }

    /// `hinge=partially_open hinge_deg=93.4`; without an angle, `hinge_deg=none`.
    var words: String { "hinge=\(status) hinge_deg=\(degreesWords)" }
}

extension PhonePosture.Tilt {
    /// `right_y=0.951 view_y=-0.120 top_y=0.301 sideways=true face_down=false upside_down=false`
    var words: String {
        let readings = [("right_y", rightY), ("view_y", viewY), ("top_y", topY)]
            .map { "\($0.0)=" + RecordNumber.fixed(Double($0.1), 3) }
        return readings.joined(separator: " ")
            + " sideways=\(sideways) face_down=\(faceDown) upside_down=\(upsideDown)"
    }

    /// The same without a pose.
    static let noWords =
        "right_y=none view_y=none top_y=none sideways=none face_down=none upside_down=none"
}

enum RecordNumber {
    /// `value` with `places` decimals, never "-0.0".
    static func fixed(_ value: Double, _ places: Int) -> String {
        let scale: Double = pow(10, Double(places))
        let rounded: Double = (value * scale).rounded() / scale
        return String(format: "%.\(places)f", rounded + 0)
    }
}

/// Lets at most `perMinute` lines through in any 60 s, and says how many it held back since the last one.
struct LineLimiter {
    let perMinute: Int
    private var written: [TimeInterval] = []
    private var skipped = 0

    init(perMinute: Int) { self.perMinute = perMinute }

    /// Nil: do not write. Otherwise the number of lines held back since the last one written.
    mutating func admit(at now: TimeInterval) -> Int? {
        written.removeAll { now - $0 >= 60 }
        guard written.count < perMinute else {
            skipped += 1
            return nil
        }
        written.append(now)
        defer { skipped = 0 }
        return skipped
    }
}

enum InterfaceReading {
    /// The orientation the system gives the app's interface now, which is not how the phone is held. Main thread only.
    static func current() -> UIInterfaceOrientation {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            return scene?.effectiveGeometry.interfaceOrientation ?? .unknown
        }
    }

    static func name(_ orientation: UIInterfaceOrientation) -> String {
        switch orientation {
        case .portrait: return "portrait"
        case .portraitUpsideDown: return "upside_down"
        case .landscapeLeft: return "landscape_left"
        case .landscapeRight: return "landscape_right"
        case .unknown: return "unknown"
        @unknown default: return "other"
        }
    }
}
