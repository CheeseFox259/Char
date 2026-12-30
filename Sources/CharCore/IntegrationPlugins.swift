import Foundation
import ImageIO

/// Current integration configuration or a process adapter with declared capabilities.
public struct IntegrationPlugin: Codable, Identifiable, Equatable, Sendable {
    public enum ReturnAdapter: String, Codable, Sendable { case tabbit, vscode, application }
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var workEnd: WorkEnd?
    public var bundleIdentifier: String
    public var returnAdapter: ReturnAdapter?
    public var icon: String?
    public var version: String?
    public var clientInterface: ClientInterface?
    public var adapter: AdapterDescriptor?
    public var bubbleVisualStyle: BubbleVisualStyle?
    public var author: String?
    public var summary: String?
    public var sharedGroup: String?
    public var setupHint: String?

    public init(schemaVersion: Int = 3, id: String, name: String,
                workEnd: WorkEnd? = nil, bundleIdentifier: String,
                returnAdapter: ReturnAdapter? = nil, icon: String? = nil,
                version: String? = nil, clientInterface: ClientInterface? = nil, adapter: AdapterDescriptor? = nil,
                bubbleVisualStyle: BubbleVisualStyle? = nil,
                author: String? = nil, summary: String? = nil,
                sharedGroup: String? = nil, setupHint: String? = nil) {
        self.schemaVersion = schemaVersion; self.id = id; self.name = name
        self.workEnd = workEnd; self.bundleIdentifier = bundleIdentifier
        self.returnAdapter = returnAdapter; self.icon = icon
        self.version = version; self.clientInterface = clientInterface; self.adapter = adapter
        self.bubbleVisualStyle = bubbleVisualStyle
        self.author = author; self.summary = summary
        self.sharedGroup = sharedGroup; self.setupHint = setupHint
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, workEnd, bundleIdentifier, returnAdapter, icon, version, clientInterface, adapter, bubbleVisualStyle
        case author, summary, sharedGroup, setupHint
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .schemaVersion)
        guard version == 3 else {
            throw IntegrationPluginError.invalid("manifest version")
        }
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        workEnd = try c.decodeIfPresent(WorkEnd.self, forKey: .workEnd)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        returnAdapter = try c.decodeIfPresent(ReturnAdapter.self, forKey: .returnAdapter)
        self.version = try c.decodeIfPresent(String.self, forKey: .version)
        clientInterface = try c.decodeIfPresent(ClientInterface.self, forKey: .clientInterface)
        adapter = try c.decodeIfPresent(AdapterDescriptor.self, forKey: .adapter)
        if let rawStyle = (try? c.decodeIfPresent(String.self, forKey: .bubbleVisualStyle)) ?? nil {
            bubbleVisualStyle = BubbleVisualStyle(rawValue: rawStyle)
        } else {
            bubbleVisualStyle = nil
        }
        author = try c.decodeIfPresent(String.self, forKey: .author)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        sharedGroup = try c.decodeIfPresent(String.self, forKey: .sharedGroup)
        setupHint = try c.decodeIfPresent(String.self, forKey: .setupHint)
        schemaVersion = 3
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name)
        try c.encodeIfPresent(workEnd, forKey: .workEnd)
        try c.encode(bundleIdentifier, forKey: .bundleIdentifier)
        try c.encodeIfPresent(returnAdapter, forKey: .returnAdapter)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(clientInterface, forKey: .clientInterface)
        try c.encodeIfPresent(adapter, forKey: .adapter)
        try c.encodeIfPresent(bubbleVisualStyle, forKey: .bubbleVisualStyle)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(sharedGroup, forKey: .sharedGroup)
        try c.encodeIfPresent(setupHint, forKey: .setupHint)
    }

}

public struct IntegrationPluginEntry: Identifiable, Equatable, Sendable {
    public var id: String { plugin.id }
    public let plugin: IntegrationPlugin
    public let enabled: Bool
    public let packageURL: URL?
    public let isBuiltIn: Bool
    public let userConfiguration: [String: String]
    public init(plugin: IntegrationPlugin, enabled: Bool, packageURL: URL?, isBuiltIn: Bool, userConfiguration: [String: String] = [:]) {
        self.plugin = plugin; self.enabled = enabled; self.packageURL = packageURL; self.isBuiltIn = isBuiltIn
        self.userConfiguration = userConfiguration
    }
    public var effectiveConfiguration: [String: String] {
        var merged: [String: String] = [:]
        for field in plugin.adapter?.configSchema ?? [] {
            if let value = field.defaultValue { merged[field.key] = value }
        }
        for (key, value) in plugin.adapter?.configuration ?? [:] { merged[key] = value }
        for (key, value) in userConfiguration { merged[key] = value }
        return merged
    }
}

