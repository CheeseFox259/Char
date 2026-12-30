import Foundation

/// A stop occurrence survives reason changes, but never a resume followed by a new stop.
public struct AttentionOccurrence: Hashable, Codable, Sendable {
    public let key: SessionKey
    public let stoppedAt: Date
    public init(key: SessionKey, stoppedAt: Date) { self.key = key; self.stoppedAt = stoppedAt }
    public var id: String { "\(key.workEnd.rawValue)/\(key.nativeID)/\(stoppedAt.timeIntervalSince1970)" }
}

public struct AttentionNotice: Equatable, Sendable {
    public enum Stage: String, Sendable { case initial, escalation }
    public let occurrence: AttentionOccurrence
    public let reason: StopReason
    public let stage: Stage
    public let issuedAt: Date
    public var audible: Bool = true
    public var group: AttentionPresentationGroup { .forReason(reason) }
}

public enum AttentionEffect: Equatable, Sendable {
    case notify(AttentionPresentationGroup, [AttentionNotice])
    public var notices: [AttentionNotice] { if case let .notify(_, notices) = self { return notices }; return [] }
}

public enum BubbleAgingCurve: String, Codable, CaseIterable, Sendable {
    case easeOut
    case linear
    case spring
}

public struct BubbleAgingStyle: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var maxScale: Double
    public var duration: TimeInterval
    public var curve: BubbleAgingCurve

    public init(enabled: Bool = true, maxScale: Double = 1.5, duration: TimeInterval = 300, curve: BubbleAgingCurve = .easeOut) {
        self.enabled = enabled
        self.maxScale = maxScale.isFinite ? min(2.0, max(1.0, maxScale)) : 1.5
        self.duration = duration.isFinite ? min(900, max(30, duration)) : 300
        self.curve = curve
    }

    public static let standard = BubbleAgingStyle()
}

