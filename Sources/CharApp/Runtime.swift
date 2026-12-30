import AppKit
import QuartzCore
import ApplicationServices
import UniformTypeIdentifiers
import SwiftUI
import CharCore
import CharObservations
import CharPlatform
import CharPluginHost

actor ObservationWorker {
    private let poller: LocalObservationPoller
    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".codex")
        let kimiHome = ProcessInfo.processInfo.environment["KIMI_CODE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".kimi-code")
        let hookEvents = ProcessInfo.processInfo.environment["CHAR_HOOK_EVENTS"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent("Library/Application Support/Char/harness-hooks.jsonl")
        poller = LocalObservationPoller(claudeProjectsRoot: home.appendingPathComponent(".claude/projects"),
            codexSessionsRoot: codexHome.appendingPathComponent("sessions"),
            hookEventsFile: hookEvents,
            kimiSessionsRoot: kimiHome.appendingPathComponent("sessions"))
    }
    func start() { poller.start() }
    private var configuration = ObservationGeneration()
    struct Batch { let events: [ObservationEvent]; let configuration: ObservationGeneration; let hasPendingData: Bool }
    func poll() -> Batch {
        let events = poller.poll()
        return Batch(events: events,configuration: configuration,hasPendingData: poller.hasPendingData)
    }
    func configure(_ next: ObservationGeneration) {
        guard next.isNewer(than: configuration) else { return }
        let restarted = next.localEnabled.filter { next.generations[$0, default: 0] != configuration.generations[$0, default: 0] }
        // An off/on Task may overtake the off Task. Apply a new EOF baseline anyway.
        var enabled = next.localEnabled.subtracting(restarted)
        poller.setEnabledWorkEnds(enabled, at: next.changedAt)
        for end in restarted.sorted() {
            enabled.insert(end)
            poller.setEnabledWorkEnds(enabled, at: next.activatedAt[end] ?? next.changedAt)
        }
        configuration = next
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var runtime: CompanionRuntime?
    func applicationDidFinishLaunching(_ notification: Notification) {
        runtime = CompanionRuntime()
        runtime?.start()
    }
    func applicationWillTerminate(_ notification: Notification) {
        runtime?.stopMonitoring()
        runtime?.capabilityHost?.stopAll()
    }
    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let runtime else { return }
        if runtime.handleDroppedPackageURLs(urls) {
            runtime.showSettings()
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor final class CompanionRuntime: NSObject, ObservableObject, NSWindowDelegate {
    let demo: Bool
    let smoke: Bool
    let store: CharSettingsStore
    let router: AttentionRouter
    let platform: MacOSPlatform?
    private let login: LoginItemController?
    var canManageLoginAtLogin: Bool { login?.canManage == true }
    let worker: ObservationWorker?
    var loungeBridge: (any LoungeBridgeClient)?
    private var loungePollInFlight = false
    private var nextLoungePollAt = Date.distantPast
    private var loungePollBackoff = LoungePollBackoff()
    private var loungeVisitsInFlight: Set<SessionKey> = []
    private var navigationGeneration = 0
    let pluginStore: IntegrationPluginStore?
    let skinStore: PetSkinStore?
    let presetStore: AppearancePresetStore?
    let interfaceImages: DecodedImageCache
    private var memoryPressure: DispatchSourceMemoryPressure?
    var pluginRegistryRevision: Date?
    var pluginRegistryStamp = ""
    var observationGeneration = ObservationGeneration()
    var capabilityHost: CapabilityHost?
    var nativeRuntimeURL: URL?
    var capabilityOrigins: [String: CapabilityOrigin] = [:]
    var capabilityRevision = 0
    var nextCapabilityRetry = Date.distantPast
    @Published var pluginHealth: [String: PluginHealth] = [:]
    @Published var pluginDiagnostics: [String: [String]] = [:]
    @Published var pluginEntries: [IntegrationPluginEntry] = []
    @Published var skins: [PetSkinManifest] = []
    @Published var selectedSkinID = "char.default"
    @Published var useAppearanceBehavior = true
    @Published var selectedThemeID = ""
    @Published var slotSelection = AppearanceSlotSelection()
    @Published var appearanceOverrides = AppearanceOverrides()
    @Published var appearanceStyleRevision = "0"
    @Published var presets: [AppearancePreset] = []
    @Published var activePresetID: String?
    @Published var devWatchState: AppearanceDevWatchState = .inactive
    @Published var creatorShowGuides = false
    var devWatcher: AppearanceDevWatcher?
    @Published var installedIconStatus = ""
    var loadedAppearanceID: String?
    var loadedScriptRef: AppearanceAssetRef?
    var loadedIconSignature = ""
    var appearanceScript: AppearanceScriptHost?
    var appearanceGeneration = 0
    var appearanceApplyingActions = false
    let audio = CompanionAudio()
    var appearanceEventRevision = 0
    var appearanceAudioRevision = 0
    var appearanceIconTask: Task<Void,Never>?

    @Published var petPlacement: PetPlacement = .desktop
    @Published var petSize: Double = 48
    @Published var bubbleDistance: Double = 20
    var bubbleCapacity: Int {
        appearanceCapacity(for: petPlacement)
    }
    @Published private(set) var companionPreferences = CompanionPreferences()
    private let companionPreferencesURL: URL
    @Published var settings: CharSettings
    @Published var snapshot: AttentionSnapshot
    @Published var setupMessage = ""
    @Published var setupSection = "general"
    @Published var presentationTracing = false
    @Published var presentationTraceCount = 0
    var presentationTraceURL: URL { store.fileURL.deletingLastPathComponent().appendingPathComponent("presentation-trace.log") }
    func recordPresentationTrace(_ data: Data) {
        guard presentationTracing else { return }
        do {
            try FileManager.default.createDirectory(at: presentationTraceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: presentationTraceURL.path) { FileManager.default.createFile(atPath: presentationTraceURL.path, contents: nil) }
            let file = try FileHandle(forWritingTo: presentationTraceURL)
            defer { try? file.close() }
            try file.seekToEnd(); try file.write(contentsOf: data); presentationTraceCount += 1
        } catch { setupSection = "performance"; setupMessage = error.localizedDescription }
    }
    @Published var loginStatus = ""
    @Published var loginFailure: LoginItemError?
    @Published var accessibilityStatus = ""
    @Published var automationStatus = ""
    @Published var busy = false
    @Published var homeShortcutStatus = ""
    @Published var quickCommandShortcutStatus = ""
    private var homeShortcut: HomeShortcutController!
    private var quickCommandShortcut: QuickCommandShortcutController!
    private var fixtureHotKey: FixtureHomeHotKeyService?
    var fixtureQuickHotKey: FixtureHomeHotKeyService?
    private var journalTimer: Timer?
    private var deadlineTimer: Timer?
    private var hookDirectoryWatcher: DispatchSourceFileSystemObject?
    private var hookFileWatcher: DispatchSourceFileSystemObject?
    private var hookDirectoryFD: Int32 = -1
    private var hookFileFD: Int32 = -1
    private var lastObservedActivityAt = Date.distantPast
    private var currentJournalInterval: TimeInterval = 0
    private var polling = false
    private var tickRequested = false
    private var tickScheduled = false
    private var focusMonitor: ForegroundFocusMonitor?
    private var crossDisplayClickMonitor: Any?
    private var displaySettleTimer: Timer?
    private var crossDisplayFollowUpTimer: Timer?
    private var pendingClickDisplay: (id: String, until: TimeInterval)?
    private var recentActivationUntil: TimeInterval = 0
    private var lastDisplaySnapshot: ForegroundDisplaySnapshot?
    private var cachedHoldValidation: (anchorID: String, valid: Bool?, checkedAt: TimeInterval)?
    private var statusBar: StatusBarController?
    var appearanceMenuBarIcon: NSImage? { statusBar?.iconImage }
    let performanceMonitor = PerformanceMonitor()
    func refreshAppearanceStatusBar() { statusBar?.refresh() }
    private var retainedAnchor: ReturnAnchor?
    private(set) var sourceBadgeAnchor: ReturnAnchor?
    private var _sourceBadgeOpacity: CGFloat = 0
    var sourceBadgeOpacity: CGFloat {
        get {
            if let panel, panel.surface.isFadingSourceBadge() {
                return panel.surface.presentedSourceBadgeOpacity()
            }
            return _sourceBadgeOpacity
        }
        set { _sourceBadgeOpacity = newValue }
    }
    func setPerformanceBadge(_ opacity: CGFloat?) {
        guard demo else { return }
        if let opacity { if sourceBadgeAnchor == nil { sourceBadgeAnchor = fixtureAnchor() }; sourceBadgeOpacity = opacity }
        else { sourceBadgeAnchor = nil; sourceBadgeOpacity = 0 }
    }
    private var badgeFadeTimer: Timer?
    private var badgeFadeGeneration = 0
    var panel: CompanionPanel!
    var interactionPanel: CompanionInteractionPanel?
    var interactionSourceTask: Task<ReturnAnchor?, Never>?
    var interactionIsFeedback = false
    var quickCommandOpen = false
    var quickCommandKeyMonitor: Any?
    var settingsWindow: NSWindow?
    private var currentDisplay: String?
    private var feedbackGeneration = 0
    private var responseGeneration = 0
    private var demoSoundCount = 0

    override init() {
        PerformanceWork.stage("init.begin")
        smoke = CommandLine.arguments.contains("--smoke") || CommandLine.arguments.contains("--capability-smoke") || CommandLine.arguments.contains("--interaction-smoke") || CommandLine.arguments.contains("--lounge-check") || CommandLine.arguments.contains("--lounge-live-check")
        demo = smoke || CommandLine.arguments.contains("--demo")
        let preview = Bundle.main.object(forInfoDictionaryKey: "CharAppearancePreview") as? Bool == true
        let directory = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("Char-fixture-\(UUID().uuidString)")
            : preview ? Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Profile")
            : CharSettingsStore.defaultFileURL.deletingLastPathComponent()
        store = CharSettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        companionPreferencesURL = directory.appendingPathComponent("companion.json")
        pluginStore = try? IntegrationPluginStore(directory: directory.appendingPathComponent("integrations"),
            bundledPackages: (Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.resourceURL : nil).map {
                [
                    "Integrations/claude-code.charintegration",
                    "Integrations/codex-cli.charintegration",
                    "Integrations/codex-desktop-feedback.charintegration",
                    "Integrations/deepseek-desktop.charintegration",
                    "Integrations/kimi-cli.charintegration",
                    "Integrations/kimi-desktop.charintegration",
                    "Integrations/pi.charintegration"
                ].map($0.appendingPathComponent)
            } ?? [])
        PerformanceWork.stage("init.plugins")
        let uiImages = DecodedImageCache(budget:2*1024*1024)
        interfaceImages = uiImages
        let bundledSkins: [URL] = demo ? [] : (Bundle.main.resourceURL.map {
            [$0.appendingPathComponent("Skins/feibi.charpet")].filter { FileManager.default.fileExists(atPath: $0.path) }
        } ?? [])
        skinStore = try? PetSkinStore(
            directory: directory.appendingPathComponent("skins"),
            bundledPackageURLs: bundledSkins,
            interfaceImages: uiImages
        )
        presetStore = try? AppearancePresetStore(directory: directory.appendingPathComponent("presets"))
        PerformanceWork.stage("init.skins")
        let loaded: CharSettings
        let loadMessage: String
        do { loaded = try store.load(); loadMessage = "" }
        catch { loaded = CharSettings(); loadMessage = (loaded.language == .chinese ? "无法读取设置：" : "Could not load preferences: ") + error.localizedDescription }
        let initialSettings = demo ? CharSettings(filterSeconds: 0, launchAtLogin: false) : loaded
        settings = initialSettings
        let engine = AttentionRouter(settings: initialSettings)
        router = engine
        snapshot = engine.snapshot
        platform = demo ? nil : MacOSPlatform()
        login = demo ? nil : LoginItemController()
        worker = demo ? nil : ObservationWorker()
        loungeBridge = demo ? nil : LoungeBridgeConfiguration.executablePath().map { ExecutableLoungeBridge(executablePath: $0) }
        super.init()
        PerformanceWork.stage("init.services")
        if smoke {
            let service = FixtureHomeHotKeyService()
            fixtureHotKey = service
            homeShortcut = HomeShortcutController(service: service) { [weak self] in self?.returnHome() }
            let quickService = FixtureHomeHotKeyService()
            fixtureQuickHotKey = quickService
            quickCommandShortcut = QuickCommandShortcutController(service: quickService) { [weak self] in self?.toggleQuickCommand() }
        } else {
            homeShortcut = HomeShortcutController { [weak self] in self?.returnHome() }
            quickCommandShortcut = QuickCommandShortcutController { [weak self] in self?.toggleQuickCommand() }
        }
        setupMessage = loadMessage
        if let pluginStore { pluginEntries = pluginStore.entries }
        else { setupSection = "plugins"; setupMessage = localized("插件目录无法加载；请检查本地配置。", "Could not load plugin directory.") }
        platform?.configure(plugins: pluginEntries.filter(\.enabled).map(\.plugin))
        // Sync lightweight skin/preset metadata now; full refreshSkins() runs once panel is ready in start().
        skins = skinStore?.skins ?? []
        selectedSkinID = skinStore?.selectedSkin.id ?? "char.default"
        selectedThemeID = skinStore?.selectedTheme ?? ""
        slotSelection = skinStore?.slotSelection ?? AppearanceSlotSelection()
        appearanceOverrides = skinStore?.overrides ?? AppearanceOverrides()
        presets = presetStore?.presets ?? []
        activePresetID = presetStore?.activePresetID
        migrateLegacyAttentionAudioIfNeeded()
        if let data = try? Data(contentsOf: companionPreferencesURL),
           let saved = try? JSONDecoder().decode(CompanionPreferences.self, from: data) {
            companionPreferences = saved; petPlacement = saved.placement; petSize = saved.petSize; bubbleDistance = saved.bubbleDistance
        }
        PerformanceWork.stage("init.complete")
    }

    func start() {
        PerformanceWork.stage("start.begin")
        installMemoryPressureHandling()
        performanceMonitor.targets = { [weak self] in self?.performanceTargets() ?? [] }
        prepareDocumentationDemo()
        initializeCapabilityHost()
        PerformanceWork.stage("start.capabilities")
        panel = CompanionPanel(runtime: self)
        refreshSkins()
        migrateLegacyAttentionAudioIfNeeded()
        place(on: NSScreen.main ?? NSScreen.screens.first, animated: false)
        panel.orderFrontRegardless()
        statusBar = StatusBarController(runtime: self)
        installDesktopTracking()
        PerformanceWork.stage("start.windows")
        if demo {
            if CommandLine.arguments.contains("--documentation-demo") { injectDocumentationFixtures() }
            else { injectFixtures() }
        }
        else {
            refreshStatus()
            if settings.launchAtLogin && canManageLoginAtLogin {
                do {
                    _ = try login?.setEnabled(true)
                    loginFailure = nil
                } catch {
                    loginFailure = (error as? LoginItemError) ?? .failed(error.localizedDescription)
                }
                refreshStatus()
            }
        }
        observationGeneration.configure(enabled: enabledWorkEnds, externallyMonitored: externallyMonitoredWorkEnds, at: Date())
        let initialConfiguration = observationGeneration
        quickCommandShortcut.setEnabled(settings.quickCommandEnabled)
        refreshQuickCommandShortcutStatus()
        installHookStreamWatchers()
        Task {
            await worker?.configure(initialConfiguration)
            await worker?.start()
            PerformanceWork.stage("start.observation-baseline")
            if self.loungeBridge != nil { self.scheduleLoungePoll() }
            self.lastObservedActivityAt = Date()
            self.reconcileObservationTimers()
            self.scheduleObservationTick()
        }
        if smoke {
            Task {
                try? await Task.sleep(nanoseconds: 400_000_000)
                await runSmoke()
            }
        }
    }

    private func injectFixtures() {
        let now = Date()
        var events: [ObservationEvent] = []
        for (index, end) in WorkEnd.allCases.enumerated() {
            for number in 0..<2 {
                events.append(ObservationEvent(key: SessionKey(workEnd: end, nativeID: "fixture-\(index)-\(number)"),
                    target: SessionTarget(bundleIdentifier: "fixture-only"),
                    timestamp: now, state: .stopped(number == 0 ? (end == .codexDesktop ? .approval : .question) : .turnEnded)))
            }
        }
        router.ingest(events)
        router.advance(to: now)
        let past = ObservationEvent(key: SessionKey(workEnd: .codexCLI, nativeID: "fixture-1-0"),
            target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"), timestamp: now.addingTimeInterval(0.01), state: .running)
        let pastSecond = ObservationEvent(key: SessionKey(workEnd: .codexCLI, nativeID: "fixture-1-1"),
            target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"), timestamp: now.addingTimeInterval(0.01), state: .running)
        router.ingest([past, pastSecond])
        publish()
    }

    func stopMonitoring() {
        journalTimer?.invalidate(); journalTimer = nil
        deadlineTimer?.invalidate(); deadlineTimer = nil
        displaySettleTimer?.invalidate(); displaySettleTimer = nil
        crossDisplayFollowUpTimer?.invalidate(); crossDisplayFollowUpTimer = nil
        focusMonitor?.stop(); focusMonitor = nil
        if let crossDisplayClickMonitor {
            NSEvent.removeMonitor(crossDisplayClickMonitor)
            self.crossDisplayClickMonitor = nil
        }
        hookFileWatcher?.cancel(); hookFileWatcher = nil
        hookDirectoryWatcher?.cancel(); hookDirectoryWatcher = nil
        quickCommandShortcut.setEnabled(false)
        homeShortcut.updateHold(false)
        panel?.surface.dispose()
    }

    private func hookEventsURL() -> URL {
        if demo {
            return store.fileURL.deletingLastPathComponent().appendingPathComponent("harness-hooks.jsonl")
        }
        if let custom = ProcessInfo.processInfo.environment["CHAR_HOOK_EVENTS"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Char/harness-hooks.jsonl")
    }

    private func installHookStreamWatchers() {
        guard !demo else { return }
        let fileURL = hookEventsURL().resolvingSymlinksInPath()
        let dirURL = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        if hookDirectoryWatcher == nil {
            let dirFD = open(dirURL.path, O_EVTONLY)
            if dirFD >= 0 {
                hookDirectoryFD = dirFD
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: dirFD,
                    eventMask: [.write, .rename, .delete],
                    queue: .main
                )
                source.setEventHandler { [weak self] in
                    guard let self else { return }
                    self.armHookFileWatcher(at: fileURL)
                    self.scheduleObservationTick()
                }
                source.setCancelHandler { close(dirFD) }
                hookDirectoryWatcher = source
                source.resume()
            }
        }
        armHookFileWatcher(at: fileURL)
    }

    private func armHookFileWatcher(at fileURL: URL) {
        if hookFileWatcher != nil {
            if hookFileFD >= 0 {
                var info = stat()
                var pathInfo = stat()
                if fstat(hookFileFD, &info) == 0, stat(fileURL.path, &pathInfo) == 0,
                   info.st_ino == pathInfo.st_ino, info.st_dev == pathInfo.st_dev {
                    return
                }
            }
            hookFileWatcher?.cancel()
            hookFileWatcher = nil
            hookFileFD = -1
        }
        let fd = open(fileURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        hookFileFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                self.hookFileWatcher?.cancel()
                self.hookFileWatcher = nil
                self.hookFileFD = -1
                self.armHookFileWatcher(at: fileURL)
            }
            self.scheduleObservationTick()
        }
        source.setCancelHandler { close(fd) }
        hookFileWatcher = source
        source.resume()
    }

    func reconcileObservationTimers() {
        scheduleRouterDeadline()
        let needsLocalPoll = !observationGeneration.localEnabled.isEmpty || loungeBridge != nil ||
            pluginEntries.contains { $0.enabled && $0.plugin.adapter?.capabilities.contains(.monitor) == true && $0.plugin.workEnd.map { !externallyMonitoredWorkEnds.contains($0) } == true }
        guard needsLocalPoll else {
            journalTimer?.invalidate(); journalTimer = nil; currentJournalInterval = 0
            return
        }
        let hasActiveWork = snapshot.bubbles.contains { $0.runningCount > 0 || $0.pendingCount > 0 } ||
            Date().timeIntervalSince(lastObservedActivityAt) < 15
        let desiredInterval: TimeInterval = demo ? 0.5 : (hasActiveWork ? 0.5 : 2.0)
        guard journalTimer == nil || abs(currentJournalInterval - desiredInterval) > 0.05 else { return }
        journalTimer?.invalidate()
        currentJournalInterval = desiredInterval
        let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleObservationTick() }
        }
        timer.tolerance = desiredInterval >= 2.0 ? 0.3 : 0.08
        RunLoop.main.add(timer, forMode: .common)
        journalTimer = timer
    }

    private func scheduleRouterDeadline() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        guard let next = router.nextDeadline else { return }
        let delay = max(0.015, next.timeIntervalSinceNow)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleObservationTick() }
        }
        timer.tolerance = min(0.05, delay * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        deadlineTimer = timer
    }

    func scheduleObservationTick() {
        tickRequested = true
        guard !tickScheduled, !polling, !busy else { return }
        tickScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.tickScheduled = false
            await self.tick()
        }
    }
    private func tick() async {
        reloadPlugins()
        guard !polling, !busy else { return }
        polling = true
        tickRequested = false
        defer { polling = false; if tickRequested { scheduleObservationTick() } }
        let batch = await worker?.poll()
        let drainedPluginEvents = capabilityHost?.drainEvents() ?? []
        if loungeBridge != nil { scheduleLoungePoll() }
        refreshCapabilityHealth()
        if Date() >= nextCapabilityRetry, pluginEntries.contains(where: {
            $0.enabled && $0.plugin.adapter?.capabilities.contains(.monitor) == true &&
            $0.plugin.workEnd.map { !externallyMonitoredWorkEnds.contains($0) } == true
        }) { configureCapabilityHost() }
        let events = batch.map { batch in batch.events.filter { observationGeneration.accepts($0.key.workEnd, from: batch.configuration) } } ?? []
        let monitorStarts = capabilityHost?.monitoringStartedAt ?? [:]
        let pluginEvents = drainedPluginEvents.filter { observationGeneration.acceptsPlugin($0, monitoringStartedAt: monitorStarts[$0.key.workEnd]) }
        if !events.isEmpty || !pluginEvents.isEmpty { lastObservedActivityAt = Date() }
        router.ingest((events + pluginEvents).sorted { $0.timestamp < $1.timestamp }) // A complete sleep/wake batch precedes any focus or time advancement.
        if let host = capabilityHost {
            router.invalidateFeedbackInstances(host.interactionInstances)
            for request in host.drainFeedbackRequests() where enabledWorkEnds.contains(request.occurrence.key.workEnd) {
                router.receiveFeedback(request)
                if !effectiveSettings.inlineFeedbackEnabled {
                    host.handoffFeedback(for: request.occurrence.key, requestID: request.requestID)
                }
            }
        }
        refreshCapabilityHealth()
        if batch?.hasPendingData == true || capabilityHost?.hasPendingData == true {
            // Preserve complete wake-batch semantics without holding the UI executor.
            tickRequested = true
            return
        }
        if let window = router.snapshot.inlineWindow, !window.submitting {
            let request = window.request
            let valid = try? await capabilityHost?.validateFeedback(request)
            if valid != true, router.snapshot.inlineWindow?.request == request,
               router.snapshot.inlineWindow?.submitting != true { router.failFeedback(request, recovered: valid == false) }
        }
        if let platform {
            var sourceActive = false
            if let anchor = router.snapshot.hold?.anchor {
                let foregroundApp = WorkspaceRuntime().foregroundApplication()
                let isAnchorFrontmost = foregroundApp?.bundleIdentifier == anchor.bundleIdentifier
                let nowUptime = ProcessInfo.processInfo.systemUptime
                let isCacheFresh = !isAnchorFrontmost &&
                    cachedHoldValidation?.anchorID == anchor.id &&
                    nowUptime - (cachedHoldValidation?.checkedAt ?? 0) < 2.5
                let anchorValid: Bool?
                if isCacheFresh, let cached = cachedHoldValidation {
                    anchorValid = cached.valid
                } else {
                    let state = await originState(anchor)
                    anchorValid = state.valid
                    sourceActive = state.active
                    cachedHoldValidation = (anchor.id, state.valid, nowUptime)
                }
                if anchorValid == false { router.invalidateAnchor(id: anchor.id); cachedHoldValidation = nil }
            } else {
                cachedHoldValidation = nil
            }
            var focus = platform.focusContext(for: nil)
            if sourceActive { focus.sourceAnchorID = router.snapshot.hold?.anchor.id }
            // No other await may age this keyboard-focus proof before the router consumes it.
            focus.exactSession = await exactCapabilityFocus()
            if let exact = focus.exactSession {
                capabilityHost?.handoffFeedback(for: exact)
            }
            let verifiedAt = Date()
            router.updateFocus(focus, at: verifiedAt)
        } else { router.advance(to: Date()) }
        publish()
    }

    private func scheduleLoungePoll() {
        guard let bridge = loungeBridge, !loungePollInFlight, loungeVisitsInFlight.isEmpty, Date() >= nextLoungePollAt else { return }
        loungePollInFlight = true
        Task { [weak self] in
            let result = await bridge.list()
            guard let self else { return }
            self.loungePollInFlight = false
            switch result {
            case let .success(notices):
                let transition = self.loungePollBackoff.recordSuccess()
                self.nextLoungePollAt = Date().addingTimeInterval(transition.retryDelay)
                if let notice = transition.terminalNotice {
                    FileHandle.standardError.write(Data((notice + "\n").utf8))
                }
                guard !self.busy, self.loungeVisitsInFlight.isEmpty else { return }
                let now = Date()
                if self.router.syncLoungeNotices(notices, at: now) {
                    self.router.advance(to: now)
                    self.publish()
                }
            case let .failure(error):
                let transition = self.loungePollBackoff.recordFailure(error)
                self.nextLoungePollAt = Date().addingTimeInterval(transition.retryDelay)
                if let notice = transition.terminalNotice {
                    FileHandle.standardError.write(Data((notice + "\n").utf8))
                }
            }
        }
    }

    func visit(_ workEnd: WorkEnd) {
        guard !busy else { return }
        if workEnd.isLoungeManaged {
            let choices = router.loungeVisitChoices()
            if choices.count == 1, let selected = choices.first {
                closeInteraction()
                if let request = router.openFeedback(for: selected.key) { openInlineFeedback(request, selected: selected) }
                else { performVisit(selected) }
                return
            }
            guard choices.count > 1 else { return }
            closeInteraction()
            interactionSourceTask = beginVisitSourceCapture()
            let refreshed = router.loungeVisitChoices()
            guard refreshed.count > 1 else {
                discardInteractionSource(); visit(workEnd); return
            }
            let content = SessionChoicesView(choices: refreshed, label: { choice in
                LoungeChoiceFormatting.title(for: choice, among: refreshed)
            }, detail: { choice in
                LoungeChoiceFormatting.harness(for: choice)
            }, state: { [weak self] choice in
                guard let self else { return "" }
                if case let .stopped(reason) = choice.state { return self.localizedTitle(reason) }
                return self.localized("等待确认", "Confirming")
            }, select: { [weak self] choice in self?.performVisit(choice, usingPanelSource: true) }, layoutChanged: { [weak self] in
                DispatchQueue.main.async { [weak self] in self?.interactionPanel?.fitContent() }
            })
            showInteraction(content: content, workEnd: workEnd, width: 340, height: 320)
            return
        }
        if let selected = router.defaultVisit(for: workEnd) {
            closeInteraction()
            if let request = router.openFeedback(for: selected.key) { openInlineFeedback(request, selected: selected) }
            else { performVisit(selected) }
            return
        }
        let candidates = router.visitCandidates(for: workEnd)
        guard candidates.count > 1 else { return }
        closeInteraction()
        interactionSourceTask = beginVisitSourceCapture()
        let choices = router.visitCandidates(for: workEnd)
        guard choices.count > 1, router.nextVisit(for: workEnd) == nil else {
            discardInteractionSource(); visit(workEnd); return
        }
        let names = Dictionary(grouping: choices, by: \.name)
        let content = SessionChoicesView(choices: choices, label: { choice in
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
        showInteraction(content: content, workEnd: workEnd, width: 340, height: 320)
    }

    func beginPrePanelOriginCapture() -> Task<ReturnAnchor?, Never> {
        if demo { let anchor = fixtureAnchor(); return Task { anchor } }
        return beginOriginCapture()
    }

    func beginVisitSourceCapture() -> Task<ReturnAnchor?, Never> {
        guard !isHoldPinned, effectiveOriginPolicy != .disabled, router.snapshot.hold == nil || effectiveOriginPolicy == .latest else { return Task { nil } }
        if demo { let anchor = fixtureAnchor(); return Task { anchor } }
        return beginOriginCapture()
    }
    func captureVisitSource() async -> ReturnAnchor? { await beginVisitSourceCapture().value }

    func performVisit(_ selected: SessionVisit, usingPanelSource: Bool = false) {
        let isLounge = selected.key.workEnd.isLoungeManaged
        if isLounge {
            guard !loungeVisitsInFlight.contains(selected.key) else { return }
        } else {
            guard !busy else { return }
        }
        guard router.visitRequest(for: selected.key) != nil || (selected.occurrence != nil && router.nextVisit(for: selected.key.workEnd)?.occurrence == selected.occurrence) else {
            closeInteraction(); return
        }
        let panelSource = usingPanelSource ? interactionSourceTask : nil
        if usingPanelSource { interactionSourceTask = nil }
        closeInteraction()
        navigationGeneration += 1
        let visitGeneration = navigationGeneration
        if isLounge {
            loungeVisitsInFlight.insert(selected.key)
        } else {
            busy = true
        }
        Task {
            let source = usingPanelSource ? await panelSource?.value : await captureVisitSource()
            guard router.visitRequest(for: selected.key) != nil ||
                  (selected.occurrence != nil && router.nextVisit(for: selected.key.workEnd)?.occurrence == selected.occurrence) else {
                if let source { releaseOrigin(source) }
                if isLounge { loungeVisitsInFlight.remove(selected.key) } else { busy = false }
                publish(); return
            }
            capabilityHost?.handoffFeedback(for: selected.key)
            let outcome = await visitCapability(selected.key.workEnd, nativeID: selected.key.nativeID, target: selected.target)
            if outcome != .unavailable {
                recentActivationUntil = ProcessInfo.processInfo.systemUptime + 0.5
                focusMonitor?.refreshNow(source: .activation)
            }
            let isLatestNavigation = navigationGeneration == visitGeneration
            if outcome != .unavailable { panel.surface.dismissFeedback(for: selected.key.workEnd) }
            if isLatestNavigation {
                router.completeVisit(selected, outcome: outcome, sourceAnchor: source, at: Date())
                if let source, router.snapshot.hold?.anchor.id != source.id { releaseOrigin(source) }
            } else {
                if let source { releaseOrigin(source) }
                router.completeVisit(selected, outcome: outcome, sourceAnchor: nil, at: Date(), preserveNavigationFeedback: true)
            }
            if isLounge {
                loungeVisitsInFlight.remove(selected.key)
            } else {
                busy = false
            }
            publish()
            if isLatestNavigation { scheduleFeedbackClear() }
        }
    }

    func ignore(_ workEnd: WorkEnd) { router.ignoreNext(for: workEnd); publish() }

    var isHoldPinned: Bool { snapshot.hold?.isPinned == true }

    func togglePinOrigin() {
        guard !busy else { return }
        if isHoldPinned {
            _ = router.setHoldPinned(false)
            publish()
            return
        }
        if snapshot.hold != nil {
            _ = router.setHoldPinned(true)
            publish()
            return
        }
        let capture = beginPrePanelOriginCapture()
        Task {
            guard let anchor = await capture.value else { return }
            if !router.pinOrigin(anchor) {
                releaseOrigin(anchor)
            }
            publish()
        }
    }

    func retryQuickCommandShortcut() { quickCommandShortcut.retry(); refreshQuickCommandShortcutStatus() }
    func refreshQuickCommandShortcutStatus() {
        let next: String
        switch quickCommandShortcut.status {
        case .inactive:
            next = settings.quickCommandEnabled ? localized("Ctrl+Shift+B 未激活", "Ctrl+Shift+B inactive") : localized("快速指挥环已关闭", "Quick Command disabled")
        case .registered:
            next = smoke ? localized("演示：Ctrl+Shift+B 快速指挥", "Fixture: Ctrl+Shift+B ready") : localized("Ctrl+Shift+B 已就绪", "Ctrl+Shift+B ready")
        case let .failed(code):
            next = localized("Ctrl+Shift+B 注册失败（\(code)）", "Ctrl+Shift+B failed (\(code))")
        }
        if quickCommandShortcutStatus != next { quickCommandShortcutStatus = next }
    }

    func clearPluginDiagnostics(_ id: String) {
        capabilityHost?.clearDiagnostics(for: id)
        pluginDiagnostics = capabilityHost?.diagnostics ?? [:]
    }

    func savePluginConfiguration(_ id: String, values: [String: String]) {
        do {
            try pluginStore?.setConfiguration(values, for: id)
            reloadPlugins()
        } catch {
            setupSection = "plugins"
            setupMessage = localized("无法保存插件配置：\(error)", "Could not save plugin configuration: \(error)")
        }
    }

    func returnHome() {
        guard router.snapshot.hold != nil else { return }
        petClicked()
    }
    func retryHomeShortcut() { homeShortcut.retry(); refreshHomeShortcutStatus() }
    func refreshHomeShortcutStatus() {
        let next: String
        switch homeShortcut.status {
        case .inactive: next = localized("Ctrl+B 未启用", "Ctrl+B inactive")
        case .registered: next = smoke ? localized("演示：Ctrl+B 回城", "Fixture: Ctrl+B return") : localized("Ctrl+B 已注册，可回城", "Ctrl+B ready")
        case let .failed(code): next = localized("Ctrl+B 注册失败（\(code)）", "Ctrl+B registration failed (\(code))")
        }
        if homeShortcutStatus != next { homeShortcutStatus = next }
    }
    func petClicked() {
        guard !busy else { return }
        guard let anchor = router.snapshot.hold?.anchor else {
            responseGeneration += 1
            let generation = responseGeneration
            panel.surface.pressFeedback()
            panel.surface.pet.responding = true
            panel.surface.pet.needsDisplay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                guard let self, generation == self.responseGeneration else { return }
                self.panel.surface.pet.responding = false; self.panel.surface.pet.needsDisplay = true
            }
            return
        }
        navigationGeneration += 1
        busy = true
        panel.surface.returnFeedback()
        appearanceEvent("return")
        Task {
            let outcome = await returnToOrigin(anchor)
            if outcome != .unavailable {
                recentActivationUntil = ProcessInfo.processInfo.systemUptime + 0.5
                focusMonitor?.refreshNow(source: .activation)
            }
            router.completeReturn(outcome: outcome)
            busy = false; publish(); scheduleFeedbackClear()
        }
    }

    func endHold() { router.endHold(); publish() }
    func toggleMute() { settings.soundEnabled.toggle(); saveSettings() }
    func saveSettings() {
        settings = settings.normalized()
        if !settings.soundEnabled { audio.stop(); appearanceAudioRevision += 1 }
        if !effectiveSettings.inlineFeedbackEnabled {
            for request in router.pendingFeedbackRequests {
                capabilityHost?.handoffFeedback(for: request.occurrence.key, requestID: request.requestID)
            }
        }
        platform?.configure(
            plugins: pluginEntries.filter(\.enabled).map(\.plugin),
            preciseTabbit: settings.preciseTabbitReturnEnabled,
            preciseVSCode: settings.preciseVSCodeReturnEnabled
        )
        if let anchor = router.snapshot.hold?.anchor,
           anchor.accuracy == .exact && capabilityOrigins[anchor.id] == nil && platform?.isAnchorValid(anchor) == false {
            router.endHold()
        }
        quickCommandShortcut.setEnabled(settings.quickCommandEnabled)
        refreshQuickCommandShortcutStatus()
        router.updateSettings(effectiveSettings)
        do { try store.save(settings) } catch { setupSection = "general"; setupMessage = error.localizedDescription }
        publish(forceRefresh: true)
    }
    func setLogin(_ enabled: Bool) {
        guard !demo else { return }
        do {
            _ = try login?.setEnabled(enabled)
            settings.launchAtLogin = enabled
            loginFailure = nil
            saveSettings()
        } catch {
            loginFailure = (error as? LoginItemError) ?? .failed(error.localizedDescription)
        }
        refreshStatus()
    }
    func requestAccessibility() {
        guard !demo else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refreshStatus()
    }
    func requestAutomation() {
        guard let platform else { return }
        Task { _ = await platform.requestTabbitAutomationPermission(); refreshStatus() }
    }
    func chooseAudio(group: AttentionPresentationGroup = .interaction) {
        guard !demo else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false; picker.allowsMultipleSelection = false
        picker.allowedContentTypes = [.audio]
        picker.title = localized("选择音频", "Choose audio")
        picker.prompt = localized("选择", "Choose")
        if picker.runModal() == .OK, let path = picker.url?.path {
            guard NSSound(contentsOfFile: path, byReference: true) != nil else {
                setupSection = "attention"; setupMessage = localized("无法播放所选音频。", "The selected audio file cannot be played by macOS."); return
            }
            settings.attentionAudioPaths[group.rawValue] = path; saveSettings()
        }
    }
    func refreshStatus() {
        guard !demo else {
            loginStatus = localized("演示：启动状态不变", "Fixture: login unchanged")
            accessibilityStatus = localized("演示：不检查权限", "Fixture: permissions unchecked")
            automationStatus = localized("演示：无自动化", "Fixture: automation inactive")
            return
        }
        switch login?.status {
        case .enabled: loginStatus = localized("已启用", "Enabled")
        case .disabled: loginStatus = localized("已停用", "Disabled")
        case .requiresApproval: loginStatus = localized("需在登录项中批准", "Approval needed in Login Items")
        case let .unavailable(reason): loginStatus = reason.message(language: settings.language)
        case nil: loginStatus = localized("不可用", "Unavailable")
        }
        accessibilityStatus = AXIsProcessTrusted() ? localized("已授权", "Authorized") : localized("未授权（可选）", "Not authorized (optional)")
        switch platform?.tabbitAutomationStatus() {
        case .authorized: automationStatus = localized("已授权", "Authorized")
        case .needsConsent: automationStatus = localized("需要授权", "Permission needed")
        case .denied: automationStatus = localized("已拒绝，请检查自动化权限", "Denied — check Automation settings")
        default: automationStatus = localized("不可用", "Unavailable")
        }
    }
    func showSettings(section: String? = nil) {
        if let section, !section.isEmpty {
            settings.selectedSettingsSection = section
        }
        refreshStatus()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.minSize = NSSize(width: 780, height: 560)
            window.title = localized("Char 设置", "Char Settings")
            window.collectionBehavior = [.fullScreenNone]
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(runtime: self))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        // Release the hosting view and its preview clock when settings close.
        window.contentView = nil
        settingsWindow = nil
    }

    private func fixtureAnchor() -> ReturnAnchor {
        ReturnAnchor(id: "fixture-wechat", bundleIdentifier: MacOSPlatform.wechatBundleID, token: "fixture-only", accuracy: .application)
    }
    func publish(forceRefresh: Bool = false) {
        let next = router.snapshot
        if interactionIsFeedback, next.inlineWindow == nil { closeInteraction() }
        let changed = snapshot != next
        if let old = retainedAnchor, old.id != next.hold?.anchor.id { releaseOrigin(old) }
        if let anchor = next.hold?.anchor {
            badgeFadeGeneration += 1
            badgeFadeTimer?.invalidate(); badgeFadeTimer = nil
            panel?.surface.cancelBadgeFadeOut()
            sourceBadgeAnchor = anchor; sourceBadgeOpacity = 1
        } else if let old = retainedAnchor {
            fadeSourceBadge(old)
        }
        retainedAnchor = next.hold?.anchor
        if snapshot != next {
            let previous = snapshot
            snapshot = next
            for bubble in next.bubbles where previous.bubbles.first(where: { $0.workEnd == bubble.workEnd }) != bubble {
                let state = bubble.head.flatMap { $0.isPast ? nil : $0.reason.rawValue } ?? (bubble.pendingCount > 0 ? "pending" : "running")
                appearanceEvent("attention",workEnd: bubble.workEnd.rawValue,state: state)
            }
        }
        homeShortcut.updateHold(next.hold != nil)
        refreshHomeShortcutStatus()
        refreshQuickCommandShortcutStatus()
        reconcileObservationTimers()
        if changed || forceRefresh { panel?.surface.refresh(); statusBar?.refresh() }
        let effects = router.drainEffects()
        if demo && settings.soundEnabled { demoSoundCount += effects.filter { $0.notices.contains(where: \.audible) }.count }
        for notice in effects.flatMap(\.notices) {
            let eventName = notice.stage == .initial ? "attentionNotified" : "attentionEscalated"
            panel?.surface.emitAttentionParticleBurst(eventName, workEnd: notice.occurrence.key.workEnd)
            appearanceEvent(eventName,
                            workEnd: notice.occurrence.key.workEnd.rawValue, state: notice.reason.rawValue,
                            metadata: ["notificationID": notice.occurrence.id, "reason": notice.reason.rawValue,
                                       "group": notice.group.rawValue, "stage": notice.stage.rawValue],
                            allowSound: notice.audible)
        }
        if !demo {
            audio.enqueue(effects.filter { $0.notices.contains(where: \.audible) }.map { effect in
                let group = effect.notices[0].group
                return CompanionAudio.Request(notices: effect.notices.filter(\.audible), resolve: { [weak self] in self?.attentionSound(group) },
                    isValid: { [weak self] notice in
                        guard let self, self.settings.soundEnabled else { return false }
                        return self.snapshot.bubbles.flatMap(\.items).contains { !$0.isPast && $0.occurrence == notice.occurrence && $0.reason == notice.reason }
                    })
            })
        }
    }

    private func fadeSourceBadge(_ anchor: ReturnAnchor) {
        badgeFadeTimer?.invalidate(); badgeFadeTimer = nil
        sourceBadgeAnchor = anchor; sourceBadgeOpacity = 1
        badgeFadeGeneration += 1
        let generation = badgeFadeGeneration
        panel?.surface.beginBadgeFadeOut(duration: 0.18) { [weak self] in
            guard let self, generation == self.badgeFadeGeneration else { return }
            self.sourceBadgeOpacity = 0
            self.sourceBadgeAnchor = nil
            self.panel?.surface.pet.needsDisplay = true
        }
    }

    private func scheduleFeedbackClear() {
        feedbackGeneration += 1
        let generation = feedbackGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self, generation == self.feedbackGeneration else { return }
            self.router.clearNavigationFeedback(); self.publish()
        }
    }

    func setPetSize(_ size: Double) {
        companionPreferences.setSize(size)
        petSize = companionPreferences.petSize
        skinStore?.releaseImageCache()
        if let screen = panel.screen ?? NSScreen.main {
            position(on: screen, center: companionPreferences.center(in: screen.visibleFrame), placement: petPlacement, animated: false)
        }
        panel.surface.refresh()
        saveCompanionPreferences()
    }
    private func installMemoryPressureHandling() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
        source.setEventHandler { [weak self] in
            self?.skinStore?.releaseImageCache(); self?.interfaceImages.removeAll()
            self?.panel?.surface.pet.releasePetArtworkCache()
        }
        source.resume(); memoryPressure = source
    }
    func showPet() { panel.orderFrontRegardless() }
    func setBubbleDistance(_ distance: Double) {
        companionPreferences.setBubbleDistance(distance)
        bubbleDistance = companionPreferences.bubbleDistance
        panel.surface.refresh()
        saveCompanionPreferences()
    }
    func resetBubbleDistance() {
        companionPreferences.resetBubbleDistance()
        bubbleDistance = companionPreferences.bubbleDistance
        panel.surface.refresh()
        saveCompanionPreferences()
    }
    func setBubbleLimit(_ limit: Int?) {
        companionPreferences.setBubbleLimit(limit)
        panel.surface.refresh()
        saveCompanionPreferences()
    }
    private func installDesktopTracking() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(workspaceActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        guard !demo else { return }
        let monitor = ForegroundFocusMonitor { [weak self] snapshot in
            self?.handleForegroundDisplaySnapshot(snapshot)
        }
        focusMonitor = monitor
        monitor.start()
        if crossDisplayClickMonitor == nil {
            crossDisplayClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, NSScreen.screens.count > 1, let panel = self.panel else { return }
                    let point = NSEvent.mouseLocation
                    guard !panel.frame.contains(point),
                          self.interactionPanel?.frame.contains(point) != true,
                          let clickedScreen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
                          let clickedID = Optional(self.displayKey(clickedScreen)),
                          clickedID != self.currentDisplay else { return }
                    self.pendingClickDisplay = (clickedID, ProcessInfo.processInfo.systemUptime + 0.65)
                    self.focusMonitor?.refreshNow(source: .activation)
                    self.scheduleCrossDisplayFollowUps(targetDisplayID: clickedID)
                }
            }
        }
    }
    private func scheduleCrossDisplayFollowUps(targetDisplayID: String) {
        crossDisplayFollowUpTimer?.invalidate()
        let first = Timer(timeInterval: 0.035, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.currentDisplay != targetDisplayID else { return }
                self.focusMonitor?.refreshNow(source: .activation)
                let second = Timer(timeInterval: 0.06, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.currentDisplay != targetDisplayID else { return }
                        self.focusMonitor?.refreshNow(source: .activation)
                    }
                }
                RunLoop.main.add(second, forMode: .common)
                self.crossDisplayFollowUpTimer = second
            }
        }
        RunLoop.main.add(first, forMode: .common)
        crossDisplayFollowUpTimer = first
    }
    @objc private func workspaceActivated() {
        cachedHoldValidation = nil
        recentActivationUntil = ProcessInfo.processInfo.systemUptime + 0.4
        scheduleObservationTick()
        focusMonitor?.refreshNow(source: .activation)
    }
    @objc private func spaceChanged() {
        panel.surface.spaceFeedback()
        scheduleDisplaySettleConfirmation(delay: 0.56)
    }
    private func handleForegroundDisplaySnapshot(_ snapshot: ForegroundDisplaySnapshot?) {
        lastDisplaySnapshot = snapshot
        evaluateFocusedDisplayCandidate()
    }
    private func scheduleDisplaySettleConfirmation(delay: TimeInterval) {
        displaySettleTimer?.invalidate()
        guard !demo, NSScreen.screens.count > 1 else { displaySettleTimer = nil; return }
        let clampedDelay = max(0.015, delay)
        let timer = Timer(timeInterval: clampedDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.displaySettleTimer = nil
                self.focusMonitor?.refreshNow(source: self.lastDisplaySnapshot?.source ?? .refresh)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        displaySettleTimer = timer
    }
    private func resolvedDisplaySwitchIntent(proposed: String?) -> DisplaySwitchIntent {
        guard let proposed else { return .passive }
        let now = ProcessInfo.processInfo.systemUptime
        if let pending = pendingClickDisplay, now <= pending.until, pending.id == proposed {
            return .directActivation
        }
        if now <= recentActivationUntil || lastDisplaySnapshot?.source == .activation {
            return .directActivation
        }
        if lastDisplaySnapshot?.source == .windowFocus && NSEvent.pressedMouseButtons == 0 {
            return .windowFocus
        }
        return .passive
    }
    private func evaluateFocusedDisplayCandidate() {
        guard appearanceBehavior?.followFocus != false, NSScreen.screens.count > 1, let currentDisplay else { return }
        let proposed = lastDisplaySnapshot?.displayID.map { String($0) }
        let intent = resolvedDisplaySwitchIntent(proposed: proposed)
        if let selected = panel.surface.selectFocusedDisplay(proposed, current: currentDisplay, intent: intent),
           let screen = NSScreen.screens.first(where: { displayKey($0) == selected }) {
            pendingClickDisplay = nil
            crossDisplayFollowUpTimer?.invalidate(); crossDisplayFollowUpTimer = nil
            displaySettleTimer?.invalidate(); displaySettleTimer = nil
            place(on: screen, animated: true)
        } else if let proposed, proposed != currentDisplay, displaySettleTimer == nil {
            let remaining = panel.surface.remainingDisplaySettleDelay(proposed: proposed, current: currentDisplay, intent: intent) ?? 0.12
            scheduleDisplaySettleConfirmation(delay: remaining + 0.015)
        }
    }
    func alignCompanionForQuickCommand() {
        guard !demo, appearanceBehavior?.followFocus != false, NSScreen.screens.count > 1, let currentDisplay else { return }
        let candidateID: String? = lastDisplaySnapshot?.displayID.map { String($0) }
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }).map(displayKey)
        guard let candidateID, candidateID != currentDisplay,
              let screen = NSScreen.screens.first(where: { displayKey($0) == candidateID }) else { return }
        // Respect Space transition holds by only snapping when immediately permitted or settled.
        if let remaining = panel.surface.remainingDisplaySettleDelay(proposed: candidateID, current: currentDisplay, intent: .directActivation),
           remaining <= 0.01 {
            place(on: screen, animated: false)
        }
    }

    func setPlacement(_ placement: PetPlacement) {
        petPlacement = placement
        companionPreferences.placement = placement
        if let screen = panel.screen ?? NSScreen.main {
            position(on: screen, center: petCenter(), placement: placement, animated: true, remember: true)
        }
        saveCompanionPreferences()
        appearanceEvent("placement")
    }
    private func petCenter() -> NSPoint {
        let pet = panel.surface.pet.frame
        return NSPoint(x: panel.frame.minX + pet.midX, y: panel.frame.minY + pet.midY)
    }
    func saveDraggedPosition() {
        let center = petCenter()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? panel.screen else { return }
        let area = screen.visibleFrame
        let distances: [(PetPlacement, CGFloat)] = [(.left, abs(center.x-area.minX)), (.right, abs(center.x-area.maxX)),
            (.bottom, abs(center.y-area.minY)), (.top, abs(center.y-area.maxY))]
        let nearest = distances.min { $0.1 < $1.1 }!
        let previousPlacement = petPlacement
        let placement: PetPlacement = nearest.1 < (appearanceBehavior?.edgeSnapDistance ?? 64) ? nearest.0 : .desktop
        petPlacement = placement
        companionPreferences.placement = placement
        position(on: screen, center: center, placement: placement, animated: false, remember: true, dragCommit: true)
        saveCompanionPreferences()
        if previousPlacement != placement { appearanceEvent("placement") }
    }
    private func saveCompanionPreferences() {
        do { try JSONEncoder().encode(companionPreferences).write(to: companionPreferencesURL, options: .atomic) }
        catch { setupSection = "appearance"; setupMessage = localized("无法保存桌宠位置：\(error.localizedDescription)", "Could not save pet position: \(error.localizedDescription)") }
    }
    func position(on screen: NSScreen, center: NSPoint, placement: PetPlacement, animated: Bool, remember: Bool = false, dragCommit: Bool = false, crossDisplay: Bool = false) {
        currentDisplay = displayKey(screen)
        let area = screen.visibleFrame
        let size = CompanionGeometry.canvasSize
        let pet = CompanionGeometry.petFrame(placement: placement, petSize: petSize)
        var point = center
        let inset = appearanceBehavior?.edgeInset.map { $0 * petSize } ?? 8
        switch placement {
        case .desktop:
            point.x = min(max(point.x, area.minX + size.width/2), area.maxX-size.width/2)
            point.y = min(max(point.y, area.minY + size.height/2), area.maxY-size.height/2)
        case .left: point.x = area.minX + inset; point.y = min(max(point.y, area.minY+size.height/2), area.maxY-size.height/2)
        case .right: point.x = area.maxX - inset; point.y = min(max(point.y, area.minY+size.height/2), area.maxY-size.height/2)
        case .top: point.y = area.maxY - inset; point.x = min(max(point.x, area.minX+size.width/2), area.maxX-size.width/2)
        case .bottom: point.y = area.minY + inset; point.x = min(max(point.x, area.minX+size.width/2), area.maxX-size.width/2)
        }
        if remember { companionPreferences.remember(center: point, in: area) }
        let frame = NSRect(x: point.x-pet.midX, y: point.y-pet.midY, width: size.width, height: size.height)

        panel.surface.transition(to: frame, placement: placement, animated: animated, dragCommit: dragCommit, crossDisplay: crossDisplay)
    }
    private func displayKey(_ screen: NSScreen) -> String {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "main"
    }
    private func place(on screen: NSScreen?, animated: Bool) {
        guard let screen else { return }
        let id = displayKey(screen)
        let isCrossDisplay = currentDisplay != nil && id != currentDisplay
        guard id != currentDisplay else { return }
        let point = companionPreferences.center(in: screen.visibleFrame)
        position(on: screen, center: point, placement: companionPreferences.placement, animated: animated, crossDisplay: isCrossDisplay && animated)
    }
    private func runSmoke() async {
        func fail(_ message: String) -> Never {
            FileHandle.standardError.write(Data("Char fixture smoke failed: \(message)\n".utf8)); exit(1)
        }
        if CommandLine.arguments.contains("--capability-smoke") {
            do { try await runCapabilitySmoke() } catch { fail("capability integration: \(error)") }
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--interaction-smoke") {
            do { try await runInteractionSmoke() } catch { fail("interaction: \(error)") }
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--feibi-check") {
            do { try await runFeibiCheck() } catch { fail("Phoebe: \(error)") }
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--memory-check") {
            do { try await runMemoryCheck() } catch { fail("memory workload: \(error)") }
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--appearance-v2-check") {
            do { try await runAppearanceV2Check() } catch { fail("appearance v2: \(error)") }
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--appearance-edge-check") {
            do { try await runAppearanceEdgeCheck() } catch { fail("appearance edge: \(error)") }
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--lounge-live-check") {
            do { try await runLoungeLiveCheck() } catch { fail("lounge live: \(error)") }
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--lounge-check") {
            for end in enabledWorkEnds { router.remove(workEnd: end) }
            let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("char-lounge-smoke-" + UUID().uuidString)
            try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            defer {
                loungeBridge = nil
                try? FileManager.default.removeItem(at: tempRoot)
            }
            let scriptURL = tempRoot.appendingPathComponent("lounge-bridge.sh")
            let modeFile = tempRoot.appendingPathComponent("mode")
            try? Data("fail-one".utf8).write(to: modeFile, options: .atomic)
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let script = """
            #!/bin/sh
            if [ "$1" = "list" ]; then
              printf '%s\\n' '{"version":1,"items":[{"id":"sess-1","noticeId":"notice-1","at":\(nowMs),"reason":"approval","label":"Deploy app","harness":"pi"},{"id":"sess-2","noticeId":"notice-2","at":\(nowMs + 10),"reason":"turnEnded","label":"Fix tests","harness":"antigravity"}]}'
              exit 0
            fi
            if [ "$1" = "visit" ]; then
              sleep 0.2
              MODE=$(cat "\(modeFile.path)" 2>/dev/null)
              if [ "$MODE" = "all-ok" ] || { [ "$2" = "sess-2" ] && [ "$3" = "notice-2" ]; }; then
                printf '%s\\n' '{"ok":true}'
                exit 0
              fi
              printf '%s\\n' '{"ok":false}'
              exit 1
            fi
            exit 2
            """
            try? Data(script.utf8).write(to: scriptURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

            loungeBridge = ExecutableLoungeBridge(executablePath: scriptURL.path, listTimeout: 1.5, visitTimeout: 2.0)
            nextLoungePollAt = Date.distantPast
            scheduleLoungePoll()
            for _ in 0..<100 {
                if router.loungeVisitChoices().count == 2 { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard router.loungeVisitChoices().count == 2 else { fail("lounge bridge list did not populate 2 items") }

            let cliNow = Date()
            router.ingest([ObservationEvent(key: SessionKey(workEnd: .claudeCode, nativeID: "self-cli"),
                target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"), timestamp: cliNow, state: .stopped(.question))])
            router.advance(to: cliNow); publish()

            guard let loungeButton = panel.surface.buttons.first(where: { $0.renderedWorkEnd == .loungeCuckoo }),
                  let cliButton = panel.surface.buttons.first(where: { $0.renderedWorkEnd == .claudeCode }),
                  let loungeShell = loungeButton.ownedShellImage,
                  let cliShell = cliButton.ownedShellImage else { fail("lounge/cli buttons missing") }
            guard bubbleVisualStyle(for: .loungeCuckoo) == .pixel, bubbleVisualStyle(for: .claudeCode) == .standard,
                  (loungeShell.dataProvider?.data as Data?) != (cliShell.dataProvider?.data as Data?),
                  loungeButton.containsInteractivePoint(NSPoint(x: 1, y: 1)) == cliButton.containsInteractivePoint(NSPoint(x: 1, y: 1)),
                  loungeButton.containsInteractivePoint(NSPoint(x: loungeButton.bounds.midX, y: loungeButton.bounds.midY)) == cliButton.containsInteractivePoint(NSPoint(x: cliButton.bounds.midX, y: cliButton.bounds.midY)) else { fail("pixel style isolation failed") }

            let originalLoungeData = loungeShell.dataProvider?.data as Data?
            settings.agentBubbleStyles[WorkEnd.loungeCuckoo.rawValue] = .standard
            publish(forceRefresh: true)
            let standardLoungeData = loungeButton.ownedShellImage?.dataProvider?.data as Data?
            guard originalLoungeData != nil, standardLoungeData != nil, standardLoungeData != originalLoungeData else {
                fail("switching lounge bubble style to standard did not update shell image")
            }
            settings.agentBubbleStyles.removeValue(forKey: WorkEnd.loungeCuckoo.rawValue)
            publish(forceRefresh: true)
            let restoredLoungeData = loungeButton.ownedShellImage?.dataProvider?.data as Data?
            guard restoredLoungeData == originalLoungeData else {
                fail("restoring lounge bubble style to default did not match original shell image")
            }

            settings.inlineFeedbackEnabled = true
            router.updateSettings(effectiveSettings)
            guard router.defaultVisit(for: .loungeCuckoo) == nil else { fail("multi-session lounge selection") }
            visit(.loungeCuckoo)
            guard interactionPanel != nil else { fail("multi-session chooser did not open") }
            closeInteraction()

            let choices = router.loungeVisitChoices()
            let choice1 = choices.first { $0.target.loungeNoticeID == "notice-1" }!
            let choice2 = choices.first { $0.target.loungeNoticeID == "notice-2" }!
            guard router.openFeedback(for: choice1.key) == nil else { fail("magic bubble did not degrade for lounge") }

            // 1) Failed Lounge visit: must not set global busy, must pause list refresh, and must retain bubble.
            performVisit(choice1)
            guard !busy, loungeVisitsInFlight.contains(choice1.key) else { fail("lounge visit blocked global busy") }
            nextLoungePollAt = Date.distantPast
            scheduleLoungePoll()
            guard !loungePollInFlight else { fail("lounge list poll was not paused during visit") }
            for _ in 0..<100 {
                if !loungeVisitsInFlight.contains(choice1.key) { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard !loungeVisitsInFlight.contains(choice1.key),
                  snapshot.navigationFeedback == .unavailable,
                  router.loungeVisitChoices().count == 2,
                  snapshot.hold == nil else { fail("failed visit did not retain bubble cleanly") }

            // 2) Concurrent later navigation protection: start Lounge visit (0.2s), then immediately visit Claude CLI.
            performVisit(choice2)
            guard !busy else { fail("lounge visit blocked concurrent self-use CLI visit") }
            visit(.claudeCode)
            for _ in 0..<50 {
                if !busy, snapshot.hold != nil { break }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            guard let cliHold = snapshot.hold else { fail("concurrent self-use CLI visit failed to create Hold") }
            for _ in 0..<100 {
                if loungeVisitsInFlight.isEmpty { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard router.loungeVisitChoices().map(\.target.loungeNoticeID) == ["notice-1"],
                  snapshot.hold == cliHold else { fail("stale lounge visit overwrote newer Hold") }
            endHold()

            // 3) Successful .fallback Lounge visit clears bubble and keeps Ctrl+B Hold/return working.
            try? Data("all-ok".utf8).write(to: modeFile, options: .atomic)
            visit(.loungeCuckoo)
            for _ in 0..<100 {
                if loungeVisitsInFlight.isEmpty { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard router.loungeVisitChoices().isEmpty,
                  snapshot.navigationFeedback == .fallback,
                  snapshot.hold != nil else { fail("successful lounge .fallback visit did not clear bubble or create Hold") }
            fixtureHotKey?.fire()
            for _ in 0..<50 {
                if !busy, snapshot.hold == nil { break }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            guard snapshot.hold == nil else { fail("Ctrl+B return failed after lounge .fallback visit") }
            print("Char lounge check passed: pixel isolation, non-blocking busy, paused list poll, concurrent Hold protection, .fallback dismissal and Ctrl+B return")
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--bubble-state-check") {
            for end in enabledWorkEnds { router.remove(workEnd: end) }
            var filtered = settings; filtered.filterSeconds = 10; filtered.soundEnabled = false
            router.updateSettings(filtered)
            setPlacement(.desktop)
            try? await Task.sleep(nanoseconds: 450_000_000)
            let epoch = Date()
            let key = SessionKey(workEnd: .pi, nativeID: "state-continuity-fixture")
            func event(_ seconds: Double, _ state: SessionState) -> ObservationEvent {
                ObservationEvent(key: key, target: SessionTarget(bundleIdentifier: "fixture-only"),
                                 timestamp: epoch.addingTimeInterval(seconds), state: state)
            }
            router.ingest([event(0, .running)]); router.advance(to: epoch); publish()
            guard let bubble = panel.surface.buttons.first(where: { $0.renderedWorkEnd == .pi }),
                  let shell = bubble.ownedShellImage else { fail("running continuity bubble missing") }
            let frame = bubble.frame
            let preview = CommandLine.arguments.contains("--bubble-state-preview")
            if preview { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            let cycles = preview ? 100 : 3
            for cycle in 0..<cycles {
                let start = Double(cycle * 20)
                router.ingest([event(start + 1, .stopped(.turnEnded))])
                router.advance(to: epoch.addingTimeInterval(start + 1)); publish()
                guard let fade = bubble.statusLayer.animation(forKey: "transition") as? CATransition,
                      fade.type == .fade else { fail("pending status missing compositor transition") }
                if !bubble.reducedMotion {
                    guard let settle = bubble.statusLayer.animation(forKey: "status-settle") as? CAAnimationGroup,
                          settle.animations?.count == 2 else { fail("pending status missing elastic settle") }
                }
                for _ in 0..<5 {
                    guard !bubble.isHidden, !bubble.graphicLayer.isHidden, bubble.graphicLayer.opacity == 1,
                          bubble.frame == frame, bubble.ownedShellImage === shell,
                          snapshot.bubbles.first?.pendingCount == 1, snapshot.bubbles.first?.count == 0,
                          bubble.statusLayer.contents != nil else { fail("filter interval hid or replaced the running bubble") }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                if preview { try? await Task.sleep(nanoseconds: 2_000_000_000) }
                router.advance(to: epoch.addingTimeInterval(start + 11)); publish()
                guard !bubble.isHidden, bubble.graphicLayer.opacity == 1, bubble.frame == frame,
                      bubble.ownedShellImage === shell, snapshot.bubbles.first?.head?.reason == .turnEnded,
                      bubble.statusLayer.animation(forKey: "transition") != nil,
                      bubble.dismissalFragments(reducedMotion: false) != nil else { fail("completed state broke continuity or click artwork") }
                if preview { try? await Task.sleep(nanoseconds: 2_000_000_000) }
                router.ignoreNext(for: .pi)
                router.ingest([event(start + 12, .running)]); router.advance(to: epoch.addingTimeInterval(start + 12)); publish()
                guard !bubble.isHidden, bubble.ownedShellImage === shell,
                      snapshot.bubbles.first?.runningCount == 1 else { fail("resume state broke continuity") }
                if preview { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            }
            bubble.reducedMotion = true
            router.ingest([event(Double(cycles * 20 + 1), .stopped(.question))]); router.advance(to: epoch.addingTimeInterval(Double(cycles * 20 + 1))); publish()
            guard bubble.statusLayer.animation(forKey: "status-settle") == nil,
                  let fade = bubble.statusLayer.animation(forKey: "transition") as? CATransition,
                  fade.duration == 0.12, bubble.graphicLayer.opacity == 1 else { fail("Reduce Motion continuity") }
            print("Char bubble continuity check passed: running → filtered stop → completed → running; stable shell/slot, status fade/settle, dismissal image and Reduce Motion")
            NSApp.terminate(nil); return
        }
        func iconPixels(_ image: NSImage?) -> Data? {
            guard let image else { return nil }
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.bitmapData!.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            let old = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current?.imageInterpolation = .high
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 256, height: 256).fill()
            image.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
            NSGraphicsContext.current = old
            return Data(bytes: bitmap.bitmapData!, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        }
        func iconsMatch(_ lhs: NSImage?, _ rhs: NSImage?) -> Bool {
            guard let a = iconPixels(lhs), let b = iconPixels(rhs), a.count == b.count else { return false }
            // AppKit rebuilds the app icon's representations and antialiasing. Compare
            // visible pixels, allowing <1 eight-bit level of average error per channel.
            let error = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            return Double(error) / Double(a.count) < 1
        }
        if CommandLine.arguments.contains("--settings-preview-check") {
            func findPreview(in view: NSView) -> PetPreviewView? {
                if let preview = view as? PetPreviewView { return preview }
                return view.subviews.lazy.compactMap { findPreview(in: $0) }.first
            }
            var statusPublications = 0
            let subscription = $homeShortcutStatus.dropFirst().sink { _ in statusPublications += 1 }
            let refreshes = panel.surface.refreshCount
            for _ in 0..<5 { publish() }
            guard panel.surface.refreshCount == refreshes else { fail("unchanged snapshots refreshed the companion") }
            guard statusPublications == 0 else { fail("unchanged shortcut status invalidated settings") }
            setLanguage(.chinese)
            guard statusPublications == 1, homeShortcutStatus == "Ctrl+B 未启用" else { fail("shortcut translation did not publish") }
            setLanguage(.english)
            guard statusPublications == 2, homeShortcutStatus == "Ctrl+B inactive" else { fail("shortcut translation did not restore") }
            subscription.cancel()
            showSettings()
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let content = settingsWindow?.contentView, let preview = findPreview(in: content) else { fail("settings preview missing") }
            preview.configure(reduceMotion: false)
            let initialElapsed = preview.animationElapsed
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard preview.isAnimating, preview.animationElapsed > initialElapsed else { fail("visible preview clock did not advance") }
            preview.isHidden = true
            let hiddenElapsed = preview.animationElapsed
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard preview.animationElapsed == hiddenElapsed else { fail("hidden preview kept rendering") }
            preview.isHidden = false
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard preview.animationElapsed > hiddenElapsed else { fail("visible preview did not resume rendering") }
            guard let skinStore, let sample = Bundle.main.resourceURL?.appendingPathComponent("Skins/example.charpet") else { fail("preview skin fixture missing") }
            do {
                let defaultArtwork = preview.artworkPixelData
                let skin = try skinStore.importPackage(at: sample)
                selectSkin(skin.id)
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard preview.artworkPixelData != nil, preview.artworkPixelData != defaultArtwork else { fail("preview did not update selected skin") }
                deleteSkin(skin.id)
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard preview.artworkPixelData == defaultArtwork else { fail("preview did not restore default skin") }
            } catch { fail("preview skin fixture: \(error)") }
            preview.configure(reduceMotion: true)
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !preview.isAnimating, preview.animationElapsed == 0 else { fail("Reduce Motion preview kept animating") }
            preview.configure(reduceMotion: false)
            guard preview.isAnimating else { fail("preview clock did not resume") }
            settingsWindow?.close()
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard settingsWindow == nil, preview.window == nil, !preview.isAnimating else { fail("closed preview retained its clock") }
            print("Char settings preview check passed: unchanged status gate/translation, visible/hidden clock, skin selection/restoration, Reduce Motion, resume, close cleanup")
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--appearance-icon-check") {
            guard let skinStore, let sample = Bundle.main.resourceURL?.appendingPathComponent("Skins/example.charpet") else { fail("icon fixture missing") }
            do {
                let originalApp = NSApp.applicationIconImage?.copy() as? NSImage
                let originalMenu = statusBar?.iconImage?.copy() as? NSImage
                let skin = try skinStore.importPackage(at: sample)
                selectSkin(skin.id)
                guard !iconsMatch(softwareIcon, originalApp) else { fail("icon fixture must distinguish default from authored artwork") }
                guard iconsMatch(NSApp.applicationIconImage, softwareIcon),
                      iconsMatch(statusBar?.iconImage, softwareIcon(maxPixels:36)), statusBar?.representedSkinID == skin.id else { fail("targeted icon selection") }
                deleteSkin(skin.id)
                guard iconsMatch(NSApp.applicationIconImage, originalApp), iconsMatch(statusBar?.iconImage, originalMenu),
                      statusBar?.representedSkinID == "char.default" else { fail("targeted icon restoration") }
                print("Char appearance icon check passed: authored/default pixel content, menu binding and delete restoration")
                NSApp.terminate(nil); return
            } catch { fail("icon fixture: \(error)") }
        }
        if CommandLine.arguments.contains("--space-motion-check") {
            let originalFrame = panel.frame
            for index in 0..<40 {
                if index % 2 == 0 { panel.surface.prepareSpaceAppearance() }
                NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.activeSpaceDidChangeNotification,object:NSWorkspace.shared)
                NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:panel)
                if index % 2 != 0 { panel.surface.prepareSpaceAppearance() }
                try? await Task.sleep(nanoseconds:20_000_000)
                guard panel.surface.visualOpacity == 1, panel.surface.sceneLayer?.opacity == 1,
                      panel.surface.pet.motionScale == 1, panel.surface.pet.edgeRetraction == 0,
                      panel.frame == originalFrame else { fail("Space notification replayed/hid/migrated the visible scene") }
            }
            try? await Task.sleep(nanoseconds:700_000_000)
            NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.activeSpaceDidChangeNotification,object:NSWorkspace.shared)
            guard panel.surface.visualOpacity == 1, panel.frame == originalFrame else { fail("late workspace replayed appearance") }
            print("Char Space motion check passed: 40 reordered notification cycles, continuous scene, no late replay")
            NSApp.terminate(nil); return
        }
        if CommandLine.arguments.contains("--orbit-path-check") {
            guard !panel.surface.reducesMotionForDiagnostics else {
                FileHandle.standardOutput.write(Data("Char orbit layer-path check NOT RUN: Reduce Motion is enabled; animated coverage skipped\n".utf8))
                exit(2)
            }
            setBubbleDistance(8)
            var findings: [String] = []
            for placement in PetPlacement.allCases {
                setPlacement(placement)
                try? await Task.sleep(nanoseconds: 300_000_000)
                let steps = Array(repeating: 1, count: WorkEnd.allCases.count) + Array(repeating: -1, count: WorkEnd.allCases.count) + [1, -1, 1, -1]
                for (index, step) in steps.enumerated() {
                    findings += panel.surface.orbitPathFindings(step: step)
                    // The second input retargets a live presentation; later steps settle.
                    try? await Task.sleep(nanoseconds: index < WorkEnd.allCases.count * 2 || step == -1 ? 230_000_000 : 40_000_000)
                }
            }
            guard findings.isEmpty else { fail("actual folded layer paths oppose input: \(findings.joined(separator: "; "))") }
            print("Char orbit layer-path check passed")
            NSApp.terminate(nil); return
        }
        guard snapshot.bubbles.count == WorkEnd.allCases.count, snapshot.bubbles.allSatisfy({ $0.count == 2 }) else { fail("initial bubbles") }
        guard snapshot.bubbles.first(where: { $0.workEnd == .codexCLI })?.head?.isPast == true else { fail("visible past head marker") }
        setBubbleDistance(8)
        guard panel.surface.capacity < snapshot.bubbles.count,
              let bubble = panel.surface.buttons.first(where: { !$0.isHidden && !$0.miniature }),
              case let .bubble(end) = bubble.kind else { fail("folded orbit fixture") }
        let oldFrame = bubble.frame
        guard panel.surface.cycleBubbles(by: 1), bubble.frame != oldFrame,
              bubble.renderedWorkEnd == end, bubble.hasOwnedImage,
              bubble.graphicLayer.animation(forKey: "orbit") != nil,
              bubble.accessibilityLabel()?.hasPrefix(end.title) == true else { fail("accepted orbit step did not animate owned artwork") }
        try? await Task.sleep(nanoseconds: 240_000_000)
        guard abs(bubble.presentationFrame.width - bubble.frame.width) < 0.5,
              abs(bubble.presentationFrame.midX - bubble.frame.midX) < 0.5 else { fail("orbit artwork failed to arrive") }
        guard let reducedBurst = bubble.dismissalFragments(reducedMotion: true),
              reducedBurst.sublayers?.count == 1,
              let reducedAnimation = reducedBurst.sublayers?.first?.animation(forKey: "dismissal") as? CAAnimationGroup,
              reducedAnimation.animations?.count == 1,
              reducedAnimation.animations?.first is CAKeyframeAnimation else { fail("Reduce Motion dismissal must be fade-only") }
        bubble.beginBubblePress()
        guard !bubble.finishBubblePress(atSurfacePoint: NSPoint(x: -100, y: -100)),
              snapshot.hold == nil, router.nextVisit(for: end)?.navigationOutcome == nil else { fail("outside bubble release navigated or created Hold") }
        let clickedKey = router.nextVisit(for: end)?.key
        bubble.beginBubblePress()
        guard bubble.finishBubblePress(atSurfacePoint: NSPoint(x: bubble.presentationFrame.midX, y: bubble.presentationFrame.midY)) else { fail("inside presented bubble release cancelled") }
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard router.nextVisit(for: end)?.key != clickedKey, snapshot.navigationFeedback == .fallback,
              snapshot.bubbles.first(where: { $0.workEnd == end })?.count == 1,
              panel.surface.activeBurstFragmentCount > 0 else { fail("successful click dismissal / burst / remaining item") }
        _ = panel.surface.cycleBubbles(by: -1)
        setBubbleDistance(72)
        guard !panel.surface.canCycle, !panel.surface.cycleBubbles(by: 1),
              let savedOrbit = try? JSONDecoder().decode(CompanionPreferences.self, from: Data(contentsOf: companionPreferencesURL)),
              savedOrbit.bubbleDistance == 72 else { fail("distance capacity/persistence or unfolded scroll gate") }
        setBubbleDistance(20)
        let claudeCount = snapshot.bubbles.first(where: { $0.workEnd == .claudeCode })?.count ?? 0
        visit(.claudeCode)
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard snapshot.hold?.anchor.accuracy == .application,
              snapshot.bubbles.first(where: { $0.workEnd == .claudeCode })?.count ?? 0 == claudeCount - 1,
              snapshot.navigationFeedback == .fallback else { fail("fallback dismissal / degraded Hold") }
        visit(.codexDesktop)
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard snapshot.hold?.anchor.id == "fixture-wechat" else { fail("original anchor") }
        let beforeIgnore = snapshot.bubbles.first(where: { $0.workEnd == .pi })?.count ?? 0
        ignore(.pi)
        guard snapshot.bubbles.first(where: { $0.workEnd == .pi })?.count ?? 0 == beforeIgnore - 1 else { fail("head-only ignore") }
        let soundBeforeReturn = demoSoundCount
        guard homeShortcut.status == .registered else { fail("Hold shortcut registration") }
        fixtureHotKey?.fire()
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard snapshot.hold == nil, snapshot.navigationFeedback == .fallback, homeShortcut.status == .inactive else { fail("degraded return") }
        guard sourceBadgeAnchor != nil, sourceBadgeOpacity > 0, sourceBadgeOpacity < 1 else { fail("source badge fade") }
        petClicked() // The actual Hold is already gone; controls remain available during the graphic fade.
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard sourceBadgeAnchor == nil, demoSoundCount == soundBeforeReturn else { fail("quiet fade completion") }
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard panel.surface.activeBurstFragmentCount == 0 else { fail("burst layers did not clean up") }
        guard panel.surface.buttons.filter({ !$0.isHidden && !$0.miniature }).allSatisfy({ $0.frame.width >= 44 && $0.frame.height >= 44 && panel.surface.bounds.contains($0.frame) }) else { fail("visible hit target size") }
        let piID = pluginEntries.first { $0.plugin.workEnd == .pi }!.id
        setPlugin(piID, enabled: false)
        guard !snapshot.bubbles.contains(where: { $0.workEnd == .pi }) else { fail("disabled Agent still visible") }
        setPlugin(piID, enabled: true)
        guard !snapshot.bubbles.contains(where: { $0.workEnd == .pi }) else { fail("re-enabled Agent replayed history") }
        visit(.deepseekDesktop)
        try? await Task.sleep(nanoseconds: 100_000_000)
        settings.preciseTabbitReturnEnabled = false
        saveSettings()
        guard snapshot.hold?.anchor.id == "fixture-wechat", homeShortcut.status == .registered else { fail("generic origin was invalidated by precise enhancer toggle") }
        settings.preciseTabbitReturnEnabled = true
        saveSettings()
        // Exercise Pinned Origin persistence across Ctrl+B return and Quick Command Ring shortcut.
        togglePinOrigin()
        guard isHoldPinned else { fail("pinning active Hold failed") }
        fixtureHotKey?.fire()
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard isHoldPinned, snapshot.hold?.anchor.id == "fixture-wechat" else { fail("Ctrl+B return cleared a pinned origin") }
        guard quickCommandShortcut.status == .registered else { fail("Quick Command shortcut registration") }
        fixtureQuickHotKey?.fire()
        guard quickCommandOpen, interactionPanel != nil else { fail("Quick Command Ring did not open on shortcut") }
        closeInteraction()
        guard !quickCommandOpen, interactionPanel == nil else { fail("Quick Command Ring did not close cleanly") }
        endHold()
        guard !isHoldPinned, snapshot.hold == nil else { fail("endHold did not clear pinned origin") }
        deletePlugin(piID)
        guard !pluginEntries.contains(where: { $0.id == piID }) else { fail("plugin delete") }
        restorePlugins()
        guard pluginEntries.contains(where: { $0.id == piID }) else { fail("plugin restore") }
        setPetSize(64)
        guard petSize == 64, panel.surface.pet.frame.width == 64,
              let saved = try? JSONDecoder().decode(CompanionPreferences.self, from: Data(contentsOf: companionPreferencesURL)), saved.petSize == 64 else { fail("size apply/persistence") }
        setPetSize(48)
        for placement in PetPlacement.allCases {
            setPlacement(placement)
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard panel.alphaValue == 1, panel.surface.pet.motionScale == 1 else { fail("placement transition completion") }
            if let screen = panel.screen {
                let remembered = companionPreferences.center(in: screen.visibleFrame)
                guard hypot(petCenter().x - remembered.x, petCenter().y - remembered.y) < 0.5 else { fail("placement normalization after clamp") }
                let global = companionPreferences
                setPetSize(88)
                guard hypot(petCenter().x - remembered.x, petCenter().y - remembered.y) < 0.5,
                      companionPreferences.normalizedX == global.normalizedX,
                      companionPreferences.normalizedY == global.normalizedY else { fail("size changed shared placement") }
                setPetSize(48)
            }
        }
        setPlacement(.desktop)
        try? await Task.sleep(nanoseconds: 450_000_000)
        // System visibility cannot start another scene departure/arrival.
        for _ in 0..<4 {
            panel.surface.prepareSpaceAppearance()
            NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.activeSpaceDidChangeNotification,object:NSWorkspace.shared)
            try? await Task.sleep(nanoseconds:70_000_000)
            guard panel.surface.visualOpacity == 1, panel.surface.sceneLayer?.opacity == 1,
                  panel.surface.pet.motionScale == 1, panel.surface.pet.edgeRetraction == 0, panel.alphaValue == 1 else { fail("Space notification replayed scene motion") }
        }
        if let sample = Bundle.main.resourceURL?.appendingPathComponent("Skins/example.charpet"), let skinStore {
            do {
                let defaultIcon = NSApp.applicationIconImage?.copy() as? NSImage
                let defaultMenuIcon = statusBar?.iconImage?.copy() as? NSImage
                let skin = try skinStore.importPackage(at: sample)
                selectSkin(skin.id)
                guard customPetImage(clip: "idle", elapsed: 0) != nil else { fail("imported skin rendering") }
                guard !iconsMatch(softwareIcon, defaultIcon), iconsMatch(NSApp.applicationIconImage, softwareIcon),
                      iconsMatch(statusBar?.iconImage, softwareIcon(maxPixels:36)), statusBar?.representedSkinID == skin.id else { fail("appearance software/menu icon did not follow selection") }
                let pet = panel.surface.pet
                pet.clip = "idle"; pet.clipElapsed = 0; pet.feedbackElapsed = nil
                router.clearNavigationFeedback(); publish()
                sourceBadgeAnchor = nil; sourceBadgeOpacity = 0
                pet.refreshPetArtwork()
                let withoutBadge = pet.artworkPixelData
                let staticFrame = customPetImage(clip: "idle", elapsed: 0)
                sourceBadgeAnchor = fixtureAnchor(); sourceBadgeOpacity = 1
                pet.refreshPetArtwork()
                let withBadge = pet.artworkPixelData
                guard staticFrame === customPetImage(clip: "idle", elapsed: 0),
                      withoutBadge != nil, withBadge != withoutBadge else { fail("static custom frame missed source badge addition") }
                sourceBadgeOpacity = 0.5; pet.refreshPetArtwork()
                guard pet.artworkPixelData != withBadge else { fail("static custom frame missed source badge fade") }
                sourceBadgeAnchor = nil; sourceBadgeOpacity = 0; pet.refreshPetArtwork()
                guard pet.artworkPixelData == withoutBadge else { fail("static custom frame retained removed source badge") }
                // A failed return requires an active Hold. This fixture has already
                // ended it, so exercise a failed visit to create navigation feedback.
                let navigationKey = SessionKey(workEnd: .claudeCode, nativeID: "fixture-static-navigation")
                router.ingest([ObservationEvent(key: navigationKey, target: SessionTarget(bundleIdentifier: "dev.warp.Warp-Stable"),
                                                timestamp: Date(), state: .stopped(.question))])
                router.advance(to: Date())
                guard let attention = router.nextVisit(for: .claudeCode) else { fail("static frame navigation fixture missing") }
                router.completeVisit(key: attention.key, outcome: .unavailable, sourceAnchor: nil, at: Date())
                publish(); pet.refreshPetArtwork()
                guard snapshot.navigationFeedback == .unavailable else { fail("static frame navigation fixture did not create feedback") }
                guard pet.artworkPixelData != withoutBadge else { fail("static custom frame missed navigation feedback") }
                router.clearNavigationFeedback(); publish(); pet.refreshPetArtwork()
                guard pet.artworkPixelData == withoutBadge else { fail("static custom frame retained navigation feedback") }
                deleteSkin(skin.id)
                guard selectedSkinID == "char.default" else { fail("skin deletion fallback") }
                guard iconsMatch(NSApp.applicationIconImage, defaultIcon),
                      iconsMatch(statusBar?.iconImage, defaultMenuIcon),
                      statusBar?.representedSkinID == "char.default" else { fail("deleted skin did not restore software/menu icon") }
            } catch { fail("sample skin import: \(error)") }
        } else { fail("bundled sample missing") }
        do { try await runCapabilitySmoke() } catch { fail("capability integration: \(error)") }
        print("Char fixture smoke passed: \(WorkEnd.allCases.count) work ends, Ctrl+B 回城, past/fallback, first anchor, ignore, return, orbit targets, plugin hot unplug/source removal, five placements and bundled skin; no real integrations")
        NSApp.terminate(nil)
    }

    private func runLoungeLiveCheck() async throws {
        struct LoungeLiveSmokeError: Error, CustomStringConvertible {
            let description: String
        }

        for end in enabledWorkEnds { router.remove(workEnd: end) }
        publish()
        nextLoungePollAt = Date.distantFuture

        guard let bridgePath = LoungeBridgeConfiguration.executablePath() else {
            throw LoungeLiveSmokeError(description: "\(LoungeBridgeConfiguration.environmentVariable) is not set")
        }
        let bridge = ExecutableLoungeBridge(executablePath: bridgePath)
        loungeBridge = bridge
        defer {
            loungeBridge = nil
            endHold()
        }

        let initialNotices: [LoungeBridgeNotice]
        switch await bridge.list() {
        case let .success(items):
            initialNotices = items
        case let .failure(error):
            throw LoungeLiveSmokeError(description: "list failed: \(error)")
        }
        guard !initialNotices.isEmpty else {
            throw LoungeLiveSmokeError(description: "list returned 0 items (expected at least 1)")
        }

        let initialTime = Date()
        _ = router.syncLoungeNotices(initialNotices, at: initialTime)
        router.advance(to: initialTime)
        publish()

        guard let loungeButton = panel.surface.buttons.first(where: { $0.renderedWorkEnd == .loungeCuckoo }),
              !loungeButton.isHidden,
              loungeButton.hasOwnedImage,
              let loungeShell = loungeButton.ownedShellImage,
              loungeButton.statusLayer.contents != nil else {
            throw LoungeLiveSmokeError(description: "lounge pixel bubble did not render")
        }
        let bounds = NSRect(x: 0, y: 0, width: 44, height: 44)
        let standardShell = BubbleDrawing.raster(size: bounds.size) {
            BubbleDrawing.shell(in: bounds, tint: .clear)
        }.cgImage(forProposedRect: nil, context: nil, hints: nil)
        guard bubbleVisualStyle(for: .loungeCuckoo) == .pixel,
              agentIcon(for: .loungeCuckoo) != nil,
              !loungeButton.containsInteractivePoint(NSPoint(x: 1, y: 1)),
              loungeButton.containsInteractivePoint(NSPoint(x: loungeButton.bounds.midX, y: loungeButton.bounds.midY)),
              let actualData = loungeShell.dataProvider?.data as Data?,
              let standardData = standardShell?.dataProvider?.data as Data?,
              !actualData.isEmpty,
              actualData != standardData else {
            throw LoungeLiveSmokeError(description: "lounge pixel rendering verification failed")
        }

        let initialChoices = router.loungeVisitChoices()
        guard let firstChoice = initialChoices.first,
              let targetSessionID = firstChoice.target.loungeSessionID,
              let targetNoticeID = firstChoice.target.loungeNoticeID else {
            throw LoungeLiveSmokeError(description: "first lounge visit choice missing")
        }
        let otherNoticeIDs = Set(initialChoices.dropFirst().compactMap(\.target.loungeNoticeID))

        performVisit(firstChoice)
        guard loungeVisitsInFlight.contains(firstChoice.key) else {
            throw LoungeLiveSmokeError(description: "performVisit did not start for \(targetNoticeID)")
        }
        let visitDeadline = Date().addingTimeInterval(bridge.visitTimeout + 2.0)
        while loungeVisitsInFlight.contains(firstChoice.key) && Date() < visitDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard !loungeVisitsInFlight.contains(firstChoice.key) else {
            throw LoungeLiveSmokeError(description: "performVisit timed out for \(targetNoticeID)")
        }
        guard snapshot.navigationFeedback == .fallback,
              snapshot.hold != nil else {
            throw LoungeLiveSmokeError(description: "performVisit failed (feedback=\(String(describing: snapshot.navigationFeedback)), holdPresent=\(snapshot.hold != nil))")
        }

        let localAfterIDs = Set(router.loungeVisitChoices().compactMap(\.target.loungeNoticeID))
        guard !localAfterIDs.contains(targetNoticeID),
              otherNoticeIDs.isSubset(of: localAfterIDs) else {
            throw LoungeLiveSmokeError(description: "local router choices mismatch after visit: expected remaining \(otherNoticeIDs.sorted()), got \(localAfterIDs.sorted())")
        }

        var confirmedNotices: [LoungeBridgeNotice] = []
        let confirmDeadline = Date().addingTimeInterval(5.0)
        while true {
            switch await bridge.list() {
            case let .success(items):
                confirmedNotices = items
            case let .failure(error):
                throw LoungeLiveSmokeError(description: "confirmation list failed: \(error)")
            }
            if !confirmedNotices.contains(where: { $0.noticeId == targetNoticeID }) {
                break
            }
            if Date() >= confirmDeadline {
                throw LoungeLiveSmokeError(description: "visited notice \(targetNoticeID) still present in bridge list")
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }

        let confirmedIDs = Set(confirmedNotices.map(\.noticeId))
        let missingOthers = otherNoticeIDs.subtracting(confirmedIDs)
        guard missingOthers.isEmpty else {
            throw LoungeLiveSmokeError(description: "other lounge notices disappeared after visit: \(missingOthers.sorted())")
        }
        let confirmTime = Date()
        _ = router.syncLoungeNotices(confirmedNotices, at: confirmTime)
        router.advance(to: confirmTime)
        publish()
        let finalIDs = Set(router.loungeVisitChoices().compactMap(\.target.loungeNoticeID))
        guard !finalIDs.contains(targetNoticeID),
              otherNoticeIDs.isSubset(of: finalIDs) else {
            throw LoungeLiveSmokeError(description: "synced lounge choices mismatch after confirmation: got \(finalIDs.sorted())")
        }
        if confirmedNotices.isEmpty {
            guard !router.snapshot.bubbles.contains(where: { $0.workEnd == .loungeCuckoo }) else {
                throw LoungeLiveSmokeError(description: "lounge bubble remained when bridge list became empty")
            }
        }
        print("Char lounge live check passed: bridge=\(bridgePath) visited=\(targetSessionID)/\(targetNoticeID) remaining=\(otherNoticeIDs.count)")
    }
}


@MainActor final class FixtureHomeHotKeyService: HomeHotKeyService {
    private var action: (@MainActor () -> Void)?
    func register(_ action: @escaping @MainActor () -> Void) -> Int32 { self.action = action; return 0 }
    func unregister() -> Int32 { action = nil; return 0 }
    func fire() { action?() }
}
