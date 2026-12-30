import Foundation
import CharCore

private final class AsyncResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    private var error: Error?

    func finish(error: Error?) {
        lock.lock()
        self.error = error
        self.completed = true
        lock.unlock()
    }

    func state() -> (completed: Bool, error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        return (completed, error)
    }
}

private func runAsync(timeout: TimeInterval = 30.0, _ body: @escaping @Sendable () async throws -> Void) throws {
    let box = AsyncResultBox()
    let task = Task.detached {
        do {
            try await body()
            box.finish(error: nil)
        } catch {
            box.finish(error: error)
        }
    }
    let timer = Timer(timeInterval: 0.02, repeats: true) { _ in }
    RunLoop.current.add(timer, forMode: .default)
    defer { timer.invalidate() }
    let deadline = Date().addingTimeInterval(timeout)
    while true {
        let current = box.state()
        if current.completed {
            if let error = current.error { throw error }
            return
        }
        if Date() >= deadline {
            task.cancel()
            try check(false, "async check timed out after \(timeout)s")
        }
        RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.02)))
    }
}

struct LoungeBridgeChecks {
    func run() throws {
        try testDisabledWhenEnvUnsetOrBlank()
        try testVisualStyleIsolation()
        try testDecoderValidationAndSafeDegradation()
        try testExecutableBridgeListVisitTimeoutAndErrors()
        try testEnvironmentInjectionAndLiveOnlyOverride()
        try testPollBackoffResetAndSanitizedNotices()
        try testRouterMultiSessionRetryMagicBubbleAndZeroSelfUseRegression()
        try testDuplicateLabelAndHarnessFormatting()
    }

    private func testDisabledWhenEnvUnsetOrBlank() throws {
        try check(!LoungeBridgeConfiguration.isEnabled(in: [:]))
        try check(LoungeBridgeConfiguration.executablePath(in: [:]) == nil)
        try check(!LoungeBridgeConfiguration.isEnabled(in: ["CHAR_LOUNGE_BRIDGE": ""]))
        try check(!LoungeBridgeConfiguration.isEnabled(in: ["CHAR_LOUNGE_BRIDGE": "   \n\t  "]))
        try checkEqual(LoungeBridgeConfiguration.executablePath(in: ["CHAR_LOUNGE_BRIDGE": " /tmp/cuckoo-bridge "]), "/tmp/cuckoo-bridge")
        try check(!WorkEnd.allCases.contains(.loungeCuckoo), "WorkEnd.allCases must stay unchanged for self-use CLI")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-lounge-plugin-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try IntegrationPluginStore(directory: root)
        try checkEqual(store.entries.count, 7)
        try check(!store.entries.contains { $0.plugin.workEnd == .loungeCuckoo })
    }