/// Owns reminder age, reason-change deduplication and one escalation per waiting occurrence.
/// Time and attention records are inputs; consumers receive category batches, never a timer.
public struct AttentionFeedback: Sendable {
    private struct Record: Sendable {
        var reason: StopReason
        let firstNotifiedAt: Date
        var escalated = false
    }
    private var records: [AttentionOccurrence: Record] = [:]
    private var pending: [AttentionOccurrence: AttentionNotice] = [:]
    private var due: Date?
    public init() {}
    public mutating func mutePending() {
        pending = pending.mapValues { notice in var muted = notice; muted.audible = false; return muted }
    }
    public mutating func applyPolicies(_ policies: [AttentionPresentationGroup: AttentionDeliveryMode], soundEnabled: Bool) {
        var next: [AttentionOccurrence: AttentionNotice] = [:]
        for (occurrence, var notice) in pending {
            let mode = policies[notice.group] ?? .standard
            if mode == .quietBadge && notice.stage == .escalation { continue }
            if !soundEnabled || mode != .standard { notice.audible = false }
            next[occurrence] = notice
        }
        pending = next
        if pending.isEmpty { due = nil }
    }
    private static func isAudible(reason: StopReason, soundEnabled: Bool, policies: [AttentionPresentationGroup: AttentionDeliveryMode]) -> Bool {
        soundEnabled && (policies[.forReason(reason)] ?? .standard) == .standard
    }
    private static func allowsEscalation(reason: StopReason, policies: [AttentionPresentationGroup: AttentionDeliveryMode]) -> Bool {
        (policies[.forReason(reason)] ?? .standard) != .quietBadge
    }
    public static let escalationSeconds: TimeInterval = 300
    public static func scale(age: TimeInterval, style: BubbleAgingStyle = .standard) -> Double {
        guard style.enabled, style.maxScale > 1 else { return 1 }
        let t = min(1, max(0, age / max(1, style.duration)))
        let progress: Double
        switch style.curve {
        case .easeOut:
            progress = 1 - pow(1 - t, 3)
        case .linear:
            progress = t
        case .spring:
            progress = t >= 1 ? 1 : 1 - pow(1 - t, 3) * (cos(t * 2 * .pi) * 0.14 + 0.86)
        }
        return min(2.0, max(1.0, 1 + (style.maxScale - 1) * progress))
    }
    public func firstNotifiedAt(for item: AttentionItem) -> Date? { records[item.occurrence]?.firstNotifiedAt }
    public func nextDeadline(items: [AttentionItem], paused: Set<AttentionOccurrence> = [], policies: [AttentionPresentationGroup: AttentionDeliveryMode] = [:]) -> Date? {
        var earliest: Date?
        func consider(_ candidate: Date) {
            if earliest == nil || candidate < earliest! { earliest = candidate }
        }
        if let due, pending.values.contains(where: { !paused.contains($0.occurrence) }) {
            consider(due)
        }
        let active = Dictionary(uniqueKeysWithValues: items.filter { !$0.isPast }.map { ($0.occurrence, $0) })
        let ends = Set(active.keys.map { $0.key.workEnd })
        for end in ends {
            let candidates = active.values.filter { $0.key.workEnd == end && records[$0.occurrence] != nil }
            let oldest = candidates.min {
                let a = records[$0.occurrence]!.firstNotifiedAt, b = records[$1.occurrence]!.firstNotifiedAt
                return a == b ? $0.occurrence.id < $1.occurrence.id : a < b
            }
            if let item = oldest, let record = records[item.occurrence], !record.escalated,
               !paused.contains(item.occurrence),
               Self.allowsEscalation(reason: item.reason, policies: policies) {
                consider(record.firstNotifiedAt.addingTimeInterval(Self.escalationSeconds))
            }
        }
        return earliest
    }
    public mutating func advance(items: [AttentionItem], at now: Date, soundEnabled: Bool, paused: Set<AttentionOccurrence> = [], policies: [AttentionPresentationGroup: AttentionDeliveryMode] = [:]) -> [AttentionEffect] {
        let active = Dictionary(uniqueKeysWithValues: items.filter { !$0.isPast }.map { ($0.occurrence, $0) })
        records = records.filter { active[$0.key] != nil }
        pending = pending.filter { active[$0.key]?.reason == $0.value.reason }
        for item in active.values {
            let identity = item.occurrence
            let audible = Self.isAudible(reason: item.reason, soundEnabled: soundEnabled, policies: policies)
            if var record = records[identity] {
                if record.reason != item.reason {
                    record.reason = item.reason; records[identity] = record
                    pending[identity] = AttentionNotice(occurrence: identity, reason: item.reason, stage: .initial, issuedAt: now, audible: audible)
                }
            } else {
                // Presentation starts immediately, including while muted.
                records[identity] = Record(reason: item.reason, firstNotifiedAt: now)
                pending[identity] = AttentionNotice(occurrence: identity, reason: item.reason, stage: .initial, issuedAt: now, audible: audible)
            }
        }
        // Only the oldest waiting item drives each aggregate bubble's escalation.
        let ends = Set(active.keys.map { $0.key.workEnd })
        for end in ends {
            let oldest = active.values.filter { $0.key.workEnd == end }.min {
                let a = records[$0.occurrence]!.firstNotifiedAt, b = records[$1.occurrence]!.firstNotifiedAt
                return a == b ? $0.occurrence.id < $1.occurrence.id : a < b
            }
            if let item = oldest, var record = records[item.occurrence], !record.escalated,
               !paused.contains(item.occurrence),
               Self.allowsEscalation(reason: item.reason, policies: policies),
               now.timeIntervalSince(record.firstNotifiedAt) >= Self.escalationSeconds {
                record.escalated = true; records[item.occurrence] = record
                let audible = Self.isAudible(reason: item.reason, soundEnabled: soundEnabled, policies: policies)
                pending[item.occurrence] = AttentionNotice(occurrence: item.occurrence, reason: item.reason, stage: .escalation, issuedAt: now, audible: audible)
            }
        }
        applyPolicies(policies, soundEnabled: soundEnabled)
        if pending.isEmpty { due = nil; return [] }
        if due == nil { due = now.addingTimeInterval(0.25) }
        guard now >= due! else { return [] }
        let notices = pending.values.filter { !paused.contains($0.occurrence) }.sorted { $0.occurrence.id < $1.occurrence.id }
        for notice in notices { pending.removeValue(forKey: notice.occurrence) }; due = nil
        return AttentionPresentationGroup.allCases.compactMap { group in
            let batch = notices.filter { $0.group == group }
            return batch.isEmpty ? nil : .notify(group, batch)
        }
    }
}

public extension AttentionItem {
    var occurrence: AttentionOccurrence { AttentionOccurrence(key: key, stoppedAt: stoppedAt) }
}
public extension AttentionBubble {
    var oldestWaiting: AttentionItem? {
        items.filter { !$0.isPast && $0.firstNotifiedAt != nil }.min {
            let a = $0.firstNotifiedAt!, b = $1.firstNotifiedAt!
            return a == b ? $0.occurrence.id < $1.occurrence.id : a < b
        }
    }
    func scale(at date: Date, policies: [AttentionPresentationGroup: AttentionDeliveryMode] = [:], style: BubbleAgingStyle = .standard) -> Double {
        guard let waiting = oldestWaiting,
              let notifiedAt = waiting.firstNotifiedAt,
              (policies[.forReason(waiting.reason)] ?? .standard) != .quietBadge else { return 1 }
        return AttentionFeedback.scale(age: date.timeIntervalSince(notifiedAt), style: style)
    }
}
