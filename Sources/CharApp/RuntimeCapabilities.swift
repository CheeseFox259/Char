import AppKit
import CharCore
import CharPluginHost
import CharPlatform

struct CapabilityOrigin {
    let pluginID: String
    let instanceID: String
    let processID: Int32
    let token: String
}

extension CompanionRuntime {
    func effectiveCapabilityEntry(_ entry: IntegrationPluginEntry) -> IntegrationPluginEntry {
        guard entry.plugin.adapter == nil, let root = nativeRuntimeURL,
              let end = entry.plugin.workEnd, [.pi, .kimiCLI, .kimiDesktop, .deepseekDesktop].contains(end) else { return entry }
        var plugin = entry.plugin
        plugin.schemaVersion = 3; plugin.version = "1"
        plugin.adapter = AdapterDescriptor(runtime: .node, entrypoint: "native/adapter.mjs", capabilities: [.lifecycle])
        return IntegrationPluginEntry(plugin: plugin, enabled: entry.enabled, packageURL: root, isBuiltIn: entry.isBuiltIn, userConfiguration: entry.userConfiguration)
    }
    func initializeCapabilityHost() {
        do {
            let support = store.fileURL.deletingLastPathComponent()
            var environment = try StableNativeDeployment.prepare(bundle: Bundle.main.bundleURL, support: support)
            if demo {
                let home = support.appendingPathComponent("fixture-home")
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                environment["HOME"] = home.path; environment.removeValue(forKey: "KIMI_CODE_HOME")
                environment["CHAR_HOOK_EVENTS"] = support.appendingPathComponent("harness-hooks.jsonl").resolvingSymlinksInPath().path
            }
            nativeRuntimeURL = environment["CHAR_NATIVE_ROOT"].map { URL(fileURLWithPath: $0) }
            capabilityHost = CapabilityHost(environment: environment)
            capabilityHost?.onDataAvailable = { [weak self] in self?.scheduleObservationTick() }
            configureCapabilityHost()
        } catch { setupSection = "plugins"; setupMessage = localized("插件宿主无法初始化：\(error)", "Could not initialize plugin host: \(error)") }
    }
    func configureCapabilityHost() {
        capabilityRevision += 1; let revision = capabilityRevision
        let began = Date()
        nextCapabilityRetry = began.addingTimeInterval(10)
        let entries = pluginEntries.map(effectiveCapabilityEntry)
        Task { [weak self] in
            guard let self, revision == self.capabilityRevision else { return }
            await self.capabilityHost?.configure(entries)
            guard revision == self.capabilityRevision else { return }
            self.refreshCapabilityHealth(at: began)
            if let anchor = self.router.snapshot.hold?.anchor, let origin = self.capabilityOrigins[anchor.id],
               self.capabilityHost?.instanceID(origin.pluginID) != origin.instanceID { self.router.invalidateAnchor(id: anchor.id); self.publish() }
        }
    }
    func refreshCapabilityHealth(at date: Date = Date()) {
        let next = capabilityHost?.health ?? [:]
        if next != pluginHealth { pluginHealth = next }
        let nextDiag = capabilityHost?.diagnostics ?? [:]
        if nextDiag != pluginDiagnostics { pluginDiagnostics = nextDiag }
        let desiredLocal = enabledWorkEnds.subtracting(externallyMonitoredWorkEnds)
        guard desiredLocal != observationGeneration.localEnabled else { return }
        observationGeneration.configure(enabled: enabledWorkEnds, externallyMonitored: externallyMonitoredWorkEnds, at: date)
        let configuration = observationGeneration
        Task { await worker?.configure(configuration) }
    }
    func pluginAction(_ id: String, method: String) {
        guard !busy, let entry = pluginEntries.first(where: { $0.id == id }), let host = capabilityHost else { return }
        busy = true
        Task {
            do {
                let effective = effectiveCapabilityEntry(entry)
                if method == "inspect", effective.plugin.adapter?.capabilities.contains(.lifecycle) != true {
                    _ = try await host.inspect(id)
                } else {
                    let shared = [.kimiCLI, .kimiDesktop].contains(effective.plugin.workEnd) && pluginEntries.contains {
                        $0.id != id && $0.enabled && [.kimiCLI, .kimiDesktop].contains($0.plugin.workEnd)
                    }
                    let result = try await host.lifecycle(effective, method: method, params: ["retainSharedIntegration": shared])
                    if let raw = result["status"] as? String, let status = PluginReadiness(rawValue: raw) {
                        host.recordHealth(id, value: PluginHealth(status: status, detail: result["detail"] as? String ?? "")); refreshCapabilityHealth()
                    }
                }
                if effective.plugin.adapter?.capabilities.contains(.monitor) == true {
                    if method == "install" || method == "update" {
                        let receipt = host.health[id]
                        let inspected = try await host.inspect(id)
                        if inspected.status == .ready { _ = try await host.request(id, method: "start") }
                        if let receipt { host.recordHealth(id, value: receipt) }
                    } else if method == "inspect", host.health[id]?.status == .ready { _ = try await host.request(id, method: "start") }
                    else if method == "uninstall" { _ = try await host.request(id, method: "stop") }
                }
                refreshCapabilityHealth()
            } catch { host.recordHealth(id, value: PluginHealth(status: .unavailable, detail: String(describing: error))); refreshCapabilityHealth() }
            busy = false
        }
    }
    // Snapshot the source before a key panel opens. Capability capture can
    // finish later; its fallback must never capture the newly opened panel.
    func beginOriginCapture() -> Task<ReturnAnchor?, Never> {
        let source = WorkspaceRuntime().foregroundApplication()
        let captured = platform?.captureSource()
        let fallback: ReturnAnchor?
        if let captured, captured.accuracy == .application, !settings.applicationOrigins {
            releaseOrigin(captured); fallback = nil
        } else { fallback = captured }
        return Task {
            if let source, let anchor = await captureCapabilityOrigin(from: source) {
                if let fallback { releaseOrigin(fallback) }
                return anchor
            }
            return fallback
        }
    }
    func captureCapabilityOrigin(from source: ForegroundSnapshot) async -> ReturnAnchor? {
        guard source.bundleIdentifier != Bundle.main.bundleIdentifier,
              let entry = pluginEntries.first(where: { $0.enabled && $0.plugin.bundleIdentifier == source.bundleIdentifier && $0.plugin.adapter?.capabilities.contains(.origin) == true }),
              let host = capabilityHost else { return nil }
        do {
            let result = try await host.request(entry.id, method: "capture", params: ["processID": Int(source.processID), "bundleIdentifier": source.bundleIdentifier])
            guard let token = result["token"] as? String, !token.isEmpty, token.count <= 4096,
                  (result["processID"] as? NSNumber)?.int32Value == source.processID,
                  let instance = host.instanceID(entry.id) else { return nil }
            let id = UUID().uuidString
            capabilityOrigins[id] = CapabilityOrigin(pluginID: entry.id, instanceID: instance, processID: source.processID, token: token)
            return ReturnAnchor(id: id, bundleIdentifier: source.bundleIdentifier, token: id, accuracy: .exact)
        } catch { return nil }
    }
    func originState(_ anchor: ReturnAnchor) async -> (valid: Bool?, active: Bool) {
        guard let origin = capabilityOrigins[anchor.id] else {
            return (platform?.isAnchorValid(anchor), platform?.focusContext(for: anchor).sourceAnchorID == anchor.id)
        }
        guard let host = capabilityHost, host.instanceID(origin.pluginID) == origin.instanceID,
              demo || WorkspaceRuntime().isRunning(bundleID: anchor.bundleIdentifier, processID: origin.processID) else { return (false, false) }
        do {
            let result = try await host.request(origin.pluginID, method: "check", params: ["token": origin.token, "processID": Int(origin.processID)])
            let foreground = WorkspaceRuntime().foregroundApplication()
            return (result["valid"] as? Bool, result["active"] as? Bool == true && (demo || foreground?.processID == origin.processID))
        } catch { return (nil, false) }
    }
    func visitCapability(_ end: WorkEnd, nativeID: String, target: SessionTarget) async -> NavigationOutcome {
        if end.isLoungeManaged {
            guard let loungeBridge,
                  let sessionID = target.loungeSessionID,
                  let noticeID = target.loungeNoticeID else { return .unavailable }
            // Lounge bridge verifies TUI/tmux attachment without proving macOS foreground focus.
            return await loungeBridge.visit(id: sessionID, noticeId: noticeID) ? .fallback : .unavailable
        }
        guard let entry = pluginEntries.first(where: { $0.enabled && $0.plugin.workEnd == end && $0.plugin.adapter?.capabilities.contains(.visit) == true }),
              let host = capabilityHost else { return await platform?.activate(workEnd: end, target: target) ?? .fallback }
        do {
            var params: [String: Any] = ["nativeID": nativeID, "bundleIdentifier": entry.plugin.bundleIdentifier]
            if let pid = target.processID { params["processID"] = Int(pid) }
            if let pane = target.tmuxPaneID { params["tmuxPaneID"] = pane }
            if let path = target.sourcePath { params["sourcePath"] = path }
            let result = try await host.request(entry.id, method: "visit", params: params)
            guard let raw = result["outcome"] as? String, let outcome = NavigationOutcome(rawValue: raw),
                  outcome != .exact || result["verified"] as? Bool == true else { return .unavailable }
            if !demo, outcome != .unavailable {
                let workspace = WorkspaceRuntime()
                guard let foreground = workspace.foregroundApplication(), foreground.bundleIdentifier == entry.plugin.bundleIdentifier else { return .unavailable }
                if outcome == .exact {
                    if let claimed = result["applicationProcessID"] {
                        guard (claimed as? NSNumber)?.int32Value == foreground.processID,
                              workspace.isRunning(bundleID: entry.plugin.bundleIdentifier, processID: foreground.processID) else { return .unavailable }
                    } else if !workspace.hasUniqueRunningInstance(bundleID: entry.plugin.bundleIdentifier) { return .unavailable }
                    if let echoed = result["nativeID"], echoed as? String != nativeID { return .unavailable }
                }
            }
            return outcome
        } catch { return .unavailable }
    }
    func exactCapabilityFocus() async -> SessionKey? {
        // A nonactivating key panel can own typing while NSWorkspace still names the underlying Agent app.
        guard interactionPanel?.isKeyWindow != true else { return nil }
        guard let foreground = WorkspaceRuntime().foregroundApplication() else { return nil }
        let choices = enabledWorkEnds.flatMap { router.visitCandidates(for: $0) }
            + router.snapshot.bubbles.flatMap { $0.items }.compactMap { router.visitRequest(for: $0.key) }
        let warpChoices = choices.filter { choice in
            choice.target.terminalSessionUUID != nil && choice.target.tmuxPaneID == nil &&
                choice.target.bundleIdentifier == foreground.bundleIdentifier &&
                pluginEntries.contains { $0.enabled && $0.plugin.workEnd == choice.key.workEnd &&
                    ($0.plugin.bundleIdentifier == foreground.bundleIdentifier ||
                     ($0.plugin.bundleIdentifier == MacOSPlatform.warpBundleID && foreground.bundleIdentifier == "dev.warp.WarpOss")) }
        }
        if warpChoices.contains(where: { $0.state != .running }), let uuid = await platform?.focusedWarpSessionUUID(), interactionPanel?.isKeyWindow != true,
           WorkspaceRuntime().foregroundApplication()?.processID == foreground.processID {
            let matching = Set(warpChoices.filter { $0.target.terminalSessionUUID == uuid }.map(\.key))
            if matching.count == 1, let key = matching.first,
               warpChoices.contains(where: { $0.key == key && $0.state != .running }) { return key }
        }
        guard let host = capabilityHost else { return nil }
        // Query only adapters belonging to the application that currently owns keyboard focus.
        for entry in pluginEntries where entry.enabled && entry.plugin.bundleIdentifier == foreground.bundleIdentifier && entry.plugin.adapter?.capabilities.contains(.sessionFocus) == true {
            guard let end = entry.plugin.workEnd else { continue }
            let instance = host.instanceID(entry.id)
            guard let result = try? await host.request(entry.id, method: "session.focus", params: ["processID": Int(foreground.processID)]),
                  result["verified"] as? Bool == true, let id = result["nativeID"] as? String,
                  (result["processID"] as? NSNumber)?.int32Value == foreground.processID,
                  host.instanceID(entry.id) == instance,
                  interactionPanel?.isKeyWindow != true,
                  WorkspaceRuntime().foregroundApplication()?.processID == foreground.processID else { continue }
            let key = SessionKey(workEnd: end, nativeID: id)
            if router.visitRequest(for: key) != nil { return key }
        }
        return nil
    }
    func returnToOrigin(_ anchor: ReturnAnchor) async -> NavigationOutcome {
        guard let origin = capabilityOrigins[anchor.id], let host = capabilityHost else { return await platform?.returnToSource(anchor) ?? (anchor.accuracy == .application ? .fallback : .exact) }
        guard (await originState(anchor)).valid == true else { return .unavailable }
        if !demo, !(await WorkspaceRuntime().activate(bundleID: anchor.bundleIdentifier, preferredProcessID: origin.processID)) { return .unavailable }
        do {
            let result = try await host.request(origin.pluginID, method: "focus", params: ["token": origin.token, "processID": Int(origin.processID)])
            guard let raw = result["outcome"] as? String, let outcome = NavigationOutcome(rawValue: raw) else { return .unavailable }
            if outcome == .exact { return (await originState(anchor)).active ? .exact : .unavailable }
            return outcome
        } catch { return .unavailable }
    }
    func releaseOrigin(_ anchor: ReturnAnchor) {
        if let origin = capabilityOrigins.removeValue(forKey: anchor.id) {
            Task {
                guard capabilityHost?.instanceID(origin.pluginID) == origin.instanceID else { return }
                _ = try? await capabilityHost?.request(origin.pluginID, method: "release", params: ["token": origin.token])
            }
        } else { platform?.release(anchor) }
    }
}