    private func testVisualStyleIsolation() throws {
        try check(WorkEnd.loungeCuckoo.isLoungeManaged)
        try checkEqual(BubbleVisualStyle.resolve(for: .loungeCuckoo, settings: CharSettings()), .pixel)
        for end in WorkEnd.allCases {
            try check(!end.isLoungeManaged, "\(end.rawValue) must not be marked Lounge-managed")
            try checkEqual(BubbleVisualStyle.resolve(for: end, settings: CharSettings()), .standard)
        }

        // Per-agent override in CharSettings + persistence round-trip
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-bubble-style-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CharSettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        var settings = CharSettings()
        settings.agentBubbleStyles[WorkEnd.claudeCode.rawValue] = .pixel
        settings.agentBubbleStyles[WorkEnd.loungeCuckoo.rawValue] = .standard
        try store.save(settings)
        let loaded = try store.load()
        try checkEqual(BubbleVisualStyle.resolve(for: .claudeCode, settings: loaded), .pixel)
        try checkEqual(BubbleVisualStyle.resolve(for: .loungeCuckoo, settings: loaded), .standard)

        // IntegrationPlugin declared bubbleVisualStyle
        let plugin = IntegrationPlugin(id: "custom.pixel", name: "Custom", workEnd: .codexCLI, bundleIdentifier: "com.example.codex", bubbleVisualStyle: .pixel)
        let entry = IntegrationPluginEntry(plugin: plugin, enabled: true, packageURL: nil, isBuiltIn: false)
        try checkEqual(BubbleVisualStyle.resolve(for: .codexCLI, settings: CharSettings(), pluginEntries: [entry]), .pixel)
        // Settings override takes precedence over plugin declaration
        var overrideSettings = CharSettings()
        overrideSettings.agentBubbleStyles[WorkEnd.codexCLI.rawValue] = .standard
        try checkEqual(BubbleVisualStyle.resolve(for: .codexCLI, settings: overrideSettings, pluginEntries: [entry]), .standard)
        // Removing override restores plugin/default style
        overrideSettings.agentBubbleStyles.removeValue(forKey: WorkEnd.codexCLI.rawValue)
        try checkEqual(BubbleVisualStyle.resolve(for: .codexCLI, settings: overrideSettings, pluginEntries: [entry]), .pixel)

        // Plugin manifest JSON round-trip & invalid style tolerance
        let encodedPlugin = try JSONEncoder().encode(plugin)
        let decodedPlugin = try JSONDecoder().decode(IntegrationPlugin.self, from: encodedPlugin)
        try checkEqual(decodedPlugin.bubbleVisualStyle, .pixel)

        let invalidPluginJSON = """
        {"schemaVersion":3,"id":"custom.bad","name":"Bad","workEnd":"claude-code","bundleIdentifier":"com.example.bad","bubbleVisualStyle":"neon"}
        """
        let decodedInvalidPlugin = try JSONDecoder().decode(IntegrationPlugin.self, from: Data(invalidPluginJSON.utf8))
        try check(decodedInvalidPlugin.bubbleVisualStyle == nil, "unknown plugin bubbleVisualStyle must be ignored")

        let numericStylePluginJSON = """
        {"schemaVersion":3,"id":"custom.num","name":"Num","workEnd":"claude-code","bundleIdentifier":"com.example.num","bubbleVisualStyle":123}
        """
        let decodedNumericPlugin = try JSONDecoder().decode(IntegrationPlugin.self, from: Data(numericStylePluginJSON.utf8))
        try check(decodedNumericPlugin.bubbleVisualStyle == nil, "type-mismatched plugin bubbleVisualStyle must be ignored")

        // Settings JSON with unknown & type-mismatched styles ignores only invalid entries
        let partialInvalidSettingsJSON = """
        {"filterSeconds":10,"graceSeconds":300,"soundEnabled":true,"launchAtLogin":true,"agentBubbleStyles":{"claude-code":"pixel","codex-cli":"unknown","pi":123}}
        """
        let decodedSettings = try JSONDecoder().decode(CharSettings.self, from: Data(partialInvalidSettingsJSON.utf8))
        try checkEqual(decodedSettings.agentBubbleStyles["claude-code"], .pixel)
        try check(decodedSettings.agentBubbleStyles["codex-cli"] == nil)
        try check(decodedSettings.agentBubbleStyles["pi"] == nil)
    }

