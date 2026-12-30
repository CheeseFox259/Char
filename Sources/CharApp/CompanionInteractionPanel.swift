import AppKit
import SwiftUI
import CharCore
import CharPlatform
import QuartzCore

/// One native key panel shared by the necessary session chooser and request feedback.
@MainActor final class CompanionInteractionPanel: NSPanel {
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private weak var expandedBubble: GraphicButton?
    private var expandsBubble = false
    private var expanding = false
    private var disposed = false
    private var usableFrame: NSRect = .zero
    private var anchor: NSRect = .zero
    private var formContent: NSView?
    private var blurBackground: NSVisualEffectView?
    var onDismiss: (() -> Void)?
    var onContentOverflow: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var formContentHeight: CGFloat { formContent?.fittingSize.height ?? 0 }
    var contentPresentedForDiagnostics: Bool {
        guard !disposed, isVisible, !expanding, let formContent else { return false }
        return (formContent.layer?.presentation()?.opacity ?? Float(formContent.alphaValue)) >= 0.99
    }
    init<Content: View>(content: Content, frame: NSRect, shell: NSImage?, isPixelStyle: Bool = false) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        root.layer?.cornerRadius = 20
        root.layer?.masksToBounds = true
        let blur = NSVisualEffectView(frame: root.bounds)
        blur.wantsLayer = true
        blur.material = .hudWindow; blur.blendingMode = .behindWindow; blur.state = .active
        blur.autoresizingMask = [.width, .height]
        blurBackground = blur
        let background = NSHostingView(rootView: InteractionBubbleShell(shell: shell, isPixelStyle: isPixelStyle))
        background.frame = root.bounds; background.autoresizingMask = [.width, .height]
        let form = NSHostingView(rootView: content.frame(width: frame.width))
        form.frame = root.bounds; form.autoresizingMask = [.width, .height]
        root.addSubview(blur); root.addSubview(background); root.addSubview(form)
        formContent = form; contentView = root
        backgroundColor = .clear; isOpaque = false; hasShadow = true
        level = .statusBar; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if #available(macOS 14, *) { collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications] }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53 { self.onDismiss?(); return nil }
            if event.type != .keyDown, event.window !== self { self.onDismiss?() }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.onDismiss?() }
    }
    @discardableResult func fitContent() -> Bool {
        guard expandsBubble, !expanding, !disposed, let formContent else { return !disposed }
        let height = max(90, formContent.fittingSize.height)
        guard height <= usableFrame.height - 16 else { onContentOverflow?(); return false }
        var frame = self.frame
        frame.size.height = height
        frame.origin.y = min(max(usableFrame.minY + 8, anchor.maxY - height), usableFrame.maxY - height - 8)
        setFrame(frame, display: true)
        return true
    }
    func expand(from bubble: NSRect, source: GraphicButton?, within usable: NSRect, reducedMotion: Bool) {
        expandsBubble = true; anchor = bubble; usableFrame = usable
        expandedBubble = source; source?.setInteractionExpanded(true)
        guard fitContent() else { return }
        // Let SwiftUI measure the real form before extending the window. Content
        // stays at its final width, so options do not reflow during the animation.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.disposed else { return }
            self.contentView?.layoutSubtreeIfNeeded()
            guard self.fitContent() else { return }
            let destination = self.frame
            guard !reducedMotion else { self.makeKeyAndOrderFront(nil); return }
            self.expanding = true
            self.formContent?.alphaValue = 0
            self.blurBackground?.alphaValue = 0
            self.setFrame(bubble, display: false)
            self.makeKeyAndOrderFront(nil)
            // Commit the transparent starting frame before animating so the blur view
            // fades smoothly from 0 instead of snapping in on its first transaction.
            self.contentView?.layoutSubtreeIfNeeded()
            self.displayIfNeeded()
            CATransaction.flush()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.68, 0.28, 1.0)
                self.animator().setFrame(destination, display: true)
                self.blurBackground?.animator().alphaValue = 1
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, !self.disposed else { return }
                    self.expanding = false
                    guard self.fitContent() else { return }
                    if (self.formContent?.alphaValue ?? 0) < 0.99 {
                        NSAnimationContext.runAnimationGroup { context in
                            context.duration = 0.04
                            self.formContent?.animator().alphaValue = 1
                        }
                    }
                }
            }
            // Overlap content fade-in with the tail of the window expansion so
            // interactive controls become visible ~130-150ms instead of ~335ms.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
                guard let self, !self.disposed else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.095
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.formContent?.animator().alphaValue = 1
                }
            }
        }
    }
    func dispose() {
        disposed = true; expandedBubble?.setInteractionExpanded(false); expandedBubble = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }; globalMonitor = nil
        onDismiss = nil; onContentOverflow = nil
        orderOut(nil); contentView = nil; formContent = nil; blurBackground = nil
    }
    required init?(coder: NSCoder) { nil }
}

