import Foundation
import Darwin

public enum BubbleVisualStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case standard
    case pixel

    public static func resolve(
        for workEnd: WorkEnd,
        settings: CharSettings,
        pluginEntries: [IntegrationPluginEntry] = []
    ) -> BubbleVisualStyle {
        if let override = settings.agentBubbleStyles[workEnd.rawValue] {
            return override
        }
        if let declared = pluginEntries.first(where: { $0.enabled && $0.plugin.workEnd == workEnd })?.plugin.bubbleVisualStyle {
            return declared
        }
        return workEnd.isLoungeManaged ? .pixel : .standard
    }
}

public extension WorkEnd {
    /// Dynamic work-end identity for Lounge Cuckoo-managed sessions.
    /// Deliberately excluded from `WorkEnd.allCases` so self-use CLI/Desktop
    /// inventories and built-in plugin counts remain unchanged when disabled.
    static let loungeCuckoo = WorkEnd(rawValue: "lounge.cuckoo")!

    var isLoungeManaged: Bool { self == .loungeCuckoo }
}

public enum LoungeChoiceFormatting {
    public static func baseLabel(for choice: SessionVisit) -> String {
        if let name = choice.target.sessionName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if let sessionID = choice.target.loungeSessionID, !sessionID.isEmpty {
            return sessionID
        }
        return choice.key.nativeID
    }

    public static func harness(for choice: SessionVisit) -> String? {
        guard let raw = choice.target.loungeHarness?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    public static func title(for choice: SessionVisit, among choices: [SessionVisit]) -> String {
        let label = baseLabel(for: choice)
        let peers = choices.filter { baseLabel(for: $0) == label }
        guard peers.count > 1 else { return label }

        let currentHarness = harness(for: choice)
        let sameHarnessPeers = peers.filter { harness(for: $0) == currentHarness }
        if sameHarnessPeers.count == 1, let currentHarness {
            return "\(label) [\(currentHarness)]"
        }

        let sessionID = choice.target.loungeSessionID ?? choice.key.nativeID
        let sameSessionPeers = sameHarnessPeers.filter { ($0.target.loungeSessionID ?? $0.key.nativeID) == sessionID }
        if sameSessionPeers.count == 1 {
            let shortSession = uniquePrefix(of: sessionID, among: sameHarnessPeers.map { $0.target.loungeSessionID ?? $0.key.nativeID })
            if let currentHarness {
                return "\(label) [\(currentHarness)] · \(shortSession)"
            }
            return "\(label) · \(shortSession)"
        }

        let noticeID = choice.target.loungeNoticeID ?? choice.key.nativeID
        let shortNotice = uniquePrefix(of: noticeID, among: sameSessionPeers.map { $0.target.loungeNoticeID ?? $0.key.nativeID })
        if let currentHarness {
            return "\(label) [\(currentHarness)] · \(shortNotice)"
        }
        return "\(label) · \(shortNotice)"
    }

    private static func uniquePrefix(of value: String, among candidates: [String], minimumLength: Int = 6) -> String {
        let others = candidates.filter { $0 != value }
        guard !others.isEmpty else { return String(value.prefix(minimumLength)) }
        var length = minimumLength
        let maximum = max(value.count, others.map(\.count).max() ?? minimumLength)
        while length < maximum && others.contains(where: { $0.prefix(length) == value.prefix(length) }) {
            length += 1
        }
        return String(value.prefix(length))
    }
}

public enum LoungeBridgeConfiguration {
    public static let environmentVariable = "CHAR_LOUNGE_BRIDGE"
    public static let syntheticBundleIdentifier = "com.cheesefox.char.lounge.cuckoo"

    public static func executablePath(in environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let raw = environment[environmentVariable]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    public static func isEnabled(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        executablePath(in: environment) != nil
    }
}

public enum LoungeBridgeError: Error, Equatable, Sendable, CustomStringConvertible {
    case notConfigured
    case notExecutable(String)
    case timedOut
    case nonZeroExit(Int32)
    case outputTooLarge
    case invalidJSON
    case unsupportedVersion(Int)
    case invalidPayload(String)
    case launchFailed(String)

