import Foundation

public enum FeedbackKind: String, Codable, CaseIterable, Sendable { case approval, questionnaire, shortReply }
public struct FeedbackOption: Equatable, Codable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public init(id: String, title: String, detail: String = "") { self.id = id; self.title = title; self.detail = detail }
}
public struct FeedbackQuestion: Equatable, Codable, Sendable {
    public let id: String
    public let prompt: String
    public let options: [FeedbackOption]
    public let multiple: Bool
    public let required: Bool
    public let allowsText: Bool
    public let allowsSupplement: Bool
    public let defaults: [String]
    public init(id: String, prompt: String, options: [FeedbackOption] = [], multiple: Bool = false,
                required: Bool = true, allowsText: Bool = false, allowsSupplement: Bool = false, defaults: [String] = []) {
        self.id = id; self.prompt = prompt; self.options = options; self.multiple = multiple
        self.required = required; self.allowsText = allowsText; self.allowsSupplement = allowsSupplement; self.defaults = defaults
    }
    private enum CodingKeys: String, CodingKey { case id, prompt, options, multiple, required, allowsText, allowsSupplement, defaults }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(String.self, forKey: .id), prompt: try values.decode(String.self, forKey: .prompt),
                  options: try values.decode([FeedbackOption].self, forKey: .options), multiple: try values.decode(Bool.self, forKey: .multiple),
                  required: try values.decode(Bool.self, forKey: .required), allowsText: try values.decode(Bool.self, forKey: .allowsText),
                  allowsSupplement: try values.decodeIfPresent(Bool.self, forKey: .allowsSupplement) ?? false,
                  defaults: try values.decode([String].self, forKey: .defaults))
    }

}
public struct FeedbackResponse: Equatable, Codable, Sendable {
    public var selected: [String]
    public var text: String?
    public init(selected: [String] = [], text: String? = nil) { self.selected = selected; self.text = text }
}
public struct InlineFeedbackRequest: Equatable, Codable, Sendable {
    public var pluginID: String
    public var instanceID: String
    public let requestID: String
    public let revision: String
    public let occurrence: AttentionOccurrence
    public let kind: FeedbackKind
    public let title: String
    public let detail: String
    public let questions: [FeedbackQuestion]
    public init(pluginID: String, instanceID: String, requestID: String, revision: String, occurrence: AttentionOccurrence,
                kind: FeedbackKind, title: String, detail: String = "", questions: [FeedbackQuestion]) {
        self.pluginID = pluginID; self.instanceID = instanceID; self.requestID = requestID; self.revision = revision
        self.occurrence = occurrence; self.kind = kind; self.title = title; self.detail = detail; self.questions = questions
    }
    public var isValid: Bool {
        let ids = [pluginID, instanceID, requestID, revision, occurrence.key.nativeID]
        guard ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1024 }), !title.isEmpty,
              !questions.isEmpty, questions.count <= 32, Set(questions.map(\.id)).count == questions.count,
              let bytes = try? JSONEncoder().encode(self), bytes.count <= 262_144 else { return false }
        if kind == .approval, questions.count != 1 || questions[0].multiple || questions[0].allowsText || questions[0].allowsSupplement { return false }
        if kind == .shortReply, questions.count != 1 || !questions[0].allowsText || !questions[0].options.isEmpty { return false }
        return questions.allSatisfy { q in
            !q.id.isEmpty && !q.prompt.isEmpty && q.options.count <= 64 &&
            (!q.allowsSupplement || (kind == .questionnaire && !q.options.isEmpty)) &&
            (q.allowsText || !q.options.isEmpty) && Set(q.options.map(\.id)).count == q.options.count &&
            q.options.allSatisfy { !$0.id.isEmpty && !$0.title.isEmpty } &&
            Set(q.defaults).count == q.defaults.count && Set(q.defaults).isSubset(of: Set(q.options.map(\.id))) && (q.multiple || q.defaults.count <= 1)
        }
    }
    public func accepts(_ answers: [String: FeedbackResponse]) -> Bool {
        guard let payload = try? JSONEncoder().encode(answers), payload.count <= 262_144,
              Set(answers.keys).isSubset(of: Set(questions.map(\.id))) else { return false }
        return questions.allSatisfy { q in
            let a = answers[q.id] ?? FeedbackResponse()
            let text = a.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (!q.required || !a.selected.isEmpty || !text.isEmpty) &&
                (q.multiple || (a.selected.count <= 1 && (q.allowsSupplement || a.selected.isEmpty || text.isEmpty))) && Set(a.selected).count == a.selected.count &&
                Set(a.selected).isSubset(of: Set(q.options.map(\.id))) && (q.allowsText || text.isEmpty || (q.allowsSupplement && !a.selected.isEmpty)) && (a.text?.utf8.count ?? 0) <= 32_768
        }
    }
}
public struct FeedbackSubmission: Equatable, Codable, Sendable {
    public let id: String
    public let request: InlineFeedbackRequest
    public let answers: [String: FeedbackResponse]
}
private struct FeedbackRequestIdentity: Equatable {
    let pluginID: String
    let instanceID: String
    let requestID: String
    let revision: String
    let occurrence: AttentionOccurrence
    init(_ request: InlineFeedbackRequest) {
        pluginID = request.pluginID; instanceID = request.instanceID; requestID = request.requestID
        revision = request.revision; occurrence = request.occurrence
    }
}
public enum FeedbackResult: String, Codable, Sendable { case accepted, rejected, unknown, expired, externallyAnswered, canceled }
public struct InlineFeedbackWindow: Equatable, Sendable {
    public let request: InlineFeedbackRequest
    public let submitting: Bool
}