public enum IntegrationPluginError: Error, Equatable, CustomStringConvertible {
    case invalid(String), duplicateID(String), duplicateWorkEnd(WorkEnd), notFound(String)
    public var description: String {
        switch self {
        case .invalid(let detail): return "Invalid integration plugin: \(detail)"
        case .duplicateID(let id): return "Plugin ID already installed: \(id)"
        case .duplicateWorkEnd(let end): return "An enabled plugin already uses \(end.rawValue)"
        case .notFound(let id): return "Plugin not installed: \(id)"
        }
    }
}

/// Reload on a directory change (or polling tick). Every mutation replaces one atomic registry.
/// Package directories are validated and copied before the registry becomes visible.
public final class IntegrationPluginStore {
    public let directory: URL
    public private(set) var entries: [IntegrationPluginEntry] = []
    /// Captures enabled states of retired legacy `builtin.source.*` entries pruned during upgrade migration.
    public private(set) var migratedLegacySourceStates: [String: Bool] = [:]
    public static let retiredBuiltInSourceIDs: Set<String> = [
        "builtin.source.tabbit", "builtin.source.vscode", "builtin.source.wechat"
    ]
    private struct Record: Codable {
        var plugin: IntegrationPlugin
        var enabled: Bool
        var packageName: String?
        var isBuiltIn: Bool
        var userConfiguration: [String: String]?
    }
    private struct Registry: Codable {
        var schemaVersion = 3
        var records: [Record]
        var tombstones: Set<String> = []
    }
    private var registry = Registry(records: [])
    private let fm = FileManager.default
    private var defaults = IntegrationPluginStore.builtIns
    private var bundledPackageURLs: [String: URL] = [:]
    private var registryURL: URL { directory.appendingPathComponent("registry.json") }
    private var packagesURL: URL { directory.appendingPathComponent("packages", isDirectory: true) }

    public init(directory: URL, bundledPackages: [URL] = []) throws {
        self.directory = directory.standardizedFileURL
        for url in bundledPackages {
            let package = url.standardizedFileURL
            let plugin = try loadPackage(package)
            guard let index = defaults.firstIndex(where: { $0.id == plugin.id }),
                  defaults[index].workEnd == plugin.workEnd,
                  defaults[index].bundleIdentifier == plugin.bundleIdentifier,
                  defaults[index].returnAdapter == plugin.returnAdapter,
                  bundledPackageURLs[plugin.id] == nil else {
                throw IntegrationPluginError.invalid("bundled package must replace a unique built-in identity")
            }
            defaults[index] = plugin
            bundledPackageURLs[plugin.id] = package
        }
        try fm.createDirectory(at: packagesURL, withIntermediateDirectories: true)
        if fm.fileExists(atPath: registryURL.path) { try reload() }
        else {
            try commit(Registry(records: defaults.map { Record(plugin: $0, enabled: true, isBuiltIn: true) }))
        }
    }

