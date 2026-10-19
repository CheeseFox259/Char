import AppKit
import CharCore
import CharPluginHost

extension CompanionRuntime {
    func runInteractionSmoke() async throws {
        guard demo, let catalog = pluginStore, let host = capabilityHost else { throw AdapterFailure.unavailable("Isolated host missing") }
        defer { host.stopAll(); try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw AdapterFailure.unavailable(message) } }
        func click(_ window: NSWindow, at point: NSPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1) { window.sendEvent(event) }
            }
        }
        func typeText(_ text: String, in window: NSWindow) throws {
            // Exercise the native editing control and its change notification without
            // forging WindowServer keyboard focus or invoking input-method services.
            func editable(in view: NSView) -> NSTextView? {
                if let text = view as? NSTextView, text.isEditable { return text }
                return view.subviews.lazy.compactMap { editable(in: $0) }.first
            }
            guard let root = window.contentView, let editor = editable(in: root) else { throw AdapterFailure.unavailable("Native text editing control unavailable") }
            let range = NSRange(location: editor.string.utf16.count, length: 0)
            guard editor.shouldChangeText(in: range, replacementString: text) else { throw AdapterFailure.unavailable("Native text edit rejected") }
            editor.textStorage?.replaceCharacters(in: range, with: text)
            editor.didChangeText()
        }
        for end in enabledWorkEnds { router.remove(workEnd: end) }
        var enabled = settings; enabled.inlineFeedbackEnabled = true; enabled.filterSeconds = 0; enabled.soundEnabled = false
        settings = enabled; router.updateSettings(enabled)
        if let path = ProcessInfo.processInfo.environment["CHAR_INTERACTION_SKIN"], let skinStore {
            let skin = try skinStore.importPackage(at: URL(fileURLWithPath: path))
            selectSkin(skin.id)
        }
        // This source is only loaded by the development command, never by normal runtime.
        let source = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHAR_FEEDBACK_FIXTURE"] ?? "examples/integrations/feedback-fixture/adapter.py")
        let directory = store.fileURL.deletingLastPathComponent().appendingPathComponent("feedback.charintegration")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(contentsOf: source).write(to: directory.appendingPathComponent("adapter.py"))
        let end = WorkEnd.codexDesktop
        let kind = FeedbackKind(rawValue: ProcessInfo.processInfo.environment["CHAR_FEEDBACK_KIND"] ?? "approval") ?? .approval
        let supplement = ProcessInfo.processInfo.environment["CHAR_FEEDBACK_SUPPLEMENT"] == "true"
        let oversized = CommandLine.arguments.contains("--interaction-overflow-smoke")
        let manifest = IntegrationPlugin(schemaVersion: 3, id: "builtin.agent.codexDesktop", name: "Development feedback", workEnd: end,
            bundleIdentifier: "org.char.development", version: "1", clientInterface: .desktop,
            adapter: AdapterDescriptor(runtime: .python3, entrypoint: "adapter.py", capabilities: [.monitor, .visit, .feedback], configuration: ["kind": kind.rawValue, "verifySmokeAnswers": "true", "oversized": oversized ? "true" : "false", "supplement": supplement ? "true" : "false"]))
        try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("manifest.json"))
        _ = try catalog.importPackage(at: directory, replacingExisting: true); reloadPlugins()
        for _ in 0..<30 {
            if host.health[manifest.id]?.status == .ready { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = try await host.request(manifest.id, method: "inspect")
        router.ingest(host.drainEvents()); router.advance(to: Date())
        for request in host.drainFeedbackRequests() { router.receiveFeedback(request) }
        publish()
        guard let bubble = panel.surface.buttons.first(where: { $0.renderedWorkEnd == end }) else { throw AdapterFailure.unavailable("Native bubble missing") }
        let clickBegan = ProcessInfo.processInfo.systemUptime
        bubble.beginBubblePress()
        try require(bubble.finishBubblePress(atSurfacePoint: NSPoint(x: bubble.presentationFrame.midX, y: bubble.presentationFrame.midY)), "Native bubble hit failed")
        if oversized {
            for _ in 0..<60 {
                if router.snapshot.hold != nil { break }; try await Task.sleep(nanoseconds: 50_000_000)
            }
            try require(interactionPanel == nil && router.snapshot.inlineWindow == nil && router.snapshot.hold != nil,
                "Oversized feedback did not bypass the form and visit its Agent")
            try require((try await host.request(manifest.id, method: "inspect"))["lastVisited"] as? String == "fixture-root",
                "Oversized feedback visited the wrong session")
            returnHome()
            print("Oversized native feedback form bypassed to its exact development session; no clipped form or scrollbars. Real Agent NOT tested.")
            return
        }
        for _ in 0..<30 {
            if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000)
        }
        try require(interactionPanel?.isVisible == true && router.snapshot.inlineWindow != nil && snapshot.hold == nil, "Feedback panel or ownership missing")
        let firstVisibleMilliseconds = (ProcessInfo.processInfo.systemUptime-clickBegan)*1000
        if kind == .approval, !panel.surface.reducesMotionForDiagnostics, let window = interactionPanel,
           let blur = window.contentView?.subviews.first(where: { $0 is NSVisualEffectView }) {
            try await Task.sleep(nanoseconds: 70_000_000)
            let opacity = blur.layer?.presentation()?.opacity ?? 1
            try require(opacity > 0 && opacity < 1, "Blur did not fade during bubble extension: \(opacity)")
            print("Blur opacity during extension: \(opacity)")
        }
        for _ in 0..<100 {
            if interactionPanel?.contentPresentedForDiagnostics == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try require(interactionPanel?.contentPresentedForDiagnostics == true,"Native feedback controls did not finish presenting")
        print("Magic bubble latency: visible=\(Int(firstVisibleMilliseconds))ms, controls=\(Int((ProcessInfo.processInfo.systemUptime-clickBegan)*1000))ms")
        if let window = interactionPanel {
            let image = window.dataWithPDF(inside: window.contentView?.bounds ?? .zero)
            if let path = ProcessInfo.processInfo.environment["CHAR_INTERACTION_PDF"] { try image.write(to: URL(fileURLWithPath: path)) }
            if let path = ProcessInfo.processInfo.environment["CHAR_INTERACTION_PNG"] {
                try await Task.sleep(nanoseconds: 150_000_000)
                let capture = Process(); capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-l", String(window.windowNumber), path]
                try capture.run(); capture.waitUntilExit()
                try require(capture.terminationStatus == 0, "Own-window screenshot failed")
            }
        }
        if CommandLine.arguments.contains("--interaction-preview") {
            let seconds = min(60, max(1, Int(ProcessInfo.processInfo.environment["CHAR_INTERACTION_PREVIEW_SECONDS"] ?? "20") ?? 20))
            print("Isolated development feedback window ready; no native Agent. Preview \(seconds) seconds."); fflush(stdout)
            try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
        }
        if kind == .shortReply, let window = interactionPanel {
            try typeText("Discard this draft", in: window)
        }
        if let window = interactionPanel,
           let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
             windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            NSApp.postEvent(escape, atStart: true); try await Task.sleep(nanoseconds: 100_000_000)
        }
        publish()
        try require(router.nextVisit(for: end) != nil && interactionPanel == nil, "Unsubmitted close cleared reminder")
        visit(end)
        for _ in 0..<30 {
            if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard let form = interactionPanel else { throw AdapterFailure.unavailable("Reopened native form missing") }
        try await Task.sleep(nanoseconds: 400_000_000)
        if kind == .shortReply {
            try typeText("Disposable native window test", in: form)
        } else if supplement {
            // Typing preserves the initial Alpha choice; changing to Beta
            // afterwards must preserve the text. The adapter verifies both.
            try typeText("because calm", in: form)
            click(form, at: NSPoint(x: 25, y: form.frame.height - 160))
        } else {
            // Approval selects the first option; the questionnaire starts with
            // Alpha selected and adds Beta. Coordinates follow the compact form.
            click(form, at: NSPoint(x: 25, y: form.frame.height - (kind == .questionnaire ? 160 : 121)))
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        click(form, at: NSPoint(x: form.frame.width - 60, y: 28))
        for _ in 0..<30 {
            if router.nextVisit(for: end) == nil { break }; try await Task.sleep(nanoseconds: 50_000_000)
        }
        try require(router.nextVisit(for: end) == nil && interactionPanel == nil, "Correlated receipt did not close and acknowledge")

        let now = Date()
        router.ingest((0..<2).map { index in ObservationEvent(key: SessionKey(workEnd: end, nativeID: "running-\(index)"),
            target: SessionTarget(bundleIdentifier: "org.char.development", sessionName: "Development session", projectPath: "/disposable/project-\(index)"), timestamp: now, state: .running) })
        router.advance(to: now); publish()
        try await Task.sleep(nanoseconds: 150_000_000) // Let the newly reappearing bubble's presentation layer commit.
        guard let runningBubble = panel.surface.buttons.first(where: { $0.renderedWorkEnd == end }) else { throw AdapterFailure.unavailable("Running bubble missing") }
        runningBubble.beginBubblePress()
        try require(runningBubble.finishBubblePress(atSurfacePoint: NSPoint(x: runningBubble.presentationFrame.midX, y: runningBubble.presentationFrame.midY)), "Running bubble hit failed")
        for _ in 0..<30 { if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(interactionPanel?.isVisible == true && snapshot.hold == nil && snapshot.inlineWindow == nil, "Multi-running chooser created Hold or feedback")
        if let window = interactionPanel, !panel.surface.reducesMotionForDiagnostics,
           let blur = window.contentView?.subviews.first(where: { $0 is NSVisualEffectView }) {
            try await Task.sleep(nanoseconds: 70_000_000)
            let opacity = blur.layer?.presentation()?.opacity ?? 1
            try require(opacity > 0 && opacity < 1, "Session chooser did not extend/fade from bubble: \(opacity)")
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        if let window = interactionPanel, let path = ProcessInfo.processInfo.environment["CHAR_INTERACTION_PNG"] {
            let destination = URL(fileURLWithPath: path).deletingPathExtension().path + "-menu.png"
            let capture = Process(); capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-l", String(window.windowNumber), destination]; try capture.run(); capture.waitUntilExit()
            try require(capture.terminationStatus == 0, "Own chooser screenshot failed")
        }
        // A real AppKit event delivered outside the chooser closes it without adopting the source.
        if let outside = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) {
            NSApp.postEvent(outside, atStart: true)
        }
        for _ in 0..<30 { if interactionPanel == nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(interactionPanel == nil && router.snapshot.hold == nil, "Outside event did not dismiss chooser cleanly")
        visit(end)
        for _ in 0..<30 { if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        if let window = interactionPanel {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let click = NSEvent.mouseEvent(with: type, location: NSPoint(x: window.frame.width / 2, y: window.frame.height - 34), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1) { window.sendEvent(click) }
            }
        }
        for _ in 0..<30 { if router.snapshot.hold != nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(interactionPanel == nil && router.snapshot.hold != nil && router.nextVisit(for: end) == nil, "Native chooser click failed to visit running target and adopt original source")
        try require((try await host.request(manifest.id, method: "inspect"))["lastVisited"] as? String == "running-0", "Native mouse row selection sent the wrong identity")
        returnHome()
        for _ in 0..<30 { if router.snapshot.hold == nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(router.snapshot.hold == nil, "Development running-visit return did not end Hold")
        visit(end)
        for _ in 0..<30 { if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        if let window = interactionPanel {
            for (characters, keyCode) in [("\u{f701}", UInt16(125)), ("\r", UInt16(36))] {
                if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) {
                    NSApp.postEvent(key, atStart: false); try await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
        for _ in 0..<30 { if router.snapshot.hold != nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(interactionPanel == nil && router.snapshot.hold != nil, "Arrow/Return native chooser navigation failed")
        try require((try await host.request(manifest.id, method: "inspect"))["lastVisited"] as? String == "running-1", "Arrow/Return selected the wrong native session identity")
        returnHome()
        for _ in 0..<30 { if router.snapshot.hold == nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(router.snapshot.hold == nil, "Keyboard-selected development visit failed to return")
        router.ingest((2..<6).map { index in ObservationEvent(key: SessionKey(workEnd: end, nativeID: "running-\(index)"),
            target: SessionTarget(bundleIdentifier: "org.char.development", sessionName: "Development session", projectPath: "/disposable/project-\(index)"),
            timestamp: Date(), state: .running) })
        router.advance(to: Date()); publish(); visit(end)
        for _ in 0..<30 { if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        if let window = interactionPanel {
            for keyCode in [UInt16(125), 125, 125, 125, 36] {
                let characters = keyCode == 36 ? "\r" : "\u{f701}"
                if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) {
                    NSApp.postEvent(key, atStart: false); try await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
        for _ in 0..<30 { if router.snapshot.hold != nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(interactionPanel == nil && router.snapshot.hold != nil, "Paged chooser did not preserve Arrow/Return navigation")
        try require((try await host.request(manifest.id, method: "inspect"))["lastVisited"] as? String == "running-4", "Cross-page keyboard selection visited the wrong identity")
        returnHome()
        for _ in 0..<30 { if router.snapshot.hold == nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        router.ingest((2..<6).map { index in ObservationEvent(key: SessionKey(workEnd: end, nativeID: "running-\(index)"),
            target: SessionTarget(bundleIdentifier: "org.char.development"), timestamp: Date(), state: .closed) })
        router.advance(to: Date()); publish()
        let originalFrame = panel.frame
        var placements = 0
        for screen in NSScreen.screens {
            let area = screen.visibleFrame
            for point in [NSPoint(x: area.minX, y: area.minY), NSPoint(x: area.maxX - panel.frame.width, y: area.maxY - panel.frame.height)] {
                var destination = panel.frame; destination.origin = point
                panel.transition(to: destination, placement: petPlacement, animated: false)
                try await Task.sleep(nanoseconds: 150_000_000)
                visit(end)
                for _ in 0..<30 { if interactionPanel?.isVisible == true { break }; try await Task.sleep(nanoseconds: 50_000_000) }
                try await Task.sleep(nanoseconds: 400_000_000)
                guard let window = interactionPanel, area.contains(window.frame) else {
                    throw AdapterFailure.unavailable("Chooser clipped at an actual display edge: \(String(describing: interactionPanel?.frame)) within \(area)")
                }
                closeInteraction(); placements += 1
            }
        }
        panel.transition(to: originalFrame, placement: petPlacement, animated: false)
        router.ingest([ObservationEvent(key: SessionKey(workEnd: end, nativeID: "running-1"), target: SessionTarget(bundleIdentifier: "org.char.development"), timestamp: Date(), state: .closed)])
        router.advance(to: Date()); publish(); try await Task.sleep(nanoseconds: 150_000_000)
        guard let single = panel.surface.buttons.first(where: { $0.renderedWorkEnd == end }) else { throw AdapterFailure.unavailable("Single-running bubble missing") }
        single.beginBubblePress(); try require(single.finishBubblePress(atSurfacePoint: NSPoint(x: single.presentationFrame.midX, y: single.presentationFrame.midY)), "Single-running bubble hit failed")
        for _ in 0..<30 { if router.snapshot.hold != nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(router.snapshot.hold != nil && interactionPanel == nil, "Single-running click failed to visit directly")
        returnHome()
        for _ in 0..<30 { if router.snapshot.hold == nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
        try require(router.snapshot.hold == nil, "Single-running development return failed")
        host.stopAll()
        print("Native Char interaction \(kind.rawValue): development process → bubble click → feedback panel → Esc/reopen → receipt; multi-running chooser → outside dismiss → native row click and Arrow/Return → development Hold/return passed. Native Agent navigation/answering NOT tested.")
        print("Actual display-edge placements: \(placements) on \(NSScreen.screens.count) display(s); single-running native bubble bypassed menu. Space/fullscreen transitions NOT tested.")
    }
}