/// Current request identities and in-flight receipts; drafts belong only to the native view.
struct InlineFeedbackLifecycle {
    private struct Record { var request: InlineFeedbackRequest; var visitOnly = false }
    private var records: [SessionKey: Record] = [:]
    private var inFlight: [String: FeedbackRequestIdentity] = [:]
    private var opened: InlineFeedbackRequest?
    var window: InlineFeedbackWindow? { opened.map { request in InlineFeedbackWindow(request: request, submitting: inFlight.values.contains(FeedbackRequestIdentity(request))) } }
    var pendingHandoffRequests: [InlineFeedbackRequest] {
        var result: [InlineFeedbackRequest] = []
        for record in records.values where !record.visitOnly {
            let identity = FeedbackRequestIdentity(record.request)
            if !inFlight.values.contains(identity) {
                result.append(record.request)
            }
        }
        result.sort { lhs, rhs in
            if lhs.occurrence.key.workEnd != rhs.occurrence.key.workEnd {
                return lhs.occurrence.key.workEnd < rhs.occurrence.key.workEnd
            }
            if lhs.occurrence.key.nativeID != rhs.occurrence.key.nativeID {
                return lhs.occurrence.key.nativeID < rhs.occurrence.key.nativeID
            }
            return lhs.requestID < rhs.requestID
        }
        return result
    }
    mutating func receive(_ request: InlineFeedbackRequest) {
        let key = request.occurrence.key
        guard records[key] != nil || records.count < 64 else { return }
        if records[key]?.request == request { return }
        let old = records[key]
        let sameRequest = old?.request.instanceID == request.instanceID && old?.request.requestID == request.requestID && old?.request.occurrence == request.occurrence
        if opened?.occurrence.key == key { close() }
        let pendingSameRequest = inFlight.values.contains {
            $0.instanceID == request.instanceID && $0.requestID == request.requestID && $0.occurrence == request.occurrence
        }
        records[key] = Record(request: request, visitOnly: !request.isValid || (sameRequest && old?.visitOnly == true) || pendingSameRequest)
    }
    mutating func open(for occurrence: AttentionOccurrence) -> InlineFeedbackRequest? {
        guard let record = records[occurrence.key], record.request.occurrence == occurrence, !record.visitOnly,
              !inFlight.values.contains(FeedbackRequestIdentity(record.request)) else { return nil }
        close(); opened = record.request; return record.request
    }
    mutating func close() { opened = nil }
    mutating func submit(_ answers: [String: FeedbackResponse]) -> FeedbackSubmission? {
        guard inFlight.count < 64, let opened, opened.accepts(answers), !inFlight.values.contains(FeedbackRequestIdentity(opened)),
              records[opened.occurrence.key]?.request == opened, records[opened.occurrence.key]?.visitOnly == false else { return nil }
        let submission = FeedbackSubmission(id: UUID().uuidString, request: opened, answers: answers)
        inFlight[submission.id] = FeedbackRequestIdentity(opened); return submission
    }
    mutating func complete(_ submission: FeedbackSubmission, result: FeedbackResult) -> FeedbackResult? {
        guard inFlight.removeValue(forKey: submission.id) == FeedbackRequestIdentity(submission.request) else { return nil }
        let key = submission.request.occurrence.key
        guard records[key]?.request == submission.request else { return nil }
        records[key]?.visitOnly = true
        if opened == submission.request { close() }
        return result
    }
    mutating func invalidate(key: SessionKey) {
        records[key]?.visitOnly = true
        // Native activity often resumes before the submission receipt arrives.
        // Keep the disabled submitting window until that receipt; an explicit
        // close or focus change still cancels continuation.
        if let opened, opened.occurrence.key == key,
           !inFlight.values.contains(FeedbackRequestIdentity(opened)) { close() }
    }
    mutating func forget(key: SessionKey) {
        records.removeValue(forKey: key)
        if opened?.occurrence.key == key { close() }
    }
    mutating func fail(_ request: InlineFeedbackRequest) -> Bool {
        guard records[request.occurrence.key]?.request == request else { return false }
        invalidate(key: request.occurrence.key); return true
    }
    mutating func remove(workEnd: WorkEnd) {
        records = records.filter { $0.key.workEnd != workEnd }
        inFlight = inFlight.filter { $0.value.occurrence.key.workEnd != workEnd }
        if opened?.occurrence.key.workEnd == workEnd { close() }
    }
    mutating func invalidateInstances(_ instances: [String: String]) {
        for (key, record) in records where instances[record.request.pluginID] != record.request.instanceID { forget(key: key) }
        inFlight = inFlight.filter { instances[$0.value.pluginID] == $0.value.instanceID }
    }
}