    public func reload() throws {
        let data = try Data(contentsOf: registryURL)
        var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        guard object["schemaVersion"] as? Int == 3 else { throw IntegrationPluginError.invalid("registry version") }
        var changed = false
        if let records = object["records"] as? [[String: Any]] {
            var prunedRecords: [[String: Any]] = []
            for var rec in records {
                let isBuiltIn = rec["isBuiltIn"] as? Bool == true
                let stored = rec["plugin"] as? [String: Any]
                let storedID = stored?["id"] as? String ?? ""
                if isBuiltIn, Self.retiredBuiltInSourceIDs.contains(storedID) {
                    migratedLegacySourceStates[storedID] = (rec["enabled"] as? Bool) ?? true
                    changed = true
                    continue
                }
                if isBuiltIn, let stored, let current = defaults.first(where: { $0.id == storedID }) {
                    let currentObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(current))
                    if !NSDictionary(dictionary: stored).isEqual(currentObject) {
                        rec["plugin"] = currentObject
                        changed = true
                    }
                }
                prunedRecords.append(rec)
            }
            object["records"] = prunedRecords
        }
        if var tombstones = object["tombstones"] as? [String] {
            let filtered = tombstones.filter { !Self.retiredBuiltInSourceIDs.contains($0) }
            if filtered.count != tombstones.count {
                tombstones = filtered
                object["tombstones"] = tombstones
                changed = true
            }
        }
        let candidate = try JSONDecoder().decode(Registry.self, from: JSONSerialization.data(withJSONObject: object))
        try validate(candidate)
        if changed { try commit(candidate) }
        else { registry = candidate; publish() }
    }

    @discardableResult public func importPackage(at url: URL, replacingExisting: Bool = false) throws -> IntegrationPluginEntry {
        try reload()
        do {
            return try PackageArchiveIO.withPreparedRoot(
                at: url,
                maxBytes: 8 * 1024 * 1024,
                maxEntries: 512,
                markerFile: "manifest.json"
            ) { preparedRoot in
                let plugin = try loadPackage(preparedRoot)
                let old = registry.records.first { $0.plugin.id == plugin.id }
                guard replacingExisting || old == nil else {
                    throw IntegrationPluginError.duplicateID(plugin.id)
                }
                var candidate = registry
                candidate.records.removeAll { $0.plugin.id == plugin.id }
                let packageName = UUID().uuidString + ".charintegration"
                let allowedKeys = Set(plugin.adapter?.configSchema?.map(\.key) ?? [])
                let retainedConfig = old?.userConfiguration?.filter { allowedKeys.contains($0.key) }
                candidate.records.append(Record(plugin: plugin, enabled: old?.enabled ?? true, packageName: packageName, isBuiltIn: false, userConfiguration: retainedConfig?.isEmpty == true ? nil : retainedConfig))
                candidate.tombstones.remove(plugin.id)
                // Check conflicts before copying anything into the installed catalog.
                try validateRecords(candidate)
                let destination = packagesURL.appendingPathComponent(packageName, isDirectory: true)
                do {
                    try fm.copyItem(at: preparedRoot, to: destination)
                    _ = try loadPackage(destination)
                    try commit(candidate)
                    if let previous = old?.packageName { try? fm.removeItem(at: packagesURL.appendingPathComponent(previous)) }
                } catch {
                    try? fm.removeItem(at: destination)
                    throw error
                }
                return entries.first { $0.id == plugin.id }!
            }
        } catch let error as PackageArchiveError {
            throw IntegrationPluginError.invalid(error.reason)
        }
    }

    public static func validatePackage(at url: URL) throws -> IntegrationPlugin {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("char-plugin-validate-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try IntegrationPluginStore(directory: temporary)
        for entry in store.entries { try store.setEnabled(false, for: entry.id) }
        return try store.importPackage(at: url, replacingExisting: true).plugin
    }

    public func exportPackage(id: String, to destinationZip: URL, fallbackPackageURL: URL? = nil) throws {
        try reload()
        guard let entry = entries.first(where: { $0.id == id }),
              let pkgURL = entry.packageURL ?? fallbackPackageURL else {
            throw IntegrationPluginError.notFound(id)
        }
        let stagingParent = fm.temporaryDirectory.appendingPathComponent("char-plugin-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingParent, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingParent) }
        let cleanSlug = id.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
        let namedDir = stagingParent.appendingPathComponent("\(cleanSlug).charintegration", isDirectory: true)
        try fm.copyItem(at: pkgURL, to: namedDir)
        do {
            try PackageArchiveIO.createZip(from: namedDir, to: destinationZip)
        } catch let error as PackageArchiveError {
            throw IntegrationPluginError.invalid(error.reason)
        }
    }

    public func shouldRetainSharedIntegration(whenRemoving id: String) -> Bool {
        guard let target = entries.first(where: { $0.id == id }) else { return false }
        if let group = target.plugin.sharedGroup, !group.isEmpty {
            return entries.contains { $0.id != id && $0.enabled && $0.plugin.sharedGroup == group }
        }
        if let end = target.plugin.workEnd, [.kimiCLI, .kimiDesktop].contains(end) {
            return entries.contains {
                $0.id != id && $0.enabled && ($0.plugin.sharedGroup == "com.kimi.code" || [.kimiCLI, .kimiDesktop].contains($0.plugin.workEnd))
            }
        }
        return false
    }

    public func setEnabled(_ enabled: Bool, for id: String) throws {
        try reload()
        var candidate = registry
        guard let index = candidate.records.firstIndex(where: { $0.plugin.id == id }) else {
            throw IntegrationPluginError.notFound(id)
        }
        candidate.records[index].enabled = enabled
        try commit(candidate)
    }

    public func setConfiguration(_ values: [String: String], for id: String) throws {
        try reload()
        var candidate = registry
        guard let index = candidate.records.firstIndex(where: { $0.plugin.id == id }) else {
            throw IntegrationPluginError.notFound(id)
        }
        let cleaned = values.filter { !$0.value.isEmpty }
        try Self.validateUserConfiguration(cleaned, schema: candidate.records[index].plugin.adapter?.configSchema)
        candidate.records[index].userConfiguration = cleaned.isEmpty ? nil : cleaned
        try commit(candidate)
    }

    public func remove(id: String) throws {
        try reload()
        var candidate = registry
        guard let index = candidate.records.firstIndex(where: { $0.plugin.id == id }) else {
            throw IntegrationPluginError.notFound(id)
        }
        let removed = candidate.records.remove(at: index)
        if removed.isBuiltIn { candidate.tombstones.insert(id) }
        try commit(candidate)
        if let package = removed.packageName { try? fm.removeItem(at: packagesURL.appendingPathComponent(package)) }
    }

    public func restoreBuiltIns() throws {
        try reload()
        var candidate = registry
        for plugin in defaults where !candidate.records.contains(where: { $0.plugin.id == plugin.id }) {
            // Restore without overriding a user's replacement for the same adapter.
            let enabled = !candidate.records.contains {
                $0.enabled && (plugin.workEnd != nil && $0.plugin.workEnd == plugin.workEnd ||
                    plugin.returnAdapter != nil && plugin.returnAdapter != .application &&
                    ($0.plugin.returnAdapter != nil && $0.plugin.returnAdapter != .application || $0.plugin.adapter?.capabilities.contains(.origin) == true) &&
                    $0.plugin.bundleIdentifier == plugin.bundleIdentifier)
            }
            candidate.records.append(Record(plugin: plugin, enabled: enabled, isBuiltIn: true))
            candidate.tombstones.remove(plugin.id)
        }
        try commit(candidate)
    }

    public func iconURL(for id: String) -> URL? {
        guard let entry = entries.first(where: { $0.id == id }), let package = entry.packageURL,
              let icon = entry.plugin.icon else { return nil }
        return package.appendingPathComponent(icon)
    }

    private func publish() {
        entries = registry.records.map {
            IntegrationPluginEntry(plugin: $0.plugin, enabled: $0.enabled,
                packageURL: $0.packageName.map { packagesURL.appendingPathComponent($0, isDirectory: true) }
                    ?? ($0.isBuiltIn ? bundledPackageURLs[$0.plugin.id] : nil),
                isBuiltIn: $0.isBuiltIn,
                userConfiguration: $0.userConfiguration ?? [:])
        }
    }

    private func commit(_ candidate: Registry) throws {
        try validate(candidate)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(candidate).write(to: registryURL, options: .atomic)
        registry = candidate
        publish()
    }

    private func validateRecords(_ candidate: Registry) throws {
        var ids = Set<String>(); var enabledEnds = Set<WorkEnd>(); var enabledPreciseBundles = Set<String>()
        for record in candidate.records {
            try validateManifest(record.plugin)
            if let userConfig = record.userConfiguration {
                try Self.validateUserConfiguration(userConfig, schema: record.plugin.adapter?.configSchema)
            }
            guard ids.insert(record.plugin.id).inserted else { throw IntegrationPluginError.duplicateID(record.plugin.id) }
            if record.enabled, (record.plugin.returnAdapter != nil && record.plugin.returnAdapter != .application) || record.plugin.adapter?.capabilities.contains(.origin) == true {
                guard enabledPreciseBundles.insert(record.plugin.bundleIdentifier).inserted else {
                    throw IntegrationPluginError.invalid("an enabled precise return adapter already owns this application")
                }
            }
            if record.enabled, let end = record.plugin.workEnd {
                guard enabledEnds.insert(end).inserted else { throw IntegrationPluginError.duplicateWorkEnd(end) }
            }
        }
    }

    private func validate(_ candidate: Registry) throws {
        try validateRecords(candidate)
        for record in candidate.records {
            if let package = record.packageName {
                guard package == URL(fileURLWithPath: package).lastPathComponent,
                      !package.hasPrefix("."), !record.isBuiltIn else { throw IntegrationPluginError.invalid("package path") }
                let actual = try loadPackage(packagesURL.appendingPathComponent(package))
                guard actual == record.plugin else { throw IntegrationPluginError.invalid("manifest changed; reimport package") }
            } else if !record.isBuiltIn || !defaults.contains(record.plugin) {
                throw IntegrationPluginError.invalid("unpackaged plugin")
            }
        }
    }

    private func validateManifest(_ plugin: IntegrationPlugin) throws {
        let idPattern = "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$"
        let bundlePattern = "^[A-Za-z0-9][A-Za-z0-9-]*(\\.[A-Za-z0-9][A-Za-z0-9-]*)+$"
        guard plugin.schemaVersion == 3,
              plugin.id.range(of: idPattern, options: .regularExpression) != nil,
              !plugin.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, plugin.name.count <= 100,
              plugin.bundleIdentifier.range(of: bundlePattern, options: .regularExpression) != nil else {
            throw IntegrationPluginError.invalid("version, ID, name or bundle identifier")
        }
        if plugin.returnAdapter == .tabbit && plugin.bundleIdentifier != "com.tabbit-ai.Tabbit" {
            throw IntegrationPluginError.invalid("Tabbit adapter requires Tabbit bundle identifier")
        }
        if plugin.returnAdapter == .vscode && plugin.bundleIdentifier != "com.microsoft.VSCode" {
            throw IntegrationPluginError.invalid("VS Code adapter requires VS Code bundle identifier")
        }
        guard plugin.workEnd != nil || plugin.returnAdapter != nil || plugin.adapter != nil else {
            throw IntegrationPluginError.invalid("at least one integration capability is required")
        }
        if let end = plugin.workEnd, !WorkEnd.allCases.contains(end), plugin.adapter?.capabilities.contains(.monitor) != true {
            throw IntegrationPluginError.invalid("custom workEnd requires a v3 monitoring adapter")
        }
        if let adapter = plugin.adapter {
            guard plugin.schemaVersion == 3, adapter.protocolVersion == 1, !adapter.capabilities.isEmpty,
                  !adapter.entrypoint.isEmpty, !adapter.entrypoint.hasPrefix("/"),
                  adapter.entrypoint.split(separator: "/").allSatisfy({ $0 != "." && $0 != ".." }),
                  (!adapter.capabilities.contains(.monitor) || plugin.workEnd != nil),
                  (adapter.capabilities.isDisjoint(with: [.feedback, .intervention, .sessionFocus]) ||
                   (plugin.workEnd != nil && adapter.capabilities.contains(.monitor))) else {
                throw IntegrationPluginError.invalid("adapter protocol, entrypoint or monitor identity")
            }
            if let schema = adapter.configSchema {
                guard schema.count <= 16 else { throw IntegrationPluginError.invalid("configSchema exceeds 16 fields") }
                var keys = Set<String>()
                for field in schema {
                    guard field.key.range(of: "^[A-Za-z0-9_.-]{1,64}$", options: .regularExpression) != nil,
                          keys.insert(field.key).inserted,
                          !field.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          field.title.count <= 80 else {
                        throw IntegrationPluginError.invalid("invalid configSchema field key or title")
                    }
                    if field.kind == .choice {
                        guard let options = field.options, !options.isEmpty, options.count <= 24,
                              options.allSatisfy({ !$0.isEmpty && $0.count <= 120 }),
                              field.defaultValue == nil || options.contains(field.defaultValue!) else {
                            throw IntegrationPluginError.invalid("choice configSchema field requires valid options")
                        }
                    } else if field.kind == .boolean, let def = field.defaultValue {
                        guard ["true", "false"].contains(def) else {
                            throw IntegrationPluginError.invalid("boolean configSchema defaultValue must be true or false")
                        }
                    }
                }
            }
        }
        if let icon = plugin.icon {
            guard !icon.isEmpty, !icon.hasPrefix("/"), icon.split(separator: "/").allSatisfy({ $0 != "." && $0 != ".." }),
                  icon.lowercased().hasSuffix(".png") else { throw IntegrationPluginError.invalid("relative PNG icon path") }
        }
        if let author = plugin.author, author.count > 80 {
            throw IntegrationPluginError.invalid("author exceeds 80 characters")
        }
        if let summary = plugin.summary, summary.count > 240 {
            throw IntegrationPluginError.invalid("summary exceeds 240 characters")
        }
        if let sharedGroup = plugin.sharedGroup,
           sharedGroup.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", options: .regularExpression) == nil {
            throw IntegrationPluginError.invalid("invalid sharedGroup identifier")
        }
        if let setupHint = plugin.setupHint, setupHint.count > 300 {
            throw IntegrationPluginError.invalid("setupHint exceeds 300 characters")
        }
    }

    private func loadPackage(_ url: URL) throws -> IntegrationPlugin {
        let root = url.standardizedFileURL
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw IntegrationPluginError.invalid("package directory") }
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) else {
            throw IntegrationPluginError.invalid("unreadable package")
        }
        var bytes = 0
        for case let item as URL in enumerator {
            let metadata = try item.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            guard metadata.isSymbolicLink != true else { throw IntegrationPluginError.invalid("symlinks are not allowed") }
            bytes += metadata.fileSize ?? 0
            guard bytes <= 8 * 1024 * 1024 else { throw IntegrationPluginError.invalid("package exceeds 8 MiB") }
        }
        let manifest = root.appendingPathComponent("manifest.json")
        let plugin = try JSONDecoder().decode(IntegrationPlugin.self, from: Data(contentsOf: manifest))
        try validateManifest(plugin)
        if let adapter = plugin.adapter {
            let executable = root.appendingPathComponent(adapter.entrypoint)
            guard (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  adapter.runtime != .executable || fm.isExecutableFile(atPath: executable.path) else {
                throw IntegrationPluginError.invalid("adapter entrypoint must be a regular readable file (executable for native runtime)")
            }
        }
        if let icon = plugin.icon {
            let asset = root.appendingPathComponent(icon).standardizedFileURL
            guard asset.path.hasPrefix(root.path + "/"),
                  let source = CGImageSourceCreateWithURL(asset as CFURL, nil),
                  CGImageSourceGetType(source) as String? == "public.png",
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width > 0, image.height > 0, image.width <= 2048, image.height <= 2048 else {
                throw IntegrationPluginError.invalid("icon must decode as a PNG at most 2048 × 2048")
            }
        }
        return plugin
    }

    private static func validateUserConfiguration(_ values: [String: String], schema: [PluginConfigField]?) throws {
        guard values.count <= 64,
              let encoded = try? JSONEncoder().encode(values),
              encoded.count <= 16 * 1024 else {
            throw IntegrationPluginError.invalid("plugin configuration exceeds bounds")
        }
        let schemaByKey = Dictionary(uniqueKeysWithValues: (schema ?? []).map { ($0.key, $0) })
        for (key, value) in values {
            guard key.range(of: "^[A-Za-z0-9_.-]{1,64}$", options: .regularExpression) != nil,
                  value.utf8.count <= 4096 else {
                throw IntegrationPluginError.invalid("invalid plugin configuration key or value")
            }
            if let field = schemaByKey[key] {
                if field.kind == .boolean && !["true", "false"].contains(value) {
                    throw IntegrationPluginError.invalid("boolean configuration value must be true or false")
                }
                if field.kind == .choice, let options = field.options, !options.contains(value) {
                    throw IntegrationPluginError.invalid("choice configuration value not in allowed options")
                }
            }
        }
    }

    public static let builtIns: [IntegrationPlugin] = [
        (.claudeCode, "Claude Code", "dev.warp.Warp-Stable"),
        (.codexCLI, "Codex CLI", "dev.warp.Warp-Stable"),
        (.codexDesktop, "Codex", "com.openai.codex"),
        (.deepseekDesktop, "DeepSeek Harness", "com.deepseek.dsh"),
        (.kimiCLI, "Kimi CLI", "dev.warp.Warp-Stable"),
        (.kimiDesktop, "Kimi Code", "com.kimi.code.desktop"),
        (.pi, "pi", "dev.warp.Warp-Stable")
    ].map { end, name, bundle in
        IntegrationPlugin(id: "builtin.agent.\(end.rawValue)", name: name, workEnd: end, bundleIdentifier: bundle)
    }
}
