import Foundation

public enum ClientInterface: String, Codable, Sendable { case cli, desktop, application }
public enum PluginCapability: String, Codable, CaseIterable, Sendable { case monitor, visit, origin, lifecycle, feedback, intervention, sessionFocus }

public struct PluginConfigField: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case string, path, boolean, choice }
    public var key: String
    public var title: String
    public var kind: Kind
    public var detail: String?
    public var placeholder: String?
    public var options: [String]?
    public var defaultValue: String?
    public var id: String { key }

    public init(key: String, title: String, kind: Kind = .string, detail: String? = nil,
                placeholder: String? = nil, options: [String]? = nil, defaultValue: String? = nil) {
        self.key = key; self.title = title; self.kind = kind; self.detail = detail
        self.placeholder = placeholder; self.options = options; self.defaultValue = defaultValue
    }
}

public struct AdapterDescriptor: Codable, Equatable, Sendable {
    public enum Runtime: String, Codable, Sendable { case node, python3, executable }
    public var runtime: Runtime
    public var entrypoint: String
    public var capabilities: Set<PluginCapability>
    public var protocolVersion: Int
    public var configuration: [String: String]?
    public var configSchema: [PluginConfigField]?
    public init(runtime: Runtime, entrypoint: String, capabilities: Set<PluginCapability>, protocolVersion: Int = 1,
                configuration: [String: String]? = nil, configSchema: [PluginConfigField]? = nil) {
        self.runtime = runtime; self.entrypoint = entrypoint; self.capabilities = capabilities; self.protocolVersion = protocolVersion
        self.configuration = configuration; self.configSchema = configSchema
    }
}
