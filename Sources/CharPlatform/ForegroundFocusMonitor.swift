import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Off-main-thread display focus monitor. Subscribes to AX window notifications
/// for the frontmost app when trusted, falling back to low-frequency background
/// CG geometry checks only while multiple displays are attached without AX trust.
@MainActor public final class ForegroundFocusMonitor {
    public struct Configuration: Sendable {
        public var coalesceInterval: TimeInterval
        public var untrustedFallbackInterval: TimeInterval
        public init(coalesceInterval: TimeInterval = 0.06, untrustedFallbackInterval: TimeInterval = 1.0) {
            self.coalesceInterval = max(0.01, coalesceInterval)
            self.untrustedFallbackInterval = max(0.2, untrustedFallbackInterval)
        }
    }

    private let configuration: Configuration
    private let screenCountProvider: @MainActor () -> Int
    private let frontmostPIDProvider: @MainActor () -> Int32?
    private let snapshotReader: @Sendable (Int32, [DisplayGeometry], ForegroundDisplaySnapshot.Source) -> ForegroundDisplaySnapshot?
    private let trustProvider: @Sendable () -> Bool
    private let onSnapshot: @MainActor (ForegroundDisplaySnapshot?) -> Void

    private var workspaceObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var worker: Worker?
    private var running = false
    public private(set) var activeObservedPID: Int32?

    public init(
        configuration: Configuration = Configuration(),
        screenCountProvider: @escaping @MainActor () -> Int = { NSScreen.screens.count },
        frontmostPIDProvider: @escaping @MainActor () -> Int32? = { NSWorkspace.shared.frontmostApplication?.processIdentifier },
        trustProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        snapshotReader: (@Sendable (Int32) -> ForegroundDisplaySnapshot?)? = nil,
        onSnapshot: @escaping @MainActor (ForegroundDisplaySnapshot?) -> Void
    ) {
        self.configuration = configuration
        self.screenCountProvider = screenCountProvider
        self.frontmostPIDProvider = frontmostPIDProvider
        self.trustProvider = trustProvider
        if let snapshotReader {
            self.snapshotReader = { pid, _, source in
                guard let snap = snapshotReader(pid) else { return nil }
                return ForegroundDisplaySnapshot(
                    processID: snap.processID,
                    bounds: snap.bounds,
                    displayID: snap.displayID,
                    observedAt: snap.observedAt,
                    source: source
                )
            }
        } else {
            self.snapshotReader = { pid, displays, source in
                Self.readDisplaySnapshot(processID: pid, displays: displays, source: source)
            }
        }
        self.onSnapshot = onSnapshot
    }

    public func start() {
        guard !running else { return }
        running = true
        let nextWorker = Worker(
            configuration: configuration,
            trustProvider: trustProvider,
            snapshotReader: snapshotReader
        ) { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self, self.running else { return }
                self.onSnapshot(snapshot)
            }
        }
        worker = nextWorker
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileTarget(forceRefresh: true, source: .activation) }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileTarget(forceRefresh: true, invalidateDisplays: true, source: .refresh) }
        }
        reconcileTarget(forceRefresh: true, invalidateDisplays: true, source: .refresh)
    }

    public func stop() {
        guard running else { return }
        running = false
        activeObservedPID = nil
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        worker?.stop()
        worker = nil
    }

    /// Explicitly trigger a target/geometry refresh (also used by deterministic tests).
    public func refreshNow(source: ForegroundDisplaySnapshot.Source = .refresh) {
        reconcileTarget(forceRefresh: true, source: source)
    }

    private func reconcileTarget(forceRefresh: Bool = false, invalidateDisplays: Bool = false, source: ForegroundDisplaySnapshot.Source = .refresh) {
        guard running else { return }
        guard screenCountProvider() > 1, let pid = frontmostPIDProvider(), pid > 0 else {
            activeObservedPID = nil
            worker?.observe(processID: nil, forceRefresh: false, invalidateDisplays: invalidateDisplays, source: source)
            return
        }
        activeObservedPID = pid
        worker?.observe(processID: pid, forceRefresh: forceRefresh, invalidateDisplays: invalidateDisplays, source: source)
    }

    nonisolated private static func fallbackWindows(for processID: Int32) -> [WindowGeometry] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var result: [WindowGeometry] = []
        result.reserveCapacity(8)
        for window in list {
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid == processID,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let dict = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary) else { continue }
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            result.append(WindowGeometry(processID: pid, number: number, layer: layer, bounds: rect, alpha: alpha))
        }
        return result
    }

    nonisolated private static func readDisplaySnapshot(
        processID: Int32,
        displays: [DisplayGeometry],
        source: ForegroundDisplaySnapshot.Source
    ) -> ForegroundDisplaySnapshot? {
        guard processID > 0 else { return nil }
        return autoreleasepool {
            let axBounds: CGRect? = {
                guard AXIsProcessTrusted() else { return nil }
                let app = AXUIElementCreateApplication(processID)
                AXUIElementSetMessagingTimeout(app, 0.1)
                var focused: CFTypeRef?
                guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success,
                      let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
                let window = focused as! AXUIElement
                AXUIElementSetMessagingTimeout(window, 0.1)
                var posValue: CFTypeRef?
                var sizeValue: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
                      AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
                      let posValue, let sizeValue,
                      CFGetTypeID(posValue) == AXValueGetTypeID(),
                      CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
                var position = CGPoint.zero
                var size = CGSize.zero
                guard AXValueGetValue(posValue as! AXValue, .cgPoint, &position),
                      AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
                return CGRect(origin: position, size: size)
            }()

            let bounds = DisplayFocusGeometry.windowBounds(
                axBounds: axBounds,
                processID: processID,
                displays: displays,
                windows: Self.fallbackWindows(for: processID)
            )
            let displayID = bounds.flatMap { DisplayFocusGeometry.displayID(for: $0, displays: displays) }
            return ForegroundDisplaySnapshot(
                processID: processID,
                bounds: bounds,
                displayID: displayID,
                observedAt: ProcessInfo.processInfo.systemUptime,
                source: source
            )
        }
    }

    deinit {
        worker?.stop()
    }
}

