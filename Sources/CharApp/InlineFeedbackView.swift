import SwiftUI
import AppKit
import CharCore

struct InlineFeedbackView: View {
    @ObservedObject var runtime: CompanionRuntime
    let request: InlineFeedbackRequest
    let selected: SessionVisit
    @State private var answers: [String: FeedbackResponse]
    init(runtime: CompanionRuntime, request: InlineFeedbackRequest, selected: SessionVisit) {
        self.runtime = runtime; self.request = request; self.selected = selected
        _answers = State(initialValue: Dictionary(uniqueKeysWithValues: request.questions.map { ($0.id, FeedbackResponse(selected: $0.defaults)) }))
    }
    private var submitting: Bool { runtime.busy || runtime.snapshot.inlineWindow?.submitting == true }
    private var hasTextEditor: Bool { request.questions.contains { $0.allowsText || $0.allowsSupplement } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            form.disabled(submitting)
            HStack {
                Button(runtime.localized("进入 Agent", "Open Agent")) { runtime.performVisit(selected, usingPanelSource: true) }
                Spacer()
                if hasTextEditor {
                    Button(runtime.localized(submitting ? "正在提交…" : "提交 (⌘⏎)", submitting ? "Submitting…" : "Submit (⌘⏎)")) {
                        runtime.submitInlineFeedback(answers)
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(submitting || !request.accepts(answers))
                } else {
                    Button(runtime.localized(submitting ? "正在提交…" : "提交", submitting ? "Submitting…" : "Submit")) {
                        runtime.submitInlineFeedback(answers)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(submitting || !request.accepts(answers))
                }
            }
        }.padding(18).fixedSize(horizontal: false, vertical: true)
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !request.title.isEmpty { Text(request.title).font(.headline).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            if !request.detail.isEmpty { Text(request.detail).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(request.questions, id: \.id) { question in
                VStack(alignment: .leading, spacing: 8) {
                    Text(question.prompt).font(.subheadline.weight(.medium)).textSelection(.enabled)
                    ForEach(question.options, id: \.id) { option in
                        Toggle(isOn: Binding(get: { answers[question.id]?.selected.contains(option.id) == true }, set: { checked in
                            var value = answers[question.id] ?? FeedbackResponse()
                            if question.multiple { value.selected.removeAll { $0 == option.id }; if checked { value.selected.append(option.id) } }
                            else { value.selected = checked ? [option.id] : []; if checked, !question.allowsSupplement { value.text = nil } }
                            answers[question.id] = value
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title)
                                if !option.detail.isEmpty { Text(option.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                            }
                        }.toggleStyle(.checkbox)
                    }
                    if question.allowsText || question.allowsSupplement {
                        InlineReplyEditor(text: Binding(get: { answers[question.id]?.text ?? "" }, set: { text in
                            var value = answers[question.id] ?? FeedbackResponse(); value.text = text
                            if !question.multiple, !question.allowsSupplement, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { value.selected = [] }
                            answers[question.id] = value
                        }), prompt: question.prompt).padding(6).frame(height: 64)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)).allowsHitTesting(false)).accessibilityLabel(question.prompt)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

private struct InlineReplyEditor: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 52))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false
        let editor = NSTextView(frame: scroll.contentView.bounds)
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isRichText = false; editor.drawsBackground = false
        editor.font = .systemFont(ofSize: NSFont.systemFontSize)
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        scroll.documentView = editor
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView else { return }
        if editor.string != text { editor.string = text }
        editor.setAccessibilityLabel(prompt)
        editor.isEditable = context.environment.isEnabled
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineReplyEditor
        init(_ parent: InlineReplyEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }
    }
}

extension CompanionRuntime {
    func openInlineFeedback(_ request: InlineFeedbackRequest, selected: SessionVisit, continuing: Bool = false) {
        // Keep the old disabled panel's dismiss monitors while checking the
        // next request, so Esc/outside clicks can cancel continuation.
        busy = true
        if !continuing { interactionSourceTask = beginVisitSourceCapture() }
        Task {
            let valid = try? await capabilityHost?.validateFeedback(request)
            busy = false
            guard router.snapshot.inlineWindow?.request == request else {
                discardInteractionSource(); return
            }
            guard valid == true else {
                router.failFeedback(request, recovered: valid == false)
                if continuing { closeInteraction(); publish() }
                else { performVisit(selected, usingPanelSource: true) }
                return
            }
            interactionIsFeedback = true
            let fallback = { [weak self] in
                guard let self, self.router.snapshot.inlineWindow?.request == request else { return }
                self.router.failFeedback(request, recovered: false)
                if continuing { self.closeInteraction(); self.publish() }
                else { self.performVisit(selected, usingPanelSource: true) }
            }
            guard showInteraction(content: InlineFeedbackView(runtime: self, request: request, selected: selected), workEnd: selected.key.workEnd,
                width: 380, height: 220, onOverflow: fallback) else {
                fallback(); return
            }
            publish()
        }
    }
    func submitInlineFeedback(_ answers: [String: FeedbackResponse]) {
        guard let submission = router.submitFeedback(answers) else { return }
        publish()
        Task {
            let result = (try? await capabilityHost?.submitFeedback(submission)) ?? .unknown
            let ownedWindow = router.snapshot.inlineWindow?.request == submission.request
            router.completeFeedback(submission, result: result)
            if result == .accepted, ownedWindow,
               let next = router.snapshot.inlineWindow?.request, next != submission.request,
               let selected = router.visitRequest(for: next.occurrence.key) {
                openInlineFeedback(next, selected: selected, continuing: true)
            }
            publish()
        }
    }
}
