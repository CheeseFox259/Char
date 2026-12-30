import Foundation
import Darwin
import CharCore

/// Reads local session journals without replaying events present when `start()` is called.
/// Apply every event returned by one `poll()` before advancing the attention clock.
public final class LocalObservationPoller {
    // Decode the shared stream once, dispatching by its envelope rather than
    // reading/parsing the same file again in the Kimi observer.
    private enum HookRecord: Decodable {
        case observation(ObservationEvent), kimi(KimiHookRecord)
        private enum CodingKeys: String, CodingKey { case schema }
        init(from decoder: Decoder) throws {
            let header = try decoder.container(keyedBy: CodingKeys.self)
            if try header.decodeIfPresent(String.self, forKey: .schema) == "char.kimi-hook.v1" {
                self = .kimi(try KimiHookRecord(from: decoder))
            } else { self = .observation(try ObservationEvent(from: decoder)) }
        }
    }
    private struct Cursor {
        var reader: JournalReadCursor
        init(offset: UInt64, identity: UInt64?, codexSession: CodexSession?) {
            reader = JournalReadCursor(offset: offset,identity: identity); self.codexSession = codexSession
        }
        var codexSession: CodexSession?
        var pendingQuestionCallIDs: Set<String> = []
    }

    private let claudeIndex: JournalDirectoryIndex
    private let codexIndex: JournalDirectoryIndex
    private let kimiPoller: KimiObservationPoller?
    private let hookEventsFile: URL?
    private var cursors: [String: Cursor] = [:]
    private var lastEvents: [SessionKey: ObservationEvent] = [:]
    private let decoder = JSONDecoder()
    private var started = false
    public private(set) var hasPendingData = false
    private var enabledWorkEnds = Set(WorkEnd.allCases)
    private var enabledAfter: [WorkEnd: Date] = [:]

    /// Reloading one adapter does not move cursors belonging to still-enabled adapters.
    public func setEnabledWorkEnds(_ enabled: Set<WorkEnd>, at date: Date = Date()) {
        let added = enabled.subtracting(enabledWorkEnds)
        let old = enabledWorkEnds
        enabledWorkEnds = enabled
        for end in added { enabledAfter[end] = date }
        lastEvents = lastEvents.filter { enabled.contains($0.key.workEnd) }
        if !old.contains(.claudeCode), enabled.contains(.claudeCode) { baseline(source: .claude) }
        let codex: Set<WorkEnd> = [.codexCLI, .codexDesktop]
        if old.isDisjoint(with: codex), !enabled.isDisjoint(with: codex) { baseline(source: .codex) }
        let kimi: Set<WorkEnd> = [.kimiCLI, .kimiDesktop]
        if old.isDisjoint(with: kimi), !enabled.isDisjoint(with: kimi) { kimiPoller?.start() }
    }

    private func baseline(source wanted: Source) {
        for file in files() where file.source == wanted {
            let url = file.url, source = file.source
            let metadata = fileMetadata(file.cPath)
            cursors[file.path] = Cursor(offset: metadata?.size ?? 0,
                identity: metadata?.identity,
                codexSession: source == .codex ? ObservationClassifier.codexMetadata(in: url) : nil)
        }
    }

    public init(claudeProjectsRoot: URL, codexSessionsRoot: URL, hookEventsFile: URL? = nil, kimiSessionsRoot: URL? = nil) {
        self.claudeIndex = JournalDirectoryIndex(root: claudeProjectsRoot) { $0.pathExtension == "jsonl" }
        self.codexIndex = JournalDirectoryIndex(root: codexSessionsRoot) { $0.pathExtension == "jsonl" }
        self.hookEventsFile = hookEventsFile
        self.kimiPoller = kimiSessionsRoot.flatMap { root in hookEventsFile.map { KimiObservationPoller(kimiSessionsRoot: root, hookEventsFile: $0) } }
    }

    public func start() {
        cursors.removeAll()
        lastEvents.removeAll()
        for file in files() {
            let url = file.url, source = file.source
            let metadata = fileMetadata(file.cPath)
            let size = metadata?.size ?? 0
            let identity = metadata?.identity
            let session = source == .codex ? ObservationClassifier.codexMetadata(in: url) : nil
            cursors[file.path] = Cursor(offset: size, identity: identity, codexSession: session)
        }
        if !enabledWorkEnds.isDisjoint(with: [.kimiCLI, .kimiDesktop]) { kimiPoller?.start() }
        started = true
    }

