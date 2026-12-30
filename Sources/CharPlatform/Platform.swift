import Foundation
import CharCore

public struct ForegroundSnapshot: Equatable, Sendable {
    public let bundleIdentifier: String
    public let processID: Int32
    public let windowNumber: UInt32?
    public let displayID: UInt32?

    public init(bundleIdentifier: String, processID: Int32, windowNumber: UInt32? = nil, displayID: UInt32? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.processID = processID
        self.windowNumber = windowNumber
        self.displayID = displayID
    }
}

/// Fresh geometry for screen following, never an exact navigation/focus proof.
public struct ForegroundDisplaySnapshot: Sendable {
    public enum Source: Sendable {
        case refresh
        case activation
        case windowFocus
        case geometryChange
    }
    public let processID: Int32
    public let bounds: CGRect?
    public let displayID: UInt32?
    public let observedAt: TimeInterval
    public let source: Source
    public init(processID: Int32, bounds: CGRect?, displayID: UInt32?, observedAt: TimeInterval, source: Source = .refresh) {
        self.processID = processID; self.bounds = bounds; self.displayID = displayID; self.observedAt = observedAt; self.source = source
    }
}

@MainActor public protocol ApplicationRuntime {
    /// Identity only; callers that do not need a display must not query window geometry.
    func foregroundApplication() -> ForegroundSnapshot?
    func foreground() -> ForegroundSnapshot?
    func foregroundDisplay() -> ForegroundDisplaySnapshot?
    func isRunning(bundleID: String, processID: Int32) -> Bool
    func hasUniqueRunningInstance(bundleID: String) -> Bool
    func activate(bundleID: String, preferredProcessID: Int32?) async -> Bool
}

public extension ApplicationRuntime {
    func foregroundDisplay() -> ForegroundDisplaySnapshot? {
        foreground().map { ForegroundDisplaySnapshot(processID: $0.processID, bounds: nil,
            displayID: $0.displayID, observedAt: ProcessInfo.processInfo.systemUptime) }
    }
}

@MainActor public protocol TabbitControlling {
    /// Returns only an opaque tab ID; never URL, title, or page content.
    func captureActiveTabID() -> String?
    /// nil means the integration could not verify source lifetime.
    func contains(tabID: String) -> Bool?
    func focus(tabID: String) -> Bool
    func isActive(tabID: String) -> Bool
}

@MainActor public protocol VSCodeControlling {
    /// Returns a token only when the extension can identify one active live tab.
    func captureFocusedTab() -> String?
    /// nil means the integration could not verify source lifetime.
    func contains(token: String) -> Bool?
    func focus(token: String) -> Bool
    func isActive(token: String) -> Bool
}

@MainActor public final class MacOSPlatform {
    public static let warpBundleID = "dev.warp.Warp-Stable"
    public static let codexBundleID = "com.openai.codex"
    public static let deepseekBundleID = "com.deepseek.dsh"
    public static let kimiBundleID = "com.kimi.code.desktop"
    public static let tabbitBundleID = "com.tabbit-ai.Tabbit"
    public static let wechatBundleID = "com.tencent.xinWeChat"
    public static let vscodeBundleID = "com.microsoft.VSCode"

    private enum Captured {
        case tabbit(processID: Int32, tabID: String)
        case vscode(processID: Int32, token: String)
        case application(processID: Int32, bundleID: String)
    }

    private let apps: any ApplicationRuntime
    private let tabbit: any TabbitControlling
    private let vscode: any VSCodeControlling
    private let warp: (any WarpControlling)?
    private var plugins = IntegrationPluginStore.builtIns
    private var preciseTabbitEnabled = true
    private var preciseVSCodeEnabled = true

    public func configure(
        plugins: [IntegrationPlugin],
        preciseTabbit: Bool = true,
        preciseVSCode: Bool = true
    ) {
        self.plugins = plugins
        self.preciseTabbitEnabled = preciseTabbit
        self.preciseVSCodeEnabled = preciseVSCode
    }

