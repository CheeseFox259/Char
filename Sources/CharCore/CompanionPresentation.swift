import Foundation
import CoreGraphics

public enum DisplaySwitchIntent: Sendable {
    case passive
    case windowFocus
    case directActivation
}

/// Native scene motion owns placement, feedback and settled display selection.
/// WindowServer owns Space visibility; occlusion never changes the scene pose.
public struct CompanionPresentation: Sendable {
    public struct Pose: Sendable {
        public var frame: CGRect = .zero
        public var placement: PetPlacement = .desktop
        public var opacity: Double = 1
        public var scale: Double = 1
        public var retraction: Double = 0
        public var clip = "idle"
        public var clipElapsed: Double = 0
        public var feedbackClip: String?
        public var feedbackElapsed: Double?
    }
    private struct Movement: Sendable {
        let destination: CGRect
        let placement: PetPlacement
        let started: Double
        let playback: CompanionPlayback
        let initial: Pose
    }
    private var pose = Pose()
    private var movement: Movement?
    private var feedbackMotion: (clip: String, started: Double, duration: Double?)?
    private var visible = true
    private var displayCandidate: (id: String, since: Double)?
    private var displayHoldUntil: Double = 0
    public var isMoving: Bool { movement != nil }
    public var needsSampling: Bool { movement != nil || feedbackMotion != nil }
    /// Preserve the original 60Hz exponential response across timer jitter.
    public static func smoothingResponse(perFrame: Double, elapsed: TimeInterval) -> Double {
        1 - pow(1 - perFrame, 60 * max(0, elapsed))
    }
    public var placement: PetPlacement { pose.placement }
    public init() {}
    public mutating func feedback(_ clip: String, duration: Double?, at now: Double) {
        guard movement == nil else { return }
        feedbackMotion = clip == "idle" ? nil : (clip, now, duration)
    }
    public mutating func beginDrag(at now: Double) {
        movement = nil; feedbackMotion = nil
        pose.opacity = 1; pose.scale = 1; pose.retraction = 0
    }
    public mutating func commitDrag(from currentFrame: CGRect, to frame: CGRect, placement: PetPlacement, playback: CompanionPlayback, at now: Double) {
        pose.frame = currentFrame
        move(to: frame, placement: placement, animated: placement != pose.placement, playback: playback, at: now)
    }
    public mutating func move(to frame: CGRect, placement: PetPlacement, animated: Bool, playback: CompanionPlayback, at now: Double) {
        feedbackMotion = nil
        if animated {
            // Reversing back to the origin before departure completes should arrive smoothly
            // instead of finishing a full disappearance and reappearing on the same screen.
            if let existing = movement,
               !existing.playback.isArriving(at: max(0, now - existing.started)),
               frame == existing.initial.frame,
               placement == existing.initial.placement {
                movement = Movement(
                    destination: frame,
                    placement: placement,
                    started: now,
                    playback: CompanionPlayback(departure: 0, arrival: min(playback.arrival, 0.16)),
                    initial: pose
                )
            } else {
                movement = Movement(destination: frame, placement: placement, started: now, playback: playback, initial: pose)
            }
        } else {
            movement = nil; pose = Pose(frame: frame, placement: placement)
        }
    }
    public mutating func visibilityChanged(_ isVisible: Bool, at now: Double) {
        visible = isVisible
        displayCandidate = nil
        displayHoldUntil = max(displayHoldUntil, now + 0.4)
    }
    public mutating func spaceChanged(at now: Double) {
        displayCandidate = nil
        displayHoldUntil = max(displayHoldUntil, now + 0.55)
    }
    /// A transient foreground window during a Space transition is not a user
    /// display choice. Require a stable target after the compositor settles.
    public mutating func focusedDisplay(_ proposed: String?, current: String, at now: Double, intent: DisplaySwitchIntent = .passive) -> String? {
        guard visible, now >= displayHoldUntil, let proposed, proposed != current else {
            displayCandidate = nil; return nil
        }
        let dwell: Double
        switch intent {
        case .directActivation:
            displayCandidate = nil
            return proposed
        case .windowFocus:
            dwell = 0.10
        case .passive:
            dwell = 0.45
        }
        guard let candidate = displayCandidate, candidate.id == proposed else {
            displayCandidate = (proposed, now); return nil
        }
        guard now - candidate.since >= dwell else { return nil }
        displayCandidate = nil
        return proposed
    }
    public func remainingDisplaySettleDelay(proposed: String?, current: String, at now: Double, intent: DisplaySwitchIntent = .passive) -> Double? {
        guard visible, let proposed, proposed != current else { return nil }
        if now < displayHoldUntil {
            let padding: Double
            switch intent {
            case .directActivation: padding = 0.01
            case .windowFocus: padding = 0.11
            case .passive: padding = 0.46
            }
            return (displayHoldUntil - now) + padding
        }
        let dwell: Double
        switch intent {
        case .directActivation: return 0
        case .windowFocus: dwell = 0.10
        case .passive: dwell = 0.45
        }
        guard let candidate = displayCandidate, candidate.id == proposed else { return dwell }
        return max(0, dwell - (now - candidate.since))
    }
    public mutating func sample(at now: Double, reduced: Bool) -> Pose {
        pose.clip = "idle"; pose.clipElapsed = reduced ? 0 : now
        pose.feedbackClip = nil; pose.feedbackElapsed = nil
        if let feedback = feedbackMotion {
            if let duration = feedback.duration, now - feedback.started >= duration { feedbackMotion = nil }
            else { pose.feedbackClip = feedback.clip; pose.feedbackElapsed = reduced ? 0 : now - feedback.started }
        }
        if let motion = movement {
            let playback = reduced ? CompanionPlayback(departure: 0.056, arrival: 0.104) : motion.playback
            let elapsed = max(0, now - motion.started), arriving = playback.isArriving(at: elapsed)
            let p = playback.progress(at: elapsed)
            pose.feedbackClip = nil; pose.feedbackElapsed = nil
            pose.clip = arriving ? (motion.placement == .desktop ? "arrive" : "edgePeek") : (motion.initial.placement == .desktop ? "depart" : "edgeHide")
            pose.clipElapsed = reduced ? 0 : playback.clipElapsed(at: elapsed)
            if arriving {
                pose.frame = motion.destination; pose.placement = motion.placement
                pose.opacity = CompanionGeometry.orbitProgress(min(1, p * 1.8))
                pose.scale = reduced || pose.placement != .desktop ? 1 : 0.2 + 0.8 * CompanionGeometry.arrivalProgress(p)
                pose.retraction = reduced || pose.placement == .desktop ? 0 : 38 * (1 - CompanionGeometry.arrivalProgress(p))
            } else {
                let p = CompanionGeometry.departureProgress(p)
                pose.opacity = motion.initial.opacity * (1 - p)
                pose.scale = reduced || pose.placement != .desktop ? 1 : motion.initial.scale * (1 - 0.8 * p)
                pose.retraction = reduced || pose.placement == .desktop ? 0 : motion.initial.retraction + (38 - motion.initial.retraction) * p
            }
            if elapsed >= playback.duration { movement = nil; pose.opacity = 1; pose.scale = 1; pose.retraction = 0; pose.clip = "idle" }
        }
        return pose
    }
}
