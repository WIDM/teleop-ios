import Foundation

// The JSON form of a robot profile (docs/PROFILE.md). Keys are snake_case and carry their unit; vectors are arrays
// ([x, y, z] in the robot base frame, or [across, height]). Decoding is strict: every key must be there, a key the
// format does not know is refused, and an optional value is written as null rather than left out. A misspelt field
// therefore stops the load with its name instead of falling back to a default that belongs to another arm.

/// Why a profile file could not be read. Each case names the field by its path in the file, such as
/// `scene.tool_offset.offset_m`.
public enum ProfileFormatError: Error, Equatable, CustomStringConvertible {
    case missingKey(String)
    case unknownKey(String)
    /// A key written twice in one object: JSON readers keep one of the two values without a word.
    case repeatedKey(String)
    case wrongLength(String, expected: Int, found: Int)
    case unsupportedVersion(Int)
    /// A value of the wrong kind (text where a number goes, say), or a file that is not JSON: the path is empty then.
    case badValue(String)
    /// A direction or axis that is not one of the six signed axes. The file can only say quarter turns.
    case notAnAxis(String, found: String)
    /// A jaw unit that is neither `deg` nor `mm`.
    case notAUnit(String, found: String)
    /// A value that is none of the words the field accepts.
    case notAChoice(String, found: String, allowed: String)
    /// The file was read but its values do not make sense together: one sentence per fault.
    case invalid([String])

    public var description: String {
        switch self {
        case .missingKey(let path): return "The profile has no \(path); every field must be given."
        case .unknownKey(let path): return "The profile has \(path), which is not a field of this format."
        case .repeatedKey(let path): return "The profile has \(path) more than once; write each field once."
        case .wrongLength(let path, let expected, let found):
            return "\(path) must have \(expected) numbers, not \(found)."
        case .unsupportedVersion(let version):
            return "profile_version \(version) is not supported; this app reads version \(RobotProfile.formatVersion)."
        case .badValue(let path) where path.isEmpty: return "The profile is not a valid JSON object."
        case .badValue(let path): return "\(path) has a value of the wrong kind."
        case .notAnAxis(let path, let found):
            return "\(path) is \"\(found)\", which is not an axis; write one of \(SignedAxis.allowedText). "
                + "Only quarter turns are supported, so a direction at another angle cannot be given."
        case .notAUnit(let path, let found):
            return "\(path) is \"\(found)\", which is not a unit; write \(JawUnit.allowedText)."
        case .notAChoice(let path, let found, let allowed):
            return "\(path) is \"\(found)\", which is not one of its values; write \(allowed)."
        case .invalid(let faults): return faults.joined(separator: " ")
        }
    }
}

extension RobotProfile: Codable {
    /// The `profile_version` this app writes and reads.
    public static let formatVersion = 1

    /// Reads a profile file and checks it: a format error, or `ProfileFormatError.invalid` with every sentence
    /// `validate()` gives.
    public static func load(json: Data) throws -> RobotProfile {
        if let repeated = RepeatedKeyScanner.firstRepeatedKey(in: json) {
            throw ProfileFormatError.repeatedKey(repeated)
        }
        let profile: RobotProfile
        do {
            profile = try JSONDecoder().decode(RobotProfile.self, from: json)
        } catch let error as DecodingError {
            throw ProfileFormatError.badValue(error.path)
        }
        let faults = profile.validate()
        guard faults.isEmpty else { throw ProfileFormatError.invalid(faults) }
        return profile
    }