    private func preciseReturnAdapter(for bundleID: String) -> IntegrationPlugin.ReturnAdapter? {
        if let explicit = plugins.first(where: { $0.returnAdapter != nil && $0.returnAdapter != .application && $0.bundleIdentifier == bundleID })?.returnAdapter {
            return explicit
        }
        if bundleID == Self.tabbitBundleID && preciseTabbitEnabled { return .tabbit }
        if bundleID == Self.vscodeBundleID && preciseVSCodeEnabled { return .vscode }
        return nil
    }
    private var anchors: [String: Captured] = [:]

    public init(apps: any ApplicationRuntime, tabbit: any TabbitControlling, vscode: any VSCodeControlling, warp: (any WarpControlling)? = nil) {
        self.apps = apps
        self.tabbit = tabbit
        self.vscode = vscode
        self.warp = warp
    }

    public convenience init() {
        self.init(apps: WorkspaceRuntime(), tabbit: TabbitAppleScript(), vscode: VSCodeSocketBridge(), warp: WarpControl())
    }

    public func foreground() -> ForegroundSnapshot? { apps.foreground() }
    public func foregroundDisplay() -> ForegroundDisplaySnapshot? { apps.foregroundDisplay() }

    public func tabbitAutomationStatus() -> TabbitAutomationStatus {
        (tabbit as? TabbitAppleScript)?.permissionStatus() ?? .unavailable
    }

    public func requestTabbitAutomationPermission() async -> TabbitAutomationStatus {
        guard let integration = tabbit as? TabbitAppleScript else { return .unavailable }
        return await integration.requestPermission()
    }

    public func activate(workEnd: WorkEnd, target: SessionTarget) async -> NavigationOutcome {
        guard let configured = plugins.first(where: { $0.workEnd == workEnd })?.bundleIdentifier else { return .unavailable }
        let terminal = [Self.warpBundleID, "dev.warp.WarpOss"]
        let bundleID = terminal.contains(configured) && terminal.contains(target.bundleIdentifier) ? target.bundleIdentifier : configured
        let deadline = Date().addingTimeInterval(3)
        if let uuid = target.terminalSessionUUID, target.tmuxPaneID == nil, terminal.contains(bundleID), let warp,
           let pane = await warp.find(uuid: uuid, bundleID: bundleID, until: deadline), pane.uuid == uuid,
           apps.isRunning(bundleID: bundleID, processID: pane.processID),
           await apps.activate(bundleID: bundleID, preferredProcessID: pane.processID) {
            if await warp.focus(pane, until: deadline),
               await warp.focusedUUID(bundleID: bundleID, processID: pane.processID, until: deadline) == uuid,
               apps.foregroundApplication()?.processID == pane.processID { return .exact }
            return .fallback
        }
        return await apps.activate(bundleID: bundleID, preferredProcessID: nil) ? .fallback : .unavailable
    }

    public func focusedWarpSessionUUID() async -> String? {
        guard let warp, let before = apps.foregroundApplication(),
              [Self.warpBundleID, "dev.warp.WarpOss"].contains(before.bundleIdentifier),
              let uuid = await warp.focusedUUID(bundleID: before.bundleIdentifier, processID: before.processID, until: Date().addingTimeInterval(1)),
              apps.foregroundApplication() == before else { return nil }
        return uuid
    }

    public func captureSource() -> ReturnAnchor? {
        guard let source = apps.foregroundApplication(), source.bundleIdentifier != "com.cheesefox.char",
              source.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        var captured: Captured = .application(processID: source.processID, bundleID: source.bundleIdentifier)
        var accuracy: AnchorAccuracy = .application
        switch preciseReturnAdapter(for: source.bundleIdentifier) {
        case .tabbit:
            if apps.hasUniqueRunningInstance(bundleID: Self.tabbitBundleID),
               let tabID = tabbit.captureActiveTabID(), !tabID.isEmpty {
                captured = .tabbit(processID: source.processID, tabID: tabID); accuracy = .exact
            }
        case .vscode:
            if apps.hasUniqueRunningInstance(bundleID: Self.vscodeBundleID),
               let token = vscode.captureFocusedTab(), !token.isEmpty {
                captured = .vscode(processID: source.processID, token: token); accuracy = .exact
            }
        default: break
        }
        let id = UUID().uuidString
        anchors[id] = captured
        return ReturnAnchor(id: id, bundleIdentifier: source.bundleIdentifier, token: id, accuracy: accuracy)
    }

