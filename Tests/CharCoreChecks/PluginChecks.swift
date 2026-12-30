import Foundation
import CharCore

struct PluginChecks {
    func testPersistenceAndHotReload() throws {
        let root = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try IntegrationPluginStore(directory: root)
        try checkEqual(store.entries.count, 7)
        let mirror = try IntegrationPluginStore(directory: root)
        let id = "builtin.agent.pi"
        try store.setEnabled(false, for: id)
        try mirror.reload()
        try checkEqual(mirror.entries.first { $0.id == id }?.enabled, false)
        try store.remove(id: id)
        let restarted = try IntegrationPluginStore(directory: root)
        try check(!restarted.entries.contains { $0.id == id }, "removed builtin resurrected")
        try restarted.restoreBuiltIns()
        try checkEqual(restarted.entries.count, 7)
        try checkEqual(restarted.entries.first { $0.id == id }?.enabled, true)
    }

    func testBundledDefaultUpgradeAndRestore() throws {
        let root = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let catalog = root.appendingPathComponent("catalog")
        let package = root.appendingPathComponent("default.charintegration")
        let old = try IntegrationPluginStore(directory: catalog)
        let id = "builtin.agent.codexDesktop"
        try old.setEnabled(false, for: id)
        var plugin = IntegrationPlugin(id: id, name: "Codex", workEnd: .codexDesktop,
            bundleIdentifier: "com.openai.codex", version: "0.6.0",
            adapter: AdapterDescriptor(runtime: .python3, entrypoint: "adapter.py", capabilities: [.monitor, .feedback]))
        try writePackage(plugin, at: package)
        try Data("# fixture runtime".utf8).write(to: package.appendingPathComponent("adapter.py"))
        let fresh = try IntegrationPluginStore(directory: root.appendingPathComponent("fresh"), bundledPackages: [package])
        try check(fresh.entries.first { $0.id == id }?.enabled == true)
        try checkEqual(fresh.entries.first { $0.id == id }?.packageURL?.path, package.path)
        let upgraded = try IntegrationPluginStore(directory: catalog, bundledPackages: [package])
        let entry = upgraded.entries.first { $0.id == id }!
        try check(entry.isBuiltIn && !entry.enabled)
        try checkEqual(entry.packageURL?.path, package.path)
        try checkEqual(entry.plugin.version, "0.6.0")
        try checkEqual(upgraded.entries.count, 7)
        // A later application bundle updates the implementation, not user state.
        plugin.version = "0.7.0"
        let nextPackage = root.appendingPathComponent("next.charintegration")
        try writePackage(plugin, at: nextPackage)
        try Data("# next runtime".utf8).write(to: nextPackage.appendingPathComponent("adapter.py"))
        let next = try IntegrationPluginStore(directory: catalog, bundledPackages: [nextPackage])
        try checkEqual(next.entries.first { $0.id == id }?.plugin.version, "0.7.0")
        try checkEqual(next.entries.first { $0.id == id }?.enabled, false)
        try checkEqual(next.entries.first { $0.id == id }?.packageURL?.path, nextPackage.path)
        try next.remove(id: id)
        let restarted = try IntegrationPluginStore(directory: catalog, bundledPackages: [package])
        try check(!restarted.entries.contains { $0.id == id }, "deleted default resurrected")
        try restarted.restoreBuiltIns()
        try checkEqual(restarted.entries.first { $0.id == id }?.packageURL?.path, package.path)
        // Imported replacements belong to the user, even after a host update.
        plugin.version = "custom"
        let custom = root.appendingPathComponent("custom.charintegration")
        try writePackage(plugin, at: custom)
        try Data("# custom runtime".utf8).write(to: custom.appendingPathComponent("adapter.py"))
        let replacement = try restarted.importPackage(at: custom, replacingExisting: true)
        let updated = try IntegrationPluginStore(directory: catalog, bundledPackages: [package])
        try checkEqual(updated.entries.first { $0.id == id }?.plugin.version, "custom")
        try checkEqual(updated.entries.first { $0.id == id }?.packageURL, replacement.packageURL)
        try updated.restoreBuiltIns()
        try checkEqual(updated.entries.first { $0.id == id }?.isBuiltIn, false)
    }

