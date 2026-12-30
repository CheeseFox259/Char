import AppKit
import QuartzCore
import CharCore
import CharPlatform

@MainActor enum BubbleDrawing {
    static func raster(size: NSSize, draw: () -> Void) -> NSImage {
        let scale: CGFloat = CommandLine.arguments.contains("--documentation-export") ? 4 : 2
        let width = max(1, Int(size.width * scale)), height = max(1, Int(size.height * scale))
        // Give Core Animation a standard premultiplied sRGB bitmap. Device-RGB
        // image reps require another color/alpha conversion when submitted.
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.scaleBy(x: scale, y: scale)
        let previousContext = NSGraphicsContext.current
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer {
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.current = previousContext
        }
        context.clear(CGRect(origin: .zero, size: size))
        draw()
        let image = NSImage(cgImage: context.makeImage()!, size: size)
        image.cacheMode = .never
        return image
    }
    static func shell(in bounds: NSRect, tint: NSColor) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let path = NSBezierPath(ovalIn: rect)
        NSGradient(starting: NSColor.white.withAlphaComponent(0.08), ending: NSColor(calibratedWhite: 0.88, alpha: 0.26))?.draw(in: path, angle: -70)
        NSColor(calibratedRed: 0.60, green: 0.70, blue: 0.78, alpha: 0.65).setStroke(); path.lineWidth = 1.2; path.stroke()
        NSColor.white.withAlphaComponent(0.78).setFill()
        NSBezierPath(ovalIn: NSRect(x: rect.minX + rect.width * 0.17, y: rect.minY + rect.height * 0.69,
                                  width: rect.width * 0.27, height: rect.height * 0.12)).fill()
    }
}

