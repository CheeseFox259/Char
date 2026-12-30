import Foundation

/// Configuration identity follows each work end across unloading and reloading.
/// A returned batch retains the identity under which its bytes were read.
public struct ObservationGeneration: Sendable {
    public private(set) var revision: UInt64 = 0
    public private(set) var enabled: Set<WorkEnd>
    public private(set) var localEnabled: Set<WorkEnd>
    public private(set) var generations: [WorkEnd: UInt64] = [:]
    public private(set) var activatedAt: [WorkEnd: Date] = [:]
    public private(set) var changedAt: Date
    public init(enabled: Set<WorkEnd> = Set(WorkEnd.allCases), at date: Date = Date()) {
        self.enabled = enabled; localEnabled = enabled; changedAt = date
    }
    public mutating func configure(enabled next: Set<WorkEnd>, externallyMonitored: Set<WorkEnd> = [], at date: Date) {
        revision += 1
        let nextLocal = next.subtracting(externallyMonitored)
        for end in enabled.symmetricDifference(next).union(localEnabled.symmetricDifference(nextLocal)) {
            generations[end] = revision
            if next.contains(end) { activatedAt[end] = date }
        }
        enabled = next; localEnabled = nextLocal; changedAt = date
    }
    public func accepts(_ end: WorkEnd, from batch: ObservationGeneration) -> Bool {
        enabled.contains(end) && batch.enabled.contains(end) && generations[end, default: 0] == batch.generations[end, default: 0]
    }
    public func acceptsPlugin(_ event: ObservationEvent, monitoringStartedAt: Date?) -> Bool {
        if event.isLiveSnapshot && ObservationEvent.isLiveSyncable(event.state) {
            return enabled.contains(event.key.workEnd)
        }
        // A provider may emit its snapshot before configure finishes. Its live
        // instance owns those events; the later local-stream cutoff must not
        // discard them. Old local batches still use the generation check above.
        let activation = activatedAt[event.key.workEnd] ?? .distantPast
        // JavaScript native events serialize milliseconds; allow that rounding
        // only for a bound live provider, never for an unbound old batch.
        let cutoff = monitoringStartedAt.map { min(activation, $0.addingTimeInterval(-0.001)) } ?? activation
        return enabled.contains(event.key.workEnd) && event.timestamp >= cutoff
    }
    public func isNewer(than configuration: ObservationGeneration) -> Bool { revision > configuration.revision }
}