    func testImportConflictsAndAtomicFailures() throws {
        let root = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let catalog = root.appendingPathComponent("catalog")
        let package = root.appendingPathComponent("custom.charintegration")
        let store = try IntegrationPluginStore(directory: catalog)
        var plugin = IntegrationPlugin(id: "custom.pi", name: "My pi",
            workEnd: .pi, bundleIdentifier: "dev.warp.Warp-Stable")
        try writePackage(plugin, at: package)
        let before = try Data(contentsOf: catalog.appendingPathComponent("registry.json"))
        try expectFailure { _ = try store.importPackage(at: package) }
        try checkEqual(try Data(contentsOf: catalog.appendingPathComponent("registry.json")), before)
        try store.setEnabled(false, for: "builtin.agent.pi")
        let imported = try store.importPackage(at: package)
        try check(imported.enabled && !imported.isBuiltIn)
        try check(imported.packageURL != package, "package was not copied")
        try expectFailure { _ = try store.importPackage(at: package) }
        try expectFailure { try store.setEnabled(true, for: "builtin.agent.pi") }
        try checkEqual(store.entries.first { $0.id == "builtin.agent.pi" }?.enabled, false)
        try store.remove(id: plugin.id)
        try check(!FileManager.default.fileExists(atPath: imported.packageURL!.path))
        plugin.schemaVersion = 4
        try writePackage(plugin, at: package)
        let installedCount = store.entries.count
        try expectFailure { _ = try store.importPackage(at: package) }
        try checkEqual(store.entries.count, installedCount)
        plugin.schemaVersion = 3; plugin.bundleIdentifier = "invalid"
        try writePackage(plugin, at: package)
        try expectFailure { _ = try store.importPackage(at: package) }
        plugin.bundleIdentifier = "com.example.app"; plugin.workEnd = nil
        try writePackage(plugin, at: package)
        try expectFailure { _ = try store.importPackage(at: package) }
    }

    func testAssetsAndSymlinks() throws {
        let root = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("source.charintegration")
        let store = try IntegrationPluginStore(directory: root.appendingPathComponent("catalog"))
        var plugin = IntegrationPlugin(id: "custom.source", name: "Example",
            bundleIdentifier: "com.example.app", returnAdapter: .application, icon: "icon.png")
        try writePackage(plugin, at: package)
        // A real, lossless one-pixel PNG (decoded by the same loader used by the application).
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a4WQAAAAASUVORK5CYII=")!
        try png.write(to: package.appendingPathComponent("icon.png"))
        let entry = try store.importPackage(at: package)
        try checkEqual(try Data(contentsOf: store.iconURL(for: entry.id)!), png)
        try store.remove(id: entry.id)
        plugin.icon = "../outside.png"
        try writePackage(plugin, at: package)
        try expectFailure { _ = try store.importPackage(at: package) }
        plugin.icon = "icon.png"
        try writePackage(plugin, at: package)
        try FileManager.default.removeItem(at: package.appendingPathComponent("icon.png"))
        let external = root.appendingPathComponent("outside.png"); try png.write(to: external)
        try FileManager.default.createSymbolicLink(at: package.appendingPathComponent("icon.png"), withDestinationURL: external)
        try expectFailure { _ = try store.importPackage(at: package) }
        try checkEqual(store.entries.count, 7)

        // Verify .charintegration.zip direct import & export round-trip, plus sharedGroup reference counting
        let zipPkgDir = root.appendingPathComponent("zipped.charintegration")
        let zipPlugin = IntegrationPlugin(
            id: "custom.shared.one", name: "Shared One", workEnd: .pi,
            bundleIdentifier: "dev.warp.Warp-Stable", icon: "icon.png",
            author: "Char Team", summary: "Self-contained zip test",
            sharedGroup: "com.example.shared", setupHint: "Restart client after install"
        )
        try writePackage(zipPlugin, at: zipPkgDir)
        try png.write(to: zipPkgDir.appendingPathComponent("icon.png"))
        try store.setEnabled(false, for: "builtin.agent.pi")
        let zipArchive = root.appendingPathComponent("zipped.charintegration.zip")
        try PackageArchiveIO.createZip(from: zipPkgDir, to: zipArchive)
        let zipEntry = try store.importPackage(at: zipArchive)
        try checkEqual(zipEntry.plugin.sharedGroup, "com.example.shared")
        try checkEqual(zipEntry.plugin.setupHint, "Restart client after install")

        let secondDir = root.appendingPathComponent("shared-two.charintegration")
        try store.setEnabled(false, for: "builtin.agent.claudeCode")
        let secondPlugin = IntegrationPlugin(
            id: "custom.shared.two", name: "Shared Two", workEnd: .claudeCode,
            bundleIdentifier: "dev.warp.Warp-Stable", sharedGroup: "com.example.shared"
        )
        try writePackage(secondPlugin, at: secondDir)
        _ = try store.importPackage(at: secondDir)
        try check(store.shouldRetainSharedIntegration(whenRemoving: "custom.shared.one"))
        try store.setEnabled(false, for: "custom.shared.two")
        try check(!store.shouldRetainSharedIntegration(whenRemoving: "custom.shared.one"))
        let exportedZip = root.appendingPathComponent("reexported.charintegration.zip")
        try store.exportPackage(id: "custom.shared.one", to: exportedZip)
        let validatedExport = try IntegrationPluginStore.validatePackage(at: exportedZip)
        try checkEqual(validatedExport.id, "custom.shared.one")
        try store.remove(id: "custom.shared.one")
        try store.remove(id: "custom.shared.two")
        try store.setEnabled(true, for: "builtin.agent.pi")
        try store.setEnabled(true, for: "builtin.agent.claudeCode")
    }

