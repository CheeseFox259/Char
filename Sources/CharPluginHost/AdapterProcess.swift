import Foundation
import Darwin
import CharCore

public enum AdapterFailure: Error, CustomStringConvertible {
    case unavailable(String)
    public var description: String { if case let .unavailable(message) = self { return message }; return "Adapter unavailable" }
}

/// One process and one ordered pipe. All transport state lives on the private queue.
public final class AdapterProcess: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Char.plugin.transport")
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var events: [ObservationEvent] = []
    private var feedbackRequests: [InlineFeedbackRequest] = []
    private var interactionNegotiated = false
    private var supportedFeedbackKinds: Set<FeedbackKind> = []
    private var ended = false
    private var terminalFailure: String?
    private var reader: DispatchSourceRead?
    // Rare overflow spills to a private temporary file so protocol replies can
    // keep flowing without unbounded decoded queues or discarded transitions.
    private var backlog: FileHandle?
    private var backlogURL: URL?
    private var backlogRead: UInt64 = 0
    private var backlogWritten: UInt64 = 0
    private var notificationPending = false
    private let backlogDirectory: URL
    private let backlogByteLimit: Int
    private let onDataAvailable: @Sendable () -> Void
    public let plugin: IntegrationPlugin
    public let instanceID = UUID().uuidString

    public init(plugin: IntegrationPlugin, descriptor: AdapterDescriptor, packageURL: URL, environment: [String: String], backlogDirectory: URL = FileManager.default.temporaryDirectory, backlogByteLimit: Int = 64 * 1024 * 1024, onDataAvailable: @escaping @Sendable () -> Void = {}) throws {
        self.plugin = plugin
        self.backlogDirectory = backlogDirectory; self.backlogByteLimit = max(1, backlogByteLimit)
        self.onDataAvailable = onDataAvailable
        let entry = packageURL.appendingPathComponent(descriptor.entrypoint).standardizedFileURL
        guard entry.path.hasPrefix(packageURL.standardizedFileURL.path + "/") else { throw AdapterFailure.unavailable("Invalid adapter entrypoint") }
        switch descriptor.runtime {
        case .executable: process.executableURL = entry
        case .node, .python3:
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            // Runtime packages may be signed app resources; imports must stay read-only.
            process.arguments = descriptor.runtime == .python3
                ? ["python3", "-B", entry.path] : ["node", entry.path]
        }
        process.currentDirectoryURL = packageURL
        process.environment = environment
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let reader = DispatchSource.makeReadSource(fileDescriptor: output.fileHandleForReading.fileDescriptor, queue: queue)
        self.reader = reader
        reader.setEventHandler { [weak self] in
            guard let self, !self.ended else { return }
            do {
                let bytes = try self.output.fileHandleForReading.read(upToCount: max(1, min(65536, Int(self.reader?.data ?? 0)))) ?? Data()
                self.receive(bytes)
            } catch { self.finish("Adapter output read failed") }
        }
        // EOF, after all buffered stdout, ends the transport. Process exit must
        // not discard records that are still waiting behind backpressure.
        do { try process.run(); reader.resume() } catch { reader.resume(); reader.cancel(); throw error }
    }

    public func request(_ method: String, params: [String: Any] = [:], timeout: TimeInterval = 3) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !ended else { continuation.resume(throwing: AdapterFailure.unavailable("Adapter is stopped")); return }
                let id = UUID().uuidString
                do {
                    let data = try JSONSerialization.data(withJSONObject: ["version": 1, "id": id, "method": method, "params": params]) + Data([10])
                    pending[id] = continuation
                    try input.fileHandleForWriting.write(contentsOf: data)
                    queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                        self?.pending.removeValue(forKey: id)?.resume(throwing: AdapterFailure.unavailable("Adapter request timed out: \(method)"))
                    }
                } catch { pending.removeValue(forKey: id); continuation.resume(throwing: error) }
            }
        }
    }

    public func drainEvents() -> [ObservationEvent] { queue.sync {
        let result = events; events.removeAll(keepingCapacity: true)
        refillQueues(); return result
    } }
    public func negotiateInteraction(_ hello: [String: Any]) {
        queue.sync {
            interactionNegotiated = (hello["extensions"] as? [String])?.contains("interaction-v1") == true
            supportedFeedbackKinds = interactionNegotiated ? Set((hello["feedbackKinds"] as? [String] ?? []).compactMap(FeedbackKind.init(rawValue:))) : []
        }
    }
    public var supportsInteraction: Bool { queue.sync { interactionNegotiated } }
    public var feedbackKinds: Set<FeedbackKind> { queue.sync { supportedFeedbackKinds } }
    public func drainFeedbackRequests() -> [InlineFeedbackRequest] { queue.sync {
        let result = feedbackRequests; feedbackRequests.removeAll(keepingCapacity: true)
        refillQueues(); return result
    } }
    public var hasPendingData: Bool { queue.sync {
        var status = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        _ = Darwin.poll(&status, 1, 0)
        return !events.isEmpty || !feedbackRequests.isEmpty || backlogRead < backlogWritten ||
        buffer.contains(10) || (!ended && status.revents & Int16(POLLIN) != 0) || (!process.isRunning && !ended)
    } }
    public func stop() { queue.sync { finish("Adapter stopped"); events.removeAll(); feedbackRequests.removeAll(); buffer.removeAll(); clearBacklog() }; if process.isRunning { process.terminate() } }
    public var failureDetail: String? { queue.sync { terminalFailure } }
    public var processID: Int32 { process.processIdentifier }
    public var isRunning: Bool { process.isRunning }
    deinit { reader?.cancel(); try? backlog?.close(); if let backlogURL { try? FileManager.default.removeItem(at: backlogURL) }; if process.isRunning { process.terminate() } }

    private func finish(_ detail: String) {
        guard !ended else { return }; ended = true; terminalFailure = detail; buffer.removeAll()
        reader?.cancel()
        try? input.fileHandleForWriting.close()
        let requests = pending.values; pending.removeAll()
        for request in requests { request.resume(throwing: AdapterFailure.unavailable(detail)) }
        signalData()
    }
    private func receive(_ data: Data) {
        guard !ended else { return }
        guard !data.isEmpty else { finish("Adapter closed its protocol stream"); return }
        buffer.append(data)
        guard buffer.count <= 1_048_576 else { finish("Adapter frame exceeds limit"); if process.isRunning { process.terminate() }; return }
        consumeBuffer()
    }
    private func signalData() {
        guard !notificationPending else { return }
        notificationPending = true; onDataAvailable()
    }
    private func refillQueues() {
        notificationPending = false
        do {
            while backlogRead < backlogWritten, let backlog {
                try backlog.seek(toOffset: backlogRead)
                guard let header = try backlog.read(upToCount: 4), header.count == 4 else { throw AdapterFailure.unavailable("Truncated adapter backlog") }
                let length = header.reduce(0) { ($0 << 8) | Int($1) }
                guard length <= 1_048_576, let line = try backlog.read(upToCount: length), line.count == length,
                      let record = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw AdapterFailure.unavailable("Invalid adapter backlog") }
                if let raw = record["event"] as? [String: Any], let event = decodeEvent(raw) {
                    guard events.count < 4096 else { break }
                    events.append(event)
                } else if let raw = record["feedback"] as? [String: Any], let request = decodeFeedback(raw) {
                    guard feedbackRequests.count < 64 else { break }
                    feedbackRequests.append(request)
                }
                backlogRead += UInt64(4 + length)
            }
            if backlogRead == backlogWritten { clearBacklog() } else { try compactBacklog() }
        } catch { failBacklog("Adapter backlog read failed") }
        if !events.isEmpty || !feedbackRequests.isEmpty || backlogRead < backlogWritten { signalData() }
    }
    private func spill(_ line: Data) throws {
        if backlog == nil {
            let url = backlogDirectory.appendingPathComponent("char-adapter-backlog-\(UUID().uuidString)")
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw AdapterFailure.unavailable("Cannot create adapter backlog") }
            backlogURL = url
            backlog = try FileHandle(forUpdating: url)
        }
        try compactBacklog()
        guard backlogWritten + UInt64(4 + line.count) <= UInt64(backlogByteLimit) else {
            throw AdapterFailure.unavailable("Adapter backlog exceeds \(backlogByteLimit) bytes")
        }
        var size = UInt32(line.count).bigEndian
        let header = withUnsafeBytes(of: &size) { Data($0) }
        try backlog?.seek(toOffset: backlogWritten)
        try backlog?.write(contentsOf: header + line)
        backlogWritten += UInt64(header.count + line.count)
        signalData()
    }
    private func compactBacklog() throws {
        guard let backlog, backlogRead >= 1_048_576, backlogRead >= backlogWritten / 2 else { return }
        let remaining = backlogWritten - backlogRead
        var copied: UInt64 = 0
        while copied < remaining {
            try backlog.seek(toOffset: backlogRead + copied)
            let count = Int(min(65536, remaining - copied))
            guard let bytes = try backlog.read(upToCount: count), bytes.count == count else { throw AdapterFailure.unavailable("Truncated adapter backlog") }
            try backlog.seek(toOffset: copied); try backlog.write(contentsOf: bytes)
            copied += UInt64(bytes.count)
        }
        try backlog.truncate(atOffset: remaining)
        backlogRead = 0; backlogWritten = remaining
    }
    private func failBacklog(_ detail: String) {
        // A corrupt/full spool cannot be replayed. Preserve decoded records,
        // report the failure, and allow the provider to reconnect after draining.
        clearBacklog(); terminalFailure = detail; finish(detail)
        if process.isRunning { process.terminate() }
    }
    private func clearBacklog() {
        try? backlog?.close(); backlog = nil
        if let backlogURL { try? FileManager.default.removeItem(at: backlogURL) }
        backlogURL = nil; backlogRead = 0; backlogWritten = 0
    }
    private func consumeBuffer() {
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer.prefix(upTo: newline))
            guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any], record["version"] as? Int == 1 else { finish("Invalid adapter protocol"); if process.isRunning { process.terminate() }; return }
            do {
                if let id = record["id"] as? String, let continuation = pending.removeValue(forKey: id) {
                    if let result = record["result"] as? [String: Any] { continuation.resume(returning: result) }
                    else { continuation.resume(throwing: AdapterFailure.unavailable(record["error"] as? String ?? "Adapter operation failed")) }
                } else if let raw = record["event"] as? [String: Any], let event = decodeEvent(raw) {
                    if backlogRead < backlogWritten || events.count >= 4096 { try spill(line) }
                    else { events.append(event); signalData() }
                } else if let raw = record["feedback"] as? [String: Any], let request = decodeFeedback(raw) {
                    if backlogRead < backlogWritten || feedbackRequests.count >= 64 { try spill(line) }
                    else { feedbackRequests.append(request); signalData() }
                }
            } catch { failBacklog("Adapter backlog write failed: \(error)"); return }
            buffer.removeSubrange(...newline)
        }
    }
    private let fractionalClock: ISO8601DateFormatter = {
        let clock = ISO8601DateFormatter(); clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return clock
    }()
    private let integralClock = ISO8601DateFormatter()
    private func timestamp(_ value: String) -> Date? {
        fractionalClock.date(from: value) ?? integralClock.date(from: value)
    }
    private func decodeEvent(_ raw: [String: Any]) -> ObservationEvent? {
        guard plugin.adapter?.capabilities.contains(.monitor) == true,
              let end = plugin.workEnd, raw["workEnd"] as? String == end.rawValue,
              let id = raw["nativeID"] as? String, !id.isEmpty, id.count <= 1024,
              let value = raw["timestamp"] as? String else { return nil }
        let time = timestamp(value)
        guard let time else { return nil }
        let state: SessionState
        switch raw["state"] as? String {
        case "running": state = .running
        case "closed": state = .closed
        case "stopped": guard let reason = raw["reason"] as? String, let parsed = StopReason(rawValue: reason) else { return nil }; state = .stopped(parsed)
        default: return nil
        }
        let target = raw["target"] as? [String: Any] ?? [:]
        var sessionTarget = SessionTarget(bundleIdentifier: plugin.bundleIdentifier, tmuxPaneID: target["tmuxPaneID"] as? String,
            processID: (target["processID"] as? NSNumber)?.int32Value, sourcePath: target["sourcePath"] as? String,
            sessionName: target["sessionName"] as? String, projectPath: target["projectPath"] as? String,
            terminalSessionUUID: target["terminalSessionUUID"] as? String)
        sessionTarget.terminalIdentityObserved = target["terminalIdentityObserved"] as? Bool
        // A CLI can be hosted by WarpOss while its manifest names stable Warp.
        // Preserve only this known terminal variant, never an arbitrary bundle.
        if plugin.clientInterface == .cli && plugin.bundleIdentifier == "dev.warp.Warp-Stable" &&
            target["bundleIdentifier"] as? String == "dev.warp.WarpOss" && sessionTarget.terminalIdentityObserved == true {
            sessionTarget.bundleIdentifier = "dev.warp.WarpOss"
        }
        return ObservationEvent(key: SessionKey(workEnd: end, nativeID: id),
            target: sessionTarget,
            timestamp: time, state: state, isChild: raw["isChild"] as? Bool ?? false,
            intervention: interactionNegotiated && plugin.adapter?.capabilities.contains(.intervention) == true && raw["intervention"] as? String == "userInput" ? .userInput : nil)
    }

    private func decodeFeedback(_ raw: [String: Any]) -> InlineFeedbackRequest? {
        guard interactionNegotiated, plugin.adapter?.capabilities.contains(.feedback) == true,
              let end = plugin.workEnd, raw["workEnd"] as? String == end.rawValue, raw["isChild"] as? Bool != true,
              let id = raw["nativeID"] as? String, !id.isEmpty, id.count <= 1024,
              let requestID = raw["requestID"] as? String, let revision = raw["revision"] as? String,
              let kind = (raw["kind"] as? String).flatMap(FeedbackKind.init(rawValue:)), supportedFeedbackKinds.contains(kind),
              let title = raw["title"] as? String, let detail = raw["detail"] as? String,
              let timeString = raw["stoppedAt"] as? String,
              let values = raw["questions"] as? [[String: Any]],
              let bytes = try? JSONSerialization.data(withJSONObject: values), bytes.count <= 262_144,
              let questions = try? JSONDecoder().decode([FeedbackQuestion].self, from: bytes) else { return nil }
        guard let time = timestamp(timeString) else { return nil }
        let request = InlineFeedbackRequest(pluginID: plugin.id, instanceID: instanceID, requestID: requestID, revision: revision,
            occurrence: AttentionOccurrence(key: SessionKey(workEnd: end, nativeID: id), stoppedAt: time),
            kind: kind, title: title, detail: detail, questions: questions)
        return request.isValid ? request : nil
    }
}