    public var description: String {
        switch self {
        case .notConfigured: return "CHAR_LOUNGE_BRIDGE is not set"
        case let .notExecutable(path): return "Lounge bridge is missing or not executable: \(path)"
        case .timedOut: return "Lounge bridge timed out"
        case let .nonZeroExit(code): return "Lounge bridge exited with status \(code)"
        case .outputTooLarge: return "Lounge bridge output exceeded size limit"
        case .invalidJSON: return "Lounge bridge returned invalid JSON"
        case let .unsupportedVersion(version): return "Unsupported Lounge bridge version: \(version)"
        case let .invalidPayload(detail): return "Invalid Lounge bridge payload: \(detail)"
        case let .launchFailed(detail): return "Failed to launch Lounge bridge: \(detail)"
        }
    }
}

public enum LoungePollFailureKind: Equatable, Sendable {
    case notConfigured
    case notExecutable
    case timedOut
    case nonZeroExit(Int32)
    case outputTooLarge
    case invalidJSON
    case unsupportedVersion(Int)
    case invalidPayload
    case launchFailed

    public init(_ error: LoungeBridgeError) {
        switch error {
        case .notConfigured: self = .notConfigured
        case .notExecutable: self = .notExecutable
        case .timedOut: self = .timedOut
        case let .nonZeroExit(code): self = .nonZeroExit(code)
        case .outputTooLarge: self = .outputTooLarge
        case .invalidJSON: self = .invalidJSON
        case let .unsupportedVersion(version): self = .unsupportedVersion(version)
        case .invalidPayload: self = .invalidPayload
        case .launchFailed: self = .launchFailed
        }
    }

    public var sanitizedReason: String {
        switch self {
        case .notConfigured: return "bridge not configured"
        case .notExecutable: return "bridge unavailable or not executable"
        case .timedOut: return "bridge timed out"
        case let .nonZeroExit(code): return "bridge exited with status \(code)"
        case .outputTooLarge: return "bridge output exceeded size limit"
        case .invalidJSON: return "bridge returned invalid JSON"
        case let .unsupportedVersion(version): return "unsupported bridge version \(version)"
        case .invalidPayload: return "bridge returned invalid payload"
        case .launchFailed: return "bridge failed to launch"
        }
    }
}

public struct LoungePollBackoff: Equatable, Sendable {
    public static let idleInterval: TimeInterval = 2.0
    public static let failureIntervals: [TimeInterval] = [4.0, 8.0, 16.0, 30.0]

    public private(set) var consecutiveFailures = 0
    public private(set) var activeFailure: LoungePollFailureKind?

    public init() {}

    public struct Transition: Equatable, Sendable {
        public let retryDelay: TimeInterval
        public let terminalNotice: String?

        public init(retryDelay: TimeInterval, terminalNotice: String?) {
            self.retryDelay = retryDelay
            self.terminalNotice = terminalNotice
        }
    }

    public mutating func recordSuccess() -> Transition {
        let recovered = activeFailure != nil
        consecutiveFailures = 0
        activeFailure = nil
        return Transition(
            retryDelay: Self.idleInterval,
            terminalNotice: recovered ? "[Char Lounge] bridge poll recovered" : nil
        )
    }

    public mutating func recordFailure(_ error: LoungeBridgeError) -> Transition {
        consecutiveFailures += 1
        let index = min(consecutiveFailures - 1, Self.failureIntervals.count - 1)
        let delay = Self.failureIntervals[index]
        let kind = LoungePollFailureKind(error)
        let changed = activeFailure != kind
        activeFailure = kind
        let notice = changed
            ? "[Char Lounge] \(kind.sanitizedReason); retrying in \(Int(delay))s"
            : nil
        return Transition(retryDelay: delay, terminalNotice: notice)
    }
}

public struct LoungeBridgeNotice: Equatable, Codable, Sendable {
    public let id: String
    public let noticeId: String
    public let at: Double
    public let reason: StopReason
    public let label: String
    public let harness: String

    public init(id: String, noticeId: String, at: Double, reason: StopReason, label: String, harness: String) {
        self.id = id
        self.noticeId = noticeId
        self.at = at
        self.reason = reason
        self.label = label
        self.harness = harness
    }

    public var timestamp: Date {
        Date(timeIntervalSince1970: at / 1000.0)
    }

    public var displayLabel: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }

