import Foundation

public struct WarpPaneReference: Equatable, Sendable {
    public let instanceID: String
    public let processID: Int32
    public let windowID: String
    public let tabID: String
    public let paneID: String
    public let uuid: String
    public init(instanceID: String, processID: Int32, windowID: String, tabID: String, paneID: String, uuid: String) {
        self.instanceID = instanceID; self.processID = processID; self.windowID = windowID
        self.tabID = tabID; self.paneID = paneID; self.uuid = uuid
    }
}

@MainActor public protocol WarpControlling {
    func find(uuid: String, bundleID: String, until: Date) async -> WarpPaneReference?
    func focus(_ pane: WarpPaneReference, until: Date) async -> Bool
    func focusedUUID(bundleID: String, processID: Int32, until: Date) async -> String?
}

@MainActor public final class WarpControl: WarpControlling {
    private struct Pane: Decodable {
        let pane_id: String; let tab_id: String; let window_id: String
        let session_uuid: String?; let has_keyboard_focus: Bool?
    }
    private struct Panes: Decodable { let panes: [Pane] }
    private var bundleByInstance: [String: String] = [:]
    public init() {}
    private func query<T: Decodable>(_ type: T.Type, bundleID: String, arguments: [String], until: Date) async -> T? {
        guard Date() < until else { return nil }
        let data = await WarpLocalTransport.invoke(bundleID: bundleID, arguments: arguments, until: until)
        return data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    public func find(uuid: String, bundleID: String, until: Date) async -> WarpPaneReference? {
        guard uuid.count == 32, uuid.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let instances = WarpLocalTransport.instances(bundleID: bundleID)
        var matches: [WarpPaneReference] = []
        for instance in instances.prefix(16) where instance.app_id == bundleID {
            guard let result = await query(Panes.self, bundleID: bundleID, arguments: ["pane", "list", "--instance", instance.instance_id], until: until) else { continue }
            for pane in result.panes where pane.session_uuid == uuid {
                matches.append(WarpPaneReference(instanceID: instance.instance_id, processID: instance.pid, windowID: pane.window_id, tabID: pane.tab_id, paneID: pane.pane_id, uuid: uuid))
            }
        }
        guard matches.count == 1, let match = matches.first else { return nil }
        bundleByInstance = [match.instanceID: bundleID]
        return match
    }
    public func focus(_ pane: WarpPaneReference, until: Date) async -> Bool {
        struct Ack: Decodable { let ok: Bool }
        guard let bundle = bundleByInstance[pane.instanceID] else { return false }
        guard await query(Ack.self, bundleID: bundle, arguments: ["window", "focus", "--instance", pane.instanceID, "--window", pane.windowID], until: until)?.ok == true else { return false }
        return await query(Ack.self, bundleID: bundle, arguments: ["pane", "focus", "--instance", pane.instanceID, "--window", pane.windowID, "--tab", pane.tabID, "--pane", pane.paneID], until: until)?.ok == true
    }
    public func focusedUUID(bundleID: String, processID: Int32, until: Date) async -> String? {
        guard let result = await query(Panes.self, bundleID: bundleID, arguments: ["pane", "list", "--pid", String(processID)], until: until) else { return nil }
        let focused = result.panes.filter { $0.has_keyboard_focus == true }
        return focused.count == 1 ? focused[0].session_uuid : nil
    }
}
