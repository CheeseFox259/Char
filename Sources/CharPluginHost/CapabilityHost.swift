import Foundation
import CharCore

public enum PluginReadiness: String, Codable, Sendable { case ready, notInstalled, reloadRequired, unavailable }
public struct PluginHealth: Equatable, Sendable {
    public var status: PluginReadiness
    public var detail: String
    public init(status: PluginReadiness, detail: String = "") { self.status = status; self.detail = detail }
}

/// Persistent monitoring/origin processes; lifecycle-only adapters run on demand.
@MainActor public final class CapabilityHost {
    public private(set) var health: [String: PluginHealth] = [:]
    public private(set) var diagnostics: [String: [String]] = [:]
    private var processes: [String: AdapterProcess] = [:]
    private var monitorInstances: [String: String] = [:]
    private var monitorStartedAt: [String: Date] = [:]
    private var transient: [String: AdapterProcess] = [:]
    private var connecting: [String: Task<AdapterProcess, Error>] = [:]
    private var entries: [String: IntegrationPluginEntry] = [:]
    private let environment: [String: String]
    private var generation = 0
    public var onDataAvailable: (() -> Void)?
    public init(environment: [String: String]) { self.environment = environment }
    public func configure(_ candidates: [IntegrationPluginEntry]) async {
        generation += 1; let revision = generation
        let enabled = Dictionary(uniqueKeysWithValues: candidates.filter { $0.enabled && $0.plugin.adapter != nil }.map { ($0.id, $0) })
        let knownIDs = Set(candidates.map(\.id))
        diagnostics = diagnostics.filter { knownIDs.contains($0.key) }
        for id in Set(entries.keys).union(processes.keys) where enabled[id]?.plugin != entries[id]?.plugin || enabled[id]?.packageURL != entries[id]?.packageURL || enabled[id]?.effectiveConfiguration != entries[id]?.effectiveConfiguration {
            if let existing = processes[id] { syncDiagnostics(id: id, from: existing) }
            connecting.removeValue(forKey: id)?.cancel(); processes.removeValue(forKey: id)?.stop(); health.removeValue(forKey: id); monitorInstances.removeValue(forKey: id); monitorStartedAt.removeValue(forKey: id)
        }
        entries = enabled
        for entry in enabled.values where processes[entry.id]?.isRunning != true || health[entry.id]?.status != .ready ||
            (entry.plugin.adapter?.capabilities.contains(.monitor) == true && monitorInstances[entry.id] != processes[entry.id]?.instanceID) {
            do {
                let inspected = try await inspect(entry.id)
                guard revision == generation else { return }
                if entry.plugin.adapter?.capabilities.contains(.monitor) == true, inspected.status == .ready {
                    _ = try await request(entry.id, method: "start")
                }
            } catch {
                if let failed = processes[entry.id] { syncDiagnostics(id: entry.id, from: failed) }
                if revision == generation { health[entry.id] = PluginHealth(status: .unavailable, detail: String(describing: error)) }
            }
        }
    }

    private func syncDiagnostics(id: String, from process: AdapterProcess) {
        let lines = process.diagnosticLines()
        guard !lines.isEmpty else { return }
        var combined = diagnostics[id] ?? []
        for line in lines where combined.last != line {
            combined.append(line)
        }
        if combined.count > AdapterProcess.maximumDiagnosticLines {
            combined.removeFirst(combined.count - AdapterProcess.maximumDiagnosticLines)
        }
        diagnostics[id] = combined
    }

    public func clearDiagnostics(for id: String) {
        diagnostics.removeValue(forKey: id)
    }