    public init(from decoder: Decoder) throws {
        // The version first: a later version may have other keys, and saying so is the useful answer.
        let container = try decoder.container(keyedBy: ProfileKey.self)
        guard container.contains("profile_version") else { throw ProfileFormatError.missingKey("profile_version") }
        let version = try container.decode(Int.self, forKey: "profile_version")
        guard version == Self.formatVersion else { throw ProfileFormatError.unsupportedVersion(version) }
        let top = try StrictObject(
            checking: container,
            ["profile_version", "name", "robot", "server", "scene", "response", "assist", "voice"])
        let robot = try top.section("robot", ["directions", "wrist", "gripper", "motion"])
        let directions = try robot.section("directions", ["forward", "left", "up"])
        let server = try top.section(
            "server", ["link_signs", "stop_distance_m", "resync", "held_object_point", "stall_detection"])
        let resync = try server.section("resync", ["after_ms", "tool_after_ms", "timeout_ms"])
        let motion = try robot.section("motion", ["fine_mps", "coarse_mps", "max_lead_m", "tool_max_lead_m"])
        let wrist = try robot.section(
            "wrist",
            [
                "roll_sign", "tilt_sign", "roll_window_deg", "tilt_window_deg", "roll_clamp_deg", "tilt_clamp_deg",
                "tilt_centre_deg", "turn_rate_deg_s", "tilt_rate_deg_s", "lead",
            ])
        let lead = try wrist.section("lead", ["lead_deg", "rate_max_deg_s", "memory_deg", "fresh_state_ms"])
        let gripper = try robot.section(
            "gripper",
            [
                "unit", "closed_reading", "open_reading", "valid_min", "valid_max", "fully_open_at", "empty_at",
                "reclose_loosens_grip",
            ])
        let scene = try top.section(
            "scene",
            [
                "base_in_world_m", "base_axes_in_world", "table_height_m", "workspace_min_m", "workspace_max_m",
                "target_size_m",
                "goal_size_m", "grasp_tolerance_m", "on_target_window_m", "tool_offset",
            ])
        let worldAxes = try scene.section("base_axes_in_world", ["x", "y", "z"])
        let tool = try scene.section(
            "tool_offset", ["offset_m", "measured_at_m", "measured_flex_deg", "measured_roll_deg", "error_bound"])
        let response = try top.section("response", ["directional_blocked_feedback", "blocked", "lowest"])
        let blocked = try response.section(
            "blocked",
            [
                "short_m", "moved_m", "window_ms", "fresh_ms", "arrival_gap_ms", "lead_progress_share", "exclusion_m",
                "following_share", "same_way_deg",
            ])
        let lowest = try response.section(
            "lowest", ["sustain_m", "quick_short_m", "quick_moved_m", "quick_ms", "descent_mps"])
        self.init(
            name: try top.value("name"),
            toolOffset: try tool.vector3("offset_m"),
            offsetMeasuredAt: try tool.vector3("measured_at_m"),
            offsetMeasuredFlexDeg: try tool.value("measured_flex_deg"),
            offsetMeasuredRollDeg: try tool.value("measured_roll_deg"),
            estimateBound: try tool.value("error_bound"),
            frames: Frames(
                forward: try directions.axis("forward"), left: try directions.axis("left"),
                up: try directions.axis("up"), linkSigns: try server.vector3Double("link_signs"),
                baseInWorld: try scene.vector3Double("base_in_world_m"),
                worldTurn: WorldTurn(
                    x: try worldAxes.axis("x"), y: try worldAxes.axis("y"), z: try worldAxes.axis("z"))),
            graspTolerance: try scene.vector2("grasp_tolerance_m"),
            targetSize: try scene.value("target_size_m"),
            goalSize: try scene.value("goal_size_m"),
            gripper: GripperProfile(
                unit: try gripper.jawUnit("unit"), closedReading: try gripper.value("closed_reading"),
                openReading: try gripper.value("open_reading"), validMin: try gripper.value("valid_min"),
                validMax: try gripper.value("valid_max"), fullyOpenAt: try gripper.value("fully_open_at"),
                emptyAt: try gripper.value("empty_at")),
            workspaceMin: try scene.vector3("workspace_min_m"),
            workspaceMax: try scene.vector3("workspace_max_m"),
            tableHeight: try scene.value("table_height_m"),
            wrist: WristProfile(
                rollSign: try wrist.value("roll_sign"), tiltSign: try wrist.value("tilt_sign"),
                rollWindowDeg: try wrist.value("roll_window_deg"), tiltWindowDeg: try wrist.value("tilt_window_deg"),
                rollClampDeg: try wrist.value("roll_clamp_deg"), tiltClampDeg: try wrist.value("tilt_clamp_deg"),
                tiltCentre: (try wrist.optional("tilt_centre_deg") as Double?).map(TiltCentre.fixed)
                    ?? .measuredAfterReset,
                turnRateDegS: try wrist.value("turn_rate_deg_s"), tiltRateDegS: try wrist.value("tilt_rate_deg_s"),
                lead: WristLeadLimits(
                    leadDeg: try lead.value("lead_deg"), rateMaxDegS: try lead.value("rate_max_deg_s"),
                    memoryDeg: try lead.value("memory_deg"), freshStateMs: try lead.value("fresh_state_ms"))),
            motion: MotionProfile(
                fineMps: try motion.value("fine_mps"), coarseMps: try motion.value("coarse_mps"),
                maxLeadM: try motion.value("max_lead_m"), toolMaxLeadM: try motion.value("tool_max_lead_m")),
            server: ServerProfile(
                stopDistanceM: try server.value("stop_distance_m"),
                resync: ResyncTimes(
                    afterMs: try resync.value("after_ms"), toolAfterMs: try resync.value("tool_after_ms"),
                    timeoutMs: try resync.value("timeout_ms")),
                heldObjectPoint: try server.choice("held_object_point", HeldObjectPoint.self),
                stallDetection: try server.choice("stall_detection", StallDetection.self)),
            blocked: BlockedRule(
                shortM: try blocked.value("short_m"), movedM: try blocked.value("moved_m"),
                windowMs: try blocked.value("window_ms"), freshMs: try blocked.value("fresh_ms"),
                arrivalGapMs: try blocked.value("arrival_gap_ms"),
                leadProgressShare: try blocked.value("lead_progress_share"),
                exclusionM: try blocked.value("exclusion_m"), followingShare: try blocked.value("following_share"),
                sameWayDeg: try blocked.value("same_way_deg")),
            lowest: LowestRule(
                sustainM: try lowest.value("sustain_m"), quickShortM: try lowest.value("quick_short_m"),
                quickMovedM: try lowest.value("quick_moved_m"), quickMs: try lowest.value("quick_ms"),
                descentMps: try lowest.value("descent_mps")),
            recloseLoosensGrip: try gripper.value("reclose_loosens_grip"),
            usesDirectionalBlockedFeedback: try response.value("directional_blocked_feedback"),
            assist: try top.value("assist"),
            onTargetWindow: try scene.optionalVector2("on_target_window_m"),
            voice: try top.optional("voice")
        )
    }