private final class Worker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Char.platform.focus-monitor", qos: .utility)
    private let configuration: ForegroundFocusMonitor.Configuration
    private let trustProvider: @Sendable () -> Bool
    private let snapshotReader: @Sendable (Int32, [DisplayGeometry], ForegroundDisplaySnapshot.Source) -> ForegroundDisplaySnapshot?
    private let deliver: @Sendable (ForegroundDisplaySnapshot?) -> Void

    private var stopped = false
    private var currentPID: Int32?
    private var cachedDisplays: [DisplayGeometry] = []
    private var lastDeliveredKey: (processID: Int32, displayID: UInt32?)?
    private var coalescePending = false
    private var pendingSource: ForegroundDisplaySnapshot.Source = .geometryChange
    private var lastSampleAt: TimeInterval = 0
    private var fallbackTimer: DispatchSourceTimer?

    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private let runLoopLock = NSLock()
    private var axObserver: AXObserver?
    private var axObservedPID: Int32?

    init(
        configuration: ForegroundFocusMonitor.Configuration,
        trustProvider: @escaping @Sendable () -> Bool,
        snapshotReader: @escaping @Sendable (Int32, [DisplayGeometry], ForegroundDisplaySnapshot.Source) -> ForegroundDisplaySnapshot?,
        deliver: @escaping @Sendable (ForegroundDisplaySnapshot?) -> Void
    ) {
        self.configuration = configuration
        self.trustProvider = trustProvider
        self.snapshotReader = snapshotReader
        self.deliver = deliver
        startRunLoopThread()
    }

    private func startRunLoopThread() {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            let current = CFRunLoopGetCurrent()
            self?.runLoopLock.lock()
            self?.runLoop = current
            self?.runLoopLock.unlock()
            ready.signal()
            // Keep an empty port/timer so the run loop stays parked at zero CPU until stopped.
            var context = CFRunLoopSourceContext()
            if let keepAlive = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context) {
                CFRunLoopAddSource(current, keepAlive, .defaultMode)
                CFRunLoopRun()
                CFRunLoopRemoveSource(current, keepAlive, .defaultMode)
            }
        }
        thread.name = "Char.ax-observer"
        thread.qualityOfService = .utility
        self.thread = thread
        thread.start()
        _ = ready.wait(timeout: .now() + 0.5)
    }

    func observe(processID: Int32?, forceRefresh: Bool, invalidateDisplays: Bool = false, source: ForegroundDisplaySnapshot.Source = .refresh) {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            if invalidateDisplays || self.cachedDisplays.isEmpty {
                self.cachedDisplays = Self.activeDisplays()
            }
            let changed = self.currentPID != processID
            self.currentPID = processID
            if changed {
                self.lastDeliveredKey = nil
            }
            guard let pid = processID else {
                self.stopFallbackTimer()
                self.updateAXSubscription(processID: nil)
                return
            }
            let trusted = self.trustProvider()
            if trusted {
                self.stopFallbackTimer()
                if changed || self.axObservedPID != pid {
                    self.updateAXSubscription(processID: pid)
                }
            } else {
                self.updateAXSubscription(processID: nil)
                self.ensureFallbackTimer()
            }
            if changed || forceRefresh {
                self.requestSample(immediate: true, source: source)
            }
        }
    }

    private static func activeDisplays() -> [DisplayGeometry] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { DisplayGeometry(id: $0, bounds: CGDisplayBounds($0)) }
    }

    func notifyAXEvent(notification: String) {
        let isFocusChange = (notification == kAXFocusedWindowChangedNotification || notification == kAXMainWindowChangedNotification)
        queue.async { [weak self] in
            self?.requestSample(immediate: isFocusChange, source: isFocusChange ? .windowFocus : .geometryChange)
        }
    }

    private func deliverIfNeeded(_ snapshot: ForegroundDisplaySnapshot?, for pid: Int32, source: ForegroundDisplaySnapshot.Source) {
        guard !stopped, currentPID == pid else { return }
        let key = (processID: pid, displayID: snapshot?.displayID)
        if source == .geometryChange, let last = lastDeliveredKey, last.processID == key.processID, last.displayID == key.displayID {
            return
        }
        lastDeliveredKey = key
        deliver(snapshot)
    }

    private func requestSample(immediate: Bool, source: ForegroundDisplaySnapshot.Source) {
        guard !stopped, let pid = currentPID else { return }
        if cachedDisplays.isEmpty { cachedDisplays = Self.activeDisplays() }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastSampleAt
        if immediate || elapsed >= configuration.coalesceInterval {
            lastSampleAt = now
            coalescePending = false
            let snapshot = snapshotReader(pid, cachedDisplays, source)
            deliverIfNeeded(snapshot, for: pid, source: source)
            return
        }
        pendingSource = source
        guard !coalescePending else { return }
        coalescePending = true
        let delay = max(0.01, configuration.coalesceInterval - elapsed)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.stopped else { return }
            self.coalescePending = false
            guard let activePID = self.currentPID else { return }
            let effectiveSource = self.pendingSource
            self.lastSampleAt = ProcessInfo.processInfo.systemUptime
            let snapshot = self.snapshotReader(activePID, self.cachedDisplays, effectiveSource)
            self.deliverIfNeeded(snapshot, for: activePID, source: effectiveSource)
        }
    }

    private func ensureFallbackTimer() {
        guard fallbackTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = configuration.untrustedFallbackInterval
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped, let pid = self.currentPID else { return }
            if self.trustProvider() {
                self.stopFallbackTimer()
                self.updateAXSubscription(processID: pid)
                self.requestSample(immediate: true, source: .refresh)
            } else {
                self.requestSample(immediate: false, source: .geometryChange)
            }
        }
        fallbackTimer = timer
        timer.resume()
    }

    private func stopFallbackTimer() {
        fallbackTimer?.cancel()
        fallbackTimer = nil
    }

    private func updateAXSubscription(processID: Int32?) {
        axObservedPID = processID
        runLoopLock.lock()
        let targetLoop = runLoop
        runLoopLock.unlock()
        guard let targetLoop else { return }
        CFRunLoopPerformBlock(targetLoop, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
            guard let self else { return }
            if let existing = self.axObserver {
                CFRunLoopRemoveSource(targetLoop, AXObserverGetRunLoopSource(existing), .defaultMode)
                self.axObserver = nil
            }
            guard !self.stopped, let pid = processID, pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return }
            var created: AXObserver?
            let callback: AXObserverCallback = { _, _, notification, refcon in
                guard let refcon else { return }
                let owner = Unmanaged<Worker>.fromOpaque(refcon).takeUnretainedValue()
                owner.notifyAXEvent(notification: notification as String)
            }
            guard AXObserverCreate(pid, callback, &created) == .success, let observer = created else { return }
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.1)
            let context = Unmanaged.passUnretained(self).toOpaque()
            let notifications = [
                kAXFocusedWindowChangedNotification,
                kAXMainWindowChangedNotification,
                kAXWindowMovedNotification,
                kAXWindowResizedNotification
            ]
            for name in notifications {
                _ = AXObserverAddNotification(observer, element, name as CFString, context)
            }
            CFRunLoopAddSource(targetLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
            self.axObserver = observer
        }
        CFRunLoopWakeUp(targetLoop)
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.stopped = true
            self.currentPID = nil
            self.stopFallbackTimer()
            self.runLoopLock.lock()
            let targetLoop = self.runLoop
            self.runLoop = nil
            self.runLoopLock.unlock()
            if let targetLoop {
                CFRunLoopPerformBlock(targetLoop, CFRunLoopMode.defaultMode.rawValue) {
                    if let existing = self.axObserver {
                        CFRunLoopRemoveSource(targetLoop, AXObserverGetRunLoopSource(existing), .defaultMode)
                        self.axObserver = nil
                    }
                    CFRunLoopStop(targetLoop)
                }
                CFRunLoopWakeUp(targetLoop)
            }
        }
    }
}