@MainActor final class CompanionPanel: NSPanel {
    let surface: CompanionSurface
    init(runtime: CompanionRuntime) {
        surface = CompanionSurface(runtime: runtime)
        super.init(contentRect: NSRect(origin: .zero, size: CompanionGeometry.canvasSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .statusBar; hidesOnDeactivate = false; isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        if #available(macOS 14, *) {
            collectionBehavior.remove(.fullScreenAuxiliary)
            collectionBehavior.insert(.canJoinAllApplications)
        }
        contentView = surface
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    func transition(to frame: NSRect, placement: PetPlacement, animated: Bool) {
        surface.transition(to: frame, placement: placement, animated: animated)
    }
}

@MainActor final class CompanionSurface: NSView {
    unowned let runtime: CompanionRuntime
    let pet: GraphicButton
    private(set) var buttons: [GraphicButton]
    private let overflow = CALayer()
    private struct LayoutKey: Equatable {
        let ends: [WorkEnd]
        let offset: Int
        let placement: PetPlacement
        let petSize: Double
        let distance: Double
        let limit: Int?
        let behavior: PetSkinBehavior?
    }
    private var lastLayout: LayoutKey?
    private var offset = 0
    private var orbitUntil: TimeInterval = 0
    var orbitOffset: Int { offset }
    var isClockRunning: Bool {
        if #available(macOS 14.0, *), activeDisplayLinkStorage != nil { return true }
        return clock != nil
    }
    private var scrollPolicy = CompanionScrollPolicy()
    private var presentation = CompanionPresentation()
    private var occlusionObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var idleFrameTimer: Timer?
    private var idleFrameInterval: TimeInterval = 0
    private var idleDisplayLinkStorage: AnyObject?
    private var activeDisplayLinkStorage: AnyObject?
    private var idleDisplayLinkFPS: Double = 0
    private var growthTimer: Timer?
    private var trimTimer: Timer?
    private var cachedExpandedWindowFrame: NSRect = .zero
    private var hasCompletedInitialRefresh = false
    // Isolated performance replay only; never changes the system pointer.
    var performancePointer: ((TimeInterval) -> NSPoint)? {
        didSet { if performancePointer != nil { ensureClock() } }
    }
    var performanceFrame: ((TimeInterval) -> Void)? {
        didSet { if performanceFrame != nil { ensureClock() } }
    }
    var capacity: Int { runtime.appearanceCapacity(for: placement) }
    var canCycle: Bool { runtime.snapshot.bubbles.count > capacity }
    var reducesMotionForDiagnostics: Bool { reducedMotion }
    private(set) var visualOpacity: CGFloat = 1
    private var growthDates: [WorkEnd: Date] = [:]
    private var growthUntil = Date.distantPast
    private var growthNeedsFinalSample = false
    private var overflowArtwork: NSImage?
    private var overflowCount = -1
    private var overflowStyleRevision = ""
    private var lastReduced: Bool?
    private var lastHostIdleMotion: Bool?
    private var reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private let workspaceNotifications = NSWorkspace.shared.notificationCenter
    private var displayOptionsObserver: NSObjectProtocol?
    private var clock: Timer?
    private var lastAnimationTime: TimeInterval?
    private struct DesktopGeometry: Equatable {
        let area: NSRect
        let window: NSRect
        let bounds: NSRect
        let pet: NSRect
        let placement: PetPlacement
        let generation: Int
        let styleRevision: String
        let opacity: CGFloat
    }
    private var desktopGeometry: DesktopGeometry?
    private let epoch = ProcessInfo.processInfo.systemUptime
    private var placement: PetPlacement = .desktop
    private let scene = CALayer()
    private let desktopContent = CALayer()
    private let edgeBoundary = CompanionEdgeBoundary()
    private let particles = CompanionParticles()
    var activeParticleBurstCount: Int { particles.activeBurstLayerCount }
    var activeAmbientParticleKeys: Set<String> { particles.activeAmbientKeys }
    private var lastFocusedDisplay: String?
    private let desktopMask = CAShapeLayer()
    private var desktopClip = NSRect.zero
    var sceneLayer: CALayer? { scene }
    init(runtime: CompanionRuntime) {
        self.runtime = runtime
        pet = GraphicButton(kind: .pet, runtime: runtime)
        buttons = WorkEnd.allCases.map { GraphicButton(kind: .bubble($0), runtime: runtime) }
        super.init(frame: NSRect(origin: .zero, size: CompanionGeometry.canvasSize))
        wantsLayer = true
        scene.frame = bounds; scene.actions = ["transform": NSNull(), "opacity": NSNull()]
        desktopContent.frame = bounds; desktopContent.mask = desktopMask
        desktopContent.addSublayer(scene)
        layer?.addSublayer(desktopContent); layer?.addSublayer(edgeBoundary.layer)
        desktopMask.actions = ["path": NSNull()]
        overflow.contentsScale = 2
        overflow.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
        sceneLayer?.addSublayer(overflow)
        addSubview(pet); pet.attachArtwork(to: sceneLayer!)
        for button in buttons { addSubview(button); button.attachArtwork(to: sceneLayer!) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        displayOptionsObserver = workspaceNotifications.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.pet.reducedMotion = self.reducedMotion
            }
        }
        pet.reducedMotion = reducedMotion
        installPointerWakeMonitors()
        refresh()
    }
    deinit {
        if let displayOptionsObserver { workspaceNotifications.removeObserver(displayOptionsObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        idleFrameTimer?.invalidate()
        growthTimer?.invalidate()
        trimTimer?.invalidate()
        if #available(macOS 14.0, *) {
            (activeDisplayLinkStorage as? CADisplayLink)?.invalidate()
            (idleDisplayLinkStorage as? CADisplayLink)?.invalidate()
        }
    }
    func dispose() {
        stopActiveClock()
        stopIdleClock()
        growthTimer?.invalidate(); growthTimer = nil
        trimTimer?.invalidate(); trimTimer = nil
        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor); self.globalMouseMonitor = nil }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor); self.localMouseMonitor = nil }
        burstLayers.forEach { $0.removeFromSuperlayer() }; burstLayers.removeAll()
        particles.clearAll()
        if let displayOptionsObserver { workspaceNotifications.removeObserver(displayOptionsObserver) }
        displayOptionsObserver = nil
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
    }

    private func installPointerWakeMonitors() {
        guard !runtime.demo else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleAmbientPointerMove() }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handleAmbientPointerMove() }
            return event
        }
    }

    private func handleAmbientPointerMove() {
        guard !isClockRunning, let window, window.isVisible else { return }
        let screenPoint = NSEvent.mouseLocation
        let watchFrame = cachedExpandedWindowFrame.isEmpty ? window.frame.insetBy(dx: -36, dy: -36) : cachedExpandedWindowFrame
        guard watchFrame.contains(screenPoint) else {
            if !window.ignoresMouseEvents { window.ignoresMouseEvents = true }
            return
        }
        let local = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        let desired = hitTest(local) == nil
        if window.ignoresMouseEvents != desired {
            window.ignoresMouseEvents = desired
        }
        ensureClock()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        guard let window else { return }
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                                   object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.occlusionChanged() }
        }
    }
    private func trace(_ event: String) {
        guard runtime.presentationTracing || ProcessInfo.processInfo.environment["CHAR_PRESENTATION_TRACE"] == "1" else { return }
        let data = Data("[CharPresentation] \(ProcessInfo.processInfo.systemUptime) \(event) visible=\(window?.occlusionState.contains(.visible) == true) moving=\(presentation.isMoving) opacity=\(visualOpacity) scale=\(pet.motionScale) retraction=\(pet.edgeRetraction) frame=\(window?.frame ?? .zero)\n".utf8)
        FileHandle.standardError.write(data); runtime.recordPresentationTrace(data)
    }
    private func occlusionChanged() {
        guard let window else { return }
        trace("occlusion")
        let isVisible = window.occlusionState.contains(.visible)
        presentation.visibilityChanged(isVisible, at: ProcessInfo.processInfo.systemUptime)
        syncAmbientParticles()
        updatePresentation()
        if isVisible {
            scheduleTransientTrim(occluded: false)
            ensureClock()
        } else {
            stopActiveClock()
            stopIdleClock()
            scheduleTransientTrim(occluded: true)
        }
    }
    private func scheduleTransientTrim(occluded: Bool) {
        trimTimer?.invalidate(); trimTimer = nil
        guard !runtime.demo else { return }
        let delay: TimeInterval = occluded ? 8.0 : 25.0
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.trimTimer = nil
                guard !self.isClockRunning, self.runtime.settingsWindow == nil else { return }
                self.runtime.skinStore?.trimTransientCaches()
                if occluded || self.window?.occlusionState.contains(.visible) != true {
                    self.pet.releasePetArtworkCache()
                    self.runtime.audio.trimIdleCache()
                }
            }
        }
        timer.tolerance = occluded ? 1.0 : 3.0
        RunLoop.main.add(timer, forMode: .common)
        trimTimer = timer
    }
    func prepareSpaceAppearance() {
        presentation.visibilityChanged(false, at: ProcessInfo.processInfo.systemUptime)
        updatePresentation()
    }
    required init?(coder: NSCoder) { nil }
    private(set) var refreshCount = 0
    func refresh() {
        refreshCount += 1
        let policies = runtime.settings.effectiveGroupPolicies
        growthDates = Dictionary(uniqueKeysWithValues: runtime.snapshot.bubbles.compactMap { bubble in
            guard let waiting = bubble.oldestWaiting,
                  (policies[.forReason(waiting.reason)] ?? .standard) != .quietBadge,
                  let notifiedAt = waiting.firstNotifiedAt else { return nil }
            return (bubble.workEnd, notifiedAt)
        })
        let agingDuration = runtime.resolvedBubbles.aging.duration
        growthUntil = (growthDates.values.max() ?? .distantPast).addingTimeInterval(max(AttentionFeedback.escalationSeconds, agingDuration))
        growthNeedsFinalSample = true
        if !presentation.isMoving { placement = runtime.petPlacement }
        layoutVisibleBubbles()
        setAccessibilityLabel(runtime.localized("Agent 气泡，滚动或使用上一组和下一组操作", "Agent orbit, scroll or use next and previous actions to cycle bubbles"))
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: runtime.localized("下一组气泡", "Next Agent bubbles"), target: self, selector: #selector(nextBubbles)),
            NSAccessibilityCustomAction(name: runtime.localized("上一组气泡", "Previous Agent bubbles"), target: self, selector: #selector(previousBubbles))])
        ([pet] + buttons).forEach { $0.refreshAccessibilityActions() }
        let pinnedNote = runtime.isHoldPinned ? runtime.localized("，已钉住起点", ", pinned origin") : ""
        pet.setAccessibilityLabel(runtime.snapshot.hold == nil ? runtime.localized("Char 桌宠，当前不可回城", "Char companion, no return origin") : runtime.localized("回城，返回保存的起点，Control+B", "Return to origin, Control+B") + pinnedNote + (runtime.snapshot.hold?.anchor.accuracy == .application ? runtime.localized("，应用级降级", ", application fallback") : ""))
        for button in buttons { button.refreshArtwork() }
        pet.refreshPetArtwork()
        updateOverflowArtwork()
        updateBubbleGrowth(force: true)
        configureIdle()
        updateDesktopClip()
        syncAmbientParticles()
        reconcileGrowthClock()
        ensureClock()
        hasCompletedInitialRefresh = true
    }
    private func layoutVisibleBubbles(animated: Bool = false) {
        let ends = runtime.snapshot.bubbles.map(\.workEnd)
        let installed = runtime.enabledWorkEnds.union(ends)
        buttons.removeAll { button in
            guard case let .bubble(end) = button.kind, !installed.contains(end) else { return false }
            button.detachArtwork(); button.removeFromSuperview(); return true
        }
        let existing = Set(buttons.compactMap { button -> WorkEnd? in if case let .bubble(end) = button.kind { return end }; return nil })
        for end in ends where !existing.contains(end) {
            let button = GraphicButton(kind: .bubble(end), runtime: runtime)
            buttons.append(button); addSubview(button); button.attachArtwork(to: sceneLayer!)
        }
        offset = ends.count <= capacity ? 0 : CompanionGeometry.normalizedOffset(offset, count: ends.count)
        let key = LayoutKey(ends: ends, offset: offset, placement: placement, petSize: runtime.petSize, distance: runtime.effectiveBubbleDistance,limit: runtime.effectiveBubbleLimit,behavior: runtime.appearanceBehavior)
        guard key != lastLayout else { return }
        lastLayout = key
        pet.placement = placement
        let petFrame = CompanionGeometry.petFrame(placement: placement, petSize: runtime.petSize)
        if pet.frame != petFrame { pet.frame = petFrame }
        pet.presentPetFrame(petFrame)
        let center = NSPoint(x: petFrame.midX, y: petFrame.midY)
        let slots = CompanionGeometry.layout(count: ends.count,offset: offset,placement: placement,petSize: runtime.petSize,bubbleDistance: runtime.effectiveBubbleDistance,limit: runtime.effectiveBubbleLimit,arcDegrees: runtime.appearanceBehavior?.bubbleArcDegrees ?? 140,startDegrees: runtime.appearanceBehavior?.bubbleStartDegrees ?? 90,clockwise: runtime.appearanceBehavior?.bubbleClockwise ?? false)
        var targets: [WorkEnd: (NSRect, Bool)] = [:]
        var foldingCenter = center
        overflow.isHidden = !slots.contains { $0.primaryIndex == nil }
        for slot in slots {
            if let index = slot.primaryIndex { targets[ends[index]] = (slot.frame, false) }
            else {
                overflow.frame = slot.frame; foldingCenter = NSPoint(x: slot.frame.midX, y: slot.frame.midY)
                for (index, frame) in zip(slot.overflowIndices, slot.miniFrames) { targets[ends[index]] = (frame, true) }
            }
        }
        for button in buttons {
            guard case let .bubble(end) = button.kind else { continue }
            if let target = targets[end] {
                let bloom = hasCompletedInitialRefresh && !runtime.demo && button.isHidden && !reducedMotion
                button.presentBubble(frame: target.0, miniature: target.1, visible: true,
                                     animated: animated && !reducedMotion, orbitCenter: center, bloom: bloom)
            } else {
                button.presentBubble(frame: NSRect(x: foldingCenter.x - 9, y: foldingCenter.y - 9, width: 18, height: 18),
                                     miniature: true, visible: false, animated: animated && !reducedMotion, orbitCenter: center)
            }
        }
        updateOverflowArtwork()
        updateBubbleGrowth(force: true)
        setAccessibilityChildren([pet] + buttons.filter { !$0.isHidden })
        applySharedTransform()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if desktopClip != .zero && !desktopClip.contains(local) { return nil }
        for button in ([pet] + buttons).reversed() where !button.isHidden {
            if button.containsSurfacePoint(local) { return button }
        }
        if !overflow.isHidden && overflow.frame.contains(local) { return self }
        if ProcessInfo.processInfo.systemUptime < orbitUntil {
            let radius = CompanionGeometry.radius(petSize: runtime.petSize, bubbleDistance: runtime.effectiveBubbleDistance)
            if abs(hypot(local.x - pet.frame.midX, local.y - pet.frame.midY) - radius) < 30 { return self }
        }
        return nil
    }
    override func scrollWheel(with event: NSEvent) {
        let step = scrollPolicy.step(delta: Double(event.scrollingDeltaY + event.scrollingDeltaX),
                                     precise: event.hasPreciseScrollingDeltas, hasGesturePhase: event.phase != [], momentum: event.momentumPhase != [],
                                     count: runtime.snapshot.bubbles.count, capacity: capacity, now: event.timestamp)
        if step != 0 {
            _ = cycleBubbles(by: step)
        }
    }
    @discardableResult func cycleBubbles(by step: Int) -> Bool {
        guard canCycle, step != 0 else { return false }
        orbitUntil = reducedMotion ? 0 : ProcessInfo.processInfo.systemUptime + runtime.resolvedEffects.orbitDuration
        offset += step; layoutVisibleBubbles(animated: true)
        ensureClock()
        return true
    }
    // Inspect submitted animations in the explicit orbit regression fixture.
    func orbitPathFindings(step: Int) -> [String] {
        guard !reducedMotion else { return ["NOT RUN: Reduce Motion disables animated paths"] }
        var required = Set(buttons.filter { !$0.isHidden }.map(ObjectIdentifier.init))
        guard cycleBubbles(by: step) else { return ["orbit was not folded"] }
        required.formUnion(buttons.filter { !$0.isHidden }.map(ObjectIdentifier.init))
        let center = NSPoint(x: pet.frame.midX, y: pet.frame.midY)
        var findings: [String] = []
        var inspected = 0
        for button in buttons {
            let samples: OrbitPathInspection.Samples
            do {
                guard let actual = try OrbitPathInspection.read(button.graphicLayer, required: required.contains(ObjectIdentifier(button))) else {
                    FileHandle.standardError.write(Data("Char orbit path check: deliberately-hidden no animation\n".utf8))
                    continue
                }
                samples = actual; inspected += 1
            } catch { findings.append("\(String(describing: button.renderedWorkEnd)): \(error)"); continue }
            let values = samples.positions, scales = samples.scales
            let first = values[0].pointValue, last = values[values.count-1].pointValue
            let fromScale = scales.first?.doubleValue ?? 0
            let toScale = scales.last?.doubleValue ?? 0
            var delta = atan2(last.y-center.y, last.x-center.x)-atan2(first.y-center.y, first.x-center.x)
            while delta > .pi { delta -= 2 * .pi }; while delta < -.pi { delta += 2 * .pi }
            let opposite = (1..<values.count).contains { index in
                let previous = values[index-1].pointValue, point = values[index].pointValue
                var travel = atan2(point.y-center.y, point.x-center.x)-atan2(previous.y-center.y, previous.x-center.x)
                while travel > .pi { travel -= 2 * .pi }; while travel < -.pi { travel += 2 * .pi }
                // Only movement while large matters: growth at a stationary entry
                // is valid, and compressed/transparent fold transport is valid.
                let size = max(scales[index-1].doubleValue, scales[index].doubleValue)
                return travel * Double(step) > 0.002 && size > 18.0/44.0 + 0.05
            }
            let row = "placement=\(placement) step=\(step) end=\(String(describing: button.renderedWorkEnd)) fromScale=\(fromScale) toScale=\(toScale) angle=\(delta) opposite=\(opposite)"
            FileHandle.standardError.write(Data("Char orbit path check: \(row)\n".utf8))
            if opposite { findings.append(row) }
        }
        if required.isEmpty || inspected < required.count { findings.append("incomplete animated coverage: inspected=\(inspected) required=\(required.count)") }
        return findings
    }
    @objc fileprivate func nextBubbles() -> Bool { cycleBubbles(by: 1) }
    @objc fileprivate func previousBubbles() -> Bool { cycleBubbles(by: -1) }
    private var burstLayers: [CALayer] = []
    var activeBurstFragmentCount: Int { burstLayers.reduce(0) { $0 + ($1.sublayers?.count ?? 0) } }
    func dismissFeedback(for workEnd: WorkEnd) {
        guard let button = buttons.first(where: { $0.renderedWorkEnd == workEnd }),
              !button.isHidden, let host = sceneLayer,
              let burst = button.dismissalFragments(reducedMotion: reducedMotion) else { return }
        let center = CGPoint(x: button.presentationFrame.midX, y: button.presentationFrame.midY)
        emitParticleBurst("bubbleShatter", at: center)
        // At most two overlapping bursts; neither rendering nor cleanup uses a timer.
        if burstLayers.count == 2 { burstLayers.removeFirst().removeFromSuperlayer() }
        burstLayers.append(burst)
        host.addSublayer(burst)
        DispatchQueue.main.asyncAfter(deadline: .now() + (reducedMotion ? 0.16 : runtime.resolvedEffects.shatterDuration + 0.02)) { [weak self, weak burst] in
            guard let burst else { return }
            burst.removeFromSuperlayer()
            self?.burstLayers.removeAll { $0 === burst }
        }
    }
    func emitParticleBurst(_ trigger: String, at point: CGPoint? = nil) {
        guard let host = sceneLayer, let spec = runtime.resolvedEffects.particles[trigger] else { return }
        let origin = point ?? CGPoint(x: pet.frame.midX, y: pet.frame.midY)
        particles.emitBurst(spec, position: origin, in: host, runtime: runtime, reducedMotion: reducedMotion)
    }
    func emitAttentionParticleBurst(_ trigger: String, workEnd: WorkEnd) {
        if let button = buttons.first(where: { $0.renderedWorkEnd == workEnd && !$0.isHidden }) {
            emitParticleBurst(trigger, at: CGPoint(x: button.presentationFrame.midX, y: button.presentationFrame.midY))
        } else {
            emitParticleBurst(trigger, at: CGPoint(x: pet.frame.midX, y: pet.frame.midY))
        }
    }
    func syncAmbientParticles() {
        guard let host = sceneLayer else { return }
        let isWindowVisible = runtime.demo || window?.occlusionState.contains(.visible) == true
        let fx = runtime.resolvedEffects
        particles.syncAmbient(
            key: "petHover",
            spec: fx.particles["petHover"],
            active: isWindowVisible && pet.appearanceHovered,
            position: CGPoint(x: pet.frame.midX, y: pet.frame.midY),
            span: CGSize(width: max(16, pet.frame.width * 0.6), height: max(16, pet.frame.height * 0.6)),
            in: host,
            runtime: runtime,
            reducedMotion: reducedMotion
        )
        let hoveredBubble = buttons.first { !$0.isHidden && $0.appearanceHovered }
        particles.syncAmbient(
            key: "bubbleHover",
            spec: fx.particles["bubbleHover"],
            active: isWindowVisible && hoveredBubble != nil,
            position: hoveredBubble.map { CGPoint(x: $0.presentationFrame.midX, y: $0.presentationFrame.midY) } ?? .zero,
            span: CGSize(width: 26, height: 26),
            in: host,
            runtime: runtime,
            reducedMotion: reducedMotion
        )
        let edgeActive = isWindowVisible && placement != .desktop && !presentation.isMoving
        let edgeSpan: CGSize = (placement == .left || placement == .right)
            ? CGSize(width: 6, height: max(24, runtime.petSize * 0.9))
            : CGSize(width: max(24, runtime.petSize * 0.9), height: 6)
        particles.syncAmbient(
            key: "edgeAmbient",
            spec: fx.particles["edgeAmbient"],
            active: edgeActive,
            position: CGPoint(x: pet.frame.midX, y: pet.frame.midY),
            span: edgeSpan,
            in: host,
            runtime: runtime,
            reducedMotion: reducedMotion
        )
    }
    func spaceFeedback() {
        trace("workspace")
        presentation.spaceChanged(at: ProcessInfo.processInfo.systemUptime)
        presentation.visibilityChanged(window?.occlusionState.contains(.visible) == true, at: ProcessInfo.processInfo.systemUptime)
        runtime.appearanceEvent("spaceChanged")
        updatePresentation(); ensureClock()
    }
    func selectFocusedDisplay(_ proposed: String?, current: String, intent: DisplaySwitchIntent = .passive) -> String? {
        if proposed != lastFocusedDisplay {
            lastFocusedDisplay = proposed; trace("focus-display proposed=\(proposed ?? "unknown") current=\(current)")
        }
        let selected = presentation.focusedDisplay(proposed, current: current, at: ProcessInfo.processInfo.systemUptime, intent: intent)
        if let selected { trace("display-commit target=\(selected)") }
        return selected
    }
    func remainingDisplaySettleDelay(proposed: String?, current: String, intent: DisplaySwitchIntent = .passive) -> Double? {
        presentation.remainingDisplaySettleDelay(proposed: proposed, current: current, at: ProcessInfo.processInfo.systemUptime, intent: intent)
    }
    func isFadingSourceBadge() -> Bool { pet.isFadingSourceBadge }
    func presentedSourceBadgeOpacity() -> CGFloat { pet.presentedSourceBadgeOpacity }
    func beginBadgeFadeOut(duration: TimeInterval, completion: @escaping @MainActor () -> Void) {
        pet.beginSourceBadgeFade(duration: duration, completion: completion)
    }
    func cancelBadgeFadeOut() {
        pet.cancelSourceBadgeFade()
    }
    func returnFeedback() {
        emitParticleBurst("returnHome")
        appearanceFeedback("return")
    }
    func appearanceFeedback(_ clip: String) {
        let duration = runtime.resolvedAppearance.pet.loopingClips.contains(clip) ? nil : runtime.customPetClipDuration(clip: clip) ?? 0.65
        presentation.feedback(clip, duration: duration, at: ProcessInfo.processInfo.systemUptime)
        updatePresentation(); ensureClock()
    }
    func pressFeedback() { appearanceFeedback("press") }
    func beginDrag() {
        trace("drag-start")
        presentation.beginDrag(at: ProcessInfo.processInfo.systemUptime)
        runtime.appearanceEventRevision += 1; updatePresentation()
    }
    func transition(to frame: NSRect, placement: PetPlacement, animated: Bool, dragCommit: Bool = false, crossDisplay: Bool = false) {
        let rawDeparture = runtime.customPetClipDuration(clip: self.placement == .desktop ? "depart" : "edgeHide", placement: self.placement)
        let rawArrival = runtime.customPetClipDuration(clip: placement == .desktop ? "arrive" : "edgePeek", placement: placement)
        // Cross-display moves leave the screen the user already looked away from
        // briskly while keeping a lively elastic arrival on the active display.
        let playback: CompanionPlayback = crossDisplay
            ? CompanionPlayback(departure: min(rawDeparture ?? 0.08, 0.08), arrival: min(rawArrival ?? 0.22, 0.24))
            : CompanionPlayback(departure: rawDeparture, arrival: rawArrival)
        runtime.appearanceEventRevision += 1
        if dragCommit {
            trace("drag-commit")
            presentation.commitDrag(from: window?.frame ?? frame, to: frame, placement: placement, playback: playback, at: ProcessInfo.processInfo.systemUptime)
        } else {
            presentation.move(to: frame, placement: placement, animated: animated, playback: playback, at: ProcessInfo.processInfo.systemUptime)
        }
        updatePresentation(); ensureClock()
    }
    private func updatePresentation(applyTransform: Bool = true) {
        PerformanceWork.count("presentation_samples")
        let pose = presentation.sample(at: ProcessInfo.processInfo.systemUptime, reduced: reducedMotion)
        if !pet.isDragging, pose.frame != .zero, window?.frame != pose.frame {
            window?.setFrame(pose.frame, display: true)
            cachedExpandedWindowFrame = pose.frame.insetBy(dx: -36, dy: -36)
        }
        if placement != pose.placement { placement = pose.placement; lastLayout = nil; layoutVisibleBubbles() }
        visualOpacity = CGFloat(pose.opacity); pet.motionScale = CGFloat(pose.scale); pet.spaceTuck = 0
        pet.edgeRetraction = CGFloat(pose.retraction); pet.clip = pose.clip; pet.clipElapsed = pose.clip == "idle" ? pet.elapsed : pose.clipElapsed
        pet.feedbackElapsed = pose.feedbackElapsed
        if let clip = pose.feedbackClip { pet.feedbackClip = clip }
        if applyTransform { applySharedTransform() }
        updateDesktopClip()
    }
    private func stopActiveClock() {
        clock?.invalidate(); clock = nil
        if #available(macOS 14.0, *) {
            (activeDisplayLinkStorage as? CADisplayLink)?.invalidate()
            activeDisplayLinkStorage = nil
        }
        lastAnimationTime = nil
    }
    private func stopIdleClock() {
        idleFrameTimer?.invalidate(); idleFrameTimer = nil; idleFrameInterval = 0
        if #available(macOS 14.0, *) {
            (idleDisplayLinkStorage as? CADisplayLink)?.invalidate()
            idleDisplayLinkStorage = nil
            idleDisplayLinkFPS = 0
        }
    }
    @objc private func handleActiveDisplayLink(_ link: AnyObject) {
        animate()
    }
    @objc private func handleIdleDisplayLink(_ link: AnyObject) {
        guard !isClockRunning, window?.occlusionState.contains(.visible) == true, !reducedMotion else { return }
        let now = ProcessInfo.processInfo.systemUptime
        pet.elapsed = now - epoch
        if pet.clip == "idle" { pet.clipElapsed = pet.elapsed }
        pet.refreshPetArtwork()
    }
    private func ensureClock() {
        trimTimer?.invalidate(); trimTimer = nil
        stopIdleClock()
        guard !isClockRunning else { return }
        if #available(macOS 14.0, *) {
            let link = displayLink(target: self, selector: #selector(handleActiveDisplayLink(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            link.add(to: .main, forMode: .eventTracking)
            activeDisplayLinkStorage = link
        } else {
            clock = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.animate() }
            }
            if let clock { RunLoop.main.add(clock, forMode: .common); RunLoop.main.add(clock, forMode: .eventTracking) }
        }
    }
    private func reconcileLowRateIdleClock() {
        guard !isClockRunning, window?.occlusionState.contains(.visible) == true, !reducedMotion else {
            stopIdleClock()
            return
        }
        let desiredFPS: Double? = {
            if let idleClip = runtime.appearancePose(for: placement)?.clips["idle"], idleClip.totalFrameCount > 1 {
                return min(60, max(1, idleClip.fps))
            }
            return nil
        }()
        guard let desiredFPS else {
            stopIdleClock()
            return
        }
        if #available(macOS 14.0, *) {
            if idleDisplayLinkStorage != nil && abs(idleDisplayLinkFPS - desiredFPS) < 0.5 { return }
            stopIdleClock()
            let fps = Float(desiredFPS)
            let link = displayLink(target: self, selector: #selector(handleIdleDisplayLink(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
            link.add(to: .main, forMode: .common)
            idleDisplayLinkStorage = link
            idleDisplayLinkFPS = desiredFPS
            return
        }
        let desiredInterval = 1.0 / desiredFPS
        guard idleFrameTimer == nil || abs(idleFrameInterval - desiredInterval) > 0.002 else { return }
        stopIdleClock()
        idleFrameInterval = desiredInterval
        let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isClockRunning, self.window?.occlusionState.contains(.visible) == true, !self.reducedMotion else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.pet.elapsed = now - self.epoch
                if self.pet.clip == "idle" { self.pet.clipElapsed = self.pet.elapsed }
                self.pet.refreshPetArtwork()
            }
        }
        timer.tolerance = min(0.005, desiredInterval * 0.15)
        RunLoop.main.add(timer, forMode: .common)
        idleFrameTimer = timer
    }
    private func reconcileGrowthClock() {
        guard !growthDates.isEmpty, Date() <= growthUntil else {
            growthTimer?.invalidate(); growthTimer = nil
            return
        }
        guard growthTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateBubbleGrowth()
                if self.growthDates.isEmpty || (!self.growthNeedsFinalSample && Date() > self.growthUntil) {
                    self.growthTimer?.invalidate(); self.growthTimer = nil
                }
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        growthTimer = timer
    }
    private func animate() {
        guard window?.isVisible == true else { lastAnimationTime = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        performanceFrame?(now)
        PerformanceWork.count("input_ticks")
        let dt = max(0, now - (lastAnimationTime ?? (now - 1 / 60)))
        lastAnimationTime = now
        let hoverResponse = CGFloat(CompanionPresentation.smoothingResponse(perFrame: 0.18, elapsed: dt))
        let gazeResponse = CGFloat(CompanionPresentation.smoothingResponse(perFrame: 0.12, elapsed: dt))
        let reduce = reducedMotion
        pet.elapsed = reduce ? 0 : now - epoch
        if presentation.needsSampling || lastReduced != reduce { updatePresentation(applyTransform: false) }
        else if pet.clip == "idle" { pet.clipElapsed = pet.elapsed }
        updateDesktopClip()
        updateBubbleGrowth()
        var pointerNearPanel = performancePointer != nil || performanceFrame != nil
        var anyHoverAnimating = false
        // AppKit hitTest alone does not forward events through a transparent NSWindow.
        if let window {
            let local = performancePointer?(now) ?? convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            if bounds.insetBy(dx: -36, dy: -36).contains(local) { pointerNearPanel = true }
            // Presentation layers (breathing, growth, feedback, orbit) can move
            // beneath a stationary pointer. Keep the lightweight input path live.
            let desired = hitTest(local) == nil
            if window.ignoresMouseEvents != desired {
                window.ignoresMouseEvents = desired
            }
            if !desired { pointerNearPanel = true }
            var nearest: GraphicButton?
            var distance: CGFloat = 90
            for button in buttons where !button.isHidden {
                let d = hypot(local.x - button.presentationFrame.midX, local.y - button.presentationFrame.midY)
                if d < distance { nearest = button; distance = d }
                let target: CGFloat = button.containsSurfacePoint(local) ? 1 : 0
                if button.appearanceHovered != (target > 0.5) {
                    button.appearanceHovered = target > 0.5
                    if case let .bubble(end) = button.kind { runtime.appearanceEvent(target > 0.5 ? "hoverEnter":"hoverLeave",workEnd: end.rawValue,state: "bubble") }
                }
                let oldHover = button.hover
                button.hover += (target - button.hover) * hoverResponse
                if abs(button.hover - oldHover) > 0.002 { button.updateHoverRim() }
                if button.hover > 0.002 || button.appearanceHovered { anyHoverAnimating = true }
            }
            let petHovered = pet.containsSurfacePoint(local)
            if pet.appearanceHovered != petHovered {
                pet.appearanceHovered = petHovered
                runtime.appearanceEvent(petHovered ? "hoverEnter":"hoverLeave",state: "pet")
            }
            let petTarget: CGFloat = petHovered ? 1 : 0
            let oldPetHover = pet.hover
            pet.hover += (petTarget - pet.hover) * hoverResponse
            if abs(pet.hover - oldPetHover) > 0.002 {
                pet.updatePetHover(reducedMotion: reduce)
            }
            if pet.hover > 0.002 || pet.appearanceHovered { anyHoverAnimating = true }
            let target = (nearest == nil && (runtime.appearancePose?.tracking == nil || !pointerNearPanel)) ? NSPoint.zero : NSPoint(x: (local.x - pet.frame.midX) / 80, y: (local.y - pet.frame.midY) / 80)
            let x = max(-1, min(1, target.x)), y = max(-1, min(1, target.y))
            pet.gaze.x += (x - pet.gaze.x) * gazeResponse
            pet.gaze.y += (y - pet.gaze.y) * gazeResponse
            pet.gazeIsMoving = abs(x - pet.gaze.x) > 0.002 || abs(y - pet.gaze.y) > 0.002
            if !pet.gazeIsMoving && x == 0 && y == 0 {
                pet.gaze = .zero
            }
        }
        pet.refreshPetArtwork()
        let hostIdle = runtime.resolvedEffects.hostIdleMotion
        if lastReduced != reduce || lastHostIdleMotion != hostIdle { configureIdle() }
        syncAmbientParticles()
        applySharedTransform()
        lastReduced = reduce
        lastHostIdleMotion = hostIdle
        if !runtime.demo && !pointerNearPanel && !presentation.needsSampling && now >= orbitUntil && !pet.gazeIsMoving && !anyHoverAnimating && !pet.isDragging {
            for button in buttons where button.hover != 0 {
                button.hover = 0
                button.updateHoverRim()
            }
            if pet.hover != 0 {
                pet.hover = 0
                pet.updatePetHover(reducedMotion: reduce)
            }
            if let window, !window.ignoresMouseEvents {
                window.ignoresMouseEvents = true
            }
            stopActiveClock()
            reconcileLowRateIdleClock()
            scheduleTransientTrim(occluded: window?.occlusionState.contains(.visible) != true)
        }
    }
    private func configureIdle() {
        let hostIdle = runtime.resolvedEffects.hostIdleMotion
        for button in [pet] + buttons { button.configureIdle(reduced: reducedMotion, hostIdleMotion: hostIdle) }
        if reducedMotion || !hostIdle { sceneLayer?.removeAnimation(forKey: "scene-idle"); return }
        guard sceneLayer?.animation(forKey: "scene-idle") == nil else { return }
        let bob = CAKeyframeAnimation(keyPath: "transform.translation.y")
        bob.values = [0, 2, 0, -1, 0]; bob.isAdditive = true
        let breathe = CAKeyframeAnimation(keyPath: "transform.scale")
        breathe.values = [0, 0.006, 0, -0.004, 0]; breathe.isAdditive = true
        for animation in [bob,breathe] { animation.duration = 4.8; animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4) }
        let group = CAAnimationGroup(); group.animations = [bob,breathe]; group.duration = 4.8
        group.repeatCount = .infinity; group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sceneLayer?.add(group, forKey: "scene-idle")
    }
    /// One scene pose links the pet, primary bubbles and overflow miniatures.
    /// Layer opacity leaves the native window's occlusion state unchanged.
    private func applySharedTransform() {
        let feedback = reducedMotion ? 0 : pet.feedbackElapsed.map { exp(-8 * $0) * sin(22 * $0) } ?? 0
        let baseScale = pet.motionScale * (1 - pet.spaceTuck * 0.45)
        let sx = baseScale * CGFloat(1 + feedback * 0.06)
        let sy = baseScale * CGFloat(1 - feedback * 0.08)
        // AppKit backing layers commonly use (0,0), unlike ordinary CALayer defaults.
        let layerAnchor = sceneLayer?.anchorPoint ?? .zero
        let pivot = NSPoint(x: pet.frame.midX - bounds.width * layerAnchor.x,
                            y: pet.frame.midY - bounds.height * layerAnchor.y)
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch placement {
        case .left: dx = -pet.edgeRetraction
        case .right: dx = pet.edgeRetraction
        case .top: dy += pet.edgeRetraction
        case .bottom: dy -= pet.edgeRetraction
        case .desktop: break
        }
        let transform = CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                          tx: pivot.x * (1 - sx) + dx,
                                          ty: pivot.y * (1 - sy) + dy + CGFloat(max(0, feedback) * 3.5))
        guard let sceneLayer,
              sceneLayer.affineTransform() != transform || sceneLayer.opacity != Float(visualOpacity) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sceneLayer.setAffineTransform(transform)
        sceneLayer.opacity = Float(visualOpacity)
        CATransaction.commit()
    }
    private func updateDesktopClip() {
        guard let window, let screen = window.screen else { return }
        let area = screen.visibleFrame
        let next = DesktopGeometry(area: area, window: window.frame, bounds: bounds, pet: pet.frame,
            placement: placement, generation: runtime.appearanceGeneration, styleRevision: runtime.appearanceStyleRevision, opacity: visualOpacity)
        guard desktopGeometry != next else { return }
        desktopGeometry = next
        cachedExpandedWindowFrame = window.frame.insetBy(dx: -36, dy: -36)
        PerformanceWork.count("geometry_checks")
        let rect = NSRect(x: area.minX-window.frame.minX, y: area.minY-window.frame.minY, width: area.width, height: area.height).intersection(bounds)
        if rect != desktopClip { desktopClip = rect; desktopMask.path = CGPath(rect: rect, transform: nil) }
        var center = CGPoint(x:pet.frame.midX,y:pet.frame.midY)
        switch placement {
        case .left: center.x = area.minX-window.frame.minX
        case .right: center.x = area.maxX-window.frame.minX
        case .top: center.y = area.maxY-window.frame.minY
        case .bottom: center.y = area.minY-window.frame.minY
        case .desktop: break
        }
        edgeBoundary.update(style:placement == .desktop ? nil : runtime.resolvedEffects.edgeBoundary,
                            petSize:runtime.petSize,center:center,vertical:placement == .left || placement == .right,
                            opacity:Float(visualOpacity))
        syncAmbientParticles()
    }
    private func updateBubbleGrowth(force: Bool = false) {
        let now = Date()
        guard force || now <= growthUntil || growthNeedsFinalSample else { return }
        growthNeedsFinalSample = now < growthUntil
        PerformanceWork.count("growth_checks")
        let agingStyle = runtime.resolvedBubbles.aging
        for button in buttons {
            guard case let .bubble(end) = button.kind else { continue }
            let scale = button.miniature ? 1 : growthDates[end].map { AttentionFeedback.scale(age: now.timeIntervalSince($0), style: agingStyle) } ?? 1
            _ = button.setAgeScale(scale)
        }
    }
    private func updateOverflowArtwork() {
        guard !overflow.isHidden else { return }
        let count = max(0, runtime.snapshot.bubbles.count - (capacity - 1))
        let revision = runtime.appearanceStyleRevision
        if overflowCount == count, overflowStyleRevision == revision, overflowArtwork != nil { return }
        overflowCount = count
        overflowStyleRevision = revision
        let bubbles = runtime.resolvedBubbles
        overflowArtwork = BubbleDrawing.raster(size: overflow.frame.size) {
            let rect = NSRect(origin: .zero, size: overflow.frame.size)
            if let custom = runtime.appearanceAsset(bubbles.overflowShell ?? bubbles.shell, maxPixels: 88) {
                custom.draw(in: rect)
            } else {
                BubbleDrawing.shell(in: rect, tint: .systemBlue)
            }
            let font = bubbles.fontName.flatMap { NSFont(name: $0, size: 9) } ?? NSFont.systemFont(ofSize: 9, weight: .bold)
            let style = NSMutableParagraphStyle(); style.alignment = .center
            "+\(count)".draw(in: NSRect(x: rect.midX - 11, y: rect.midY - 3, width: 22, height: 12),
                            withAttributes: [.font: font,
                                             .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
        }
        overflow.contents = overflowArtwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

@MainActor final class GraphicButton: NSView {
    // All vector and manifest-anchor geometry uses AppKit's bottom-left coordinates.
    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }
    enum Kind { case pet, bubble(WorkEnd) }
    let kind: Kind
    var isEnabled = true
    let graphicLayer = CALayer()
    private let textureLayer = CALayer()
    private let petContentLayer = CALayer()
    private let petLayers = PetLayers()
    private static let legacyPetRenderer = ProcessInfo.processInfo.environment["CHAR_LEGACY_PET_RENDERER"] == "1"
    private let sourceMarkers = [CALayer(), CALayer(), CALayer()]
    private let navigationMarker = CALayer()
    private struct MarkerKey: Equatable {
        let configuration: PetArtworkConfiguration
        let bundle: String?
        let value: String?
    }
    private var sourceMarkerKey: MarkerKey?
    private var navigationMarkerKey: MarkerKey?
    private let petFrames = PetArtworkCache<PetArtworkKey>()
    private var petFrame: PetArtworkFrame?
    private var petConfiguration: PetArtworkConfiguration?
    var petArtworkCacheBytes: Int { petFrames.bytes }
    var petLayerTextureBytes: Int { petLayers.layer.isHidden ? 0 : petLayers.currentTextureBytes }
    func releasePetArtworkCache() { petFrames.removeAll() }
    let statusLayer = CALayer()
    private let ageLayer = CALayer()
    private var ageScale: CGFloat = 1
    private let hoverLayer = CALayer()
    private let hoverPulseLayer = CALayer()
    private let hoverHalo = CALayer()
    private let hoverInnerLight = CAShapeLayer()
    private let hoverOuterLight = CAShapeLayer()
    private var externalArtwork = false
    private var petArtworkKey: PetArtworkKey?
    private var missingPetFrame: (configuration: PetArtworkConfiguration, path: String, retryAt: TimeInterval)?
    private var presentationGeneration = 0
    var renderedWorkEnd: WorkEnd? { if case let .bubble(end) = kind { return end }; return nil }
    var hasOwnedImage: Bool { textureLayer.contents != nil || petContentLayer.contents != nil || !petLayers.layer.isHidden && petLayers.layer.superlayer != nil }
    private(set) var ownedShellImage: CGImage?
    private var renderedImage: CGImage?
    var artworkCGImage: CGImage? {
        guard case .pet = kind, !Self.legacyPetRenderer, textureLayer.bounds.width > 0 else { return petFrame?.expanded() ?? renderedImage }
        return BubbleDrawing.raster(size: textureLayer.bounds.size) {
            if let context = NSGraphicsContext.current?.cgContext { textureLayer.render(in: context) }
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    var artworkPixelData: Data? { artworkCGImage?.dataProvider?.data as Data? }
    /// Independent old raster adapter for bounded development comparisons.
    func referencePetArtwork() -> CGImage? {
        guard case .pet = kind, bounds.width > 0 else { return nil }
        let clip = feedbackElapsed == nil ? self.clip : feedbackClip
        let image = runtime.customPetImage(clip: clip, elapsed: feedbackElapsed ?? clipElapsed, placement: placement)
        return BubbleDrawing.raster(size: NSSize(width: bounds.width * 3, height: bounds.height + bounds.width * 2)) {
            let offset = NSAffineTransform(); offset.translateX(by: bounds.width, yBy: bounds.width); offset.concat()
            drawPet(custom: image)
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    var presentationFrame: NSRect {
        let graphic = graphicLayer.presentation() ?? graphicLayer
        guard renderedWorkEnd != nil else { return graphic.frame }
        let age = ageLayer.presentation() ?? ageLayer
        return age.convert(age.bounds, to: graphic.superlayer)
    }
    unowned let runtime: CompanionRuntime
    private struct ArtworkKey: Equatable {
        let workEnd: WorkEnd
        let visualStyle: BubbleVisualStyle
        let cli: Bool
        let icon: ObjectIdentifier?
        let miniature: Bool
        let size: NSSize
    }
    private var artworkKey: ArtworkKey?
    private var artwork: NSImage?
    private var sourceIconBundle: String?
    private var sourceIcon: NSImage?
    private var symbolImages: [String: NSImage] = [:]
    private struct StatusKey: Equatable {
        let group: AttentionPresentationGroup?
        let pending: Bool
        let count: Int
        let past: Bool
        init(_ bubble: AttentionBubble) {
            group = bubble.head.map { AttentionPresentationGroup.forReason($0.reason) }
            pending = bubble.head == nil && bubble.runningCount == 0 && bubble.pendingCount > 0
            count = bubble.head != nil ? bubble.count : pending ? bubble.pendingCount : bubble.runningCount
            past = bubble.head?.isPast == true
        }
    }
    private var bubbleStyleRevision = ""
    private var statusKey: StatusKey?
    private var statusArtwork: NSImage?
    private func isCLI(_ end: WorkEnd) -> Bool {
        runtime.pluginEntries.first(where: { $0.enabled && $0.plugin.workEnd == end })?.plugin.clientInterface == .cli
            || [.claudeCode, .codexCLI, .kimiCLI, .pi].contains(end)
    }
    func refreshArtwork() {
        guard case let .bubble(end) = kind else { return }
        let bubble = runtime.snapshot.bubbles.first { $0.workEnd == end }
        let visualStyle = runtime.bubbleVisualStyle(for: end)
        let next = ArtworkKey(workEnd: end, visualStyle: visualStyle, cli: isCLI(end),
                              icon: runtime.agentIcon(for: end).map(ObjectIdentifier.init), miniature: miniature, size: bounds.size)
        let styleRevision = runtime.appearanceStyleRevision + "/" + visualStyle.rawValue
        let shellChanged = next != artworkKey || bubbleStyleRevision != styleRevision
        bubbleStyleRevision = styleRevision
        if shellChanged {
            artworkKey = next
            let base = BubbleDrawing.raster(size: NSSize(width: 44, height: 44)) { drawBubbleContent(end) }
            artwork = visualStyle == .pixel ? PixelBubbleArtwork.pixelate(base) : base
            ownedShellImage = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            textureLayer.contents = ownedShellImage
            let filter: CALayerContentsFilter = visualStyle == .pixel ? .nearest : .linear
            textureLayer.minificationFilter = filter
            textureLayer.magnificationFilter = filter
        }
        let nextStatus = miniature ? nil : bubble.map(StatusKey.init)
        if shellChanged || nextStatus != statusKey {
            let animate = !shellChanged && statusKey != nil && nextStatus != nil && !isHidden
            statusKey = nextStatus
            statusArtwork = nextStatus.map { value in
                BubbleDrawing.raster(size: NSSize(width: 44, height: 44)) { drawStatus(value) }
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            statusLayer.contents = statusArtwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            statusLayer.removeAllAnimations()
            if animate {
                let fade = CATransition(); fade.type = .fade
                fade.duration = reducedMotion ? 0.12 : 0.28
                fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0, 0.25, 1)
                statusLayer.add(fade, forKey: "transition")
                if !reducedMotion {
                    let x = CAKeyframeAnimation(keyPath: "transform.scale.x")
                    let y = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    x.values = [1, 1.065, 0.99, 1]; y.values = [1, 0.94, 1.01, 1]
                    for motion in [x, y] {
                        motion.duration = 0.32
                        motion.keyTimes = [0, 0.38, 0.72, 1]
                        motion.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
                    }
                    let settle = CAAnimationGroup(); settle.animations = [x, y]; settle.duration = 0.32
                    statusLayer.add(settle, forKey: "status-settle")
                }
            }
            CATransaction.commit()
            // Build the composite lazily when click-to-shatter actually fires.
            renderedImage = nil
        }
        let detail = bubble?.head.map { ", \(runtime.localizedTitle($0.reason))\($0.isPast ? runtime.localized("，已恢复", ", past") : "")" } ?? ""
        let pendingCount = bubble?.pendingCount ?? 0
        let pending = pendingCount > 0 ? ", \(pendingCount) \(runtime.localized("等待确认", "confirming stop"))" : ""
        setAccessibilityLabel("\(runtime.pluginEntries.first { $0.enabled && $0.plugin.workEnd == end }?.plugin.name ?? end.title): \(bubble?.count ?? 0) \(runtime.localized("待查看", "unviewed")), \(bubble?.runningCount ?? 0) \(runtime.localized("运行中", "running"))\(pending)\(detail)")
    }
    /// Reuse the owned image and presentation geometry, including an interrupted
    /// orbit and hover deformation. Texture coordinates avoid rendering new images.
    func dismissalFragments(reducedMotion: Bool) -> CALayer? {
        if renderedImage == nil, artwork != nil || statusArtwork != nil {
            let composite = BubbleDrawing.raster(size: NSSize(width: 44, height: 44)) {
                let rect = NSRect(x: 0, y: 0, width: 44, height: 44)
                artwork?.draw(in: rect); statusArtwork?.draw(in: rect)
            }
            renderedImage = composite.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        guard let image = renderedImage else { return nil }
        let presented = graphicLayer.presentation() ?? graphicLayer
        let texture = textureLayer.presentation() ?? textureLayer
        let burst = CALayer()
        burst.bounds = presented.bounds; burst.position = presented.position
        burst.anchorPoint = presented.anchorPoint; burst.transform = presented.transform
        burst.opacity = presented.opacity
        let fx = runtime.resolvedEffects
        let divisions = reducedMotion ? 1 : fx.shatterDivisions
        for row in 0..<divisions {
            for column in 0..<divisions {
                let width = texture.bounds.width / CGFloat(divisions)
                let height = texture.bounds.height / CGFloat(divisions)
                let rect = CGRect(x: texture.bounds.minX + CGFloat(column) * width,
                                  y: texture.bounds.minY + CGFloat(row) * height, width: width, height: height)
                let center = texture.convert(CGPoint(x: rect.midX, y: rect.midY), to: presented)
                let left = texture.convert(CGPoint(x: rect.minX, y: rect.midY), to: presented)
                let top = texture.convert(CGPoint(x: rect.midX, y: rect.maxY), to: presented)
                let fragment = CALayer()
                fragment.bounds = CGRect(x: 0, y: 0, width: hypot(center.x-left.x, center.y-left.y)*2,
                                         height: hypot(top.x-center.x, top.y-center.y)*2)
                fragment.position = center; fragment.contents = image
                fragment.contentsRect = CGRect(x: CGFloat(column)/CGFloat(divisions), y: CGFloat(row)/CGFloat(divisions),
                                               width: 1/CGFloat(divisions), height: 1/CGFloat(divisions))
                fragment.contentsScale = texture.contentsScale
                fragment.opacity = 0
                burst.addSublayer(fragment)
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [1, 0.9, 0]; fade.keyTimes = [0, 0.28, 1]
                var animations: [CAAnimation] = [fade]
                if !reducedMotion {
                    let x = CGFloat(column)-CGFloat(divisions-1)/2, y = CGFloat(row)-CGFloat(divisions-1)/2
                    let travel = CABasicAnimation(keyPath: "position")
                    travel.fromValue = NSValue(point: center)
                    travel.toValue = NSValue(point: CGPoint(x: center.x + x*CGFloat(fx.shatterTravel), y: center.y + y*CGFloat(fx.shatterTravel) - 8))
                    travel.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                    let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                    rotation.fromValue = 0; rotation.toValue = Double(column-row)*0.38
                    let scale = CABasicAnimation(keyPath: "transform.scale")
                    scale.fromValue = 1; scale.toValue = 0.38
                    animations += [travel, rotation, scale]
                }
                let group = CAAnimationGroup(); group.animations = animations
                group.duration = reducedMotion ? 0.14 : fx.shatterDuration
                group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fragment.add(group, forKey: "dismissal")
            }
        }
        return burst
    }
    var reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private static let defaultBody = BubbleDrawing.raster(size: NSSize(width: 76, height: 76)) {
        PetIconArtwork.drawDefaultBody()
    }
    var responding = false
    var gaze = NSPoint.zero
    var gazeIsMoving = true
    var appearanceHovered = false
    var hover: CGFloat = 0
    private let hoverRim = CAShapeLayer()
    private var rimBounds = NSRect.zero
    private var hoverStyleRevision = ""
    func updateHoverRim() {
        guard case let .bubble(end) = kind else { return }
        let visualStyle = runtime.bubbleVisualStyle(for: end)
        let fx = runtime.resolvedEffects
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let revision = runtime.appearanceStyleRevision + "/" + visualStyle.rawValue
        let styleChanged = revision != hoverStyleRevision
        if styleChanged { hoverPulseLayer.removeAnimation(forKey: "hover-pulse"); hoverStyleRevision = revision }
        if styleChanged || rimBounds != textureLayer.bounds {
            rimBounds = textureLayer.bounds
            hoverHalo.frame = rimBounds
            for (rim, inset) in [(hoverRim, CGFloat(2)), (hoverInnerLight, CGFloat(3.5)), (hoverOuterLight, CGFloat(0.5))] {
                rim.frame = rimBounds
                rim.path = CGPath(ellipseIn: rimBounds.insetBy(dx: inset, dy: inset), transform: nil)
                rim.lineCap = .round; rim.lineJoin = .round
                rim.shadowPath = rim.path?.copy(strokingWithWidth: rim.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
            }
        }
        hoverRim.strokeColor = runtime.appearanceColor(fx.hoverColor,fallback: NSColor(calibratedWhite: 0.46,alpha: 0.88)).cgColor
        let glow = fx.hoverGlow
        for light in [hoverInnerLight,hoverOuterLight] { light.strokeColor = NSColor.white.withAlphaComponent(glow).cgColor; light.shadowOpacity = Float(glow) }
        hoverHalo.opacity = Float(hover)
        hoverLayer.setAffineTransform(CGAffineTransform(translationX: 0, y: hover * 3).scaledBy(x: 1 + hover * CGFloat(fx.hoverAmplitude), y: 1 + hover * CGFloat(fx.hoverAmplitude)))
        if hover > 0.10 && !reducedMotion && !isHidden {
            if hoverPulseLayer.animation(forKey: "hover-pulse") == nil {
                let x = CAKeyframeAnimation(keyPath: "transform.scale.x")
                let amplitude = fx.hoverAmplitude
                x.values = [1, 1+amplitude, 1-amplitude*0.47, 1]
                let y = CAKeyframeAnimation(keyPath: "transform.scale.y")
                y.values = [1,1/(1+amplitude),1/(1-amplitude*0.47),1]
                let lift = CAKeyframeAnimation(keyPath: "transform.translation.y")
                lift.values = [0, 2.5, -1.5, 0]
                for animation in [x, y, lift] {
                    animation.keyTimes = [0, 0.35, 0.70, 1]
                    animation.duration = fx.hoverDuration
                    animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
                }
                let pulse = CAAnimationGroup(); pulse.animations = [x, y, lift]
                pulse.duration = fx.hoverDuration; pulse.repeatCount = .infinity
                hoverPulseLayer.add(pulse, forKey: "hover-pulse")
            }
        } else { hoverPulseLayer.removeAnimation(forKey: "hover-pulse") }
        CATransaction.commit()
    }
    var spaceTuck: CGFloat = 0
    var miniature = false
    var elapsed: TimeInterval = 0
    var feedbackElapsed: TimeInterval?
    var feedbackClip = "return"
    var motionScale: CGFloat = 1
    var edgeRetraction: CGFloat = 0
    var placement: PetPlacement = .desktop
    var clip = "idle"
    var clipElapsed: TimeInterval = 0
    func containsInteractivePoint(_ point: NSPoint) -> Bool {
        if case .pet = kind {
            guard let regions = runtime.resolvedAppearance(for: placement).pet.hitRegions else { return bounds.contains(point) }
            // Hit regions use the drawn canvas and the same anchor/orientation as the artwork.
            let a = NSPoint(x: bounds.midX,y: bounds.midY), g = runtime.authoredGaze(NSPoint(x: point.x-a.x,y: point.y-a.y),placement: placement)
            let size = runtime.customPetSize, anchor = runtime.customPetAnchor(for: placement)
            let p = NSPoint(x: g.x/size.width+anchor.x,y: 1-(g.y/size.height+anchor.y))
            return regions.contains { $0.contains(p) }
        }
        let x = (point.x - bounds.midX) / (bounds.width / 2)
        let y = (point.y - bounds.midY) / (bounds.height / 2)
        return x * x + y * y <= 1
    }
    override func scrollWheel(with event: NSEvent) { superview?.scrollWheel(with: event) }
    var isDragging: Bool { didDrag && dragStart != nil }
    private var dragStart: NSPoint?
    private var initialOrigin: NSPoint?
    private var didDrag = false
    init(kind: Kind, runtime: CompanionRuntime) {
        self.kind = kind; self.runtime = runtime
        super.init(frame: .zero)
        wantsLayer = true
        graphicLayer.bounds = NSRect(x: 0, y: 0, width: 44, height: 44)
        updateArtworkBounds()
        textureLayer.contentsScale = 2
        statusLayer.frame = textureLayer.bounds; statusLayer.contentsScale = 2
        statusLayer.anchorPoint = NSPoint(x: 31 / 44.0, y: 7.5 / 44.0)
        statusLayer.position = NSPoint(x: 31, y: 7.5)
        graphicLayer.addSublayer(ageLayer)
        ageLayer.addSublayer(hoverLayer); hoverLayer.addSublayer(hoverPulseLayer)
        hoverPulseLayer.addSublayer(textureLayer); textureLayer.addSublayer(statusLayer); layer?.addSublayer(graphicLayer)
        let actions: [String: CAAction] = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "transform": NSNull(), "opacity": NSNull()]
        ageLayer.actions = actions; graphicLayer.actions = actions; textureLayer.actions = actions; petContentLayer.actions = actions; statusLayer.actions = actions; hoverLayer.actions = actions
        hoverPulseLayer.actions = actions; hoverHalo.actions = actions
        setAccessibilityRole(.button)
        switch kind {
        case .pet:
            break
        case .bubble:
            for rim in [hoverRim, hoverInnerLight, hoverOuterLight] {
                rim.fillColor = NSColor.clear.cgColor; rim.actions = actions
            }
            hoverRim.strokeColor = NSColor(calibratedWhite: 0.46, alpha: 0.88).cgColor
            hoverRim.lineWidth = 1.4
            for rim in [hoverInnerLight, hoverOuterLight] {
                rim.strokeColor = NSColor.white.withAlphaComponent(0.58).cgColor
                rim.lineWidth = 0.9; rim.shadowColor = NSColor.white.cgColor
                rim.shadowRadius = 1.5; rim.shadowOpacity = 0.25; rim.shadowOffset = .zero
            }
            hoverHalo.opacity = 0
            hoverHalo.addSublayer(hoverOuterLight); hoverHalo.addSublayer(hoverInnerLight); hoverHalo.addSublayer(hoverRim)
            hoverPulseLayer.addSublayer(hoverHalo)

        }
    }
    required init?(coder: NSCoder) { nil }
    func refreshAccessibilityActions() {
        switch kind {
        case .pet:
            setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: runtime.localized("打开设置", "Open Settings"), target: self, selector: #selector(accessibleSettings)),
                NSAccessibilityCustomAction(name: runtime.localized("切换静音", "Toggle Mute"), target: self, selector: #selector(accessibleMute)),
                NSAccessibilityCustomAction(name: runtime.localized("结束回城", "End return"), target: self, selector: #selector(accessibleEnd))])
        case .bubble:
            setAccessibilityCustomActions([NSAccessibilityCustomAction(name: runtime.localized("忽略第一项提醒", "Ignore first attention item"), target: self, selector: #selector(accessibleIgnore))])
        }
    }
    func performClick(_ sender: Any?) { performClickAction() }
    override func accessibilityPerformPress() -> Bool { guard isEnabled else { return false }; performClickAction(); return true }
    @objc private func performClickAction() {
        guard isEnabled else { return }
        switch kind {
        case .pet:
            (superview as? CompanionSurface)?.emitParticleBurst("petClick")
            if runtime.snapshot.hold == nil { (superview as? CompanionSurface)?.pressFeedback() }
            if !runtime.appearanceClick() { runtime.petClicked() }
        case let .bubble(end): runtime.appearanceBubbleClick(end)
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { isEnabled ? super.hitTest(point) : nil }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if case .pet = kind {
            dragStart = NSEvent.mouseLocation; initialOrigin = window?.frame.origin; didDrag = false
        } else { beginBubblePress() }
    }
    func updatePetHover(reducedMotion: Bool) {
        guard case .pet = kind else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if reducedMotion || hover <= 0.002 {
            hoverLayer.setAffineTransform(.identity)
        } else {
            let scale = 1 + hover * 0.024
            let tx = graphicLayer.bounds.midX * (1 - scale)
            let ty = graphicLayer.bounds.midY * (1 - scale) + hover * 1.8
            hoverLayer.setAffineTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty))
        }
        CATransaction.commit()
    }
    func beginBubblePress() {
        guard isEnabled, case .bubble = kind else { return }
        responding = true
        if !reducedMotion {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let pressScale: CGFloat = 0.92
            let tx = hoverLayer.bounds.midX * (1 - pressScale)
            let ty = hoverLayer.bounds.midY * (1 - pressScale)
            hoverLayer.setAffineTransform(CGAffineTransform(a: pressScale, b: 0, c: 0, d: pressScale, tx: tx, ty: ty))
            CATransaction.commit()
        }
    }
    @discardableResult func finishBubblePress(atSurfacePoint point: NSPoint) -> Bool {
        let accepted = responding && isEnabled && containsSurfacePoint(point)
        responding = false
        if !reducedMotion { updateHoverRim() }
        if accepted { performClickAction() }
        return accepted
    }
    override func mouseDragged(with event: NSEvent) {
        guard case .pet = kind, let start = dragStart, let origin = initialOrigin else { return }
        let point = NSEvent.mouseLocation
        let dx = point.x - start.x, dy = point.y - start.y
        if abs(dx) + abs(dy) > 3 && !didDrag { didDrag = true; (superview as? CompanionSurface)?.beginDrag(); runtime.appearanceEvent("dragStart") }
        if didDrag {
            var target = NSPoint(x: origin.x+dx,y: origin.y+dy)
            if runtime.appearanceBehavior?.collision == "clamp", let window, let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
                let area = screen.visibleFrame
                let petCenter = NSPoint(x: frame.midX,y: frame.midY)
                target.x = min(max(target.x,area.minX+frame.width/2-petCenter.x),area.maxX-frame.width/2-petCenter.x)
                target.y = min(max(target.y,area.minY+frame.height/2-petCenter.y),area.maxY-frame.height/2-petCenter.y)
                window.setFrameOrigin(target)
            } else { window?.setFrameOrigin(target) }
        }
    }
    override func mouseUp(with event: NSEvent) {
        guard case .pet = kind else {
            let point = superview?.convert(event.locationInWindow, from: nil) ?? .zero
            _ = finishBubblePress(atSurfacePoint: point)
            return
        }
        if didDrag { runtime.saveDraggedPosition(); runtime.appearanceEvent("dragEnd") } else { performClickAction() }
        dragStart = nil; initialOrigin = nil
    }
    override func rightMouseDown(with event: NSEvent) {
        if case let .bubble(end) = kind { runtime.ignore(end); return }
        let menu = NSMenu()
        let pinTitle = runtime.isHoldPinned
            ? runtime.localized("解除钉住起点", "Unpin return origin")
            : runtime.localized("钉住当前起点", "Pin return origin")
        for (title, selector) in [
            (runtime.localized("快速指挥环 (Ctrl+Shift+B)", "Quick Command (Ctrl+Shift+B)"), #selector(quickCommandAction)),
            (runtime.localized("回城 (Ctrl+B)", "Return (Ctrl+B)"), #selector(homeAction)),
            (pinTitle, #selector(pinOriginAction)),
            (runtime.localized("设置…", "Settings…"), #selector(settingsAction)),
            (runtime.settings.soundEnabled ? runtime.localized("静音", "Mute") : runtime.localized("取消静音", "Unmute"), #selector(muteAction)),
            (runtime.localized("结束回城", "End return"), #selector(endAction)),
            (runtime.localized("退出 Char", "Quit Char"), #selector(quitAction))
        ] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: ""); item.target = self
            if selector == #selector(endAction) || selector == #selector(homeAction) { item.isEnabled = runtime.snapshot.hold != nil }
            menu.addItem(item)
        }
        if !runtime.presets.isEmpty {
            menu.addItem(.separator())
            let presetMenu = NSMenu()
            for preset in runtime.presets {
                let item = NSMenuItem(title: preset.name, action: #selector(applyPresetMenuItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.id
                item.state = runtime.activePresetID == preset.id ? .on : .off
                presetMenu.addItem(item)
            }
            let rootItem = NSMenuItem(title: runtime.localized("外观预设", "Appearance Presets"), action: nil, keyEquivalent: "")
            rootItem.submenu = presetMenu
            menu.addItem(rootItem)
        }
        if let surface = superview as? CompanionSurface {
            menu.addItem(.separator())
            for (title, selector) in [(runtime.localized("下一组气泡", "Next bubbles"), #selector(CompanionSurface.nextBubbles)),
                                      (runtime.localized("上一组气泡", "Previous bubbles"), #selector(CompanionSurface.previousBubbles))] {
                let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
                item.target = surface; item.isEnabled = surface.canCycle; menu.addItem(item)
            }
        }
        menu.autoenablesItems = false
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func accessibleSettings() -> Bool { runtime.showSettings(); return true }
    @objc private func accessibleMute() -> Bool { runtime.toggleMute(); return true }
    @objc private func accessibleEnd() -> Bool { runtime.endHold(); return true }
    @objc private func accessibleIgnore() -> Bool {
        if case let .bubble(end) = kind { runtime.ignore(end); return true }
        return false
    }
    @objc private func quickCommandAction() { runtime.toggleQuickCommand() }
    @objc private func pinOriginAction() { runtime.togglePinOrigin() }
    @objc private func homeAction() { runtime.returnHome() }
    @objc private func settingsAction() { runtime.showSettings() }
    @objc private func muteAction() { runtime.toggleMute() }
    @objc private func endAction() { runtime.endHold() }
    @objc private func quitAction() { NSApp.terminate(nil) }
    @objc private func applyPresetMenuItem(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { runtime.applyPreset(id) }
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { if case .pet = kind { refreshPetArtwork() } else { refreshArtwork() } }
    private func updateArtworkBounds() {
        ageLayer.bounds = graphicLayer.bounds
        ageLayer.position = NSPoint(x: graphicLayer.bounds.midX, y: graphicLayer.bounds.midY)
        hoverLayer.frame = graphicLayer.bounds; hoverPulseLayer.frame = graphicLayer.bounds
        textureLayer.frame = renderedWorkEnd == nil
            ? graphicLayer.bounds.insetBy(dx: -graphicLayer.bounds.width, dy: -graphicLayer.bounds.width)
            : graphicLayer.bounds
    }
    override func layout() {
        super.layout()
        if !externalArtwork {
            graphicLayer.bounds = bounds; graphicLayer.position = NSPoint(x: bounds.midX, y: bounds.midY)
            updateArtworkBounds(); refreshPetArtwork()
        }
    }
    func detachArtwork() { graphicLayer.removeFromSuperlayer() }
    func setInteractionExpanded(_ expanded: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ageLayer.isHidden = expanded
        CATransaction.commit()
    }
    func attachArtwork(to host: CALayer) {
        externalArtwork = true
        graphicLayer.removeFromSuperlayer(); host.addSublayer(graphicLayer)
    }
    func containsSurfacePoint(_ point: NSPoint) -> Bool {
        guard !isHidden else { return false }
        if externalArtwork {
            let artwork = renderedWorkEnd == nil ? (graphicLayer.presentation() ?? graphicLayer) : (ageLayer.presentation() ?? ageLayer)
            if let surface = graphicLayer.superlayer?.superlayer {
                // Artwork is hosted by the shared scene, including its current
                // Space/migration transform. Convert through that layer tree.
                let p = artwork.convert(point, from: surface)
                let b = artwork.bounds
                guard b.width > 0, b.height > 0 else { return false }
                return containsInteractivePoint(NSPoint(
                    x: bounds.minX+(p.x-b.minX)/b.width*bounds.width,
                    y: bounds.minY+(p.y-b.minY)/b.height*bounds.height))
            }
        }
        let frame = presentationFrame
        guard frame.contains(point) else { return false }
        guard frame.width > 0, frame.height > 0 else { return false }
        return containsInteractivePoint(NSPoint(
            x: bounds.minX+(point.x-frame.minX)/frame.width*bounds.width,
            y: bounds.minY+(point.y-frame.minY)/frame.height*bounds.height))
    }
    @discardableResult func setAgeScale(_ value: Double) -> Bool {
        let scale = CGFloat((min(2.0, max(1, value))*1000).rounded(.down)/1000)
        guard scale != ageScale else { return false }
        ageScale = scale
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ageLayer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
        return true
    }
    func presentPetFrame(_ frame: NSRect) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        graphicLayer.bounds = NSRect(origin: .zero, size: frame.size)
        graphicLayer.position = NSPoint(x: frame.midX, y: frame.midY)
        updateArtworkBounds()
        CATransaction.commit()
        refreshPetArtwork()
    }
    func presentBubble(frame: NSRect, miniature: Bool, visible: Bool, animated: Bool, orbitCenter: NSPoint, bloom: Bool = false) {
        let start = graphicLayer.presentation() ?? graphicLayer
        let position = start.position
        let scale = LayerGeometry.planarScale(of: start)
        let opacity = start.opacity
        let wasMiniature = self.miniature, wasVisible = !isHidden
        self.miniature = miniature; self.frame = frame
        isHidden = !visible
        if !visible { hover = 0; updateHoverRim() }
        presentationGeneration += 1; let generation = presentationGeneration
        graphicLayer.isHidden = !visible && (!animated || opacity <= 0)
        let target = NSPoint(x: frame.midX, y: frame.midY)
        let targetScale: CGFloat = visible ? frame.width/44 : 0.01
        CATransaction.begin(); CATransaction.setDisableActions(true)
        graphicLayer.bounds = NSRect(x: 0, y: 0, width: 44, height: 44)
        updateArtworkBounds()
        graphicLayer.position = target
        graphicLayer.setAffineTransform(CGAffineTransform(scaleX: targetScale, y: targetScale))
        graphicLayer.opacity = visible ? 1 : 0
        graphicLayer.removeAnimation(forKey: "orbit")
        refreshArtwork()
        if animated && (opacity > 0 || visible) {
            let initial = position
            let path = CAKeyframeAnimation(keyPath: "position")
            let a = atan2(initial.y-orbitCenter.y, initial.x-orbitCenter.x)
            let b = atan2(target.y-orbitCenter.y, target.x-orbitCenter.x)
            var delta = b-a
            while delta > .pi { delta -= 2 * .pi }; while delta < -.pi { delta += 2 * .pi }
            let r0 = hypot(initial.x-orbitCenter.x, initial.y-orbitCenter.y), r1 = hypot(target.x-orbitCenter.x, target.y-orbitCenter.y)
            // An open edge arc has no visible wrap route. Compress at the old
            // position, transport while tiny and transparent, then expand at the
            // fold/entry. Neighboring slots follow the same eased, monotone orbit.
            let boundary = abs(delta) > 1.3 && (wasMiniature != miniature || !visible || !wasVisible)
            let transport: (CGFloat) -> CGFloat = { t in boundary ? min(1, max(0, (t - 0.3) / 0.4)) : t }
            path.values = (0...24).map { index in
                let t = transport(CGFloat(runtime.appearanceOrbitProgress(Double(index)/24))), radius = r0+(r1-r0)*t, angle = a+delta*t
                return NSValue(point: NSPoint(x: orbitCenter.x+cos(angle)*radius, y: orbitCenter.y+sin(angle)*radius))
            }
            path.calculationMode = .linear
            let grow = CAKeyframeAnimation(keyPath: "transform.scale")
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            grow.values = (0...24).map { index -> CGFloat in
                let t = CGFloat(runtime.appearanceOrbitProgress(Double(index)/24))
                if !boundary { return scale + (targetScale-scale)*t }
                if t < 0.3 { return scale + (0.08-scale)*t/0.3 }
                if t < 0.7 { return 0.08 }
                return 0.08 + (targetScale-0.08)*(t-0.7)/0.3
            }
            fade.values = (0...24).map { index -> Float in
                let t = Float(runtime.appearanceOrbitProgress(Double(index)/24)), target: Float = visible ? 1 : 0
                if !boundary { return opacity + (target-opacity)*t }
                if t < 0.3 { return opacity*(1-t/0.3) }
                if t < 0.7 { return 0 }
                return target*(t-0.7)/0.3
            }
            let orbitSeconds = runtime.resolvedEffects.orbitDuration
            grow.calculationMode = .linear; fade.calculationMode = .linear
            for animation in [path, grow, fade] { animation.duration = orbitSeconds; animation.timingFunction = CAMediaTimingFunction(name: .linear) }
            let group = CAAnimationGroup(); group.animations = [path, grow, fade]; group.duration = orbitSeconds
            group.timingFunction = CAMediaTimingFunction(name: .linear)
            graphicLayer.add(group, forKey: "orbit")
            if !visible {
                DispatchQueue.main.asyncAfter(deadline: .now()+orbitSeconds) { [weak self] in
                    guard let self, self.presentationGeneration == generation else { return }
                    self.graphicLayer.isHidden = true
                }
            }
        }
        if bloom && visible && !reducedMotion {
            hoverPulseLayer.removeAnimation(forKey: "bubble-bloom")
            let scale = CAKeyframeAnimation(keyPath: "transform.scale")
            scale.values = [0.58, 1.07, 0.985, 1.0]
            scale.keyTimes = [0, 0.56, 0.82, 1.0]
            scale.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeOut), count: 3)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1
            fade.duration = 0.14
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let group = CAAnimationGroup()
            group.animations = [scale, fade]
            group.duration = 0.24
            hoverPulseLayer.add(group, forKey: "bubble-bloom")
        }
        CATransaction.commit()
    }
    func refreshPetArtwork() {
        PerformanceWork.count("artwork_checks")
        guard case .pet = kind, bounds.width > 0 else { return }
        let imageClip = feedbackElapsed == nil ? clip : feedbackClip
        let pose = runtime.appearancePose(for: placement)
        let animation = pose?.clips[imageClip]
        let index = runtime.trackingFrameIndex(clip: imageClip, elapsed: feedbackElapsed ?? clipElapsed, placement: placement)
        let frame = animation?.frameDescriptor(at: index)
        let configuration = PetArtworkConfiguration(generation: runtime.appearanceGeneration,
            width: bounds.width, height: bounds.height, placement: placement.rawValue)
        let textureFrame = bounds.insetBy(dx: -bounds.width, dy: -bounds.width)
        if textureLayer.frame != textureFrame { textureLayer.frame = textureFrame }
        if !Self.legacyPetRenderer { refreshPetMarkers(configuration: configuration) }
        let unavailable = missingPetFrame.map { $0.configuration == configuration && $0.path == frame &&
            ProcessInfo.processInfo.systemUptime < $0.retryAt } ?? false
        let custom = frame != nil && !unavailable
        let tracking = custom && pose?.tracking != nil
        let trackedFrame = custom && animation?.trackingFrames != nil
        let badge = runtime.sourceBadgeAnchor
        // Any non-zero gaze stays on GPU PetLayers so hovering near the pet or bubbles
        // never churns the 8 MiB PetArtworkCache with per-angle idle composites.
        let hasNonZeroGaze = abs(gaze.x) > 0.001 || abs(gaze.y) > 0.001
        let layered = !Self.legacyPetRenderer && custom && (gazeIsMoving || hasNonZeroGaze || imageClip != "idle" || feedbackElapsed != nil)
        let key = PetArtworkKey(renderer: custom ? (layered ? .layered : .authored) : .vector, configuration: configuration, frame: frame,
            trackingClip: trackedFrame ? imageClip : nil, trackingIndex: trackedFrame ? index : nil,
            gazeX: tracking ? (layered ? Int((gaze.x * 250).rounded()) : Int((gaze.x * 20).rounded())) : custom ? 0 : Int((gaze.x * 60).rounded()),
            gazeY: tracking ? (layered ? Int((gaze.y * 250).rounded()) : Int((gaze.y * 20).rounded())) : custom ? 0 : Int((gaze.y * 60).rounded()),
            blink: !custom && !reducedMotion && elapsed.truncatingRemainder(dividingBy: 5.2) > 5.04,
            responding: !custom && responding, badgeID: Self.legacyPetRenderer ? badge?.id : nil,
            badgeBundle: Self.legacyPetRenderer ? badge?.bundleIdentifier : nil,
            badgeAccuracy: Self.legacyPetRenderer ? badge?.accuracy.rawValue : nil,
            badgeOpacity: Self.legacyPetRenderer ? Int(runtime.sourceBadgeOpacity*30) : 0,
            navigation: Self.legacyPetRenderer ? runtime.snapshot.navigationFeedback?.rawValue : nil)
        // Continuous pose/pointer animation remains 60Hz. Asset lookup, image
        // decoding and composition run only when the authored picture changes.
        guard petArtworkKey != key else { return }
        let customImage = custom ? frame.flatMap { runtime.appearanceAsset($0) } : nil
        if custom, customImage == nil, let frame {
            // Cache transient unavailability too, but retain animated vector
            // fallback and retry recovery without a 60Hz failed disk lookup.
            missingPetFrame = (configuration, frame, ProcessInfo.processInfo.systemUptime + 0.5)
            refreshPetArtwork(); return
        }
        petArtworkKey = key
        if configuration != petConfiguration { petFrames.removeAll(); petConfiguration = configuration }
        if layered, let customImage {
            petContentLayer.contents = nil; petFrame = nil; renderedImage = nil
            if petLayers.layer.superlayer == nil { textureLayer.insertSublayer(petLayers.layer, at: 0) }
            petLayers.layer.isHidden = false
            let padding = bounds.width, size = runtime.customPetSize
            let anchor = runtime.customPetAnchor(for: placement)
            let rect = CGRect(x: padding + bounds.midX - anchor.x * size.width,
                y: padding + bounds.midY - anchor.y * size.height, width: size.width, height: size.height)
            petLayers.update(body: customImage, pose: pose, imageRect: rect, canvas: textureLayer.bounds,
                gaze: gaze, frame: animation?.trackingFrames?[index],
                rotation: pose?.rotation ?? CompanionPlayback.edgeRotation(placement: placement), placement: placement, runtime: runtime)
            return
        }
        petLayers.hideAndReleaseTextures()
        let composite = petFrames.frame(key: key) {
            autoreleasepool {
                PerformanceWork.count("composites")
                let padding = bounds.width
                let image = BubbleDrawing.raster(size: NSSize(width: bounds.width+padding*2, height: bounds.height+padding*2)) {
                    let offset = NSAffineTransform(); offset.translateX(by: padding, yBy: padding); offset.concat()
                    drawPet(custom: customImage, markers: Self.legacyPetRenderer)
                }
                return image.cgImage(forProposedRect:nil,context:nil,hints:nil)!
            }
        }
        petFrame = composite; renderedImage = nil
        // Keep idle deformation around the same full-canvas pivot. Only this
        // child uploads the compact image; cropping cannot move the pet anchor.
        if petContentLayer.superlayer == nil { textureLayer.insertSublayer(petContentLayer, at: 0) }
        textureLayer.frame = bounds.insetBy(dx: -bounds.width, dy: -bounds.width)
        textureLayer.contents = nil
        petContentLayer.frame = composite.layerFrame(in: textureLayer.bounds)
        petContentLayer.contents = composite.image
    }
    func configureIdle(reduced: Bool, hostIdleMotion: Bool = true) {
        reducedMotion = reduced; updateHoverRim()
        if reduced || !hostIdleMotion { textureLayer.removeAnimation(forKey: "idle"); return }
        guard textureLayer.animation(forKey: "idle") == nil else { return }
        let rotate = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotate.values = [0, 0.035, 0, -0.025, 0]
        let x = CAKeyframeAnimation(keyPath: "transform.scale.x"); x.values = [1, 1.025, 1, 0.975, 1]
        let y = CAKeyframeAnimation(keyPath: "transform.scale.y"); y.values = [1, 0.975, 1, 1.025, 1]
        for animation in [rotate,x,y] { animation.duration = 4.8; animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4) }
        let group = CAAnimationGroup(); group.animations = [rotate,x,y]; group.duration = 4.8
        group.repeatCount = .infinity; group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        textureLayer.add(group, forKey: "idle")
    }
    private func drawPet(custom: NSImage?, markers: Bool = true) {
        let reduce = reducedMotion
        let pulse = 0.0
        let idleBounce = 0.0
        let feedback = 0.0
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        let imageClip = feedbackElapsed == nil ? clip : feedbackClip
        // The manifest anchor lands at the stable pet center and is the deformation pivot.
        let anchor = NSPoint(x: bounds.midX, y: bounds.midY)
        transform.translateX(by: anchor.x, yBy: anchor.y)
        let edgeTilt: CGFloat = custom != nil ? 0 : placement == .left ? -8 : placement == .right ? 8 : 0
        transform.rotate(byDegrees: edgeTilt + CGFloat(reduce ? 0 : 0 + idleBounce * 6 + feedback * 7))
        let widthPose = CGFloat(1 + pulse * 0.018 + idleBounce * 0.28 + feedback * 0.1)
        let heightPose = CGFloat(1 - pulse * 0.025 - idleBounce * 0.28 - feedback * 0.1)
        transform.scaleX(by: widthPose,
                         yBy: heightPose)
        transform.translateX(by: -anchor.x, yBy: -anchor.y)
        transform.concat()
        if let image = custom {
            let size = runtime.customPetSize
            NSGraphicsContext.saveGraphicsState()
            // Orientation belongs to the placement, including settled idle and
            // feedback frames, so an authored peek never snaps back upright.
            if placement != .desktop || runtime.appearancePose(for: placement)?.rotation != nil || runtime.appearancePose(for: placement)?.mirrorX == true {
                let orientation = NSAffineTransform()
                orientation.translateX(by: anchor.x, yBy: anchor.y)
                orientation.rotate(byDegrees: CGFloat(runtime.appearancePose(for: placement)?.rotation ?? CompanionPlayback.edgeRotation(placement: placement)))
                if runtime.appearancePose(for: placement)?.mirrorX == true { orientation.scaleX(by: -1,yBy: 1) }
                orientation.translateX(by: -anchor.x, yBy: -anchor.y)
                orientation.concat()
            }
            let imageRect = NSRect(x: anchor.x - runtime.customPetAnchor(for: placement).x * size.width, y: anchor.y - runtime.customPetAnchor(for: placement).y * size.height,width: size.width,height: size.height)
            image.draw(in: imageRect)
            runtime.drawAppearanceTracking(in: imageRect,gaze: gaze,placement: placement,clip: imageClip,elapsed: feedbackElapsed ?? clipElapsed)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            // A face inset toward the desktop keeps both eyes visible in the peek pose.
            let scale = bounds.width / 76
            let local = NSAffineTransform(); local.scaleX(by: scale, yBy: scale); local.concat()
            let ink = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.16, alpha: 1)
            Self.defaultBody.draw(in: NSRect(x: 0, y: 0, width: 76, height: 76))
            ink.setFill()
            let blink = !reduce && elapsed.truncatingRemainder(dividingBy: 5.2) > 5.04
            let faceX: CGFloat = placement == .left ? 16 : placement == .right ? -17 : 0
            let faceY: CGFloat = placement == .bottom ? 15 : placement == .top ? -20 : 0
            for x in [27.0, 46.0] {
                NSBezierPath(roundedRect: NSRect(x: x + faceX + gaze.x * 3, y: (blink || responding ? 38 : 33) + faceY + gaze.y * 3,
                                               width: 4, height: blink || responding ? 3 : 12), xRadius: 2, yRadius: 2).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        guard markers else { return }
        let badgeScale = bounds.width / 76
        NSGraphicsContext.saveGraphicsState()
        let badgeTransform = NSAffineTransform(); badgeTransform.scaleX(by: badgeScale, yBy: badgeScale); badgeTransform.concat()
        if let anchor = runtime.sourceBadgeAnchor {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setAlpha(runtime.sourceBadgeOpacity)
            NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 51, y: 8, width: 23, height: 23)).fill()
            if sourceIconBundle != anchor.bundleIdentifier {
                sourceIconBundle = anchor.bundleIdentifier
                sourceIcon = runtime.demo ? NSImage(systemSymbolName: "bubble.left.and.bubble.right.fill", accessibilityDescription: nil)
                    : NSWorkspace.shared.urlForApplication(withBundleIdentifier: anchor.bundleIdentifier).flatMap { DecodedImageCache.thumbnail(NSWorkspace.shared.icon(forFile:$0.path),maxPixels:64) }
            }
            sourceIcon?.draw(in: NSRect(x: 54, y: 11, width: 17, height: 17))
            if runtime.isHoldPinned { symbol("pin.fill", in: NSRect(x: 5, y: 24, width: 14, height: 14), color: .systemBlue) }
            if anchor.accuracy == .application { symbol(NavigationPresentation.applicationSymbol, in: NSRect(x: 5, y: 8, width: 16, height: 16), color: .systemOrange) }
            NSGraphicsContext.restoreGraphicsState()
        }
        if runtime.sourceBadgeAnchor == nil { sourceIcon = nil; sourceIconBundle = nil }
        if runtime.snapshot.navigationFeedback == .exact {
            symbol(NavigationPresentation.exactSymbol, in: NSRect(x: 55, y: 53, width: 18, height: 18), color: .systemGreen)
        } else if runtime.snapshot.navigationFeedback == .fallback {
            symbol(NavigationPresentation.applicationSymbol, in: NSRect(x: 55, y: 53, width: 18, height: 18), color: .systemOrange)
        } else if runtime.snapshot.navigationFeedback == .unavailable {
            symbol(NavigationPresentation.unavailableSymbol, in: NSRect(x: 55, y: 53, width: 18, height: 18), color: .systemRed)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    var isFadingSourceBadge: Bool { badgeFadeStartedAt != nil }
    var presentedSourceBadgeOpacity: CGFloat {
        if let fading = sourceMarkers[0].animation(forKey: "badge-fade") as? CABasicAnimation {
            let from = (fading.fromValue as? NSNumber)?.doubleValue ?? Double(sourceMarkers[0].opacity)
            let presented = Double((sourceMarkers[0].presentation() ?? sourceMarkers[0]).opacity)
            if presented > 0.001 && presented < from - 0.001 {
                return CGFloat(presented)
            }
            if let elapsed = badgeFadeStartedAt.map({ ProcessInfo.processInfo.systemUptime - $0 }),
               fading.duration > 0 {
                return CGFloat(max(0, min(1, from * (1 - elapsed / fading.duration))))
            }
        }
        return CGFloat(sourceMarkers[0].opacity)
    }
    private var badgeFadeStartedAt: TimeInterval?
    private var badgeFadeGeneration = 0
    func beginSourceBadgeFade(duration: TimeInterval, completion: @escaping @MainActor () -> Void) {
        badgeFadeGeneration += 1
        let generation = badgeFadeGeneration
        badgeFadeStartedAt = ProcessInfo.processInfo.systemUptime
        guard !Self.legacyPetRenderer else {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                guard let self, self.badgeFadeGeneration == generation else { return }
                self.badgeFadeStartedAt = nil
                completion()
            }
            return
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = sourceMarkers[0].opacity
        fade.toValue = 0
        fade.duration = max(0.01, duration)
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        sourceMarkers[0].opacity = 0
        sourceMarkers[0].add(fade, forKey: "badge-fade")
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.badgeFadeGeneration == generation else { return }
            self.badgeFadeStartedAt = nil
            completion()
        }
    }
    func cancelSourceBadgeFade() {
        badgeFadeGeneration += 1
        badgeFadeStartedAt = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        sourceMarkers[0].removeAnimation(forKey: "badge-fade")
        CATransaction.commit()
    }
    private func refreshPetMarkers(configuration: PetArtworkConfiguration) {
        let badge = runtime.sourceBadgeAnchor
        let pinnedFlag = runtime.isHoldPinned ? "/pinned" : ""
        let sourceKey = MarkerKey(configuration: configuration, bundle: badge?.bundleIdentifier, value: badge.map { $0.accuracy.rawValue + pinnedFlag })
        let feedback = runtime.snapshot.navigationFeedback
        let navigationKey = MarkerKey(configuration: configuration, bundle: nil, value: feedback?.rawValue)
        let opacity = Float(runtime.sourceBadgeOpacity)
        let fadingBadge = sourceMarkers[0].animation(forKey: "badge-fade") != nil
        guard sourceKey != sourceMarkerKey || navigationKey != navigationMarkerKey || (!fadingBadge && sourceMarkers[0].opacity != opacity) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        func render(_ target: CALayer, rect: CGRect, draw: () -> Void) {
            if target.superlayer == nil { textureLayer.addSublayer(target) }
            let scale = bounds.width / 76, padding = bounds.width
            let visible = CGRect(x: padding + rect.minX * scale, y: padding + rect.minY * scale,
                                 width: rect.width * scale, height: rect.height * scale)
            let x = floor(visible.minX * 2) / 2, y = floor(visible.minY * 2) / 2
            let frame = CGRect(x: x, y: y, width: ceil(visible.maxX * 2) / 2 - x, height: ceil(visible.maxY * 2) / 2 - y)
            let image = BubbleDrawing.raster(size: frame.size) {
                let transform = NSAffineTransform()
                transform.translateX(by: padding - x, yBy: padding - y); transform.scaleX(by: scale, yBy: scale); transform.concat()
                draw()
            }
            target.frame = frame; target.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            PerformanceWork.count("marker_rasters")
        }
        if sourceKey != sourceMarkerKey {
            sourceMarkerKey = sourceKey
            if let badge {
                render(sourceMarkers[0], rect: CGRect(x: 51, y: 8, width: 23, height: 23)) {
                    NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 51, y: 8, width: 23, height: 23)).fill()
                }
                sourceIconBundle = badge.bundleIdentifier
                sourceIcon = runtime.demo ? NSImage(systemSymbolName: "bubble.left.and.bubble.right.fill", accessibilityDescription: nil)
                    : NSWorkspace.shared.urlForApplication(withBundleIdentifier: badge.bundleIdentifier).flatMap { DecodedImageCache.thumbnail(NSWorkspace.shared.icon(forFile: $0.path), maxPixels: 64) }
                render(sourceMarkers[1], rect: CGRect(x: 54, y: 11, width: 17, height: 17)) { sourceIcon?.draw(in: NSRect(x: 54, y: 11, width: 17, height: 17)) }
                if badge.accuracy == .application || runtime.isHoldPinned {
                    render(sourceMarkers[2], rect: CGRect(x: 5, y: 8, width: 16, height: 30)) {
                        if self.runtime.isHoldPinned { self.symbol("pin.fill", in: NSRect(x: 5, y: 22, width: 14, height: 14), color: .systemBlue) }
                        if badge.accuracy == .application { self.symbol(NavigationPresentation.applicationSymbol, in: NSRect(x: 5, y: 8, width: 16, height: 16), color: .systemOrange) }
                    }
                } else { sourceMarkers[2].contents = nil }
            } else { sourceMarkers.forEach { $0.contents = nil }; sourceIcon = nil; sourceIconBundle = nil }
        }
        // The old vector disc honors context alpha; NSImage/SF Symbol draws
        // use fraction=1. Preserve that distinction and the original overlap.
        if !fadingBadge && sourceMarkers[0].opacity != opacity { sourceMarkers[0].opacity = opacity }
        if navigationKey != navigationMarkerKey {
            navigationMarkerKey = navigationKey
            if let feedback {
                render(navigationMarker, rect: CGRect(x: 55, y: 53, width: 18, height: 18)) {
                    let name = feedback == .exact ? NavigationPresentation.exactSymbol : feedback == .fallback ? NavigationPresentation.applicationSymbol : NavigationPresentation.unavailableSymbol
                    symbol(name, in: NSRect(x: 55, y: 53, width: 18, height: 18), color: feedback == .exact ? .systemGreen : feedback == .fallback ? .systemOrange : .systemRed)
                }
            } else { navigationMarker.contents = nil }
        }
    }
    private func drawBubbleContent(_ end: WorkEnd) {
        let bounds = NSRect(x: 0, y: 0, width: 44, height: 44)
        let bubbles = runtime.resolvedBubbles
        if let shell = runtime.appearanceAsset(bubbles.shell, maxPixels: 128) { shell.draw(in: bounds) }
        else { BubbleDrawing.shell(in: bounds,tint: .clear) }
        let iconRect = bounds.insetBy(dx: miniature ? 3 : 7, dy: miniature ? 3 : 7)
        if let icon = runtime.agentIcon(for: end) { icon.draw(in: iconRect) }
        else { symbol(end.symbol, in: iconRect, color: .labelColor) }
        if isCLI(end) {
            let size: CGFloat = miniature ? 8 : 14
            let rect = NSRect(x: 0, y: bounds.height - size, width: size, height: size)
            NSColor(calibratedWhite: 0.09, alpha: 0.95).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            if let badge = runtime.appearanceAsset(bubbles.cliBadge, maxPixels: 64) { badge.draw(in: rect) }
            else { symbol("terminal", in: rect.insetBy(dx: 2,dy: 2),color: .white) }
        }
    }
    private func drawStatus(_ status: StatusKey) {
        let bubbles = runtime.resolvedBubbles
        let fallback: NSColor = status.pending ? .systemGray : status.group == nil ? .systemMint
            : status.group == .issue ? .systemOrange : status.group == .interaction ? .systemBlue : .systemGreen
        let state = status.pending ? "pending" : status.group == nil ? "running" : status.group == .issue ? "issue" : status.group == .interaction ? "interaction":"ended"
        let color = runtime.appearanceColor(bubbles.statusColors[state],fallback: fallback)
        let font = bubbles.fontName.flatMap { NSFont(name: $0, size: bubbles.fontSize) }
            ?? NSFont.monospacedDigitSystemFont(ofSize: bubbles.fontSize, weight: .semibold)
        AttentionArtwork.draw(group: status.group, pending: status.pending, count: status.count, past: status.past, color: color, font: font)
    }

    private func symbol(_ name: String, in rect: NSRect, color: NSColor) {
        let key = "\(name)/\(rect.height)/\(color.description)"
        if symbolImages[key] == nil {
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: rect.height, weight: .semibold)) else { return }
            let tinted = BubbleDrawing.raster(size:image.size) {
                image.draw(at:.zero,from:.zero,operation:.sourceOver,fraction:1)
                color.set(); NSRect(origin:.zero,size:image.size).fill(using:.sourceAtop)
            }
            symbolImages[key] = tinted
        }
        symbolImages[key]?.draw(in: rect)
    }
    private func number(_ value: Int, rect: NSRect, color: NSColor, size: CGFloat) {
        let bubbles = runtime.resolvedBubbles
        let style = NSMutableParagraphStyle(); style.alignment = .center
        String(value).draw(in: rect, withAttributes: [.font: bubbles.fontName.flatMap { NSFont(name: $0,size: bubbles.fontSize) } ?? NSFont.monospacedDigitSystemFont(ofSize: bubbles.fontSize,weight: .semibold), .foregroundColor: color, .paragraphStyle: style])
    }
}

extension WorkEnd {
    var title: String { switch self { case .claudeCode: return "Claude Code"; case .codexCLI: return "Codex CLI"; case .codexDesktop: return "Codex Desktop"; case .deepseekDesktop: return "DeepSeek Harness"; case .kimiCLI: return "Kimi Code CLI"; case .kimiDesktop: return "Kimi Code Desktop"; case .pi: return "pi"; case .loungeCuckoo: return "Lounge"; default: return rawValue } }
    var symbol: String { switch self { case .claudeCode: return "terminal.fill"; case .codexCLI: return "chevron.left.forwardslash.chevron.right"; case .codexDesktop: return "macwindow"; case .deepseekDesktop: return "bolt.horizontal.circle.fill"; case .kimiCLI: return "keyboard.fill"; case .kimiDesktop: return "square.grid.2x2.fill"; case .pi: return "circle.grid.2x2.fill"; case .loungeCuckoo: return "square.grid.3x3.square"; default: return "app.fill" } }
}
extension StopReason {
    var title: String { switch self { case .question: return "Question"; case .approval: return "Approval"; case .turnEnded: return "Turn ended"; case .failure: return "Failure"; case .rateLimit: return "Rate limit"; case .contextExhausted: return "Context exhausted"; case .unclassified: return "Unclassified stop" } }
    var symbol: String { switch self { case .question: return "questionmark.bubble.fill"; case .approval: return "hand.raised.fill"; case .turnEnded: return "checkmark.circle.fill"; case .failure: return "exclamationmark.triangle.fill"; case .rateLimit: return "hourglass"; case .contextExhausted: return "rectangle.stack.badge.minus"; case .unclassified: return "pause.circle.fill" } }
}