    public func encode(to encoder: Encoder) throws {
        var top = encoder.container(keyedBy: ProfileKey.self)
        try top.encode(Self.formatVersion, forKey: "profile_version")
        try top.encode(name, forKey: "name")
        var robot = top.nestedContainer(keyedBy: ProfileKey.self, forKey: "robot")
        var directions = robot.nestedContainer(keyedBy: ProfileKey.self, forKey: "directions")
        try directions.encode(frames.forward.text, forKey: "forward")
        try directions.encode(frames.left.text, forKey: "left")
        try directions.encode(frames.up.text, forKey: "up")
        var wrist = robot.nestedContainer(keyedBy: ProfileKey.self, forKey: "wrist")
        try wrist.encode(self.wrist.rollSign, forKey: "roll_sign")
        try wrist.encode(self.wrist.tiltSign, forKey: "tilt_sign")
        try wrist.encode(self.wrist.rollWindowDeg, forKey: "roll_window_deg")
        try wrist.encode(self.wrist.tiltWindowDeg, forKey: "tilt_window_deg")
        try wrist.encode(self.wrist.rollClampDeg, forKey: "roll_clamp_deg")
        try wrist.encode(self.wrist.tiltClampDeg, forKey: "tilt_clamp_deg")
        if case .fixed(let centre) = self.wrist.tiltCentre {
            try wrist.encode(centre, forKey: "tilt_centre_deg")
        } else {
            try wrist.encodeNil(forKey: "tilt_centre_deg")
        }
        try wrist.encode(self.wrist.turnRateDegS, forKey: "turn_rate_deg_s")
        try wrist.encode(self.wrist.tiltRateDegS, forKey: "tilt_rate_deg_s")
        var lead = wrist.nestedContainer(keyedBy: ProfileKey.self, forKey: "lead")
        try lead.encode(self.wrist.lead.leadDeg, forKey: "lead_deg")
        try lead.encode(self.wrist.lead.rateMaxDegS, forKey: "rate_max_deg_s")
        try lead.encode(self.wrist.lead.memoryDeg, forKey: "memory_deg")
        try lead.encode(self.wrist.lead.freshStateMs, forKey: "fresh_state_ms")
        var gripper = robot.nestedContainer(keyedBy: ProfileKey.self, forKey: "gripper")
        try gripper.encode(self.gripper.unit.rawValue, forKey: "unit")
        try gripper.encode(self.gripper.closedReading, forKey: "closed_reading")
        try gripper.encode(self.gripper.openReading, forKey: "open_reading")
        try gripper.encode(self.gripper.validMin, forKey: "valid_min")
        try gripper.encode(self.gripper.validMax, forKey: "valid_max")
        try gripper.encode(self.gripper.fullyOpenAt, forKey: "fully_open_at")
        try gripper.encode(self.gripper.emptyAt, forKey: "empty_at")
        try gripper.encode(recloseLoosensGrip, forKey: "reclose_loosens_grip")
        var motion = robot.nestedContainer(keyedBy: ProfileKey.self, forKey: "motion")
        try motion.encode(self.motion.fineMps, forKey: "fine_mps")
        try motion.encode(self.motion.coarseMps, forKey: "coarse_mps")
        try motion.encode(self.motion.maxLeadM, forKey: "max_lead_m")
        try motion.encode(self.motion.toolMaxLeadM, forKey: "tool_max_lead_m")
        var server = top.nestedContainer(keyedBy: ProfileKey.self, forKey: "server")
        try server.encode([frames.linkSigns.x, frames.linkSigns.y, frames.linkSigns.z], forKey: "link_signs")
        try server.encode(self.server.stopDistanceM, forKey: "stop_distance_m")
        var resync = server.nestedContainer(keyedBy: ProfileKey.self, forKey: "resync")
        try resync.encode(self.server.resync.afterMs, forKey: "after_ms")
        try resync.encode(self.server.resync.toolAfterMs, forKey: "tool_after_ms")
        try resync.encode(self.server.resync.timeoutMs, forKey: "timeout_ms")
        try server.encode(self.server.heldObjectPoint.rawValue, forKey: "held_object_point")
        try server.encode(self.server.stallDetection.rawValue, forKey: "stall_detection")
        var scene = top.nestedContainer(keyedBy: ProfileKey.self, forKey: "scene")
        try scene.encode([frames.baseInWorld.x, frames.baseInWorld.y, frames.baseInWorld.z], forKey: "base_in_world_m")
        var worldAxes = scene.nestedContainer(keyedBy: ProfileKey.self, forKey: "base_axes_in_world")
        try worldAxes.encode(frames.worldTurn.x.text, forKey: "x")
        try worldAxes.encode(frames.worldTurn.y.text, forKey: "y")
        try worldAxes.encode(frames.worldTurn.z.text, forKey: "z")
        try scene.encode(tableHeight, forKey: "table_height_m")
        try scene.encode(Self.array(workspaceMin), forKey: "workspace_min_m")
        try scene.encode(Self.array(workspaceMax), forKey: "workspace_max_m")
        try scene.encode(targetSize, forKey: "target_size_m")
        try scene.encode(goalSize, forKey: "goal_size_m")
        try scene.encode([graspTolerance.x, graspTolerance.y], forKey: "grasp_tolerance_m")
        try scene.encode(onTargetWindow.map { [$0.x, $0.y] }, forKey: "on_target_window_m")
        var tool = scene.nestedContainer(keyedBy: ProfileKey.self, forKey: "tool_offset")
        try tool.encode(Self.array(toolOffset), forKey: "offset_m")
        try tool.encode(Self.array(offsetMeasuredAt), forKey: "measured_at_m")
        try tool.encode(offsetMeasuredFlexDeg, forKey: "measured_flex_deg")
        try tool.encode(offsetMeasuredRollDeg, forKey: "measured_roll_deg")
        try tool.encode(estimateBound, forKey: "error_bound")
        var response = top.nestedContainer(keyedBy: ProfileKey.self, forKey: "response")
        try response.encode(usesDirectionalBlockedFeedback, forKey: "directional_blocked_feedback")
        var blocked = response.nestedContainer(keyedBy: ProfileKey.self, forKey: "blocked")
        try blocked.encode(self.blocked.shortM, forKey: "short_m")
        try blocked.encode(self.blocked.movedM, forKey: "moved_m")
        try blocked.encode(self.blocked.windowMs, forKey: "window_ms")
        try blocked.encode(self.blocked.freshMs, forKey: "fresh_ms")
        try blocked.encode(self.blocked.arrivalGapMs, forKey: "arrival_gap_ms")
        try blocked.encode(self.blocked.leadProgressShare, forKey: "lead_progress_share")
        try blocked.encode(self.blocked.exclusionM, forKey: "exclusion_m")
        try blocked.encode(self.blocked.followingShare, forKey: "following_share")
        try blocked.encode(self.blocked.sameWayDeg, forKey: "same_way_deg")
        var lowest = response.nestedContainer(keyedBy: ProfileKey.self, forKey: "lowest")
        try lowest.encode(self.lowest.sustainM, forKey: "sustain_m")
        try lowest.encode(self.lowest.quickShortM, forKey: "quick_short_m")
        try lowest.encode(self.lowest.quickMovedM, forKey: "quick_moved_m")
        try lowest.encode(self.lowest.quickMs, forKey: "quick_ms")
        try lowest.encode(self.lowest.descentMps, forKey: "descent_mps")
        try top.encode(assist, forKey: "assist")
        try top.encode(voice, forKey: "voice")
    }