    public func poll() -> [ObservationEvent] {
        if !started { start(); return [] }
        hasPendingData = false
        var events: [ObservationEvent] = []
        var kimiRecords: [KimiHookRecord] = []
        for file in files() {
            let url = file.url, source = file.source
            guard let metadata = fileMetadata(file.cPath) else { continue }
            let size = metadata.size
            let identity = metadata.identity
            if let existing = cursors[file.path],
               existing.reader.offset == size,
               existing.reader.identity == identity {
                continue
            }
            var cursor = cursors[file.path] ?? Cursor(offset: 0, identity: identity, codexSession: nil)
            if size < cursor.reader.offset || (cursor.reader.identity != nil && identity != cursor.reader.identity) {
                cursor = Cursor(offset: 0, identity: identity, codexSession: nil)
            }
            autoreleasepool {
                do {
                    let records = try cursor.reader.read(url,size: size,identity: identity)
                    hasPendingData = hasPendingData || cursor.reader.offset < size
                    for lineData in records {
                        switch source {
                        case .claude:
                            if let event = ObservationClassifier.claude(lineData, sourcePath: file.path) { events.append(event) }
                        case .codex:
                            let result = ObservationClassifier.codex(lineData, sourcePath: file.path,
                                                                     session: cursor.codexSession,
                                                                     pendingQuestionCallIDs: cursor.pendingQuestionCallIDs)
                            cursor.codexSession = result.session
                            cursor.pendingQuestionCallIDs = result.pendingQuestionCallIDs
                            if let event = result.event { events.append(event) }
                        case .hook:
                            if let record = try? decoder.decode(HookRecord.self, from: lineData) {
                                switch record {
                                case .observation(let event): events.append(event)
                                case .kimi(let record): kimiRecords.append(record)
                                }
                            }
                        }
                    }
                } catch { /* Retry unread bytes on the next poll. */ }
            }
            cursors[file.path] = cursor
        }
        if !enabledWorkEnds.isDisjoint(with: [.kimiCLI, .kimiDesktop]) {
            events.append(contentsOf: kimiPoller?.poll(hookRecords: kimiRecords) ?? [])
            hasPendingData = hasPendingData || kimiPoller?.hasPendingData == true
        }
        // A sleep/wake read is one batch. Ordering by recorded time keeps state transitions stable.
        let ordered = events.enumerated().sorted { left, right in
            left.element.timestamp == right.element.timestamp ? left.offset < right.offset : left.element.timestamp < right.element.timestamp
        }.map(\.element)
        return ordered.filter { event in
            guard enabledWorkEnds.contains(event.key.workEnd),
                  event.timestamp >= (enabledAfter[event.key.workEnd] ?? .distantPast) else { return false }
            let previous = lastEvents[event.key]
            if let previous, event.timestamp < previous.timestamp { return false }
            // Even a duplicate state advances the watermark: delayed records must not undo it.
            lastEvents[event.key] = event
            return previous?.state != event.state
        }
    }

    // Only byte length and inode are needed for append/truncate/replace cursors.
    // FileManager's broad attribute dictionary also reads extended attributes.
    private func fileMetadata(_ cPath: ContiguousArray<CChar>) -> (size: UInt64, identity: UInt64)? {
        var value = stat()
        let result = cPath.withUnsafeBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return stat(base, &value)
        }
        guard result == 0, value.st_size >= 0 else { return nil }
        return (UInt64(value.st_size), UInt64(value.st_ino))
    }

    private enum Source { case claude, codex, hook }

    private struct JournalFile {
        let url: URL
        let path: String
        let cPath: ContiguousArray<CChar>
        let source: Source
        init(_ url: URL, _ source: Source) {
            self.url = url
            self.path = url.path
            self.cPath = url.path.utf8CString
            self.source = source
        }
    }
    private struct FileListKey: Equatable {
        let claude: UInt64
        let codex: UInt64
        let enabled: Set<WorkEnd>
    }
    private var fileListKey: FileListKey?
    private var cachedFiles: [JournalFile] = []
    public private(set) var fileListBuildCount = 0

    private func files() -> [JournalFile] {
        // Directory discovery still runs every poll. Only aggregation/sorting is
        // revision-based; every known file still checks append/replace immediately.
        let claude = enabledWorkEnds.contains(.claudeCode) ? claudeIndex.files() : []
        let codex = enabledWorkEnds.isDisjoint(with: [.codexCLI, .codexDesktop]) ? [] : codexIndex.files()
        let key = FileListKey(claude: claudeIndex.fileListRevision, codex: codexIndex.fileListRevision, enabled: enabledWorkEnds)
        guard key != fileListKey else { return cachedFiles }
        var result = claude.map { JournalFile($0, .claude) } + codex.map { JournalFile($0, .codex) }
        if !enabledWorkEnds.isEmpty, let hookEventsFile { result.append(JournalFile(hookEventsFile, .hook)) }
        cachedFiles = result.sorted { $0.path < $1.path }
        fileListKey = key; fileListBuildCount += 1
        return cachedFiles
    }
}
