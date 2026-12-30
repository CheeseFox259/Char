import Foundation
import CharCore

struct Phase1CoreChecks {
    func run() throws {
        try testPinnedOriginLifecycle()
        try testLiveRequestSyncAndFilterBypass()
        try testDeadlineCalculation()
        try testGradedDeliveryAndQuickCommandOrdering()
        try testPluginConfigSchemaAndOverrides()
    }

    private func testPinnedOriginLifecycle() throws {
        let start = Date(timeIntervalSince1970: 10_000)
        let router = AttentionRouter(
            startedAt: start,
            settings: CharSettings(filterSeconds: 0, graceSeconds: 30, originPolicy: .latest, applicationOrigins: true)
        )
        let pinnedAnchor = ReturnAnchor(id: "pinned-doc", bundleIdentifier: "com.microsoft.VSCode", token: "tab-1", accuracy: .exact)
        let otherAnchor = ReturnAnchor(id: "other-browser", bundleIdentifier: "com.tabbit-ai.Tabbit", token: "tab-2", accuracy: .exact)
        try check(router.pinOrigin(pinnedAnchor))
        try check(router.snapshot.hold?.isPinned == true && router.snapshot.hold?.anchor == pinnedAnchor)

        // Grace expiry while outside Agent must NOT clear a pinned origin.
        router.updateFocus(FocusContext(isAgent: false), at: start.addingTimeInterval(120))
        try check(router.snapshot.hold?.anchor == pinnedAnchor && router.snapshot.hold?.isPinned == true,
                  "pinned origin expired during non-Agent grace window")
        try check(router.nextDeadline == nil, "pinned origin must not schedule a grace-expiration timer")

        // Manual return to the pinned source must NOT clear a pinned origin.
        router.updateFocus(FocusContext(isAgent: false, sourceAnchorID: pinnedAnchor.id), at: start.addingTimeInterval(125))
        try check(router.snapshot.hold?.anchor == pinnedAnchor && router.snapshot.hold?.isPinned == true,
                  "manual arrival at pinned workspace cleared pinned origin")

        // Visiting an Agent under .latest policy must NOT overwrite a pinned origin.
        let claudeKey = SessionKey(workEnd: .claudeCode, nativeID: "s1")
        router.ingest([ObservationEvent(key: claudeKey, target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"),
                                        timestamp: start.addingTimeInterval(126), state: .stopped(.question))])
        router.advance(to: start.addingTimeInterval(126))
        router.completeVisit(key: claudeKey, outcome: .fallback, sourceAnchor: otherAnchor, at: start.addingTimeInterval(126))
        try check(router.snapshot.hold?.anchor == pinnedAnchor && router.snapshot.hold?.isPinned == true,
                  "latest-origin visit overwrote pinned origin")

        // Completing a Ctrl+B return trip keeps the pinned origin ready for future Agent visits.
        router.completeReturn(outcome: .exact)
        try check(router.snapshot.hold?.anchor == pinnedAnchor && router.snapshot.hold?.isPinned == true,
                  "completing return cleared pinned origin")

        // Unpinning while non-Agent converts to ordinary Hold and starts fresh grace countdown;
        // unpinning while already back at the source ends Hold immediately.
        router.updateFocus(FocusContext(isAgent: false), at: start.addingTimeInterval(130))
        try check(router.setHoldPinned(false))
        try check(router.snapshot.hold?.isPinned == false && router.snapshot.hold?.anchor == pinnedAnchor)
        try check(router.setHoldPinned(true))
        router.updateFocus(FocusContext(isAgent: false, sourceAnchorID: pinnedAnchor.id), at: start.addingTimeInterval(131))
        try check(router.setHoldPinned(false))
        try check(router.snapshot.hold == nil, "unpinning while already focused on source should clear Hold")

        // Closed source invalidates even a pinned origin.
        try check(router.pinOrigin(pinnedAnchor))
        router.invalidateAnchor(id: pinnedAnchor.id)
        try check(router.snapshot.hold == nil, "closed target must invalidate pinned origin")

        // Application-level pin obeys applicationOrigins setting.
        let appAnchor = ReturnAnchor(id: "app-only", bundleIdentifier: "com.tencent.xinWeChat", token: "app-only", accuracy: .application)
        let strictRouter = AttentionRouter(startedAt: start, settings: CharSettings(applicationOrigins: false))
        try check(!strictRouter.pinOrigin(appAnchor), "application pin bypassed applicationOrigins=false")
    }