    private static func array(_ v: SIMD3<Float>) -> [Float] { [v.x, v.y, v.z] }
}

extension EstimateBound: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer([
            "x_mm_per_cm", "plus_y_mm_per_cm", "minus_y_mm_per_cm", "z_mm_per_cm", "flex_mm_per_deg",
            "roll_mm_per_deg",
        ])
        self.init(
            xMmPerCm: try c.value("x_mm_per_cm"), plusYMmPerCm: try c.value("plus_y_mm_per_cm"),
            minusYMmPerCm: try c.value("minus_y_mm_per_cm"), zMmPerCm: try c.value("z_mm_per_cm"),
            flexMmPerDeg: try c.value("flex_mm_per_deg"), rollMmPerDeg: try c.value("roll_mm_per_deg"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(xMmPerCm, forKey: "x_mm_per_cm")
        try c.encode(plusYMmPerCm, forKey: "plus_y_mm_per_cm")
        try c.encode(minusYMmPerCm, forKey: "minus_y_mm_per_cm")
        try c.encode(zMmPerCm, forKey: "z_mm_per_cm")
        try c.encode(flexMmPerDeg, forKey: "flex_mm_per_deg")
        try c.encode(rollMmPerDeg, forKey: "roll_mm_per_deg")
    }
}

extension AssistProfile: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(["lock", "go_to", "guide", "explain", "views", "grasp"])
        self.init(
            lock: try c.optional("lock"), goTo: try c.optional("go_to"), guide: try c.optional("guide"),
            explain: try c.optional("explain"), views: try c.optional("views"), grasp: try c.optional("grasp"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(lock, forKey: "lock")
        try c.encode(goTo, forKey: "go_to")
        try c.encode(guide, forKey: "guide")
        try c.encode(explain, forKey: "explain")
        try c.encode(views, forKey: "views")
        try c.encode(grasp, forKey: "grasp")
    }
}

