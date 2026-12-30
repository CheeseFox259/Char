import AppKit
import CharCore
import Foundation

public struct PresetLayoutSnapshot: Codable, Equatable, Sendable {
    public var petSize: Double
    public var bubbleDistance: Double
    public var customBubbleDistance: Bool
    public var bubbleLimit: Int?
    public var agentBubbleStyles: [String: BubbleVisualStyle]

    public init(
        petSize: Double = 48,
        bubbleDistance: Double = 20,
        customBubbleDistance: Bool = false,
        bubbleLimit: Int? = nil,
        agentBubbleStyles: [String: BubbleVisualStyle] = [:]
    ) {
        self.petSize = min(88, max(36, petSize.isFinite ? petSize : 48))
        self.bubbleDistance = min(72, max(8, bubbleDistance.isFinite ? bubbleDistance : 20))
        self.customBubbleDistance = customBubbleDistance
        self.bubbleLimit = bubbleLimit.map { min(12, max(2, $0)) }
        self.agentBubbleStyles = agentBubbleStyles
    }
}

public struct AppearancePreset: Codable, Identifiable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var updatedAt: Date
    public var slots: AppearanceSlotSelection
    public var overrides: AppearanceOverrides
    public var useAppearanceBehavior: Bool
    public var layout: PresetLayoutSnapshot
    /// Legacy v1 single-file attention paths under `audio/`.
    public var attentionAudioFiles: [String: String]
    /// Unified 8-event random voice pool relative paths under `audio/`, keyed by `SoundModule.allowedBindings`.
    public var customAudioPoolFiles: [String: [String]]?

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        updatedAt: Date = Date(),
        slots: AppearanceSlotSelection,
        overrides: AppearanceOverrides = AppearanceOverrides(),
        useAppearanceBehavior: Bool = true,
        layout: PresetLayoutSnapshot = PresetLayoutSnapshot(),
        attentionAudioFiles: [String: String] = [:],
        customAudioPoolFiles: [String: [String]]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.updatedAt = updatedAt
        self.slots = slots
        self.overrides = overrides
        self.useAppearanceBehavior = useAppearanceBehavior
        self.layout = layout
        self.attentionAudioFiles = attentionAudioFiles
        self.customAudioPoolFiles = customAudioPoolFiles
    }
}

/// Manages local named presets and zero-compile self-contained `.charpreset` / `.charpreset.zip` archives.
public final class AppearancePresetStore {
    public let directory: URL
    public private(set) var presets: [AppearancePreset] = []
    public private(set) var activePresetID: String?

    private struct ActiveState: Codable {
        var activePresetID: String?
    }

    private var activeStateURL: URL { directory.appendingPathComponent("active.json") }

    public init(directory: URL) throws {
        self.directory = directory.standardizedFileURL
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        reload()
    }

    public func reload() {
        let fm = FileManager.default
        var loaded: [AppearancePreset] = []
        let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in items where url.pathExtension == "charpreset" {
            let jsonURL = url.appendingPathComponent("preset.json")
            guard let data = try? Data(contentsOf: jsonURL),
                  let preset = try? Self.decodeAndValidateManifest(data, root: url),
                  !loaded.contains(where: { $0.id == preset.id }) else { continue }
            loaded.append(preset)
        }
        presets = loaded.sorted {
            if $0.name.localizedStandardCompare($1.name) == .orderedSame { return $0.id < $1.id }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        if let data = try? Data(contentsOf: activeStateURL),
           let state = try? JSONDecoder().decode(ActiveState.self, from: data),
           let active = state.activePresetID,
           presets.contains(where: { $0.id == active }) {
            activePresetID = active
        } else {
            activePresetID = nil
        }
    }

    public func setActivePreset(id: String?) {
        let valid = id.flatMap { candidate in presets.contains(where: { $0.id == candidate }) ? candidate : nil }
        activePresetID = valid
        if let data = try? JSONEncoder().encode(ActiveState(activePresetID: valid)) {
            try? data.write(to: activeStateURL, options: .atomic)
        }
    }

    public func presetDirectory(for id: String) -> URL {
        directory.appendingPathComponent(id + ".charpreset", isDirectory: true)
    }

    public func resolvedAttentionAudioPaths(for preset: AppearancePreset) -> [String: String] {
        let root = presetDirectory(for: preset.id)
        var resolved: [String: String] = [:]
        for (group, relPath) in preset.attentionAudioFiles {
            let fileURL = root.appendingPathComponent(relPath)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                resolved[group] = fileURL.path
            }
        }
        return resolved
    }