    func testCurrentFormatsAndUnifiedCapabilities() throws {
        let root = temporaryDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let store = try IntegrationPluginStore(directory: root)
        try store.setEnabled(false, for: "builtin.agent.pi")
        let registryURL = root.appendingPathComponent("registry.json")
        var registry = try JSONSerialization.jsonObject(with: Data(contentsOf: registryURL)) as! [String: Any]
        registry["schemaVersion"] = 3
        var records = registry["records"] as! [[String: Any]]
        for index in records.indices {
            var manifest = records[index]["plugin"] as! [String: Any]
            manifest["schemaVersion"] = 2
            records[index]["plugin"] = manifest
        }
        // Inject retired legacy builtin.source.* entries to verify automatic upgrade pruning and state capture.
        records.append([
            "plugin": ["schemaVersion": 3, "id": "builtin.source.wechat", "name": "WeChat", "bundleIdentifier": "com.tencent.xinWeChat", "returnAdapter": "application"],
            "enabled": true,
            "isBuiltIn": true,
        ])
        records.append([
            "plugin": ["schemaVersion": 3, "id": "builtin.source.tabbit", "name": "Tabbit", "bundleIdentifier": "com.tabbit-ai.Tabbit", "returnAdapter": "tabbit"],
            "enabled": false,
            "isBuiltIn": true,
        ])
        registry["records"] = records
        registry["tombstones"] = ["builtin.source.wechat"]
        try JSONSerialization.data(withJSONObject: registry).write(to: registryURL)
        let migrated = try IntegrationPluginStore(directory: root)
        try checkEqual(migrated.entries.first { $0.id == "builtin.agent.pi" }?.enabled, false)
        try check(!migrated.entries.contains { $0.id.hasPrefix("builtin.source.") })
        try checkEqual(migrated.migratedLegacySourceStates["builtin.source.tabbit"], false)
        try migrated.setEnabled(true, for: "builtin.agent.pi")
        let upgraded = try JSONSerialization.jsonObject(with: Data(contentsOf: registryURL)) as! [String: Any]
        try checkEqual(upgraded["schemaVersion"] as? Int, 3)
        try check(!(upgraded["tombstones"] as! [String]).contains("builtin.source.wechat"))
        for record in upgraded["records"] as! [[String: Any]] {
            try check((record["plugin"] as! [String: Any])["kind"] == nil)
        }
        let packageBefore = try Data(contentsOf: registryURL)
        for oldVersion in [1,2] {
            let unsupported = root.appendingPathComponent("unsupported.charintegration")
            let manifest = IntegrationPlugin(schemaVersion: oldVersion,id: "unsupported.app",name: "Unsupported",
                                             bundleIdentifier: "com.example.unsupported",returnAdapter: .application)
            try writePackage(manifest,at: unsupported)
            try expectFailure { _ = try migrated.importPackage(at: unsupported) }
            try checkEqual(try Data(contentsOf: registryURL),packageBefore)
        }
        try check(migrated.entries.allSatisfy { $0.plugin.schemaVersion == 3 })
        // Independent capabilities coexist on one record; precise return conflicts remain enforced across custom packages.
        try migrated.setEnabled(false, for: "builtin.agent.codexDesktop")
        let customVS = root.appendingPathComponent("custom-vs.charintegration")
        try writePackage(IntegrationPlugin(id: "custom.vscode.origin", name: "Custom VS", bundleIdentifier: "com.microsoft.VSCode", returnAdapter: .vscode), at: customVS)
        _ = try migrated.importPackage(at: customVS)
        let package = root.appendingPathComponent("combined.charintegration")
        let combined = IntegrationPlugin(id: "custom.combined", name: "Combined",
            workEnd: .codexDesktop, bundleIdentifier: "com.microsoft.VSCode", returnAdapter: .vscode)
        try writePackage(combined, at: package)
        try expectFailure { _ = try migrated.importPackage(at: package) }
        try migrated.setEnabled(false, for: "custom.vscode.origin")
        _ = try migrated.importPackage(at: package)
        // Built-in CLI observers all share Warp without owning its generic return path.
        try checkEqual(migrated.entries.filter { $0.enabled && $0.plugin.bundleIdentifier == "dev.warp.Warp-Stable" }.count, 4)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("char-plugin-check-" + UUID().uuidString)
    }
    private func writePackage(_ plugin: IntegrationPlugin, at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try JSONEncoder().encode(plugin).write(to: url.appendingPathComponent("manifest.json"), options: .atomic)
    }
    private func expectFailure(_ action: () throws -> Void) throws {
        do { try action() } catch { return }
        try check(false, "invalid mutation succeeded")
    }
}
