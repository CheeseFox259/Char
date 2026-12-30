import AppKit
import SwiftUI
import CharCore
import CharPlatform

struct QuickCommandRow: Identifiable, Equatable {
    let index: Int
    let bubble: AttentionBubble
    let title: String
    let subtitle: String
    let hasInlineFeedback: Bool
    var id: WorkEnd { bubble.workEnd }
}

struct QuickCommandView: View {
    @ObservedObject var runtime: CompanionRuntime
    let rows: [QuickCommandRow]
    let select: (WorkEnd) -> Void
    let togglePin: () -> Void
    let openSettings: () -> Void
    @FocusState private var focused: WorkEnd?

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "command.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(l("快速指挥环", "Quick Command"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    togglePin()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: runtime.isHoldPinned ? "pin.slash.fill" : "pin.fill")
                        Text(runtime.isHoldPinned ? l("解除钉住 (P)", "Unpin (P)") : l("钉住起点 (P)", "Pin origin (P)"))
                    }
                    .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(l("当前没有待查看提醒或运行中会话。", "No unviewed reminders or running sessions."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(l("打开设置…", "Settings…")) { openSettings() }
                            .controlSize(.small)
                        Spacer()
                    }
                }
                .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        Button {
                            select(row.bubble.workEnd)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(row.index)")
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .frame(width: 20, height: 20)
                                    .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                                if let icon = runtime.agentIcon(for: row.bubble.workEnd) {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 22, height: 22)
                                } else {
                                    Image(systemName: row.bubble.workEnd.symbol)
                                        .frame(width: 22, height: 22)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(row.title)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        if row.hasInlineFeedback {
                                            Text(l("魔法气泡", "Inline"))
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.accentColor.opacity(0.16), in: Capsule())
                                        }
                                    }
                                    Text(row.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(focused == row.bubble.workEnd ? Color.accentColor.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focusable()
                        .focused($focused, equals: row.bubble.workEnd)
                        .keyboardShortcut(focused == row.bubble.workEnd ? .defaultAction : nil)
                    }
                }
            }

            HStack(spacing: 10) {
                Text(rows.isEmpty ? l("P 钉住起点 · Esc 关闭", "P Pin origin · Esc Close")
                     : l("⏎ 首选直达 · 1-\(rows.count) 选工作端 · P 钉住 · Esc 关闭",
                         "⏎ Open top · 1-\(rows.count) Select · P Pin · Esc Close"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(14)
        .onAppear {
            focused = rows.first?.bubble.workEnd
        }
        .onMoveCommand { direction in
            guard (direction == .up || direction == .down), !rows.isEmpty else { return }
            let current = rows.firstIndex { $0.bubble.workEnd == focused } ?? 0
            let delta = direction == .up ? -1 : 1
            let next = (current + delta + rows.count) % rows.count
            focused = rows[next].bubble.workEnd
        }
    }
}

extension CompanionRuntime {
    func quickCommandRows() -> [QuickCommandRow] {
        let ordered = Array(router.quickCommandBubbles.prefix(9))
        return ordered.enumerated().map { offset, bubble in
            let end = bubble.workEnd
            let name = end.isLoungeManaged ? "Lounge"
                : (pluginEntries.first { $0.enabled && $0.plugin.workEnd == end }?.plugin.name ?? end.title)
            let subtitle: String
            if let head = bubble.head {
                let reason = localizedTitle(head.reason)
                let suffix = head.isPast ? localized("（已恢复）", " (resumed)") : ""
                let extra = bubble.count > 1 ? " · \(bubble.count) " + localized("待查看", "unviewed") : ""
                subtitle = reason + suffix + extra
            } else if bubble.pendingCount > 0 {
                subtitle = "\(bubble.pendingCount) " + localized("等待确认", "confirming")
            } else {
                subtitle = "\(bubble.runningCount) " + localized("运行中", "running")
            }
            let canInline: Bool = {
                guard settings.inlineFeedbackEnabled, !end.isLoungeManaged,
                      let head = bubble.head, !head.isPast,
                      (head.reason == .approval || head.reason == .question) else { return false }
                return true
            }()
            return QuickCommandRow(
                index: offset + 1,
                bubble: bubble,
                title: name,
                subtitle: subtitle,
                hasInlineFeedback: canInline
            )
        }
    }

    func toggleQuickCommand() {
        guard !busy else { return }
        if quickCommandOpen {
            let rows = quickCommandRows()
            if let top = rows.first {
                activateFromQuickCommand(top.bubble.workEnd)
            } else {
                closeInteraction()
            }
            return
        }
        closeInteraction()
        alignCompanionForQuickCommand()
        let preCaptured = beginPrePanelOriginCapture()
        let rows = quickCommandRows()
        let anchorEnd = rows.first?.bubble.workEnd ?? WorkEnd.claudeCode
        let view = QuickCommandView(
            runtime: self,
            rows: rows,
            select: { [weak self] end in self?.activateFromQuickCommand(end) },
            togglePin: { [weak self] in self?.pinFromQuickCommand() },
            openSettings: { [weak self] in
                self?.closeInteraction()
                self?.showSettings()
            }
        )
        interactionSourceTask = preCaptured
        quickCommandOpen = true
        guard showInteraction(content: view, workEnd: anchorEnd, width: 350, height: 380) else {
            quickCommandOpen = false
            discardInteractionSource()
            return
        }
        installQuickCommandKeyMonitor()
    }

    func installQuickCommandKeyMonitor() {
        removeQuickCommandKeyMonitor()
        quickCommandKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.quickCommandOpen, event.window === self.interactionPanel else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isDisjoint(with: [.command, .control, .option]) else { return event }
            guard let chars = event.charactersIgnoringModifiers?.lowercased(), let first = chars.first else { return event }
            if first == "p" {
                self.pinFromQuickCommand()
                return nil
            }
            if let digit = Int(String(first)), (1...9).contains(digit) {
                let rows = self.quickCommandRows()
                if digit <= rows.count {
                    self.activateFromQuickCommand(rows[digit - 1].bubble.workEnd)
                    return nil
                }
            }
            return event
        }
    }

    func removeQuickCommandKeyMonitor() {
        if let monitor = quickCommandKeyMonitor {
            NSEvent.removeMonitor(monitor)
            quickCommandKeyMonitor = nil
        }
    }

    private func pinFromQuickCommand() {
        if isHoldPinned {
            _ = router.setHoldPinned(false)
            publish()
            closeInteraction()
            return
        }
        if snapshot.hold != nil {
            _ = router.setHoldPinned(true)
            publish()
            closeInteraction()
            return
        }
        let pendingSource = interactionSourceTask
        interactionSourceTask = nil
        closeInteraction()
        Task {
            if let anchor = await pendingSource?.value {
                if !router.pinOrigin(anchor) {
                    releaseOrigin(anchor)
                }
                publish()
            }
        }
    }

    func activateFromQuickCommand(_ workEnd: WorkEnd) {
        let retainedSource = interactionSourceTask
        interactionSourceTask = nil
        removeQuickCommandKeyMonitor()
        quickCommandOpen = false
        interactionPanel?.dispose()
        interactionPanel = nil

        if workEnd.isLoungeManaged {
            let choices = router.loungeVisitChoices()
            if choices.count == 1, let selected = choices.first {
                interactionSourceTask = retainedSource
                performVisit(selected, usingPanelSource: true)
                return
            }
            guard choices.count > 1 else {
                if let retainedSource { Task { if let a = await retainedSource.value { releaseOrigin(a) } } }
                return
            }
            interactionSourceTask = retainedSource
            let content = SessionChoicesView(choices: choices, label: { choice in
                LoungeChoiceFormatting.title(for: choice, among: choices)
            }, detail: { choice in
                LoungeChoiceFormatting.harness(for: choice)
            }, state: { [weak self] choice in
                guard let self else { return "" }
                if case let .stopped(reason) = choice.state { return self.localizedTitle(reason) }
                return self.localized("等待确认", "Confirming")
            }, select: { [weak self] choice in self?.performVisit(choice, usingPanelSource: true) }, layoutChanged: { [weak self] in
                DispatchQueue.main.async { [weak self] in self?.interactionPanel?.fitContent() }
            })
            if !showInteraction(content: content, workEnd: workEnd, width: 340, height: 320) {
                discardInteractionSource()
            }
            return
        }

        if let selected = router.defaultVisit(for: workEnd) {
            interactionSourceTask = retainedSource
            if let request = router.openFeedback(for: selected.key) {
                openInlineFeedback(request, selected: selected, continuing: true)
            } else {
                performVisit(selected, usingPanelSource: true)
            }
            return
        }

        let candidates = router.visitCandidates(for: workEnd)
        guard candidates.count > 1 else {
            if let retainedSource { Task { if let a = await retainedSource.value { releaseOrigin(a) } } }
            return
        }
        interactionSourceTask = retainedSource
        let names = Dictionary(grouping: candidates, by: \.name)
        let content = SessionChoicesView(choices: candidates, label: { choice in
            let peers = names[choice.name, default: []]
            guard peers.count > 1 else { return choice.name }
            var length = 8
            let maximum = peers.map { $0.key.nativeID.count }.max() ?? length
            while length < maximum && peers.contains(where: { $0.key != choice.key && $0.key.nativeID.prefix(length) == choice.key.nativeID.prefix(length) }) { length += 1 }
            let id = String(choice.key.nativeID.prefix(length))
            return choice.target.sessionName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? choice.name + " · " + id : id
        }, state: { choice in
            choice.state == .running ? self.localized("运行中", "Running") : self.localized("等待确认", "Confirming")
        }, select: { [weak self] choice in self?.performVisit(choice, usingPanelSource: true) }, layoutChanged: { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.interactionPanel?.fitContent() }
        })
        if !showInteraction(content: content, workEnd: workEnd, width: 340, height: 320) {
            discardInteractionSource()
        }
    }
}