extension GraspHintRules: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer([
            "off_target", "no_contact", "lift_check", "near_m", "lift_rise_m", "follow_share",
        ])
        self.init(
            offTarget: try c.value("off_target"), noContact: try c.value("no_contact"),
            liftCheck: try c.value("lift_check"), nearM: try c.value("near_m"), liftRiseM: try c.value("lift_rise_m"),
            followShare: try c.value("follow_share"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(offTarget, forKey: "off_target")
        try c.encode(noContact, forKey: "no_contact")
        try c.encode(liftCheck, forKey: "lift_check")
        try c.encode(nearM, forKey: "near_m")
        try c.encode(liftRiseM, forKey: "lift_rise_m")
        try c.encode(followShare, forKey: "follow_share")
    }
}

extension VoiceProfile: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer([
            "little_m", "again_m", "max_step_m", "arrive_tolerance_m", "time_factor", "unmeasured_wait_s",
            "near_target_m", "close_limit_s", "open_limit_s", "jaw_still", "jaw_still_s",
        ])
        self.init(
            littleM: try c.value("little_m"), againM: try c.value("again_m"), maxStepM: try c.value("max_step_m"),
            arriveToleranceM: try c.value("arrive_tolerance_m"), timeFactor: try c.value("time_factor"),
            unmeasuredWaitS: try c.value("unmeasured_wait_s"), nearTargetM: try c.value("near_target_m"),
            closeLimitS: try c.value("close_limit_s"), openLimitS: try c.value("open_limit_s"),
            jawStill: try c.value("jaw_still"), jawStillS: try c.value("jaw_still_s"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(littleM, forKey: "little_m")
        try c.encode(againM, forKey: "again_m")
        try c.encode(maxStepM, forKey: "max_step_m")
        try c.encode(arriveToleranceM, forKey: "arrive_tolerance_m")
        try c.encode(timeFactor, forKey: "time_factor")
        try c.encode(unmeasuredWaitS, forKey: "unmeasured_wait_s")
        try c.encode(nearTargetM, forKey: "near_target_m")
        try c.encode(closeLimitS, forKey: "close_limit_s")
        try c.encode(openLimitS, forKey: "open_limit_s")
        try c.encode(jawStill, forKey: "jaw_still")
        try c.encode(jawStillS, forKey: "jaw_still_s")
    }
}

