import Foundation
import CharCore

func inlineFeedbackChecks() throws {
    let start = Date(timeIntervalSince1970: 1000)
    let r = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    let key = SessionKey(workEnd: .claudeCode, nativeID: "feedback")
    r.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval))])
    r.advance(to: start)
    let request = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "approval", revision: "1",
        occurrence: AttentionOccurrence(key: key, stoppedAt: start), kind: .approval, title: "Permission", detail: "echo harmless",
        questions: [FeedbackQuestion(id: "decision", prompt: "Allow?", options: [FeedbackOption(id: "allow", title: "Allow once"), FeedbackOption(id: "deny", title: "Deny")])])
    r.receiveFeedback(request)
    try checkEqual(r.openFeedback(for: key), request)
    try check(r.snapshot.hold == nil)
    r.closeFeedback()
    try check(r.nextVisit(for: .claudeCode) != nil)
    try checkEqual(r.openFeedback(for: key), request)
    let submission = r.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
    try check(r.submitFeedback(["decision": FeedbackResponse(selected: ["deny"])]) == nil)
    r.closeFeedback()
    try check(r.openFeedback(for: key) == nil, "in-flight close must not permit a second submission")
    r.completeFeedback(submission, result: .accepted)
    try check(r.nextVisit(for: .claudeCode) == nil)
    try check(r.snapshot.inlineWindow == nil)

    r.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start.addingTimeInterval(1), state: .stopped(.turnEnded))])
    r.advance(to: start.addingTimeInterval(1))
    try check(r.nextVisit(for: .claudeCode)?.reason == .turnEnded, "final message arriving after answer receipt stayed acknowledged")

    let ended = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    ended.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval))])
    ended.advance(to: start); ended.receiveFeedback(request); _ = ended.openFeedback(for: key)
    let pendingAnswer = ended.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
    ended.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start.addingTimeInterval(1), state: .stopped(.turnEnded))])
    ended.advance(to: start.addingTimeInterval(1)); ended.completeFeedback(pendingAnswer, result: .accepted)
    try check(ended.nextVisit(for: .claudeCode)?.reason == .turnEnded, "answer receipt cleared the subsequent long-reply reminder")
    ended.failFeedback(request, recovered: true)
    try check(ended.nextVisit(for: .claudeCode)?.isPast == false, "expired question validation recovered a completed-turn reminder")

    let next = start.addingTimeInterval(1)
    r.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: next, state: .running),
              ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: next.addingTimeInterval(1), state: .stopped(.approval))])
    r.advance(to: next.addingTimeInterval(1))
    let second = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "second", revision: "1",
        occurrence: r.nextVisit(for: .claudeCode)!.occurrence, kind: .approval, title: "Permission", detail: "echo harmless", questions: request.questions)
    r.receiveFeedback(second); try check(r.openFeedback(for: key) != nil)
    let uncertain = r.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
    r.completeFeedback(uncertain, result: .unknown)
    try check(r.nextVisit(for: .claudeCode) != nil)
    try check(r.openFeedback(for: key) == nil)
    let revised = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "second", revision: "2",
        occurrence: second.occurrence, kind: .approval, title: "Permission", questions: request.questions)
    r.receiveFeedback(revised)
    try check(r.openFeedback(for: key) == nil, "a revision cannot replay an uncertain request")

    let large = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "large", revision: "1",
        occurrence: second.occurrence, kind: .questionnaire, title: "Questions",
        questions: (0..<10).map { FeedbackQuestion(id: String($0), prompt: "Text", allowsText: true) })
    let oversized = Dictionary(uniqueKeysWithValues: (0..<10).map { (String($0), FeedbackResponse(text: String(repeating: "x", count: 32_000))) })
    try check(!large.accepts(oversized), "combined answers must respect the bounded protocol payload")

    let fresh = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    func stop(_ at: Date) {
        fresh.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: at, state: .stopped(.approval))])
        fresh.advance(to: at)
    }
    stop(start); fresh.receiveFeedback(request); _ = fresh.openFeedback(for: key)
    let older = fresh.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
    fresh.closeFeedback()
    fresh.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: next, state: .running)])
    stop(next.addingTimeInterval(1)); fresh.receiveFeedback(second)
    fresh.completeFeedback(older, result: .accepted)
    try check(fresh.openFeedback(for: key) == second, "old submission must not permanently disable an independent request")
    let canceled = fresh.submitFeedback(["decision": FeedbackResponse(selected: ["deny"])])!
    fresh.completeFeedback(canceled, result: .canceled); fresh.advance(to: next.addingTimeInterval(2))
    try check(fresh.nextVisit(for: .claudeCode)?.isPast == true, "canceled requests retain a visitable recovered reminder")

    let focused = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0))
    focused.updateFocus(FocusContext(exactSession: key, isAgent: true), at: start)
    focused.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: next, state: .stopped(.question))])
    focused.updateFocus(FocusContext(isAgent: false), at: next)
    try check(focused.nextVisit(for: .claudeCode) != nil, "a previous focus observation cannot acknowledge a future stop")

    let forms = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    forms.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.question))])
    forms.advance(to: start)
    let questionnaire = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "questionnaire", revision: "1",
        occurrence: request.occurrence, kind: .questionnaire, title: "Complete questions", detail: "Full original description",
        questions: [FeedbackQuestion(id: "multi", prompt: "Values", options: [FeedbackOption(id: "a", title: "Alpha", detail: "Original detail"), FeedbackOption(id: "b", title: "Beta")], multiple: true, defaults: ["a"]),
                    FeedbackQuestion(id: "text", prompt: "Explain", allowsText: true)])
    forms.receiveFeedback(questionnaire); try checkEqual(forms.openFeedback(for: key), questionnaire)
    try check(forms.submitFeedback(["multi": FeedbackResponse(selected: ["a", "b"])]) == nil, "required text cannot be omitted")
    let answers = ["multi": FeedbackResponse(selected: ["a", "b"]), "text": FeedbackResponse(text: "Exact user text")]
    let formSubmission = forms.submitFeedback(answers)!
    try checkEqual(formSubmission.answers, answers)
    forms.invalidateFeedbackInstances(["fixture": "replacement"])
    forms.completeFeedback(formSubmission, result: .accepted)
    try check(forms.snapshot.inlineWindow == nil && forms.nextVisit(for: .claudeCode) != nil, "old plugin receipt acknowledged after replacement")
    forms.receiveFeedback(questionnaire); _ = forms.openFeedback(for: key)
    forms.updateSettings(CharSettings(filterSeconds: 0, inlineFeedbackEnabled: false))
    try check(forms.snapshot.inlineWindow == nil && forms.openFeedback(for: key) == nil && forms.nextVisit(for: .claudeCode) != nil)

    let nativeSingle = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "native-single", revision: "1",
        occurrence: request.occurrence, kind: .questionnaire, title: "Native question",
        questions: [FeedbackQuestion(id: "color", prompt: "Color?", options: [FeedbackOption(id: "blue", title: "Blue")], allowsText: true)])
    try check(!nativeSingle.accepts(["color": FeedbackResponse(selected: ["blue"], text: "Extra details")]),
              "single-choice native question enabled submission of option plus custom text, rejected by adapter")

    // Optional protocol field opts a native questionnaire into amended choices.
    var amendedJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(nativeSingle)) as! [String: Any]
    var amendedQuestions = amendedJSON["questions"] as! [[String: Any]]
    amendedQuestions[0]["allowsSupplement"] = true
    amendedQuestions[0]["allowsText"] = false
    amendedJSON["questions"] = amendedQuestions
    let amended = try JSONDecoder().decode(InlineFeedbackRequest.self, from: JSONSerialization.data(withJSONObject: amendedJSON))
    try check(amended.isValid && amended.accepts(["color": FeedbackResponse(selected: ["blue"], text: "Extra details")]),
              "native amended option must preserve its selected value and supplement")
    try check(!amended.accepts(["color": FeedbackResponse(text: "Standalone custom answer")]), "supplement must not bypass native allowOther=false")
    forms.updateSettings(CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    forms.receiveFeedback(amended); _ = forms.openFeedback(for: key)
    try checkEqual(forms.submitFeedback(["color": FeedbackResponse(selected: ["blue"], text: "Extra details")])?.answers["color"],
                   FeedbackResponse(selected: ["blue"], text: "Extra details"))

    amendedQuestions[0].removeValue(forKey: "allowsSupplement")
    amendedQuestions[0]["allowsText"] = true
    amendedJSON["questions"] = amendedQuestions
    let legacy = try JSONDecoder().decode(InlineFeedbackRequest.self, from: JSONSerialization.data(withJSONObject: amendedJSON))
    try check(!legacy.questions[0].allowsSupplement && !legacy.accepts(["color": FeedbackResponse(selected: ["blue"], text: "Extra")]),
              "old plugins must retain their single-choice contract")
    amendedJSON["kind"] = "approval"
    amendedQuestions[0]["allowsText"] = false; amendedQuestions[0]["allowsSupplement"] = true
    amendedJSON["questions"] = amendedQuestions
    try check(!JSONDecoder().decode(InlineFeedbackRequest.self, from: JSONSerialization.data(withJSONObject: amendedJSON)).isValid,
              "supplements cannot enable arbitrary text in an approval")

    let short = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "reply", revision: "1", occurrence: request.occurrence,
        kind: .shortReply, title: "Requested reply", questions: [FeedbackQuestion(id: "reply", prompt: "Reply", allowsText: true)])
    try check(short.isValid && short.accepts(["reply": FeedbackResponse(text: "A short answer")]))
    try check(!short.accepts(["reply": FeedbackResponse(text: String(repeating: " ", count: 40_000) + "x")]), "raw text size is bounded even when mostly whitespace")

    let queue = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    let queuedKey = SessionKey(workEnd: .claudeCode, nativeID: "queued-feedback")
    queue.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval)),
                  ObservationEvent(key: queuedKey, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval))])
    queue.advance(to: start)
    let queuedRequest = InlineFeedbackRequest(pluginID: "fixture", instanceID: "one", requestID: "queued", revision: "1",
        occurrence: AttentionOccurrence(key: queuedKey, stoppedAt: start), kind: .approval, title: "Second permission", questions: request.questions)
    queue.receiveFeedback(request); queue.receiveFeedback(queuedRequest); _ = queue.openFeedback(for: key)
    let queuedSubmission = queue.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
    // Native state can resume/end before its correlated receipt reaches the UI.
    queue.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: next, state: .stopped(.turnEnded))])
    queue.advance(to: next); queue.completeFeedback(queuedSubmission, result: .accepted)
    try check(queue.snapshot.inlineWindow?.request == queuedRequest,
                   "accepted first answer did not automatically open the second waiting session")
    try check(queue.nextVisit(for: .claudeCode)?.key == queuedKey && queue.snapshot.hold == nil)
    let lastQueued = queue.submitFeedback(["decision": FeedbackResponse(selected: ["deny"])])!
    queue.completeFeedback(lastQueued, result: .accepted)
    try check(queue.snapshot.inlineWindow == nil && queue.nextVisit(for: .claudeCode)?.reason == .turnEnded,
              "finishing feedback queue must retain the original completed-turn reminder")

    for outcome in [FeedbackResult.unknown, .rejected, .expired, .canceled, .externallyAnswered, .accepted] {
        let interrupted = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
        interrupted.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval)),
                            ObservationEvent(key: queuedKey, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval))])
        interrupted.advance(to: start); interrupted.receiveFeedback(request); interrupted.receiveFeedback(queuedRequest)
        _ = interrupted.openFeedback(for: key)
        let pending = interrupted.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
        if outcome == .accepted { interrupted.closeFeedback() }
        interrupted.completeFeedback(pending, result: outcome)
        try check(interrupted.snapshot.inlineWindow == nil,
                  "unknown/failed/external receipt or explicit close automatically opened another request")
        try check(interrupted.openFeedback(for: queuedKey) == queuedRequest, "one failed/closed request disabled another session")
    }

    for interruption in ["focus", "disabled", "replacement"] {
        let canceledQueue = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
        canceledQueue.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval)),
                             ObservationEvent(key: queuedKey, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval))])
        canceledQueue.advance(to: start); canceledQueue.receiveFeedback(request); canceledQueue.receiveFeedback(queuedRequest)
        _ = canceledQueue.openFeedback(for: key)
        let receipt = canceledQueue.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
        switch interruption {
        case "focus": canceledQueue.updateFocus(FocusContext(exactSession: key, isAgent: true), at: next)
        case "disabled": canceledQueue.updateSettings(CharSettings(filterSeconds: 0, inlineFeedbackEnabled: false))
        default: canceledQueue.invalidateFeedbackInstances(["fixture": "replacement"])
        }
        canceledQueue.completeFeedback(receipt, result: .accepted)
        try check(canceledQueue.snapshot.inlineWindow == nil, "late receipt reopened feedback after focus/disable/replacement")
    }

    let other = SessionKey(workEnd: .codexDesktop, nativeID: "other")
    let reminders = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    reminders.ingest([ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval)),
                     ObservationEvent(key: other, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.question))])
    reminders.advance(to: start); reminders.receiveFeedback(request); _ = reminders.openFeedback(for: key)
    reminders.advance(to: start.addingTimeInterval(301))
    let notices = reminders.drainEffects().flatMap(\.notices)
    try check(notices.contains { $0.occurrence.key == other } && !notices.contains { $0.occurrence.key == key }, "one open request must not silence other work ends")
    reminders.updateFocus(FocusContext(exactSession: key, isAgent: true), at: start.addingTimeInterval(302))
    try check(reminders.snapshot.inlineWindow == nil && reminders.nextVisit(for: .claudeCode) == nil && reminders.snapshot.hold == nil)

    // Background (unopened) pending feedback requests must also be enumerated for feedback.handoff when Magic Bubble is toggled off.
    let bgRouter = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    let bgKey = SessionKey(workEnd: .codexCLI, nativeID: "bg-blocking-hook")
    bgRouter.ingest([
        ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval)),
        ObservationEvent(key: bgKey, target: SessionTarget(bundleIdentifier: "fixture"), timestamp: start, state: .stopped(.approval)),
    ])
    bgRouter.advance(to: start)
    let bgRequest = InlineFeedbackRequest(
        pluginID: "fixture-codex", instanceID: "two", requestID: "bg-req", revision: "1",
        occurrence: AttentionOccurrence(key: bgKey, stoppedAt: start), kind: .approval,
        title: "Codex Permission", questions: request.questions
    )
    bgRouter.receiveFeedback(request)
    bgRouter.receiveFeedback(bgRequest)
    _ = bgRouter.openFeedback(for: key)
    try checkEqual(Set(bgRouter.pendingFeedbackRequests.map(\.requestID)), Set(["approval", "bg-req"]))
}
