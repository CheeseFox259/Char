import AppKit
import CharCore
import CharPlatform

extension CompanionRuntime {
    var softwareIcon: NSImage { softwareIcon(maxPixels:256) }
    func softwareIcon(maxPixels: Int) -> NSImage {
        if let image = skinStore?.resolvedIcon(maxPixels: maxPixels) { return image }
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Icons/Char.png"),
           let image = interfaceImages.image(at:url,maxPixels:maxPixels,owner:"host") { return image }
        return interfaceImages.image(key:"default-vector-icon",maxPixels:maxPixels,owner:"host") {
            DecodedImageCache.thumbnail(PetIconArtwork.rightEdgeIcon(),maxPixels:maxPixels)
        }!
    }
    var enabledWorkEnds: Set<WorkEnd> {
        Set(pluginEntries.filter(\.enabled).compactMap { $0.plugin.workEnd })
    }
    var externallyMonitoredWorkEnds: Set<WorkEnd> {
        (capabilityHost?.monitoredWorkEnds ?? []).intersection(enabledWorkEnds)
    }
    var customPetAnchor: NSPoint { customPetAnchor(for: petPlacement) }
    func customPetAnchor(for placement: PetPlacement) -> NSPoint {
        let anchor = appearancePose(for: placement)?.anchor
        return NSPoint(x: anchor?.x ?? 0.5, y: 1 - (anchor?.y ?? 0.5))
    }
    var customPetSize: NSSize {
        guard let size = resolvedAppearance.pet.canvasSize else { return NSSize(width: petSize, height: petSize) }
        let scale = petSize / Double(max(size.width, size.height))
        return NSSize(width: Double(size.width)*scale, height: Double(size.height)*scale)
    }
    func bubbleVisualStyle(for end: WorkEnd) -> BubbleVisualStyle {
        BubbleVisualStyle.resolve(for: end, settings: settings, pluginEntries: pluginEntries)
    }

    func loungeIcon(resourceURL: URL? = Bundle.main.resourceURL) -> NSImage? {
        if let url = resourceURL?.appendingPathComponent("Icons/lounge.png"),
           let image = interfaceImages.image(at: url, maxPixels: 88, owner: "lounge") {
            return image
        }
        return interfaceImages.image(key: "lounge-placeholder-icon", maxPixels: 88, owner: "lounge") {
            DecodedImageCache.thumbnail(Self.defaultLoungePlaceholderIcon(), maxPixels: 88)
        }
    }