extension LockLimits: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(["time_limit_s"])
        self.init(timeLimitS: try c.value("time_limit_s"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(timeLimitS, forKey: "time_limit_s")
    }
}

extension GoToLimits: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer([
            "travel_height_m", "speed_mps", "arrive_tolerance_m", "corrections", "correction_reach_m", "settle_s",
            "time_factor", "allowance_s", "arm_data_timeout_s", "start_grace_s", "pacing",
        ])
        self.init(
            travelHeightM: try c.value("travel_height_m"), speedMps: try c.value("speed_mps"),
            arriveToleranceM: try c.value("arrive_tolerance_m"), corrections: try c.value("corrections"),
            correctionReachM: try c.value("correction_reach_m"), settleS: try c.value("settle_s"),
            timeFactor: try c.value("time_factor"), allowanceS: try c.value("allowance_s"),
            armDataTimeoutS: try c.value("arm_data_timeout_s"), startGraceS: try c.value("start_grace_s"),
            pacing: try c.value("pacing"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(travelHeightM, forKey: "travel_height_m")
        try c.encode(speedMps, forKey: "speed_mps")
        try c.encode(arriveToleranceM, forKey: "arrive_tolerance_m")
        try c.encode(corrections, forKey: "corrections")
        try c.encode(correctionReachM, forKey: "correction_reach_m")
        try c.encode(settleS, forKey: "settle_s")
        try c.encode(timeFactor, forKey: "time_factor")
        try c.encode(allowanceS, forKey: "allowance_s")
        try c.encode(armDataTimeoutS, forKey: "arm_data_timeout_s")
        try c.encode(startGraceS, forKey: "start_grace_s")
        try c.encode(pacing, forKey: "pacing")
    }
}

extension GoToPacing: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer([
            "follow_share", "pace_gain", "slowest_share", "start_share", "path_watch_tolerances", "fresh_ms",
            "still_m", "pace_change_share",
        ])
        self.init(
            followShare: try c.value("follow_share"), paceGain: try c.value("pace_gain"),
            slowestShare: try c.value("slowest_share"), startShare: try c.value("start_share"),
            pathWatchTolerances: try c.value("path_watch_tolerances"), freshMs: try c.value("fresh_ms"),
            stillM: try c.value("still_m"), paceChangeShare: try c.value("pace_change_share"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(followShare, forKey: "follow_share")
        try c.encode(paceGain, forKey: "pace_gain")
        try c.encode(slowestShare, forKey: "slowest_share")
        try c.encode(startShare, forKey: "start_share")
        try c.encode(pathWatchTolerances, forKey: "path_watch_tolerances")
        try c.encode(freshMs, forKey: "fresh_ms")
        try c.encode(stillM, forKey: "still_m")
        try c.encode(paceChangeShare, forKey: "pace_change_share")
    }
}

extension GuideAids: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer([
            "work_area_words", "lowest_cue", "shadow", "direction_labels", "wider_on_target",
        ])
        self.init(
            workAreaWords: try c.value("work_area_words"), lowestCue: try c.value("lowest_cue"),
            shadow: try c.value("shadow"), directionLabels: try c.value("direction_labels"),
            widerOnTarget: try c.value("wider_on_target"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(workAreaWords, forKey: "work_area_words")
        try c.encode(lowestCue, forKey: "lowest_cue")
        try c.encode(shadow, forKey: "shadow")
        try c.encode(directionLabels, forKey: "direction_labels")
        try c.encode(widerOnTarget, forKey: "wider_on_target")
    }
}