    /// false confirms invalidation; nil preserves an anchor through a temporary query failure.
    public func isAnchorValid(_ anchor: ReturnAnchor) -> Bool? {
        guard let captured = anchors[anchor.id], anchor.token == anchor.id else { return false }
        switch captured {
        case let .tabbit(pid, tabID):
            guard anchor.accuracy == .exact, preciseReturnAdapter(for: anchor.bundleIdentifier) == .tabbit, anchor.bundleIdentifier == Self.tabbitBundleID,
                  apps.isRunning(bundleID: Self.tabbitBundleID, processID: pid) else { return false }
            return tabbit.contains(tabID: tabID)
        case let .vscode(pid, token):
            guard anchor.accuracy == .exact, preciseReturnAdapter(for: anchor.bundleIdentifier) == .vscode, anchor.bundleIdentifier == Self.vscodeBundleID,
                  apps.isRunning(bundleID: Self.vscodeBundleID, processID: pid) else { return false }
            return vscode.contains(token: token)
        case let .application(pid, bundleID):
            return anchor.accuracy == .application && anchor.bundleIdentifier == bundleID &&
                apps.isRunning(bundleID: bundleID, processID: pid)
        }
    }

    public func anchorStatus(_ anchor: ReturnAnchor) -> (valid: Bool?, active: Bool) {
        let valid = isAnchorValid(anchor)
        guard valid == true, let captured = anchors[anchor.id], let current = apps.foregroundApplication() else {
            return (valid, false)
        }
        let matched: Bool
        switch captured {
        case let .tabbit(pid, tabID):
            matched = current.processID == pid && tabbit.isActive(tabID: tabID)
        case let .vscode(pid, token):
            matched = current.processID == pid && vscode.isActive(token: token)
        case let .application(pid, _):
            matched = current.processID == pid
        }
        return (true, matched)
    }

    public func focusContext(for anchor: ReturnAnchor?) -> FocusContext {
        let current = apps.foregroundApplication()
        let isAgent = current.map { foreground in plugins.contains { plugin in plugin.workEnd != nil && (plugin.bundleIdentifier == foreground.bundleIdentifier || (plugin.bundleIdentifier == Self.warpBundleID && foreground.bundleIdentifier == "dev.warp.WarpOss")) } } ?? false
        guard let anchor, let current, isAnchorValid(anchor) == true, let captured = anchors[anchor.id] else {
            return FocusContext(isAgent: isAgent)
        }
        let matched: Bool
        switch captured {
        case let .tabbit(pid, tabID):
            matched = current.processID == pid && tabbit.isActive(tabID: tabID)
        case let .vscode(pid, token):
            matched = current.processID == pid && vscode.isActive(token: token)
        case let .application(pid, _):
            matched = current.processID == pid
        }
        return FocusContext(isAgent: isAgent, sourceAnchorID: matched ? anchor.id : nil)
    }

    public func returnToSource(_ anchor: ReturnAnchor) async -> NavigationOutcome {
        guard isAnchorValid(anchor) == true, let captured = anchors[anchor.id] else { return .unavailable }
        switch captured {
        case let .tabbit(pid, tabID):
            guard await apps.activate(bundleID: Self.tabbitBundleID, preferredProcessID: pid) else { return .unavailable }
            return tabbit.focus(tabID: tabID) && tabbit.isActive(tabID: tabID) ? .exact : .fallback
        case let .vscode(pid, token):
            guard await apps.activate(bundleID: Self.vscodeBundleID, preferredProcessID: pid) else { return .unavailable }
            return vscode.focus(token: token) && vscode.isActive(token: token) ? .exact : .fallback
        case let .application(pid, bundleID):
            return await apps.activate(bundleID: bundleID, preferredProcessID: pid) ? .fallback : .unavailable
        }
    }

    public func release(_ anchor: ReturnAnchor) { anchors.removeValue(forKey: anchor.id) }
}