    static func defaultLoungePlaceholderIcon() -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            let card = rect.insetBy(dx: 10, dy: 10)
            NSColor(calibratedRed: 0.14, green: 0.24, blue: 0.36, alpha: 0.95).setFill()
            NSBezierPath(roundedRect: card, xRadius: 12, yRadius: 12).fill()
            NSColor(calibratedRed: 0.36, green: 0.78, blue: 0.96, alpha: 0.9).setStroke()
            let border = NSBezierPath(roundedRect: card.insetBy(dx: 1, dy: 1), xRadius: 11, yRadius: 11)
            border.lineWidth = 2
            border.stroke()
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            "L".draw(in: NSRect(x: card.minX, y: card.minY + 7, width: card.width, height: card.height - 10), withAttributes: [
                .font: NSFont.systemFont(ofSize: 26, weight: .bold),
                .foregroundColor: NSColor.white,
                .paragraphStyle: style,
            ])
            return true
        }
    }

    func pluginDisplayIcon(for entry: IntegrationPluginEntry) -> NSImage {
        let owner = "plugin-card/" + entry.id
        if let url = pluginStore?.iconURL(for: entry.id) ?? entry.packageURL?.appendingPathComponent("icon.png"),
           FileManager.default.fileExists(atPath: url.path),
           let image = interfaceImages.image(at: url, maxPixels: 88, owner: owner) {
            return image
        }
        if let end = entry.plugin.workEnd {
            if let activeIcon = agentIcon(for: end) {
                return activeIcon
            }
            if end == .pi,
               let url = Bundle.main.resourceURL?.appendingPathComponent("Icons/pi.png"),
               let image = interfaceImages.image(at: url, maxPixels: 88, owner: owner) {
                return image
            }
            if end == .claudeCode {
                return interfaceImages.image(key: "fallback/claude-card", maxPixels: 88, owner: owner) {
                    DecodedImageCache.thumbnail(NSImage(size: NSSize(width: 64, height: 64), flipped: false) { _ in
                        let center = NSPoint(x: 32, y: 32)
                        for i in 0..<12 {
                            let angle = CGFloat(i) * .pi / 6
                            let line = NSBezierPath(); line.lineWidth = 5; line.lineCapStyle = .round
                            line.move(to: NSPoint(x: center.x + cos(angle) * 10, y: center.y + sin(angle) * 10))
                            line.line(to: NSPoint(x: center.x + cos(angle) * 23, y: center.y + sin(angle) * 23))
                            NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1).setStroke()
                            line.stroke()
                        }
                        return true
                    }, maxPixels: 88)
                }!
            }
            let bundle: String?
            switch end {
            case .codexCLI, .codexDesktop: bundle = MacOSPlatform.codexBundleID
            case .kimiCLI, .kimiDesktop: bundle = MacOSPlatform.kimiBundleID
            case .deepseekDesktop: bundle = MacOSPlatform.deepseekBundleID
            default: bundle = entry.plugin.bundleIdentifier
            }
            if let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
               let appIcon = interfaceImages.image(key: "application/" + bundle, maxPixels: 88, owner: owner, load: {
                   DecodedImageCache.thumbnail(NSWorkspace.shared.icon(forFile: url.path), maxPixels: 88)
               }) {
                return appIcon
            }
        } else if !entry.plugin.bundleIdentifier.isEmpty,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.plugin.bundleIdentifier),
                  let appIcon = interfaceImages.image(key: "application/" + entry.plugin.bundleIdentifier, maxPixels: 88, owner: owner, load: {
                      DecodedImageCache.thumbnail(NSWorkspace.shared.icon(forFile: url.path), maxPixels: 88)
                  }) {
            return appIcon
        }
        return softwareIcon(maxPixels: 88)
    }

    func agentIcon(for end: WorkEnd) -> NSImage? {
        if end.isLoungeManaged {
            return loungeIcon()
        }
        guard let entry = pluginEntries.first(where: { $0.enabled && $0.plugin.workEnd == end }) else { return nil }
        let owner = "plugin/"+entry.id
        if let url = pluginStore?.iconURL(for:entry.id), let image = interfaceImages.image(at:url,maxPixels:88,owner:owner) { return image }
        if end == .pi, let url = Bundle.main.resourceURL?.appendingPathComponent("Icons/pi.png"),
           let image = interfaceImages.image(at:url,maxPixels:88,owner:owner) { return image }
        // CLI clients retain their own identity, regardless of which terminal hosts them.
        let bundle: String?
        switch end {
        case .claudeCode: bundle = nil // Render Claude's own artwork rather than its terminal host's icon.
        case .codexCLI, .codexDesktop: bundle = MacOSPlatform.codexBundleID
        case .kimiCLI, .kimiDesktop: bundle = MacOSPlatform.kimiBundleID
        case .deepseekDesktop: bundle = MacOSPlatform.deepseekBundleID
        default: bundle = entry.plugin.bundleIdentifier
        }
        if let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            return interfaceImages.image(key:"application/"+bundle,maxPixels:88,owner:owner) {
                DecodedImageCache.thumbnail(NSWorkspace.shared.icon(forFile:url.path),maxPixels:88)
            }
        }
        return interfaceImages.image(key:"fallback/"+end.rawValue,maxPixels:88,owner:owner) {
            DecodedImageCache.thumbnail(NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.white.setFill()
            if end == .claudeCode {
                let center = NSPoint(x: 32, y: 32)
                for i in 0..<12 {
                    let angle = CGFloat(i) * .pi / 6
                    let line = NSBezierPath(); line.lineWidth = 5; line.lineCapStyle = .round
                    line.move(to: NSPoint(x: center.x + cos(angle)*10, y: center.y + sin(angle)*10))
                    line.line(to: NSPoint(x: center.x + cos(angle)*23, y: center.y + sin(angle)*23))
                    NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1).setStroke(); line.stroke()
                }
            } else {
                let label = end == .pi ? "π" : end == .deepseekDesktop ? "D" : end == .kimiCLI || end == .kimiDesktop ? "K" : "C"
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 43, weight: .bold), .foregroundColor: NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.18, alpha: 1)]
                let size = label.size(withAttributes: attrs)
                label.draw(at: NSPoint(x: (rect.width-size.width)/2,y: (rect.height-size.height)/2), withAttributes: attrs)
            }
            return true
            },maxPixels:88)
        }
    }
    func customPetClipDuration(clip: String, placement: PetPlacement? = nil) -> TimeInterval? {
        guard let animation = appearancePose(for: placement ?? petPlacement)?.clips[clip],
              animation.totalFrameCount > 0 else { return nil }
        return Double(animation.totalFrameCount) / animation.fps
    }
    func customPetImage(clip: String, elapsed: TimeInterval, placement: PetPlacement? = nil) -> NSImage? {
        guard let skinStore else { return nil }
        return skinStore.image(clip: clip,elapsed: elapsed,placement: (placement ?? petPlacement).rawValue,maxPixels:Int(ceil(petSize*2.2)))
    }
    func reloadPlugins() {
        do {
            guard let pluginStore else { return }
            let registry = pluginStore.directory.appendingPathComponent("registry.json")
            var fileInfo = stat()
            let hasFile = registry.path.withCString { stat($0, &fileInfo) } == 0
            let stamp = hasFile
                ? "\(fileInfo.st_ino):\(fileInfo.st_mtimespec.tv_sec):\(fileInfo.st_mtimespec.tv_nsec):\(fileInfo.st_size)"
                : ""
            guard stamp != pluginRegistryStamp else { return }
            try pluginStore.reload()
            pluginRegistryStamp = stamp
            pluginRegistryRevision = hasFile
                ? Date(timeIntervalSince1970: Double(fileInfo.st_mtimespec.tv_sec) + Double(fileInfo.st_mtimespec.tv_nsec) / 1e9)
                : nil
            let next = pluginStore.entries
            // Imported artwork can change while identity and capabilities stay the same.
            interfaceImages.removeOwners(prefix:"plugin/")
            guard next != pluginEntries else { panel?.surface.refresh(); return }
            let old = enabledWorkEnds
            let replaced = Set(next.compactMap { entry -> WorkEnd? in
                guard entry.enabled, let previous = pluginEntries.first(where: { $0.id == entry.id }),
                      previous.plugin != entry.plugin || previous.packageURL != entry.packageURL else { return nil }
                return entry.plugin.workEnd
            })
            pluginEntries = next
            for end in old.subtracting(enabledWorkEnds).union(replaced) { router.remove(workEnd: end) }
            if let migrated = pluginStore.migratedLegacySourceStates["builtin.source.tabbit"], migrated == false {
                settings.preciseTabbitReturnEnabled = false
            }
            if let migrated = pluginStore.migratedLegacySourceStates["builtin.source.vscode"], migrated == false {
                settings.preciseVSCodeReturnEnabled = false
            }
            platform?.configure(
                plugins: next.filter(\.enabled).map(\.plugin),
                preciseTabbit: settings.preciseTabbitReturnEnabled,
                preciseVSCode: settings.preciseVSCodeReturnEnabled
            )
            if let anchor = router.snapshot.hold?.anchor,
               anchor.accuracy == .exact && capabilityOrigins[anchor.id] == nil && platform?.isAnchorValid(anchor) == false {
                router.endHold()
            }
            if !replaced.isEmpty { observationGeneration.configure(enabled: enabledWorkEnds.subtracting(replaced), externallyMonitored: externallyMonitoredWorkEnds, at: Date()) }
            observationGeneration.configure(enabled: enabledWorkEnds, externallyMonitored: externallyMonitoredWorkEnds, at: Date())
            let configuration = observationGeneration
            Task { await worker?.configure(configuration) }
            configureCapabilityHost()
            publish(forceRefresh: true)
        } catch { setupSection = "plugins"; setupMessage = localized("插件未重新加载：\(error)", "Could not reload plugins: \(error)") }
    }
    func setPlugin(_ id: String, enabled: Bool) {
        do { try pluginStore?.setEnabled(enabled, for: id); reloadPlugins() }
        catch { setupSection = "plugins"; setupMessage = localized("无法修改插件：\(error)", "Could not update plugin: \(error)") }
    }
    func deletePlugin(_ id: String, cleanIntegration: Bool = false) {
        if cleanIntegration {
            guard !busy, let entry = pluginEntries.first(where: { $0.id == id }), let host = capabilityHost else { return }
            busy = true
            Task {
                do {
                    let shared = pluginStore?.shouldRetainSharedIntegration(whenRemoving: id) ?? false
                    _ = try await host.lifecycle(effectiveCapabilityEntry(entry), method: "uninstall", params: ["retainSharedIntegration": shared])
                    try pluginStore?.remove(id: id); reloadPlugins()
                } catch { setupSection = "plugins"; setupMessage = localized("无法卸载插件：\(error)", "Could not uninstall plugin: \(error)") }
                busy = false
            }
        } else {
            do { try pluginStore?.remove(id: id); reloadPlugins() }
            catch { setupSection = "plugins"; setupMessage = localized("无法删除插件：\(error)", "Could not delete plugin: \(error)") }
        }
    }
    func restorePlugins() {
        do { try pluginStore?.restoreBuiltIns(); reloadPlugins() }
        catch { setupSection = "plugins"; setupMessage = localized("无法恢复插件：\(error)", "Could not restore plugins: \(error)") }
    }
    func importPlugin() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.title = localized("导入 .charintegration 目录或 .zip 插件包", "Import .charintegration folder or .zip archive")
        picker.prompt = localized("导入", "Import")
        if picker.runModal() == .OK, let url = picker.url {
            _ = importPluginPackage(from: url)
        }
    }

    @discardableResult
    func importPluginPackage(from url: URL) -> Bool {
        do {
            let manifest = try PackageArchiveIO.withPreparedRoot(
                at: url,
                maxBytes: 8 * 1024 * 1024,
                maxEntries: 512,
                markerFile: "manifest.json"
            ) { root in
                try JSONDecoder().decode(IntegrationPlugin.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
            }
            if !demo, manifest.adapter != nil {
                let alert = NSAlert()
                alert.messageText = localized("运行能力插件？", "Run capability plugin?")
                alert.informativeText = localized("\(manifest.name) 会以当前用户权限运行进程。请只导入可信代码。", "\(manifest.name) runs a process with your user permissions. Import trusted code only.")
                alert.addButton(withTitle: localized("导入", "Import")); alert.addButton(withTitle: localized("取消", "Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return false }
            }
            try pluginStore?.importPackage(at: url, replacingExisting: true)
            setupMessage = ""
            reloadPlugins()
            return true
        } catch {
            setupSection = "plugins"
            setupMessage = localized("导入失败：\(error)", "Import failed: \(error)")
            return false
        }
    }

    func exportPluginGUI(_ id: String) {
        guard !demo, let entry = pluginEntries.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        let slug = entry.id.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
        panel.nameFieldStringValue = "\(slug).charintegration.zip"
        panel.title = localized("导出插件包 (.zip)", "Export Integration Plugin (.zip)")
        panel.prompt = localized("导出", "Export")
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let fallbackURL = effectiveCapabilityEntry(entry).packageURL
                try pluginStore?.exportPackage(id: id, to: url, fallbackPackageURL: fallbackURL)
                setupMessage = ""
            } catch {
                setupSection = "plugins"
                setupMessage = localized("导出插件失败：\(error)", "Could not export plugin: \(error)")
            }
        }
    }
    func importSkin() {
        importAppearanceOrPresetGUI()
    }
    func selectSkin(_ id: String) {
        do { try skinStore?.select(id: id); refreshSkins() }
        catch { setupSection = "appearance"; setupMessage = localized("无法选择形象：\(error)", "Could not select appearance: \(error)") }
    }
    func deleteSkin(_ id: String) {
        do { try skinStore?.delete(id: id); refreshSkins() }
        catch { setupSection = "appearance"; setupMessage = localized("无法删除形象：\(error)", "Could not delete appearance: \(error)") }
    }
    func refreshSkins() {
        skins = skinStore?.skins ?? []
        selectedSkinID = skinStore?.selectedSkin.id ?? "char.default"
        selectedThemeID = skinStore?.selectedTheme ?? ""
        slotSelection = skinStore?.slotSelection ?? AppearanceSlotSelection()
        appearanceOverrides = skinStore?.overrides ?? AppearanceOverrides()
        presets = presetStore?.presets ?? []
        activePresetID = presetStore?.activePresetID
        if panel != nil {
            syncAppearanceRuntime()
        }
        NSApp.applicationIconImage = softwareIcon
        panel?.surface.refresh()
        refreshAppearanceStatusBar()
    }
}
