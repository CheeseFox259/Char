import Foundation
import CharCore

struct ObservationGenerationChecks {
    func run() throws {
        let now = Date()
        var current = ObservationGeneration(at: now)
        let suspendedBatch = current
        current.configure(enabled: current.enabled.subtracting([.pi]), at: now.addingTimeInterval(1))
        let disabled = current
        current.configure(enabled: current.enabled.union([.pi]), at: now.addingTimeInterval(2))
        try check(!current.accepts(.pi, from: suspendedBatch), "off/on must reject suspended old batch")
        try check(current.accepts(.claudeCode, from: suspendedBatch), "unchanged adapter batch must survive")
        try check(!current.accepts(.pi, from: disabled))
        try check(current.accepts(.pi, from: current), "fresh reloaded stream must be accepted")
        var canonical = ObservationGeneration(enabled: [.codexDesktop], at: now)
        let legacy = canonical
        canonical.configure(enabled: [.codexDesktop], externallyMonitored: [.codexDesktop], at: now.addingTimeInterval(1))
        try check(canonical.enabled.contains(.codexDesktop), "native provider hid the original Codex bubble")
        try check(!canonical.localEnabled.contains(.codexDesktop), "native provider competes with legacy transcript observations")
        try check(!canonical.accepts(.codexDesktop, from: legacy), "old transcript batch survived provider replacement")
        let initial = ObservationEvent(key: SessionKey(workEnd: .codexDesktop, nativeID: "first-native-snapshot"),
            target: SessionTarget(bundleIdentifier: "fixture"), timestamp: now.addingTimeInterval(0.5), state: .stopped(.question))
        try check(canonical.acceptsPlugin(initial, monitoringStartedAt: now.addingTimeInterval(0.25)), "live provider's first event was lost at the later takeover cutoff")
        try check(canonical.acceptsPlugin(initial, monitoringStartedAt: initial.timestamp.addingTimeInterval(0.0005)), "millisecond native timestamp was discarded against precise host clock")
        try check(!canonical.acceptsPlugin(initial, monitoringStartedAt: nil), "unbound old event bypassed the activation cutoff")
        canonical.configure(enabled: [.codexDesktop], at: now.addingTimeInterval(2))
        try check(canonical.localEnabled.contains(.codexDesktop), "restoring built-in provider did not restore transcript observations")
        let router = AttentionRouter(startedAt: now, settings: CharSettings(filterSeconds: 0))
        let suspendedEvents = [WorkEnd.pi, .claudeCode].map { end in
            ObservationEvent(key: SessionKey(workEnd: end, nativeID: "suspended-batch"),
                             target: SessionTarget(bundleIdentifier: "fixture"), timestamp: now,
                             state: .stopped(.question))
        }
        router.ingest(suspendedEvents.filter { current.accepts($0.key.workEnd, from: suspendedBatch) })
        router.advance(to: now.addingTimeInterval(2))
        try checkEqual(router.snapshot.bubbles.map(\.workEnd), [.claudeCode])
        try check(!disabled.isNewer(than: current), "late configuration Task must not roll actor back")
        current.configure(enabled: current.enabled, at: now.addingTimeInterval(3))
        try checkEqual(current.activatedAt[.pi], now.addingTimeInterval(2))
        try checkEqual(current.changedAt, now.addingTimeInterval(3))
    }
}