    private func testLiveRequestSyncAndFilterBypass() throws {
        let start = Date(timeIntervalSince1970: 50_000)
        let preStart = start.addingTimeInterval(-90)
        let router = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 10, inlineFeedbackEnabled: true))

        let liveApproval = SessionKey(workEnd: .codexDesktop, nativeID: "live-approval")
        let historicalEnded = SessionKey(workEnd: .codexDesktop, nativeID: "old-ended")
        let passiveStop = SessionKey(workEnd: .claudeCode, nativeID: "passive-stop")

        var generation = ObservationGeneration(enabled: [.codexDesktop, .claudeCode], at: start)
        generation.configure(enabled: [.codexDesktop, .claudeCode], externallyMonitored: [.codexDesktop], at: start)

        let liveEvent = ObservationEvent(
            key: liveApproval,
            target: SessionTarget(bundleIdentifier: "com.openai.codex"),
            timestamp: preStart,
            state: .stopped(.approval),
            isLiveSnapshot: true
        )
        let staleTurnEnd = ObservationEvent(
            key: historicalEnded,
            target: SessionTarget(bundleIdentifier: "com.openai.codex"),
            timestamp: preStart,
            state: .stopped(.turnEnded),
            isLiveSnapshot: true
        )
        let passiveNewStop = ObservationEvent(
            key: passiveStop,
            target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"),
            timestamp: start,
            state: .stopped(.turnEnded)
        )

        try check(generation.acceptsPlugin(liveEvent, monitoringStartedAt: start), "live approval snapshot must pass generation cutoff")
        try check(!generation.acceptsPlugin(staleTurnEnd, monitoringStartedAt: start), "historical turnEnded must never pass as live sync")

        router.ingest([liveEvent, staleTurnEnd, passiveNewStop])
        router.advance(to: start)
        try check(router.nextVisit(for: .codexDesktop)?.key == liveApproval,
                  "live in-flight approval must surface immediately on cold start without waiting filterSeconds")
        try check(!router.snapshot.bubbles.flatMap(\.items).contains { $0.key == historicalEnded },
                  "historical turnEnded replayed on cold start")
        try check(router.nextVisit(for: .claudeCode) == nil,
                  "ordinary passive stop bypassed filterSeconds")

        // Verified InlineFeedbackRequest arriving for a fresh stop also bypasses filterSeconds.
        let piKey = SessionKey(workEnd: .pi, nativeID: "pi-live-question")
        router.ingest([ObservationEvent(key: piKey, target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"),
                                        timestamp: start, state: .stopped(.question))])
        try check(router.nextVisit(for: .pi) == nil)
        let request = InlineFeedbackRequest(
            pluginID: "builtin.agent.pi", instanceID: "inst-1", requestID: "req-1", revision: "1",
            occurrence: AttentionOccurrence(key: piKey, stoppedAt: start),
            kind: .questionnaire, title: "Pick option",
            questions: [FeedbackQuestion(id: "q1", prompt: "Choose", options: [FeedbackOption(id: "0", title: "Yes")])]
        )
        router.receiveFeedback(request)
        try check(router.nextVisit(for: .pi)?.key == piKey && router.openFeedback(for: piKey) == request,
                  "verified inline feedback request did not promote waiting session immediately")
    }

    private func testDeadlineCalculation() throws {
        let t0 = Date(timeIntervalSince1970: 80_000)
        let router = AttentionRouter(startedAt: t0, settings: CharSettings(filterSeconds: 10, graceSeconds: 45))
        try check(router.nextDeadline == nil, "idle router must report nil deadline")

        let key = SessionKey(workEnd: .claudeCode, nativeID: "deadline-1")
        router.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"),
                                        timestamp: t0, state: .stopped(.question))])
        try checkEqual(router.nextDeadline, t0.addingTimeInterval(10))

        // At t0+10, item enters queue and schedules 0.25s sound batch debounce.
        router.advance(to: t0.addingTimeInterval(10))
        try checkEqual(router.nextDeadline, t0.addingTimeInterval(10.25))

        // At t0+10.25, initial batch flushes; next deadline is the 300s escalation (t0+310).
        router.advance(to: t0.addingTimeInterval(10.25))
        _ = router.drainEffects()
        try checkEqual(router.nextDeadline, t0.addingTimeInterval(310))

        // After escalation at t0+310 and draining at t0+310.25, no further timer is needed.
        router.advance(to: t0.addingTimeInterval(310))
        try checkEqual(router.nextDeadline, t0.addingTimeInterval(310.25))
        router.advance(to: t0.addingTimeInterval(310.25))
        _ = router.drainEffects()
        try check(router.nextDeadline == nil, "escalated and drained router still requested wakeups")

        // Visiting creates Hold; while in Agent focus, grace is paused so nextDeadline is nil;
        // leaving Agent schedules exact grace expiration.
        let anchor = ReturnAnchor(id: "origin", bundleIdentifier: "com.tabbit-ai.Tabbit", token: "t", accuracy: .exact)
        router.completeVisit(key: key, outcome: .fallback, sourceAnchor: anchor, at: t0.addingTimeInterval(311))
        try check(router.nextDeadline == nil, "Hold paused on Agent focus should not schedule grace wakeup")
        router.updateFocus(FocusContext(isAgent: false), at: t0.addingTimeInterval(312))
        try checkEqual(router.nextDeadline, t0.addingTimeInterval(312 + 45))
    }

    private func testGradedDeliveryAndQuickCommandOrdering() throws {
        let t0 = Date(timeIntervalSince1970: 90_000)
        let settings = CharSettings(
            filterSeconds: 0,
            soundEnabled: true,
            groupPolicies: [
                AttentionPresentationGroup.ended.rawValue: .quietBadge,
                AttentionPresentationGroup.issue.rawValue: .silent
            ],
            quickCommandEnabled: false
        )
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CharSettings.self, from: encoded)
        try checkEqual(decoded, settings)

        let router = AttentionRouter(startedAt: t0, settings: settings)
        let endedKey = SessionKey(workEnd: .claudeCode, nativeID: "ended")
        let issueKey = SessionKey(workEnd: .codexCLI, nativeID: "issue")
        let questionKey = SessionKey(workEnd: .pi, nativeID: "question")
        let runningKey = SessionKey(workEnd: .kimiCLI, nativeID: "running")

        router.ingest([
            ObservationEvent(key: endedKey, target: SessionTarget(bundleIdentifier: "a"), timestamp: t0, state: .stopped(.turnEnded)),
            ObservationEvent(key: issueKey, target: SessionTarget(bundleIdentifier: "b"), timestamp: t0, state: .stopped(.failure)),
            ObservationEvent(key: questionKey, target: SessionTarget(bundleIdentifier: "c"), timestamp: t0, state: .stopped(.question)),
            ObservationEvent(key: runningKey, target: SessionTarget(bundleIdentifier: "d"), timestamp: t0, state: .running)
        ])
        router.advance(to: t0)
        router.advance(to: t0.addingTimeInterval(0.3))
        let initialNotices = router.drainEffects().flatMap(\.notices)
        try check(initialNotices.first { $0.occurrence.key == questionKey }?.audible == true)
        try check(initialNotices.first { $0.occurrence.key == issueKey }?.audible == false)
        try check(initialNotices.first { $0.occurrence.key == endedKey }?.audible == false)

        // Quiet-badge bubbles remain visible at scale 1.0 and emit no 300s escalation.
        let later = t0.addingTimeInterval(305)
        router.advance(to: later)
        router.advance(to: later.addingTimeInterval(0.3))
        let escalations = router.drainEffects().flatMap(\.notices)
        try check(!escalations.contains { $0.occurrence.key == endedKey }, "quietBadge group emitted escalation")
        try check(escalations.first { $0.occurrence.key == issueKey }?.audible == false, "silent group played escalation sound")
        try check(escalations.first { $0.occurrence.key == questionKey }?.audible == true)

        let endedBubble = router.snapshot.bubbles.first { $0.workEnd == .claudeCode }!
        let issueBubble = router.snapshot.bubbles.first { $0.workEnd == .codexCLI }!
        try checkEqual(endedBubble.scale(at: later, policies: settings.effectiveGroupPolicies), 1.0)
        try check(issueBubble.scale(at: later, policies: settings.effectiveGroupPolicies) > 1.45)

        // Quick Command Ring orders urgent items before running sessions.
        try checkEqual(router.quickCommandBubbles.map(\.workEnd), [.pi, .codexCLI, .claudeCode, .kimiCLI])
    }

    private func testPluginConfigSchemaAndOverrides() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-schema-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pkg = root.appendingPathComponent("sample.charintegration")
        try FileManager.default.createDirectory(at: pkg, withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: pkg.appendingPathComponent("adapter.sh"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pkg.appendingPathComponent("adapter.sh").path)

        let schema: [PluginConfigField] = [
            PluginConfigField(key: "cliRoot", title: "CLI Root", kind: .path, defaultValue: "/tmp/default"),
            PluginConfigField(key: "verbose", title: "Verbose", kind: .boolean, defaultValue: "false"),
            PluginConfigField(key: "mode", title: "Mode", kind: .choice, options: ["fast", "strict"], defaultValue: "fast")
        ]
        let plugin = IntegrationPlugin(
            schemaVersion: 3,
            id: "vendor.configurable",
            name: "Configurable",
            workEnd: WorkEnd(rawValue: "vendor.configurable")!,
            bundleIdentifier: "com.example.configurable",
            version: "1.0",
            clientInterface: .cli,
            adapter: AdapterDescriptor(
                runtime: .executable,
                entrypoint: "adapter.sh",
                capabilities: [.monitor],
                configuration: ["mode": "strict"],
                configSchema: schema
            )
        )
        try JSONEncoder().encode(plugin).write(to: pkg.appendingPathComponent("manifest.json"))

        let store = try IntegrationPluginStore(directory: root.appendingPathComponent("catalog"))
        let imported = try store.importPackage(at: pkg)
        try checkEqual(imported.effectiveConfiguration["cliRoot"], "/tmp/default")
        try checkEqual(imported.effectiveConfiguration["mode"], "strict")
        try checkEqual(imported.effectiveConfiguration["verbose"], "false")

        try store.setConfiguration(["cliRoot": "/tmp/custom", "verbose": "true"], for: plugin.id)
        try store.reload()
        let reloaded = store.entries.first { $0.id == plugin.id }!
        try checkEqual(reloaded.effectiveConfiguration["cliRoot"], "/tmp/custom")
        try checkEqual(reloaded.effectiveConfiguration["verbose"], "true")
        try checkEqual(reloaded.effectiveConfiguration["mode"], "strict")

        var rejectedChoice = false
        do {
            try store.setConfiguration(["mode": "unknown"], for: plugin.id)
        } catch {
            rejectedChoice = true
        }
        try check(rejectedChoice, "invalid choice configuration value was accepted")

        // Re-importing preserves user overrides.
        let upgraded = try store.importPackage(at: pkg, replacingExisting: true)
        try checkEqual(upgraded.userConfiguration["cliRoot"], "/tmp/custom")
    }
}