extension ExplainAids: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(["slow_link_let_go"])
        self.init(slowLinkLetGo: try c.value("slow_link_let_go"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(slowLinkLetGo, forKey: "slow_link_let_go")
    }
}

extension ViewAim: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.strictContainer(["behind_top_above_table_m", "max_retargeted_move_s"])
        self.init(
            behindTopAboveTableM: try c.value("behind_top_above_table_m"),
            maxRetargetedMoveS: try c.optional("max_retargeted_move_s"))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: ProfileKey.self)
        try c.encode(behindTopAboveTableM, forKey: "behind_top_above_table_m")
        try c.encode(maxRetargetedMoveS, forKey: "max_retargeted_move_s")
    }
}

// MARK: Strict decoding

extension DecodingError {
    /// Where in the file the error is, such as `scene.target_size_m`; empty for the file as a whole.
    fileprivate var path: String {
        let context: Context
        switch self {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c):
            context = c
        @unknown default: return ""
        }
        return profilePath(context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue })
    }
}

/// A path in the file as the errors write it: keys joined by dots, array places in brackets with no dot before them,
/// such as `scene.base_in_world_m[0]`.
func profilePath(_ components: [String]) -> String {
    components.reduce("") { path, component in
        path.isEmpty || component.hasPrefix("[") ? path + component : path + "." + component
    }
}

/// Finds a key written twice in one JSON object, which `JSONDecoder` would let pass with one of the two values.
struct RepeatedKeyScanner {
    private struct Malformed: Error {}
    private let bytes: [UInt8]
    private var at = 0

    /// The path of the first key written twice in one object, such as `scene.table_height_m`. Nil when there is none,
    /// or when the data is not JSON: the decoder then says so.
    static func firstRepeatedKey(in json: Data) -> String? {
        var scanner = RepeatedKeyScanner(bytes: Array(json))
        return try? scanner.value(at: [])
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    private mutating func value(at path: [String]) throws -> String? {
        skipSpace()
        guard at < bytes.count else { throw Malformed() }
        switch bytes[at] {
        case UInt8(ascii: "{"):
            at += 1
            var seen: Set<String> = []
            if take("}") { return nil }
            repeat {
                skipSpace()
                let key = try string()
                guard seen.insert(key).inserted else { return profilePath(path + [key]) }
                guard take(":") else { throw Malformed() }
                if let repeated = try value(at: path + [key]) { return repeated }
            } while take(",")
            guard take("}") else { throw Malformed() }
        case UInt8(ascii: "["):
            at += 1
            if take("]") { return nil }
            var index = 0
            repeat {
                if let repeated = try value(at: path + ["[\(index)]"]) { return repeated }
                index += 1
            } while take(",")
            guard take("]") else { throw Malformed() }
        case UInt8(ascii: "\""):
            _ = try string()
        default:
            let ends = Set(",}] \t\n\r".utf8)
            while at < bytes.count, !ends.contains(bytes[at]) { at += 1 }
        }
        return nil
    }

    /// A string at the current place, its escapes read as JSON reads them.
    private mutating func string() throws -> String {
        guard at < bytes.count, bytes[at] == UInt8(ascii: "\"") else { throw Malformed() }
        let start = at
        at += 1
        while at < bytes.count, bytes[at] != UInt8(ascii: "\"") {
            at += bytes[at] == UInt8(ascii: "\\") ? 2 : 1
        }
        guard at < bytes.count else { throw Malformed() }
        at += 1
        let quoted = Data(bytes[start..<at])
        guard let text = try? JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed) as? String else {
            throw Malformed()
        }
        return text
    }

    private mutating func skipSpace() {
        while at < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[at]) { at += 1 }
    }

    /// Skips space, then the character if it is there.
    private mutating func take(_ character: Unicode.Scalar) -> Bool {
        skipSpace()
        guard at < bytes.count, bytes[at] == UInt8(ascii: character) else { return false }
        at += 1
        return true
    }
}