    private func testDecoderValidationAndSafeDegradation() throws {
        let validJSON = """
        {"version":1,"items":[{"id":"s1","noticeId":"n1","at":1700000000000,"reason":"turnEnded","label":"Done","harness":"pi"}]}
        """
        let decoded = try LoungeBridgeDecoder.decodeList(from: Data(validJSON.utf8))
        try checkEqual(decoded.count, 1)
        try checkEqual(decoded[0].id, "s1")
        try checkEqual(decoded[0].noticeId, "n1")
        try checkEqual(decoded[0].reason, .turnEnded)

        do {
            _ = try LoungeBridgeDecoder.decodeList(from: Data("not-json".utf8))
            try check(false, "expected invalidJSON")
        } catch LoungeBridgeError.invalidJSON {}

        do {
            _ = try LoungeBridgeDecoder.decodeList(from: Data(#"{"version":2,"items":[]}"#.utf8))
            try check(false, "expected unsupportedVersion")
        } catch LoungeBridgeError.unsupportedVersion(2) {}

        do {
            _ = try LoungeBridgeDecoder.decodeList(from: Data(#"{"version":1,"items":[{"id":"","noticeId":"n1","at":1000,"reason":"failure","label":"x","harness":"pi"}]}"#.utf8))
            try check(false, "expected invalidPayload for empty id")
        } catch LoungeBridgeError.invalidPayload {}

        try checkEqual(try LoungeBridgeDecoder.decodeVisit(from: Data(#"{"ok":true}"#.utf8)), true)
        try checkEqual(try LoungeBridgeDecoder.decodeVisit(from: Data(#"{"ok":false}"#.utf8)), false)
        do {
            _ = try LoungeBridgeDecoder.decodeVisit(from: Data(#"{"ok":"yes"}"#.utf8))
            try check(false, "expected invalidJSON for non-bool ok")
        } catch LoungeBridgeError.invalidJSON {}
    }

    private func testExecutableBridgeListVisitTimeoutAndErrors() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-lounge-bridge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let logFile = root.appendingPathComponent("visit.log")
        let goodScript = root.appendingPathComponent("bridge-good.sh")
        try writeExecutableScript(at: goodScript, body: """
        #!/bin/sh
        if [ "$1" = "list" ]; then
          printf '%s\\n' '{"version":1,"items":[{"id":"sess-alpha","noticeId":"notice-1","at":1700000001000,"reason":"approval","label":"Approve deploy","harness":"pi"},{"id":"sess-beta","noticeId":"notice-2","at":1700000002000,"reason":"question","label":"Approve deploy","harness":"antigravity"}]}'
          exit 0
        fi
        if [ "$1" = "visit" ]; then
          printf '%s|%s\\n' "$2" "$3" >> "\(logFile.path)"
          if [ "$2" = "sess-beta" ] && [ "$3" = "notice-2" ]; then
            printf '%s\\n' '{"ok":true}'
            exit 0
          fi
          printf '%s\\n' '{"ok":false}'
          exit 1
        fi
        exit 2
        """)

        let nonZeroWithOK = root.appendingPathComponent("bridge-nonzero.sh")
        try writeExecutableScript(at: nonZeroWithOK, body: """
        #!/bin/sh
        if [ "$1" = "visit" ]; then
          printf '%s\\n' '{"ok":true}'
          exit 1
        fi
        printf '%s\\n' '{"version":2,"items":[]}'
        exit 0
        """)

        let slowScript = root.appendingPathComponent("bridge-slow.sh")
        try writeExecutableScript(at: slowScript, body: """
        #!/bin/sh
        sleep 2
        printf '%s\\n' '{"version":1,"items":[]}'
        """)

        let nonExecFile = root.appendingPathComponent("bridge-noexec.sh")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: nonExecFile)

        try runAsync {
            let missing = ExecutableLoungeBridge(executablePath: root.appendingPathComponent("missing").path, timeout: 0.5)
            let missingResult = await missing.list()
            if case .failure(.notExecutable) = missingResult {} else { try check(false, "missing path must fail safely, got \(missingResult)") }
            try checkEqual(await missing.visit(id: "a", noticeId: "b"), false)

            let directoryBridge = ExecutableLoungeBridge(executablePath: root.path, timeout: 0.5)
            let directoryResult = await directoryBridge.list()
            if case .failure(.notExecutable) = directoryResult {} else { try check(false, "directory path must not be treated as executable, got \(directoryResult)") }
            try checkEqual(await directoryBridge.visit(id: "a", noticeId: "b"), false)

            let nonExecBridge = ExecutableLoungeBridge(executablePath: nonExecFile.path, timeout: 0.5)
            let nonExecResult = await nonExecBridge.list()
            if case .failure(.notExecutable) = nonExecResult {} else { try check(false, "non-executable file must fail safely, got \(nonExecResult)") }
            try checkEqual(await nonExecBridge.visit(id: "a", noticeId: "b"), false)

            let badBridge = ExecutableLoungeBridge(executablePath: nonZeroWithOK.path, timeout: 5.0)
            let badResult = await badBridge.list()
            if case .failure(.unsupportedVersion(2)) = badResult {} else { try check(false, "version 2 must fail safely, got \(badResult)") }
            try checkEqual(await badBridge.visit(id: "a", noticeId: "b"), false)

            let slowBridge = ExecutableLoungeBridge(executablePath: slowScript.path, timeout: 0.15)
            try checkEqual(slowBridge.listTimeout, 0.15)
            try checkEqual(slowBridge.visitTimeout, 0.15)
            let slowResult = await slowBridge.list()
            if case .failure(.timedOut) = slowResult {} else { try check(false, "slow list must time out, got \(slowResult)") }
            try checkEqual(await slowBridge.visit(id: "a", noticeId: "b"), false)

            let defaultTimeouts = ExecutableLoungeBridge(executablePath: goodScript.path)
            try checkEqual(defaultTimeouts.listTimeout, 3.0)
            try checkEqual(defaultTimeouts.visitTimeout, 25.0)

            let splitScript = root.appendingPathComponent("bridge-split.sh")
            try writeExecutableScript(at: splitScript, body: """
            #!/bin/sh
            sleep 0.25
            if [ "$1" = "list" ]; then
              printf '%s\\n' '{"version":1,"items":[]}'
              exit 0
            fi
            if [ "$1" = "visit" ]; then
              printf '%s\\n' '{"ok":true}'
              exit 0
            fi
            exit 2
            """)
            let splitBridge = ExecutableLoungeBridge(executablePath: splitScript.path, listTimeout: 0.1, visitTimeout: 5.0)
            let splitListResult = await splitBridge.list()
            if case .failure(.timedOut) = splitListResult {} else { try check(false, "short listTimeout must time out independently, got \(splitListResult)") }
            try checkEqual(await splitBridge.visit(id: "sess-x", noticeId: "notice-x"), true)

            let goodBridge = ExecutableLoungeBridge(executablePath: goodScript.path, timeout: 5.0)
            let listed = await goodBridge.list()
            guard case let .success(items) = listed else {
                try check(false, "expected valid list result, got \(listed)")
                return
            }
            try checkEqual(items.count, 2)
            try checkEqual(await goodBridge.visit(id: "sess-alpha", noticeId: "notice-1"), false)
            try checkEqual(await goodBridge.visit(id: "sess-beta", noticeId: "notice-2"), true)
        }

        let visitedLines = try String(contentsOf: logFile, encoding: .utf8).split(separator: "\n").map(String.init)
        try checkEqual(visitedLines, ["sess-alpha|notice-1", "sess-beta|notice-2"])
    }

    private func testEnvironmentInjectionAndLiveOnlyOverride() throws {
        let base = ["CHAR_CUSTOM_VAR": "inherited-value", "LOUNGE_CUCKOO_LIVE_ONLY": "0"]
        let resolved = ExecutableLoungeBridge.childEnvironment(inheriting: base)
        try checkEqual(resolved["CHAR_CUSTOM_VAR"], "inherited-value")
        try checkEqual(resolved["LOUNGE_CUCKOO_LIVE_ONLY"], "1")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-lounge-env-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let envCapture = root.appendingPathComponent("env-capture.txt")
        let expectedPath = ProcessInfo.processInfo.environment["PATH"]
        let envScript = root.appendingPathComponent("bridge-env.sh")
        try writeExecutableScript(at: envScript, body: """
        #!/bin/sh
        printf '%s|%s|%s\\n' "${LOUNGE_CUCKOO_LIVE_ONLY:-unset}" "${CHAR_TEST_INHERITED:-unset}" "${PATH:-unset}" >> "\(envCapture.path)"
        printf '%s\\n' '{"version":1,"items":[]}'
        """)

        try runAsync {
            let defaultBridge = ExecutableLoungeBridge(executablePath: envScript.path, timeout: 5.0)
            let defaultList = await defaultBridge.list()
            guard case .success = defaultList else {
                try check(false, "default env bridge list failed: \(defaultList)")
                return
            }

            let overrideBridge = ExecutableLoungeBridge(
                executablePath: envScript.path,
                timeout: 5.0,
                environment: ["LOUNGE_CUCKOO_LIVE_ONLY": "0", "CHAR_TEST_INHERITED": "from-parent", "PATH": "/usr/bin:/bin"]
            )
            let overrideList = await overrideBridge.list()
            guard case .success = overrideList else {
                try check(false, "override env bridge list failed: \(overrideList)")
                return
            }
        }

        let lines = try String(contentsOf: envCapture, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.split(separator: "|", omittingEmptySubsequences: false).map(String.init) }
        try checkEqual(lines.count, 2)
        try checkEqual(lines[0][0], "1")
        if let expectedPath, !expectedPath.isEmpty {
            try checkEqual(lines[0][2], expectedPath)
        }
        try checkEqual(lines[1][0], "1")
        try checkEqual(lines[1][1], "from-parent")
        try checkEqual(lines[1][2], "/usr/bin:/bin")
    }

    private func testPollBackoffResetAndSanitizedNotices() throws {
        var backoff = LoungePollBackoff()
        let initialSuccess = backoff.recordSuccess()
        try checkEqual(initialSuccess.retryDelay, 2.0)
        try check(initialSuccess.terminalNotice == nil)

        let secretPath = "/Users/private-user/secret-dir/cuckoo-bridge"
        let firstFail = backoff.recordFailure(.notExecutable(secretPath))
        try checkEqual(firstFail.retryDelay, 4.0)
        try check(firstFail.terminalNotice != nil)
        try check(firstFail.terminalNotice?.contains(secretPath) == false)
        try check(firstFail.terminalNotice?.contains("private-user") == false)

        let secondFail = backoff.recordFailure(.notExecutable(secretPath))
        try checkEqual(secondFail.retryDelay, 8.0)
        try check(secondFail.terminalNotice == nil, "repeated identical failure must not emit duplicate notice")

        let thirdFail = backoff.recordFailure(.notExecutable("/another/secret"))
        try checkEqual(thirdFail.retryDelay, 16.0)
        try check(thirdFail.terminalNotice == nil, "same failure category must not emit duplicate notice")

        let secretDetail = "raw-stack-or-detail-token"
        let fourthFail = backoff.recordFailure(.launchFailed(secretDetail))
        try checkEqual(fourthFail.retryDelay, 30.0)
        try check(fourthFail.terminalNotice != nil, "changed failure kind must emit sanitized notice")
        try check(fourthFail.terminalNotice?.contains(secretDetail) == false)

        let fifthFail = backoff.recordFailure(.launchFailed(secretDetail))
        try checkEqual(fifthFail.retryDelay, 30.0)
        try check(fifthFail.terminalNotice == nil)

        let payloadFail = backoff.recordFailure(.invalidPayload("sensitive-json-fragment"))
        try checkEqual(payloadFail.retryDelay, 30.0)
        try check(payloadFail.terminalNotice != nil)
        try check(payloadFail.terminalNotice?.contains("sensitive-json-fragment") == false)

        let recovered = backoff.recordSuccess()
        try checkEqual(recovered.retryDelay, 2.0)
        try check(recovered.terminalNotice != nil, "recovery must emit one notice")
        try checkEqual(backoff.consecutiveFailures, 0)
        try check(backoff.activeFailure == nil)

        let steadySuccess = backoff.recordSuccess()
        try checkEqual(steadySuccess.retryDelay, 2.0)
        try check(steadySuccess.terminalNotice == nil, "steady success must stay silent")

        let postRecoveryFail = backoff.recordFailure(.timedOut)
        try checkEqual(postRecoveryFail.retryDelay, 4.0)
        try check(postRecoveryFail.terminalNotice != nil)
    }

    private func testRouterMultiSessionRetryMagicBubbleAndZeroSelfUseRegression() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_100)
        // Enable inlineFeedbackEnabled (Magic Bubble) and default 10s filterSeconds to verify both:
        // 1) Lounge unread notices surface immediately even with pre-start timestamps
        // 2) Magic Bubble safely degrades to direct visit (no fake inline feedback)
        // 3) Self-use CLI session keeps its standard 10s filter and behavior
        let router = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 10, inlineFeedbackEnabled: true))
        let cliKey = SessionKey(workEnd: .claudeCode, nativeID: "cli-1")
        router.ingest([ObservationEvent(key: cliKey, target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"),
                                        timestamp: start.addingTimeInterval(1), state: .stopped(.question))])

        let notice1 = LoungeBridgeNotice(id: "sess-alpha", noticeId: "notice-1", at: (start.timeIntervalSince1970 - 30) * 1000,
                                         reason: .approval, label: "Approve deploy", harness: "pi")
        let notice2 = LoungeBridgeNotice(id: "sess-beta", noticeId: "notice-2", at: (start.timeIntervalSince1970 - 10) * 1000,
                                         reason: .question, label: "Approve deploy", harness: "antigravity")
        let changedInitial = router.syncLoungeNotices([notice1, notice2], at: start)
        try check(changedInitial)
        try check(!router.syncLoungeNotices([notice1, notice2], at: start), "unchanged poll must not trigger duplicate publish")
        router.advance(to: start)

        // Self-use CLI stays filtered at t=start (1s elapsed < 10s filter), while Lounge appears immediately.
        try check(router.nextVisit(for: .claudeCode) == nil)
        let choices = router.loungeVisitChoices()
        try checkEqual(choices.count, 2)
        try check(router.defaultVisit(for: .loungeCuckoo) == nil, "multiple Lounge notices must open session chooser")

        for choice in choices {
            try check(router.openFeedback(for: choice.key) == nil, "Magic Bubble must degrade to visit without fake feedback")
            try check(choice.target.projectPath == nil, "harness must not masquerade as projectPath")
        }

        // Verify labels distinguish the two sessions by harness without cross-talk.
        let alphaChoice = choices.first { $0.target.loungeSessionID == "sess-alpha" }!
        let betaChoice = choices.first { $0.target.loungeSessionID == "sess-beta" }!
        try checkEqual(alphaChoice.target.loungeNoticeID, "notice-1")
        try checkEqual(betaChoice.target.loungeNoticeID, "notice-2")
        try checkEqual(LoungeChoiceFormatting.harness(for: alphaChoice), "pi")
        try checkEqual(LoungeChoiceFormatting.harness(for: betaChoice), "antigravity")
        try checkEqual(LoungeChoiceFormatting.title(for: alphaChoice, among: choices), "Approve deploy [pi]")
        try checkEqual(LoungeChoiceFormatting.title(for: betaChoice, among: choices), "Approve deploy [antigravity]")

        // Visit failure must retain the bubble and keep both items retryable.
        let anchor = ReturnAnchor(id: "origin-1", bundleIdentifier: "com.apple.TextEdit", token: "app", accuracy: .application)
        router.completeVisit(betaChoice, outcome: .unavailable, sourceAnchor: anchor, at: start.addingTimeInterval(2))
        try checkEqual(router.loungeVisitChoices().count, 2)
        try check(router.snapshot.hold == nil)

        // Retry success (.fallback) clears only the visited item, creates Hold, and allows returnHome.
        router.completeVisit(betaChoice, outcome: .fallback, sourceAnchor: anchor, at: start.addingTimeInterval(3))
        let remaining = router.loungeVisitChoices()
        try checkEqual(remaining.map(\.target.loungeNoticeID), ["notice-1"])
        try checkEqual(router.snapshot.navigationFeedback, .fallback)
        try checkEqual(router.snapshot.hold?.anchor.id, "origin-1")
        try checkEqual(router.defaultVisit(for: .loungeCuckoo)?.target.loungeNoticeID, "notice-1")
        router.completeReturn(outcome: .fallback)
        try check(router.snapshot.hold == nil, "returnHome must still work after .fallback Lounge visit")

        // Stale concurrent Lounge completion must not clobber a newer navigation's Hold/feedback.
        let newerAnchor = ReturnAnchor(id: "newer-origin", bundleIdentifier: "com.apple.TextEdit", token: "app2", accuracy: .application)
        router.completeVisit(SessionVisit(key: cliKey, target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"), occurrence: nil, observedAt: start.addingTimeInterval(3.5)),
                             outcome: .fallback, sourceAnchor: newerAnchor, at: start.addingTimeInterval(3.5))
        router.completeVisit(alphaChoice, outcome: .fallback, sourceAnchor: nil, at: start.addingTimeInterval(3.6), preserveNavigationFeedback: true)
        try checkEqual(router.snapshot.hold?.anchor.id, "newer-origin")
        try check(router.loungeVisitChoices().isEmpty)

        // Immediate re-poll still listing visited noticeIds must not resurrect them.
        try check(!router.syncLoungeNotices([notice1, notice2], at: start.addingTimeInterval(4)))
        try check(router.loungeVisitChoices().isEmpty)

        // When Lounge clears all notices on its side, sync removes them cleanly.
        router.syncLoungeNotices([], at: start.addingTimeInterval(5))
        try check(router.loungeVisitChoices().isEmpty)
        try check(!router.snapshot.bubbles.contains { $0.workEnd == .loungeCuckoo })

        // Self-use CLI still surfaces normally after its 10s filter expires.
        router.advance(to: start.addingTimeInterval(11))
        try checkEqual(router.nextVisit(for: .claudeCode)?.key, cliKey)
    }

    private func testDuplicateLabelAndHarnessFormatting() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_200)
        let router = AttentionRouter(startedAt: now, settings: CharSettings(filterSeconds: 0))
        router.syncLoungeNotices([
            LoungeBridgeNotice(id: "session-aaaa1111", noticeId: "notice-111111", at: 1_700_000_200_000, reason: .turnEnded, label: "Same Title", harness: "pi"),
            LoungeBridgeNotice(id: "session-bbbb2222", noticeId: "notice-222222", at: 1_700_000_201_000, reason: .failure, label: "Same Title", harness: "pi"),
            LoungeBridgeNotice(id: "session-bbbb2222", noticeId: "notice-333333", at: 1_700_000_202_000, reason: .approval, label: "Same Title", harness: "pi")
        ], at: now)
        router.advance(to: now)
        let choices = router.loungeVisitChoices()
        try checkEqual(choices.count, 3)
        let titles = choices.map { LoungeChoiceFormatting.title(for: $0, among: choices) }
        try checkEqual(Set(titles).count, 3)
    }

    private func writeExecutableScript(at url: URL, body: String) throws {
        try Data(body.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}