    public var displayHarness: String {
        harness.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct LoungeBridgeListPayload: Equatable, Codable, Sendable {
    public let version: Int
    public let items: [LoungeBridgeNotice]
}

public struct LoungeBridgeVisitPayload: Equatable, Codable, Sendable {
    public let ok: Bool
}

public enum LoungeBridgeDecoder {
    public static let supportedVersion = 1

    private struct VersionHeader: Decodable {
        let version: Int
    }

    public static func decodeList(from data: Data) throws -> [LoungeBridgeNotice] {
        let header: VersionHeader
        do {
            header = try JSONDecoder().decode(VersionHeader.self, from: data)
        } catch {
            throw LoungeBridgeError.invalidJSON
        }
        guard header.version == supportedVersion else {
            throw LoungeBridgeError.unsupportedVersion(header.version)
        }
        let payload: LoungeBridgeListPayload
        do {
            payload = try JSONDecoder().decode(LoungeBridgeListPayload.self, from: data)
        } catch {
            throw LoungeBridgeError.invalidJSON
        }
        var seenNoticeIDs = Set<String>()
        var valid: [LoungeBridgeNotice] = []
        valid.reserveCapacity(payload.items.count)
        for item in payload.items {
            guard !item.id.isEmpty, item.id.utf8.count <= 4096,
                  !item.noticeId.isEmpty, item.noticeId.utf8.count <= 4096,
                  item.at.isFinite, item.at >= 0 else {
                throw LoungeBridgeError.invalidPayload("invalid notice item")
            }
            if seenNoticeIDs.insert(item.noticeId).inserted {
                valid.append(item)
            }
        }
        return valid
    }

    public static func decodeVisit(from data: Data) throws -> Bool {
        do {
            let payload = try JSONDecoder().decode(LoungeBridgeVisitPayload.self, from: data)
            return payload.ok
        } catch {
            throw LoungeBridgeError.invalidJSON
        }
    }
}

public protocol LoungeBridgeClient: Sendable {
    func list() async -> Result<[LoungeBridgeNotice], LoungeBridgeError>
    func visit(id: String, noticeId: String) async -> Bool
}

public struct ExecutableLoungeBridge: LoungeBridgeClient, Sendable {
    public static let defaultListTimeout: TimeInterval = 3.0
    public static let defaultVisitTimeout: TimeInterval = 25.0
    public static let liveOnlyEnvironmentVariable = "LOUNGE_CUCKOO_LIVE_ONLY"

    public let executablePath: String
    public let listTimeout: TimeInterval
    public let visitTimeout: TimeInterval
    public let maxOutputBytes: Int
    public let environment: [String: String]?

    public init(
        executablePath: String,
        listTimeout: TimeInterval = ExecutableLoungeBridge.defaultListTimeout,
        visitTimeout: TimeInterval = ExecutableLoungeBridge.defaultVisitTimeout,
        maxOutputBytes: Int = 2 * 1024 * 1024,
        environment: [String: String]? = nil
    ) {
        self.executablePath = executablePath
        self.listTimeout = listTimeout
        self.visitTimeout = visitTimeout
        self.maxOutputBytes = max(1024, maxOutputBytes)
        self.environment = environment
    }

    public init(
        executablePath: String,
        timeout: TimeInterval,
        maxOutputBytes: Int = 2 * 1024 * 1024,
        environment: [String: String]? = nil
    ) {
        self.init(executablePath: executablePath, listTimeout: timeout, visitTimeout: timeout, maxOutputBytes: maxOutputBytes, environment: environment)
    }

    public static func childEnvironment(inheriting base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var resolved = base
        resolved[liveOnlyEnvironmentVariable] = "1"
        return resolved
    }

    public func list() async -> Result<[LoungeBridgeNotice], LoungeBridgeError> {
        let output = await runProcess(arguments: ["list"], timeout: listTimeout)
        switch output {
        case let .failure(error):
            return .failure(error)
        case let .success(data):
            do {
                return .success(try LoungeBridgeDecoder.decodeList(from: data))
            } catch let error as LoungeBridgeError {
                return .failure(error)
            } catch {
                return .failure(.invalidJSON)
            }
        }
    }

    public func visit(id: String, noticeId: String) async -> Bool {
        if case .success(true) = await visitDetailed(id: id, noticeId: noticeId) {
            return true
        }
        return false
    }

    public func visitDetailed(id: String, noticeId: String) async -> Result<Bool, LoungeBridgeError> {
        guard !id.isEmpty, !noticeId.isEmpty else {
            return .failure(.invalidPayload("empty visit target"))
        }
        let output = await runProcess(arguments: ["visit", id, noticeId], timeout: visitTimeout)
        switch output {
        case let .failure(error):
            return .failure(error)
        case let .success(data):
            do {
                return .success(try LoungeBridgeDecoder.decodeVisit(from: data))
            } catch let error as LoungeBridgeError {
                return .failure(error)
            } catch {
                return .failure(.invalidJSON)
            }
        }
    }

    private final class ProcessState: @unchecked Sendable {
        var stdoutData = Data()
        var eofReached = false
        var terminated = false
        var terminationStatus: Int32 = -1
        var timedOut = false
        var outputExceeded = false
        var finished = false
        var timeoutWorkItem: DispatchWorkItem?
        var process: Process?
        var stdoutHandle: FileHandle?
        var continuation: CheckedContinuation<Result<Data, LoungeBridgeError>, Never>?

        func completeIfReady() {
            guard !finished else { return }
            guard (terminated && eofReached) || (terminated && (timedOut || outputExceeded)) else { return }
            let result: Result<Data, LoungeBridgeError>
            if timedOut {
                result = .failure(.timedOut)
            } else if outputExceeded {
                result = .failure(.outputTooLarge)
            } else if terminationStatus != 0 {
                result = .failure(.nonZeroExit(terminationStatus))
            } else {
                result = .success(stdoutData)
            }
            finish(with: result)
        }

        func finish(with result: Result<Data, LoungeBridgeError>) {
            guard !finished else { return }
            finished = true
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            stdoutHandle?.readabilityHandler = nil
            process?.terminationHandler = nil
            stdoutHandle = nil
            process = nil
            let continuation = self.continuation
            self.continuation = nil
            continuation?.resume(returning: result)
        }
    }

    private func runProcess(arguments: [String], timeout: TimeInterval) async -> Result<Data, LoungeBridgeError> {
        let path = executablePath
        let timeoutInterval = max(0.01, timeout)
        let outputLimit = maxOutputBytes
        let baseEnvironment = environment

        return await withCheckedContinuation { continuation in
            let stateQueue = DispatchQueue(label: "Char.lounge.bridge")
            stateQueue.async {
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                      !isDirectory.boolValue,
                      FileManager.default.isExecutableFile(atPath: path) else {
                    continuation.resume(returning: .failure(.notExecutable(path)))
                    return
                }

                let process = Process()
                let stdoutPipe = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                process.environment = Self.childEnvironment(inheriting: baseEnvironment ?? ProcessInfo.processInfo.environment)
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = stdoutPipe
                process.standardError = FileHandle.nullDevice

                let stdoutHandle = stdoutPipe.fileHandleForReading
                let state = ProcessState()
                state.process = process
                state.stdoutHandle = stdoutHandle
                state.continuation = continuation

                stdoutHandle.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    stateQueue.async {
                        guard !state.finished else { return }
                        if chunk.isEmpty {
                            state.eofReached = true
                            handle.readabilityHandler = nil
                            state.completeIfReady()
                        } else if state.stdoutData.count + chunk.count > outputLimit {
                            state.outputExceeded = true
                            handle.readabilityHandler = nil
                            if let proc = state.process, proc.isRunning { proc.terminate() }
                            state.completeIfReady()
                        } else {
                            state.stdoutData.append(chunk)
                        }
                    }
                }

                process.terminationHandler = { proc in
                    let status = proc.terminationStatus
                    stateQueue.async {
                        guard !state.finished else { return }
                        state.terminated = true
                        state.terminationStatus = status
                        state.completeIfReady()
                    }
                }

                let workItem = DispatchWorkItem { [weak state] in
                    guard let state, !state.finished else { return }
                    state.timeoutWorkItem = nil
                    state.timedOut = true
                    if let proc = state.process, proc.isRunning { proc.terminate() }
                    stateQueue.asyncAfter(deadline: .now() + 0.15) { [weak state] in
                        guard let state, !state.finished else { return }
                        if let proc = state.process, proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
                        state.terminated = true
                        state.completeIfReady()
                    }
                }
                state.timeoutWorkItem = workItem
                stateQueue.asyncAfter(deadline: .now() + timeoutInterval, execute: workItem)

                do {
                    try process.run()
                } catch {
                    state.finish(with: .failure(.launchFailed(error.localizedDescription)))
                }
            }
        }
    }
}