/// A key of the profile format, written as the string it is in the file.
struct ProfileKey: CodingKey, ExpressibleByStringLiteral {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
    init(stringLiteral value: String) { stringValue = value }
}

/// A JSON object of the profile format whose keys have been checked against the ones it must have.
struct StrictObject {
    let container: KeyedDecodingContainer<ProfileKey>

    /// `scene.tool_offset.offset_m` for a key of this object.
    func path(_ key: String) -> String {
        profilePath(container.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue } + [key])
    }

    func value<T: Decodable>(_ key: String) throws -> T {
        guard container.contains(ProfileKey(stringValue: key)) else { throw ProfileFormatError.missingKey(path(key)) }
        return try container.decode(T.self, forKey: ProfileKey(stringValue: key))
    }

    /// A value that may be null, but whose key must still be written.
    func optional<T: Decodable>(_ key: String) throws -> T? {
        guard container.contains(ProfileKey(stringValue: key)) else { throw ProfileFormatError.missingKey(path(key)) }
        if try container.decodeNil(forKey: ProfileKey(stringValue: key)) { return nil }
        return try container.decode(T.self, forKey: ProfileKey(stringValue: key))
    }

    func section(_ key: String, _ keys: [String]) throws -> StrictObject {
        guard container.contains(ProfileKey(stringValue: key)) else { throw ProfileFormatError.missingKey(path(key)) }
        let nested = try container.nestedContainer(keyedBy: ProfileKey.self, forKey: ProfileKey(stringValue: key))
        return try StrictObject(checking: nested, keys)
    }

    func vector3(_ key: String) throws -> SIMD3<Float> {
        let numbers: [Float] = try numbers(key, count: 3)
        return SIMD3(numbers[0], numbers[1], numbers[2])
    }

    func vector3Double(_ key: String) throws -> SIMD3<Double> {
        let numbers: [Double] = try numbers(key, count: 3)
        return SIMD3(numbers[0], numbers[1], numbers[2])
    }

    /// A signed axis written as text: `+x`, `-z` and so on.
    func axis(_ key: String) throws -> SignedAxis {
        let text: String = try value(key)
        guard let axis = SignedAxis(text: text) else { throw ProfileFormatError.notAnAxis(path(key), found: text) }
        return axis
    }

    /// A value written as one of the words of a fixed set, such as `simulation` or `none`.
    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T
    where T.RawValue == String {
        let text: String = try value(key)
        guard let found = T(rawValue: text) else {
            throw ProfileFormatError.notAChoice(
                path(key), found: text, allowed: T.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: " or "))
        }
        return found
    }

    /// The unit of the jaw's readings: `deg` or `mm`.
    func jawUnit(_ key: String) throws -> JawUnit {
        let text: String = try value(key)
        guard let unit = JawUnit(rawValue: text) else { throw ProfileFormatError.notAUnit(path(key), found: text) }
        return unit
    }

    func vector2(_ key: String) throws -> SIMD2<Float> {
        let numbers: [Float] = try numbers(key, count: 2)
        return SIMD2(numbers[0], numbers[1])
    }

    func optionalVector2(_ key: String) throws -> SIMD2<Float>? {
        guard container.contains(ProfileKey(stringValue: key)) else { throw ProfileFormatError.missingKey(path(key)) }
        if try container.decodeNil(forKey: ProfileKey(stringValue: key)) { return nil }
        return try vector2(key)
    }

    private func numbers<T: Decodable>(_ key: String, count: Int) throws -> [T] {
        let numbers: [T] = try value(key)
        guard numbers.count == count else {
            throw ProfileFormatError.wrongLength(path(key), expected: count, found: numbers.count)
        }
        return numbers
    }

    init(checking container: KeyedDecodingContainer<ProfileKey>, _ keys: [String]) throws {
        self.container = container
        let expected = Set(keys)
        if let unknown = container.allKeys.map(\.stringValue).filter({ !expected.contains($0) }).sorted().first {
            throw ProfileFormatError.unknownKey(path(unknown))
        }
        if let missing = keys.first(where: { !container.contains(ProfileKey(stringValue: $0)) }) {
            throw ProfileFormatError.missingKey(path(missing))
        }
    }
}

extension Decoder {
    func strictContainer(_ keys: [String]) throws -> StrictObject {
        try StrictObject(checking: container(keyedBy: ProfileKey.self), keys)
    }
}