struct SessionChoicesView: View {
    let choices: [SessionVisit]
    let label: (SessionVisit) -> String
    var detail: (SessionVisit) -> String? = { $0.project }
    let state: (SessionVisit) -> String
    let select: (SessionVisit) -> Void
    let layoutChanged: () -> Void
    @FocusState private var focused: SessionKey?
    @State private var page = 0
    private let pageSize = 4
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(choices.dropFirst(page * pageSize).prefix(pageSize)), id: \.key) { choice in
                    Button { select(choice) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(label(choice)).font(.headline).lineLimit(1).truncationMode(.middle)
                            HStack {
                                if let detailText = detail(choice) { Text(detailText).lineLimit(1).truncationMode(.middle) }
                                Spacer(); Text(state(choice))
                            }.font(.caption).foregroundStyle(.secondary)
                        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).focusable().focused($focused, equals: choice.key)
                        .keyboardShortcut(focused == choice.key ? .defaultAction : nil)
                }
            if choices.count > pageSize {
                HStack {
                    Button("‹") { changePage(-1) }.disabled(page == 0).accessibilityLabel("Previous sessions")
                    Spacer()
                    Text("\(page + 1) / \((choices.count + pageSize - 1) / pageSize)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("›") { changePage(1) }.disabled((page + 1) * pageSize >= choices.count).accessibilityLabel("Next sessions")
                }.padding(.horizontal, 8)
            }
        }.padding(8).onChange(of: page) { _ in layoutChanged() }.onAppear { focused = choices.first?.key }
            .onMoveCommand { direction in
                guard direction == .up || direction == .down, !choices.isEmpty else { return }
                let current = choices.firstIndex { $0.key == focused } ?? 0
                let offset = direction == .up ? -1 : 1
                let next = (current + offset + choices.count) % choices.count
                page = next / pageSize; focused = choices[next].key
            }
    }
    private func changePage(_ offset: Int) {
        page += offset; focused = choices[page * pageSize].key
    }
}

extension CompanionRuntime {
    @discardableResult func showInteraction<Content: View>(content: Content, workEnd: WorkEnd, width: CGFloat, height: CGFloat, onOverflow: (() -> Void)? = nil) -> Bool {
        interactionPanel?.dispose()
        let button = panel.surface.buttons.first { if case let .bubble(end) = $0.kind { return end == workEnd }; return false }
        let bubble = button.map { panel.convertToScreen(panel.surface.convert($0.presentationFrame, to: nil)) } ?? panel.frame
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: bubble.midX, y: bubble.midY)) } ?? panel.screen ?? NSScreen.main
        let usable = screen?.visibleFrame ?? bubble
        let size = NSSize(width: min(width, usable.width - 16), height: min(height, usable.height - 16))
        let x = min(max(usable.minX + 8, bubble.midX - size.width / 2), usable.maxX - size.width - 8)
        let y = bubble.minY - size.height - 8 >= usable.minY ? bubble.minY - size.height - 8 : min(usable.maxY - size.height - 8, bubble.maxY + 8)
        let isPixelStyle = bubbleVisualStyle(for: workEnd) == .pixel
        let next = CompanionInteractionPanel(content: content,
            frame: NSRect(origin: NSPoint(x: x, y: max(usable.minY + 8, y)), size: size),
            shell: appearanceAsset(resolvedBubbles.shell, maxPixels: 128),
            isPixelStyle: isPixelStyle)
        next.contentView?.layoutSubtreeIfNeeded()
        if next.formContentHeight > usable.height - 16 { next.dispose(); return false }
        next.onDismiss = { [weak self] in self?.closeInteraction() }
        next.onContentOverflow = onOverflow
        interactionPanel = next
        _ = playBoundAppearanceSound("panelOpen")
        next.expand(from: bubble, source: button, within: usable, reducedMotion: panel.surface.reducesMotionForDiagnostics)
        return true
    }
    func discardInteractionSource() {
        guard let capture = interactionSourceTask else { return }
        interactionSourceTask = nil
        // A dismissed form can have a capture still in flight. Release its
        // eventual token without allowing it to attach to the next form.
        Task { if let anchor = await capture.value { releaseOrigin(anchor) } }
    }
    func closeInteraction() {
        removeQuickCommandKeyMonitor()
        quickCommandOpen = false
        interactionPanel?.dispose(); interactionPanel = nil; discardInteractionSource()
        interactionIsFeedback = false; router.closeFeedback()
    }
}

@MainActor private struct InteractionBubbleShell: View {
    let shell: NSImage
    let isPixelStyle: Bool
    init(shell: NSImage?, isPixelStyle: Bool = false) {
        self.isPixelStyle = isPixelStyle
        let base = (shell?.copy() as? NSImage) ?? BubbleDrawing.raster(size: NSSize(width: 44, height: 44)) {
            BubbleDrawing.shell(in: NSRect(x: 0, y: 0, width: 44, height: 44), tint: .clear)
        }
        base.size = NSSize(width: 44, height: 44)
        let image = isPixelStyle ? PixelBubbleArtwork.pixelate(base) : base
        image.size = NSSize(width: 44, height: 44)
        self.shell = image
    }
    var body: some View {
        RoundedRectangle(cornerRadius: 20).fill(Color.clear)
            .overlay {
                Image(nsImage: shell)
                    .resizable(capInsets: EdgeInsets(top: shell.size.height / 2 - 1,
                        leading: shell.size.width / 2 - 1, bottom: shell.size.height / 2 - 1, trailing: shell.size.width / 2 - 1))
                    .interpolation(isPixelStyle ? .none : .high)
                    .allowsHitTesting(false)
            }.clipShape(RoundedRectangle(cornerRadius: 20))
    }
}