    private func connect(_ id: String) async throws -> AdapterProcess {
        if let task = connecting[id] { return try await task.value }
        if let process = processes[id] {
            if process.isRunning { return process }
            syncDiagnostics(id: id, from: process)
            guard !process.hasPendingData else { throw AdapterFailure.unavailable("Adapter exited with pending observations") }
            processes.removeValue(forKey: id)?.stop()
        }
        guard let entry = entries[id], let descriptor = entry.plugin.adapter, let directory = entry.packageURL else { throw AdapterFailure.unavailable("Plugin is disabled or removed") }
        var env = environment
        env["CHAR_PLUGIN_ID"] = id; env["CHAR_PLUGIN_VERSION"] = entry.plugin.version ?? "1"
        env["CHAR_WORK_END"] = entry.plugin.workEnd?.rawValue ?? ""
        env["CHAR_PLUGIN_DIRECTORY"] = directory.path
        env["CHAR_PLUGIN_CONFIG"] = String(data: try JSONSerialization.data(withJSONObject: entry.effectiveConfiguration), encoding: .utf8)
        let process = try AdapterProcess(plugin: entry.plugin, descriptor: descriptor, packageURL: directory, environment: env) { [weak self] in
            Task { @MainActor [weak self] in self?.onDataAvailable?() }
        }
        processes[id] = process
        let task = Task { @MainActor [weak self] () throws -> AdapterProcess in
            do {
                let hello = try await process.request("hello")
                guard hello["protocolVersion"] as? Int == 1 else { throw AdapterFailure.unavailable("Adapter protocol version mismatch") }
                process.negotiateInteraction(hello)
                let result = try await process.request("inspect")
                guard let raw = result["status"] as? String, let status = PluginReadiness(rawValue: raw) else { throw AdapterFailure.unavailable("Invalid inspect response") }
                guard self?.processes[id]?.instanceID == process.instanceID, !Task.isCancelled else { throw AdapterFailure.unavailable("Plugin configuration changed") }
                self?.syncDiagnostics(id: id, from: process)
                self?.health[id] = PluginHealth(status: status, detail: result["detail"] as? String ?? "")
                return process
            } catch {
                self?.syncDiagnostics(id: id, from: process)
                process.stop()
                if self?.processes[id]?.instanceID == process.instanceID { self?.processes.removeValue(forKey: id) }
                throw error
            }
        }
        connecting[id] = task
        do { let result = try await task.value; if processes[id]?.instanceID == process.instanceID { connecting.removeValue(forKey: id) }; return result }
        catch { if processes[id] == nil || processes[id]?.instanceID == process.instanceID { connecting.removeValue(forKey: id) }; throw error }
    }
    public func request(_ id: String, method: String, params: [String: Any] = [:], deadline: Date? = nil) async throws -> [String: Any] {
        let required: PluginCapability?
        switch method {
        case "hello", "inspect": required = nil
        case "start", "stop": required = .monitor
        case "visit": required = .visit
        case "feedback.check", "feedback.submit", "feedback.result", "feedback.handoff": required = .feedback
        case "session.focus": required = .sessionFocus
        case "capture", "check", "focus", "release": required = .origin
        case "install", "update", "uninstall": required = .lifecycle
        default: throw AdapterFailure.unavailable("Unknown plugin method")
        }
        guard let entry = entries[id], required == nil || entry.plugin.adapter?.capabilities.contains(required!) == true else { throw AdapterFailure.unavailable("Plugin capability is unavailable") }
        let process = try await connect(id)
        if required == .feedback || required == .sessionFocus, !process.supportsInteraction { throw AdapterFailure.unavailable("Interaction extension was not negotiated") }
        let persistent = entry.plugin.adapter?.capabilities.contains(.monitor) == true || entry.plugin.adapter?.capabilities.contains(.origin) == true || entry.plugin.adapter?.capabilities.contains(.feedback) == true
        defer {
            syncDiagnostics(id: id, from: process)
            if !persistent, processes[id]?.instanceID == process.instanceID { processes.removeValue(forKey: id)?.stop() }
        }
        let budget: TimeInterval = required == .lifecycle ? 15 : 3
        let remaining = min(budget, deadline?.timeIntervalSinceNow ?? budget)
        guard remaining > 0 else { throw AdapterFailure.unavailable("Plugin request deadline expired") }
        let began = Date()
        let result = try await process.request(method, params: params, timeout: remaining)
        guard processes[id]?.instanceID == process.instanceID, entries[id]?.plugin == entry.plugin,
              entries[id]?.packageURL == entry.packageURL else { throw AdapterFailure.unavailable("Plugin changed during request") }
        if method == "start" { monitorInstances[id] = process.instanceID; monitorStartedAt[id] = began }
        if method == "stop" { monitorInstances.removeValue(forKey: id); monitorStartedAt.removeValue(forKey: id) }
        return result
    }
    @discardableResult public func inspect(_ id: String) async throws -> PluginHealth {
        let result = try await request(id, method: "inspect")
        guard let raw = result["status"] as? String, let status = PluginReadiness(rawValue: raw) else { throw AdapterFailure.unavailable("Invalid inspect response") }
        let value = PluginHealth(status: status, detail: result["detail"] as? String ?? "")
        health[id] = value; return value
    }
    public func drainEvents() -> [ObservationEvent] {
        for (id, process) in processes {
            syncDiagnostics(id: id, from: process)
            if !process.isRunning {
                health[id] = PluginHealth(status: .unavailable, detail: process.failureDetail ?? "Adapter exited")
            }
        }
        return processes.values.flatMap { $0.drainEvents() }
    }
    public var hasPendingData: Bool { processes.values.contains { $0.hasPendingData } }
    public func recordHealth(_ id: String, value: PluginHealth) { health[id] = value }
    public func drainFeedbackRequests() -> [InlineFeedbackRequest] { processes.values.flatMap { $0.drainFeedbackRequests() } }
    /// Only a live, ready provider takes over the built-in observation stream.
    public var monitoredWorkEnds: Set<WorkEnd> {
        Set(entries.values.compactMap { entry in
            guard entry.plugin.adapter?.capabilities.contains(.monitor) == true,
                  health[entry.id]?.status == .ready, processes[entry.id]?.isRunning == true,
                  monitorInstances[entry.id] == processes[entry.id]?.instanceID else { return nil }
            return entry.plugin.workEnd
        })
    }
    public var monitoringStartedAt: [WorkEnd: Date] {
        let monitored = monitoredWorkEnds
        return Dictionary(uniqueKeysWithValues: entries.values.compactMap { entry in
            guard let end = entry.plugin.workEnd, monitored.contains(end), let began = monitorStartedAt[entry.id] else { return nil }
            return (end, began)
        })
    }
    public var interactionInstances: [String: String] { processes.filter { $0.value.isRunning && $0.value.supportsInteraction }.mapValues(\.instanceID) }
    private func feedbackParams(_ request: InlineFeedbackRequest) throws -> [String: Any] {
        guard request.isValid, let entry = entries[request.pluginID], entry.plugin.workEnd == request.occurrence.key.workEnd,
              let process = processes[request.pluginID], process.instanceID == request.instanceID, process.isRunning,
              process.feedbackKinds.contains(request.kind) else { throw AdapterFailure.unavailable("Feedback request is stale or unsupported") }
        return ["nativeID":request.occurrence.key.nativeID, "requestID":request.requestID, "revision":request.revision]
    }
    public func validateFeedback(_ request: InlineFeedbackRequest, deadline: Date? = nil) async throws -> Bool {
        let result = try await self.request(request.pluginID, method: "feedback.check", params: feedbackParams(request), deadline: deadline)
        guard instanceID(request.pluginID) == request.instanceID,
              result["requestID"] as? String == request.requestID, result["revision"] as? String == request.revision,
              let valid = result["valid"] as? Bool else { throw AdapterFailure.unavailable("Feedback validation did not confirm the request identity") }
        return valid
    }
    public func submitFeedback(_ submission: FeedbackSubmission) async throws -> FeedbackResult {
        let deadline = Date().addingTimeInterval(3)
        guard submission.request.accepts(submission.answers), try await validateFeedback(submission.request, deadline: deadline) else { return .expired }
        var params = try feedbackParams(submission.request)
        params["submissionID"] = submission.id
        params["answers"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(submission.answers))
        let result = try await request(submission.request.pluginID, method: "feedback.submit", params: params, deadline: deadline)
        guard instanceID(submission.request.pluginID) == submission.request.instanceID,
              result["requestID"] as? String == submission.request.requestID,
              result["revision"] as? String == submission.request.revision,
              result["submissionID"] as? String == submission.id,
              let status = (result["status"] as? String).flatMap(FeedbackResult.init(rawValue:)) else { return .unknown }
        return status
    }
    public func instanceID(_ id: String) -> String? { processes[id]?.instanceID }
    public func handoffFeedback(for key: SessionKey, requestID: String? = nil) {
        let matching = entries.values.filter {
            $0.plugin.workEnd == key.workEnd && $0.plugin.adapter?.capabilities.contains(.feedback) == true &&
            processes[$0.id]?.isRunning == true && processes[$0.id]?.supportsInteraction == true
        }
        for entry in matching {
            let id = entry.id
            let nativeID = key.nativeID
            Task { @MainActor [weak self] in
                var params: [String: Any] = ["nativeID": nativeID]
                if let requestID { params["requestID"] = requestID }
                _ = try? await self?.request(id, method: "feedback.handoff", params: params, deadline: Date().addingTimeInterval(0.4))
            }
        }
    }
    public func lifecycle(_ entry: IntegrationPluginEntry, method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
        guard ["install", "update", "uninstall", "inspect"].contains(method), let descriptor = entry.plugin.adapter,
              descriptor.capabilities.contains(.lifecycle), let directory = entry.packageURL else { throw AdapterFailure.unavailable("Lifecycle capability is unavailable") }
        if entries[entry.id] != nil { return try await request(entry.id, method: method, params: params) }
        var env = environment
        env["CHAR_PLUGIN_ID"] = entry.id; env["CHAR_PLUGIN_VERSION"] = entry.plugin.version ?? "1"; env["CHAR_PLUGIN_DIRECTORY"] = directory.path
        env["CHAR_WORK_END"] = entry.plugin.workEnd?.rawValue ?? ""
        env["CHAR_PLUGIN_CONFIG"] = String(data: try JSONSerialization.data(withJSONObject: entry.effectiveConfiguration), encoding: .utf8)
        let process = try AdapterProcess(plugin: entry.plugin, descriptor: descriptor, packageURL: directory, environment: env)
        transient[process.instanceID] = process
        defer { syncDiagnostics(id: entry.id, from: process); transient.removeValue(forKey: process.instanceID); process.stop() }
        let hello = try await process.request("hello")
        guard hello["protocolVersion"] as? Int == 1 else { throw AdapterFailure.unavailable("Adapter protocol version mismatch") }
        return try await process.request(method, params: params, timeout: 15)
    }
    public var runningProcessIDs: [Int32] { (Array(processes.values) + Array(transient.values)).filter(\.isRunning).map(\.processID) }
    public var runningPluginProcesses: [String: Int32] { processes.filter { $0.value.isRunning }.mapValues(\.processID) }
    public func stopAll() {
        generation += 1; connecting.values.forEach { $0.cancel() }; connecting.removeAll()
        processes.values.forEach { $0.stop() }; processes.removeAll(); entries.removeAll()
        monitorInstances.removeAll(); monitorStartedAt.removeAll()
        transient.values.forEach { $0.stop() }; transient.removeAll()
    }
}