    public func resolvedAudioPools(for preset: AppearancePreset) -> [String: [String]] {
        let root = presetDirectory(for: preset.id)
        var pools: [String: [String]] = [:]
        for (binding, relPaths) in preset.customAudioPoolFiles ?? [:] {
            let existing = relPaths.map { root.appendingPathComponent($0).path }
                .filter { FileManager.default.fileExists(atPath: $0) }
            if !existing.isEmpty { pools[binding] = existing }
        }
        for (group, relPath) in preset.attentionAudioFiles where pools[group] == nil {
            let abs = root.appendingPathComponent(relPath).path
            if FileManager.default.fileExists(atPath: abs) { pools[group] = [abs] }
        }
        return pools
    }

    public func hydratedOverrides(for preset: AppearancePreset) -> AppearanceOverrides {
        var hydrated = preset.overrides
        let pools = resolvedAudioPools(for: preset)
        hydrated.customSoundPools = pools.isEmpty ? nil : pools
        return hydrated
    }

    @discardableResult
    public func savePreset(
        id existingID: String? = nil,
        name: String,
        slots: AppearanceSlotSelection,
        overrides: AppearanceOverrides,
        useAppearanceBehavior: Bool,
        layout: PresetLayoutSnapshot,
        externalAttentionAudioPaths: [String: String]
    ) throws -> AppearancePreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            throw PetSkinError.invalid("preset name must be 1...80 characters")
        }
        let presetID = existingID ?? Self.makeUniqueID(from: trimmed, existing: Set(presets.map(\.id)))
        guard Self.isValidID(presetID) else {
            throw PetSkinError.invalid("invalid preset identifier: \(presetID)")
        }

        let fm = FileManager.default
        let staging = directory.appendingPathComponent(".preset-\(UUID().uuidString).charpreset", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var relativeAudio: [String: String] = [:]
        var relativePools: [String: [String]] = [:]
        let validGroups = Set(AttentionPresentationGroup.allCases.map(\.rawValue))

        // Merge unified overrides.customSoundPools and legacy externalAttentionAudioPaths into self-contained audio/ files.
        var combinedPools = overrides.customSoundPools ?? [:]
        for (group, absPath) in externalAttentionAudioPaths where validGroups.contains(group) && combinedPools[group] == nil {
            combinedPools[group] = [absPath]
        }

        for (binding, paths) in combinedPools where SoundModule.allowedBindings.contains(binding) {
            var bundledList: [String] = []
            for (idx, absPath) in paths.prefix(24).enumerated() {
                let sourceURL = URL(fileURLWithPath: absPath)
                let ext = sourceURL.pathExtension.lowercased()
                guard PetSkinSound.supportedExtensions.contains(ext),
                      fm.fileExists(atPath: sourceURL.path),
                      let sound = NSSound(contentsOf: sourceURL, byReference: true),
                      sound.duration > 0, sound.duration <= 60 else { continue }
                let audioDir = staging.appendingPathComponent("audio", isDirectory: true)
                try fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
                let rel = idx == 0 && paths.count == 1 && validGroups.contains(binding)
                    ? "audio/\(binding).\(ext)"
                    : "audio/\(binding)-\(idx).\(ext)"
                try fm.copyItem(at: sourceURL, to: staging.appendingPathComponent(rel))
                bundledList.append(rel)
            }
            if !bundledList.isEmpty {
                relativePools[binding] = bundledList
                if validGroups.contains(binding), bundledList.count == 1 {
                    relativeAudio[binding] = bundledList[0]
                }
            }
        }

        // Never persist machine-local absolute file paths inside portable preset.json.
        var portableOverrides = overrides
        portableOverrides.customSoundPools = nil

        let preset = AppearancePreset(
            schemaVersion: 1,
            id: presetID,
            name: trimmed,
            updatedAt: Date(),
            slots: slots,
            overrides: portableOverrides,
            useAppearanceBehavior: useAppearanceBehavior,
            layout: layout,
            attentionAudioFiles: relativeAudio,
            customAudioPoolFiles: relativePools.isEmpty ? nil : relativePools
        )
        let encoder = Self.makeEncoder()
        try encoder.encode(preset).write(to: staging.appendingPathComponent("preset.json"), options: .atomic)

        let target = presetDirectory(for: presetID)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: target)
        }
        reload()
        setActivePreset(id: presetID)
        return preset
    }

    @discardableResult
    public func renamePreset(id: String, newName: String) throws -> AppearancePreset {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            throw PetSkinError.invalid("preset name must be 1...80 characters")
        }
        guard var preset = presets.first(where: { $0.id == id }) else {
            throw PetSkinError.invalid("preset not found: \(id)")
        }
        preset.name = trimmed
        preset.updatedAt = Date()
        let root = presetDirectory(for: id)
        try Self.makeEncoder().encode(preset).write(to: root.appendingPathComponent("preset.json"), options: .atomic)
        reload()
        return preset
    }

    @discardableResult
    public func duplicatePreset(id: String, newName: String? = nil) throws -> AppearancePreset {
        guard let sourcePreset = presets.first(where: { $0.id == id }) else {
            throw PetSkinError.invalid("preset not found: \(id)")
        }
        let audioPaths = resolvedAttentionAudioPaths(for: sourcePreset)
        let copyName = newName ?? (sourcePreset.name + " Copy")
        return try savePreset(
            name: String(copyName.prefix(80)),
            slots: sourcePreset.slots,
            overrides: hydratedOverrides(for: sourcePreset),
            useAppearanceBehavior: sourcePreset.useAppearanceBehavior,
            layout: sourcePreset.layout,
            externalAttentionAudioPaths: audioPaths
        )
    }

    public func deletePreset(id: String) throws {
        let target = presetDirectory(for: id)
        guard FileManager.default.fileExists(atPath: target.path) else {
            throw PetSkinError.invalid("preset not found: \(id)")
        }
        try FileManager.default.removeItem(at: target)
        if activePresetID == id {
            setActivePreset(id: nil)
        }
        reload()
    }

    /// Exports a self-contained `.charpreset.zip` (or `.charpreset` directory) bundling every referenced `.charpet` and audio file.
    public func exportPreset(id: String, skinStore: PetSkinStore, to destinationURL: URL, asZip: Bool = true) throws {
        guard let preset = presets.first(where: { $0.id == id }) else {
            throw PetSkinError.invalid("preset not found: \(id)")
        }
        let fm = FileManager.default
        let tempWork = fm.temporaryDirectory.appendingPathComponent("char-preset-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempWork, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempWork) }

        let bundleRoot = tempWork.appendingPathComponent(preset.id + ".charpreset", isDirectory: true)
        try fm.copyItem(at: presetDirectory(for: preset.id), to: bundleRoot)

        let referencedIDs = preset.slots.referencedPackageIDs
        if !referencedIDs.isEmpty {
            let pkgDir = bundleRoot.appendingPathComponent("packages", isDirectory: true)
            try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
            for pkgID in referencedIDs.sorted() {
                guard let pkgSource = skinStore.packageDirectoryURL(for: pkgID) else {
                    throw PetSkinError.invalid("referenced package is missing from local catalog: \(pkgID)")
                }
                try fm.copyItem(at: pkgSource, to: pkgDir.appendingPathComponent(pkgID + ".charpet", isDirectory: true))
            }
        }

        // Self-validate the exported bundle before publishing.
        _ = try Self.validatePresetPackage(at: bundleRoot)

        if asZip {
            try AppearanceArchiveIO.createZip(from: bundleRoot, to: destinationURL)
        } else {
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: bundleRoot)
            } else {
                try fm.moveItem(at: bundleRoot, to: destinationURL)
            }
        }
    }

    public static func validatePresetPackage(at source: URL) throws -> (preset: AppearancePreset, bundledManifests: [PetSkinManifest]) {
        try AppearanceArchiveIO.withPreparedRoot(
            at: source,
            maxBytes: 96 * 1024 * 1024,
            maxEntries: 4500,
            markerFile: "preset.json"
        ) { root in
            let presetData = try Data(contentsOf: root.appendingPathComponent("preset.json"))
            let preset = try decodeAndValidateManifest(presetData, root: root)
            var bundled: [PetSkinManifest] = []
            let packagesDir = root.appendingPathComponent("packages", isDirectory: true)
            if FileManager.default.fileExists(atPath: packagesDir.path) {
                let items = try FileManager.default.contentsOfDirectory(at: packagesDir, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent != ".DS_Store" }
                for item in items {
                    guard item.pathExtension == "charpet" else {
                        throw PetSkinError.invalid("unexpected file in preset packages/: \(item.lastPathComponent)")
                    }
                    let manifest = try PetSkinStore.validatePackage(at: item)
                    bundled.append(manifest)
                }
            }
            return (preset, bundled)
        }
    }

    @discardableResult
    public func importPreset(at source: URL, into skinStore: PetSkinStore, replacingExisting: Bool = true) throws -> AppearancePreset {
        try AppearanceArchiveIO.withPreparedRoot(
            at: source,
            maxBytes: 96 * 1024 * 1024,
            maxEntries: 4500,
            markerFile: "preset.json"
        ) { root in
            let fm = FileManager.default
            let presetData = try Data(contentsOf: root.appendingPathComponent("preset.json"))
            let preset = try Self.decodeAndValidateManifest(presetData, root: root)

            let packagesDir = root.appendingPathComponent("packages", isDirectory: true)
            var packageDirs: [URL] = []
            if fm.fileExists(atPath: packagesDir.path) {
                packageDirs = try fm.contentsOfDirectory(at: packagesDir, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "charpet" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                for pkgURL in packageDirs {
                    _ = try PetSkinStore.validatePackage(at: pkgURL)
                }
            }

            // Stage local preset directory (preset.json + audio/, without duplicating packages/ inside presets/).
            let staging = directory.appendingPathComponent(".import-preset-\(UUID().uuidString).charpreset", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            try presetData.write(to: staging.appendingPathComponent("preset.json"), options: .atomic)
            let sourceAudioDir = root.appendingPathComponent("audio", isDirectory: true)
            if fm.fileExists(atPath: sourceAudioDir.path) {
                try fm.copyItem(at: sourceAudioDir, to: staging.appendingPathComponent("audio", isDirectory: true))
            }
            _ = try Self.decodeAndValidateManifest(presetData, root: staging)

            for pkgURL in packageDirs {
                try skinStore.importPackage(at: pkgURL, replacingExisting: replacingExisting)
            }

            let target = presetDirectory(for: preset.id)
            if fm.fileExists(atPath: target.path) {
                guard replacingExisting else { throw PetSkinError.duplicateID }
                _ = try fm.replaceItemAt(target, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: target)
            }
            reload()
            setActivePreset(id: preset.id)
            return preset
        }
    }

    private static func decodeAndValidateManifest(_ data: Data, root: URL) throws -> AppearancePreset {
        guard data.count <= 128 * 1024 else {
            throw PetSkinError.invalid("preset.json exceeds 128 KiB")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let preset = try decoder.decode(AppearancePreset.self, from: data)
        guard preset.schemaVersion == 1 else {
            throw PetSkinError.invalid("unsupported preset schemaVersion: \(preset.schemaVersion)")
        }
        guard isValidID(preset.id),
              !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              preset.name.count <= 80 else {
            throw PetSkinError.invalid("invalid preset identity")
        }
        let validGroups = Set(AttentionPresentationGroup.allCases.map(\.rawValue))
        for (group, relPath) in preset.attentionAudioFiles {
            guard validGroups.contains(group),
                  relPath.hasPrefix("audio/"),
                  PetSkinStore.safeAssetPath(relPath),
                  PetSkinSound.supportedExtensions.contains(URL(fileURLWithPath: relPath).pathExtension.lowercased()) else {
                throw PetSkinError.invalid("invalid preset audio path: \(relPath)")
            }
            let fileURL = root.appendingPathComponent(relPath)
            let attrs = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                  (attrs.fileSize ?? 0) <= 8 * 1024 * 1024,
                  let sound = NSSound(contentsOf: fileURL, byReference: true),
                  sound.duration > 0, sound.duration <= 60 else {
                throw PetSkinError.invalid("preset audio file invalid or unreadable: \(relPath)")
            }
        }
        for (binding, relList) in preset.customAudioPoolFiles ?? [:] {
            guard SoundModule.allowedBindings.contains(binding),
                  (1...24).contains(relList.count) else {
                throw PetSkinError.invalid("invalid preset audio pool binding: \(binding)")
            }
            for relPath in relList {
                guard relPath.hasPrefix("audio/"),
                      PetSkinStore.safeAssetPath(relPath),
                      PetSkinSound.supportedExtensions.contains(URL(fileURLWithPath: relPath).pathExtension.lowercased()) else {
                    throw PetSkinError.invalid("invalid preset pool audio path: \(relPath)")
                }
                let fileURL = root.appendingPathComponent(relPath)
                let attrs = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                      (attrs.fileSize ?? 0) <= 8 * 1024 * 1024,
                      let sound = NSSound(contentsOf: fileURL, byReference: true),
                      sound.duration > 0, sound.duration <= 60 else {
                    throw PetSkinError.invalid("preset pool audio file invalid or unreadable: \(relPath)")
                }
            }
        }
        return preset
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func isValidID(_ id: String) -> Bool {
        id.range(of: "^[a-z][a-z0-9.-]{1,63}$", options: .regularExpression) != nil && !id.contains("..")
    }

    private static func makeUniqueID(from name: String, existing: Set<String>) -> String {
        let ascii = name.lowercased().map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber) { return ch }
            return "-"
        }
        var slug = String(ascii)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        if slug.isEmpty || !(slug.first?.isLetter == true) {
            slug = "preset-" + (slug.isEmpty ? String(UUID().uuidString.lowercased().prefix(8)) : slug)
        }
        slug = String(("user." + slug).prefix(56)).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        if slug.count < 2 { slug = "user.preset" }
        if !existing.contains(slug) { return slug }
        var counter = 2
        while existing.contains("\(slug)-\(counter)") { counter += 1 }
        return "\(slug)-\(counter)"
    }
}
