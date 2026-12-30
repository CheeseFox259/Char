import AppKit
import ImageIO
import Darwin
import zlib

public enum PetSkinClip: String, Codable, CaseIterable, Sendable {
    case idle, press, returnHome = "return", depart, arrive, edgePeek, edgeHide
}

public struct PetSkinSize: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
}

public struct PetSkinAnchor: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct PetSkinAnimation: Codable, Equatable, Sendable {
    public let frames: [String]
    public let sheet: String?
    public let columns: Int?
    public let rows: Int?
    public let frameCount: Int?
    public let fps: Double
    public let trackingFrames: [PetSkinTrackingFrame]?

    public init(
        frames: [String] = [],
        sheet: String? = nil,
        columns: Int? = nil,
        rows: Int? = nil,
        frameCount: Int? = nil,
        fps: Double,
        trackingFrames: [PetSkinTrackingFrame]? = nil
    ) {
        self.frames = frames
        self.sheet = sheet
        self.columns = columns
        self.rows = rows
        self.frameCount = frameCount
        self.fps = fps
        self.trackingFrames = trackingFrames
    }

    private enum CodingKeys: String, CodingKey {
        case frames, sheet, columns, rows, frameCount, fps, trackingFrames
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.frames = try c.decodeIfPresent([String].self, forKey: .frames) ?? []
        self.sheet = try c.decodeIfPresent(String.self, forKey: .sheet)
        self.columns = try c.decodeIfPresent(Int.self, forKey: .columns)
        self.rows = try c.decodeIfPresent(Int.self, forKey: .rows)
        self.frameCount = try c.decodeIfPresent(Int.self, forKey: .frameCount)
        self.fps = try c.decode(Double.self, forKey: .fps)
        self.trackingFrames = try c.decodeIfPresent([PetSkinTrackingFrame].self, forKey: .trackingFrames)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !frames.isEmpty || sheet == nil {
            try c.encode(frames, forKey: .frames)
        }
        try c.encodeIfPresent(sheet, forKey: .sheet)
        try c.encodeIfPresent(columns, forKey: .columns)
        try c.encodeIfPresent(rows, forKey: .rows)
        try c.encodeIfPresent(frameCount, forKey: .frameCount)
        try c.encode(fps, forKey: .fps)
        try c.encodeIfPresent(trackingFrames, forKey: .trackingFrames)
    }

    public var totalFrameCount: Int {
        if sheet != nil {
            let cols = max(1, columns ?? 1)
            let r = max(1, rows ?? 1)
            return max(0, frameCount ?? (cols * r))
        }
        return frames.count
    }

    public func frameDescriptor(at index: Int) -> String? {
        let count = totalFrameCount
        guard index >= 0, index < count else { return nil }
        if let sheet {
            return "\(sheet)#cell\(index)"
        }
        return frames[index]
    }

    public func frameIndex(elapsed: Double, looping: Bool) -> Int {
        let count = totalFrameCount
        guard count > 0 else { return 0 }
        let time = elapsed.isFinite ? max(0, elapsed) : 0
        let duration = Double(count) / fps
        return looping
            ? min(count - 1, Int(time.truncatingRemainder(dividingBy: duration) * fps))
            : Int(min(Double(count - 1), floor(time * fps)))
    }
}

public struct PetSkinManifest: Codable, Identifiable, Equatable, Sendable {
    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let author: String?
    public let version: String?
    public let description: String?
    public let license: String?
    public let preview: String?
    public let modules: PetSkinModules
    public let themes: [String: PetSkinTheme]?
    public let defaultTheme: String?

    public init(
        schemaVersion: Int = 3,
        id: String,
        name: String,
        author: String? = nil,
        version: String? = nil,
        description: String? = nil,
        license: String? = nil,
        preview: String? = nil,
        modules: PetSkinModules,
        themes: [String: PetSkinTheme]? = nil,
        defaultTheme: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.version = version
        self.description = description
        self.license = license
        self.preview = preview
        self.modules = modules
        self.themes = themes
        self.defaultTheme = defaultTheme
    }

    public var canvasSize: PetSkinSize {
        modules.pet?.canvasSize ?? PetSkinSize(width: 128, height: 128)
    }

    public var anchor: PetSkinAnchor {
        modules.pet?.anchor ?? PetSkinAnchor(x: 0.5, y: 0.5)
    }

    public var clips: [String: PetSkinAnimation] {
        modules.pet?.clips ?? [:]
    }

    public var appIcon: String? {
        modules.icon?.appIcon
    }
}

public enum PetSkinError: Error, LocalizedError {
    case invalid(String), duplicateID, cannotDeleteDefault, unknownSkin
    public var errorDescription: String? {
        switch self {
        case .invalid(let reason): return "Invalid pet skin: \(reason)"
        case .duplicateID: return "A pet skin with this ID is already installed."
        case .cannotDeleteDefault: return "The built-in pet cannot be deleted."
        case .unknownSkin: return "This pet skin is not installed."
        }
    }
}

/// Main-thread owned store. Assets are immutable; v2 packages auto-upgrade to v3 on import or startup.
public final class PetSkinStore {
    public static let defaultID = "char.default"
    public static let defaultSkin = PetSkinManifest(
        schemaVersion: 3,
        id: defaultID,
        name: "Char",
        modules: PetSkinModules()
    )

    public let directory: URL
    private var builtInPackages: [String: URL] = [:]
    private var builtInCatalog: [String: PetSkinManifest] = [:]
    private var packages: [String: URL] = [:]
    private var catalogByID: [String: PetSkinManifest] = [defaultID: defaultSkin]
    private var preparedCompositions: [String: ResolvedAppearance] = [:]
    private var preparedResources: [AppearanceAssetRef: URL] = [:]
    public private(set) var skins: [PetSkinManifest] = [defaultSkin]
    public private(set) var selectedSkin: PetSkinManifest = defaultSkin
    public private(set) var slotSelection = AppearanceSlotSelection()
    public private(set) var overrides = AppearanceOverrides()
    public private(set) var behaviorEnabled = true
    public var selectedTheme: String? { slotSelection.petThemeID }

    private let images: DecodedImageCache
    private let interfaceImages: DecodedImageCache
    public var cachedImageBytes: Int { images.bytes }
    public func cachedImageBytes(for id: String) -> Int { imageCacheUsage(for: id).bytes }
    public var sharedImageCacheBytes: Int { images.sharedBytes }
    public func imageCacheUsage(for id: String) -> (bytes: Int, shared: Int) {
        let frames = images.usage(owner: id), icons = interfaceImages.usage(owner: "skin/" + id)
        return (frames.bytes + icons.bytes, frames.shared + icons.shared)
    }
    public func releaseImageCache() { images.removeAll() }
    public func trimTransientCaches() {
        images.trimTransientResources()
        interfaceImages.trimTransientResources()
    }
    public func packageDirectoryURL(for id: String) -> URL? { packages[id] }
    public func isBuiltIn(id: String) -> Bool { id == Self.defaultID || builtInCatalog[id] != nil }
    public func hasUserOverride(id: String) -> Bool {
        guard id != Self.defaultID, let builtInURL = builtInPackages[id], let activeURL = packages[id] else { return false }
        return activeURL.standardizedFileURL != builtInURL.standardizedFileURL
    }

    private struct Selection: Codable {
        let selectedID: String
        var theme: String?
        var behaviorEnabled: Bool?
        var slots: AppearanceSlotSelection?
        var overrides: AppearanceOverrides?
    }

    private struct ValidationStamp: Codable, Equatable {
        let manifestSize: UInt64
        let manifestMtimeSec: Int
        let manifestMtimeNsec: Int
        let entryCount: Int
        let totalBytes: Int
    }
    private var validationStamps: [String: ValidationStamp] = [:]
    private var validationStampsURL: URL { directory.appendingPathComponent(".validated-stamps.json") }

    private func loadValidationStamps() {
        guard let data = try? Data(contentsOf: validationStampsURL),
              let decoded = try? JSONDecoder().decode([String: ValidationStamp].self, from: data) else { return }
        validationStamps = decoded
    }

    private func saveValidationStamps() {
        guard let data = try? JSONEncoder().encode(validationStamps) else { return }
        try? data.write(to: validationStampsURL, options: .atomic)
    }

    public init(
        directory: URL,
        bundledPackageURLs: [URL] = [],
        imageCacheBudget: Int = 16 * 1024 * 1024,
        interfaceImages: DecodedImageCache = DecodedImageCache(budget: 2 * 1024 * 1024)
    ) throws {
        self.interfaceImages = interfaceImages
        self.images = DecodedImageCache(budget: imageCacheBudget)
        self.directory = directory.standardizedFileURL
        let fm = FileManager.default
        try fm.createDirectory(at: self.directory, withIntermediateDirectories: true)
        loadValidationStamps()
        var stampsDirty = false

        // 1. Register read-only built-in bundled appearances first using fast header verification.
        for rawURL in bundledPackageURLs {
            let url = rawURL.standardizedFileURL
            guard url.pathExtension == "charpet",
                  let (manifest, _, _) = try? Self.validateDirectoryFast(at: url),
                  manifest.id != Self.defaultID, builtInCatalog[manifest.id] == nil else { continue }
            builtInPackages[manifest.id] = url
            builtInCatalog[manifest.id] = manifest
            packages[manifest.id] = url
            catalogByID[manifest.id] = manifest
        }

        // 2. Scan user-installed packages; reuse fast header checks when their full-validation stamp matches.
        for url in try fm.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)
            where url.pathExtension == "charpet" {
            let manifest: PetSkinManifest
            let upgradedData: Data?
            let fast = try? Self.validateDirectoryFast(at: url)
            if let fast,
               let recorded = validationStamps[fast.manifest.id],
               recorded == fast.stamp {
                manifest = fast.manifest
                upgradedData = nil
            } else if let full = try? Self.validateAndNormalizeDirectory(at: url) {
                manifest = full.manifest
                upgradedData = full.upgradedV3ManifestData
                if let stamp = Self.computeValidationStamp(at: url) {
                    validationStamps[manifest.id] = stamp
                    stampsDirty = true
                }
            } else {
                // A damaged installed package must not prevent built-in pets from loading.
                continue
            }
            guard manifest.id != Self.defaultID else { continue }
            if let builtIn = builtInCatalog[manifest.id] {
                if manifest.version == nil || manifest.version == builtIn.version {
                    try? fm.removeItem(at: url)
                    validationStamps.removeValue(forKey: manifest.id)
                    stampsDirty = true
                    continue
                }
            } else if packages[manifest.id] != nil {
                continue
            }
            if let upgradedData {
                try? upgradedData.write(to: url.appendingPathComponent("manifest.json"), options: .atomic)
                if let stamp = Self.computeValidationStamp(at: url) {
                    validationStamps[manifest.id] = stamp
                    stampsDirty = true
                }
            }
            packages[manifest.id] = url.standardizedFileURL
            catalogByID[manifest.id] = manifest
        }
        if stampsDirty { saveValidationStamps() }
        rebuildSortedSkins()
        if let data = try? Data(contentsOf: self.directory.appendingPathComponent("selection.json")),
           let saved = try? JSONDecoder().decode(Selection.self, from: data) {
            behaviorEnabled = saved.behaviorEnabled ?? true
            overrides = saved.overrides ?? AppearanceOverrides()
            if var loadedSlots = saved.slots {
                if loadedSlots.petPackageID != Self.defaultID, catalogByID[loadedSlots.petPackageID] == nil {
                    loadedSlots.petPackageID = Self.defaultID
                    loadedSlots.petThemeID = nil
                } else if let petSkin = catalogByID[loadedSlots.petPackageID], petSkin.id != Self.defaultID {
                    if let t = loadedSlots.petThemeID {
                        loadedSlots.petThemeID = t.isEmpty ? nil : (petSkin.themes?[t] != nil ? t : petSkin.defaultTheme)
                    }
                }
                slotSelection = loadedSlots
            } else if let selected = catalogByID[saved.selectedID] {
                let normalizedTheme: String?
                if saved.theme == "" {
                    normalizedTheme = nil
                } else if let t = saved.theme, selected.themes?[t] != nil {
                    normalizedTheme = t
                } else {
                    normalizedTheme = selected.defaultTheme
                }
                slotSelection = AppearanceSlotSelection(petPackageID: selected.id, petThemeID: normalizedTheme)
            }
            selectedSkin = catalogByID[slotSelection.petPackageID] ?? Self.defaultSkin
        }
    }

    private func rebuildSortedSkins() {
        skins = [Self.defaultSkin] + catalogByID.values.filter { $0.id != Self.defaultID }.sorted { $0.id < $1.id }
    }

    @discardableResult
    public func importPackage(at source: URL, replacingExisting: Bool = false) throws -> PetSkinManifest {
        return try AppearanceArchiveIO.withPreparedRoot(
            at: source,
            maxBytes: 64 * 1024 * 1024,
            maxEntries: 2200,
            markerFile: "manifest.json"
        ) { preparedRoot in
            let (manifest, _) = try Self.validateAndNormalizeDirectory(at: preparedRoot)
            guard manifest.id != Self.defaultID else { throw PetSkinError.duplicateID }
            let exists = catalogByID[manifest.id] != nil
            guard replacingExisting || !exists else { throw PetSkinError.duplicateID }

            let fm = FileManager.default
            let staging = directory.appendingPathComponent(".import-\(UUID().uuidString).charpet", isDirectory: true)
            defer { try? fm.removeItem(at: staging) }
            try fm.copyItem(at: preparedRoot, to: staging)

            let (copied, upgradedData) = try Self.validateAndNormalizeDirectory(at: staging)
            guard copied == manifest else { throw PetSkinError.invalid("package changed during import") }
            if let upgradedData {
                try upgradedData.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
                let (verified, secondUpgrade) = try Self.validateAndNormalizeDirectory(at: staging)
                guard verified == manifest, secondUpgrade == nil else {
                    throw PetSkinError.invalid("migrated manifest verification failed")
                }
            }

            let target = directory.appendingPathComponent(manifest.id + ".charpet", isDirectory: true)
            if fm.fileExists(atPath: target.path) {
                guard replacingExisting else { throw PetSkinError.duplicateID }
                _ = try fm.replaceItemAt(target, withItemAt: staging)
                images.remove(owner: manifest.id)
                interfaceImages.remove(owner: "skin/" + manifest.id)
            } else {
                try fm.moveItem(at: staging, to: target)
            }

            packages[manifest.id] = target
            catalogByID[manifest.id] = manifest
            if let stamp = Self.computeValidationStamp(at: target) {
                validationStamps[manifest.id] = stamp
                saveValidationStamps()
            }
            rebuildSortedSkins()
            if selectedSkin.id == manifest.id {
                selectedSkin = manifest
            }
            invalidatePreparedCaches()
            return manifest
        }
    }

    private func persistSelection(
        slots: AppearanceSlotSelection,
        overrides: AppearanceOverrides,
        behaviorEnabled: Bool
    ) throws {
        let record = Selection(
            selectedID: slots.petPackageID,
            theme: slots.petThemeID ?? "",
            behaviorEnabled: behaviorEnabled,
            slots: slots,
            overrides: overrides.isEmpty ? nil : overrides
        )
        let data = try JSONEncoder().encode(record)
        try data.write(to: directory.appendingPathComponent("selection.json"), options: .atomic)
    }

    private func invalidatePreparedCaches() {
        preparedCompositions.removeAll()
        preparedResources.removeAll()
    }

    private func trimInactiveCaches() {
        let active = resolvedAppearance(placement: "desktop").activePackageIDs
        images.retainOwners(active)
        for skin in skins where skin.id != Self.defaultID && !active.contains(skin.id) {
            interfaceImages.remove(owner: "skin/" + skin.id)
        }
    }

    public func select(id: String) throws {
        guard let skin = catalogByID[id] else { throw PetSkinError.unknownSkin }
        var nextSlots = slotSelection
        nextSlots.petPackageID = id
        nextSlots.petThemeID = skin.defaultTheme
        try persistSelection(slots: nextSlots, overrides: overrides, behaviorEnabled: true)
        slotSelection = nextSlots
        selectedSkin = skin
        behaviorEnabled = true
        invalidatePreparedCaches()
        trimInactiveCaches()
    }

    public func selectTheme(_ theme: String) throws {
        guard theme.isEmpty || selectedSkin.themes?[theme] != nil else {
            throw PetSkinError.invalid("unknown theme")
        }
        let nextTheme = theme.isEmpty ? nil : theme
        var nextSlots = slotSelection
        nextSlots.petThemeID = nextTheme
        try persistSelection(slots: nextSlots, overrides: overrides, behaviorEnabled: behaviorEnabled)
        let changed = slotSelection.petThemeID != nextTheme
        slotSelection = nextSlots
        invalidatePreparedCaches()
        if changed {
            images.remove(owner: selectedSkin.id)
            interfaceImages.remove(owner: "skin/" + selectedSkin.id)
        }
    }

    public func setBehaviorEnabled(_ enabled: Bool) throws {
        try persistSelection(slots: slotSelection, overrides: overrides, behaviorEnabled: enabled)
        behaviorEnabled = enabled
        invalidatePreparedCaches()
    }

    public func setSlotSource(_ slot: AppearanceSlotKind, source: AppearanceSlotSource) throws {
        if case let .package(id, theme) = source {
            guard let manifest = catalogByID[id] else { throw PetSkinError.unknownSkin }
            if let theme, !theme.isEmpty, manifest.themes?[theme] == nil {
                throw PetSkinError.invalid("unknown theme: \(theme)")
            }
        }
        var nextSlots = slotSelection
        if slot == .pet {
            switch source {
            case .followPet, .defaultBuiltIn:
                nextSlots.petPackageID = Self.defaultID
                nextSlots.petThemeID = nil
            case let .package(id, theme):
                let manifest = catalogByID[id]!
                nextSlots.petPackageID = id
                nextSlots.petThemeID = theme ?? manifest.defaultTheme
            }
        } else {
            nextSlots[slot] = source
        }
        try persistSelection(slots: nextSlots, overrides: overrides, behaviorEnabled: behaviorEnabled)
        slotSelection = nextSlots
        selectedSkin = catalogByID[nextSlots.petPackageID] ?? Self.defaultSkin
        invalidatePreparedCaches()
        trimInactiveCaches()
    }

    public func setOverrides(_ nextOverrides: AppearanceOverrides) throws {
        try persistSelection(slots: slotSelection, overrides: nextOverrides, behaviorEnabled: behaviorEnabled)
        overrides = nextOverrides
        invalidatePreparedCaches()
    }

    /// Stages 1...24 user-chosen or dropped audio files into managed storage for any of the 8 sound bindings.
    public func stageCustomSoundFiles(for binding: String, urls: [URL], appending: Bool = false) throws {
        guard SoundModule.allowedBindings.contains(binding) else {
            throw PetSkinError.invalid("unknown sound event binding: \(binding)")
        }
        guard !urls.isEmpty else { return }
        let fm = FileManager.default
        let existing = appending ? (overrides.customSoundPools?[binding] ?? []) : []
        guard existing.count + urls.count <= 24 else {
            throw PetSkinError.invalid("custom sound pool cannot exceed 24 audio files")
        }
        let targetDir = directory.appendingPathComponent("CustomAudio/\(binding)", isDirectory: true)
        if !appending {
            try? fm.removeItem(at: targetDir)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var nextPaths = existing
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard PetSkinSound.supportedExtensions.contains(ext) else {
                throw PetSkinError.invalid("unsupported audio extension: .\(ext)")
            }
            let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                  let size = attrs.fileSize, size > 0, size <= 8 * 1024 * 1024,
                  let sound = NSSound(contentsOf: url, byReference: true),
                  sound.duration > 0, sound.duration <= 60 else {
                throw PetSkinError.invalid("audio must be decodable by Core Audio and at most 60s / 8 MiB: \(url.lastPathComponent)")
            }
            let base = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
            let safeBase = base.isEmpty ? "voice" : String(base.prefix(40))
            let dest = targetDir.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(safeBase).\(ext)")
            try fm.copyItem(at: url, to: dest)
            nextPaths.append(dest.path)
        }
        var nextOverrides = overrides
        var pools = nextOverrides.customSoundPools ?? [:]
        pools[binding] = nextPaths
        nextOverrides.customSoundPools = pools
        try setOverrides(nextOverrides)
    }

    public func removeCustomSoundFile(for binding: String, at index: Int) throws {
        guard var list = overrides.customSoundPools?[binding], index >= 0, index < list.count else { return }
        let removedPath = list.remove(at: index)
        if removedPath.hasPrefix(directory.appendingPathComponent("CustomAudio").path + "/") {
            try? FileManager.default.removeItem(atPath: removedPath)
        }
        var nextOverrides = overrides
        var pools = nextOverrides.customSoundPools ?? [:]
        if list.isEmpty { pools.removeValue(forKey: binding) }
        else { pools[binding] = list }
        nextOverrides.customSoundPools = pools.isEmpty ? nil : pools
        try setOverrides(nextOverrides)
    }

    public func clearCustomSoundPool(for binding: String) throws {
        let targetDir = directory.appendingPathComponent("CustomAudio/\(binding)", isDirectory: true)
        try? FileManager.default.removeItem(at: targetDir)
        var nextOverrides = overrides
        var pools = nextOverrides.customSoundPools ?? [:]
        pools.removeValue(forKey: binding)
        nextOverrides.customSoundPools = pools.isEmpty ? nil : pools
        try setOverrides(nextOverrides)
    }

    public func previewImage(for id: String, maxPixels: Int = 128) -> NSImage? {
        guard let skin = catalogByID[id], let root = packages[id] else { return nil }
        if let preview = skin.preview {
            return interfaceImages.image(at: root.appendingPathComponent(preview), maxPixels: maxPixels, owner: "skin/" + id)
        }
        if skin.modules.pet != nil, let frame = image(for: id, clip: .idle, elapsed: 0) {
            return frame
        }
        return icon(for: id, maxPixels: maxPixels)
    }

    public func applyComposition(
        slots: AppearanceSlotSelection,
        overrides nextOverrides: AppearanceOverrides,
        behaviorEnabled nextBehaviorEnabled: Bool
    ) throws {
        var sanitized = slots
        if sanitized.petPackageID != Self.defaultID, catalogByID[sanitized.petPackageID] == nil {
            sanitized.petPackageID = Self.defaultID
            sanitized.petThemeID = nil
        } else if let petManifest = catalogByID[sanitized.petPackageID], petManifest.id != Self.defaultID {
            if let t = sanitized.petThemeID {
                sanitized.petThemeID = t.isEmpty ? nil : (petManifest.themes?[t] != nil ? t : petManifest.defaultTheme)
            }
        }
        for slot in [AppearanceSlotKind.bubbles, .effects, .sounds, .behavior, .icon] {
            if case let .package(id, theme) = sanitized[slot] {
                if let manifest = catalogByID[id] {
                    if let theme, !theme.isEmpty, manifest.themes?[theme] == nil {
                        sanitized[slot] = .package(id: id, theme: manifest.defaultTheme)
                    }
                } else {
                    sanitized[slot] = .followPet
                }
            }
        }
        try persistSelection(slots: sanitized, overrides: nextOverrides, behaviorEnabled: nextBehaviorEnabled)
        slotSelection = sanitized
        overrides = nextOverrides
        behaviorEnabled = nextBehaviorEnabled
        selectedSkin = catalogByID[sanitized.petPackageID] ?? Self.defaultSkin
        invalidatePreparedCaches()
        trimInactiveCaches()
    }

    public func resolvedAppearance(placement: String) -> ResolvedAppearance {
        if let cached = preparedCompositions[placement] { return cached }
        let resolved = AppearanceComposer.resolve(
            catalog: catalogByID,
            selection: slotSelection,
            overrides: overrides,
            placement: placement,
            useBehavior: behaviorEnabled
        )
        preparedCompositions[placement] = resolved
        return resolved
    }

    public func pose(placement: String) -> PetSkinPose {
        if let resolvedPose = resolvedAppearance(placement: placement).pet.pose {
            return resolvedPose
        }
        return selectedSkin.pose(placement: placement, theme: slotSelection.petThemeID)
    }

    public func resourceURL(_ ref: AppearanceAssetRef) -> URL? {
        if let cached = preparedResources[ref] { return cached }
        guard let root = packages[ref.packageID] else { return nil }
        let url = root.appendingPathComponent(ref.path, isDirectory: false).standardizedFileURL
        preparedResources[ref] = url
        return url
    }

    public func resourceURL(_ path: String) -> URL? {
        resourceURL(AppearanceAssetRef(packageID: selectedSkin.id, path: path))
    }

    public func asset(_ ref: AppearanceAssetRef, maxPixels: Int = 192) -> NSImage? {
        guard let url = resourceURL(ref) else { return nil }
        return images.image(at: url, maxPixels: maxPixels, owner: ref.packageID)
    }

    public func asset(_ path: String, maxPixels: Int = 192) -> NSImage? {
        asset(AppearanceAssetRef(packageID: selectedSkin.id, path: path), maxPixels: maxPixels)
    }

    public func image(clip: String, elapsed: TimeInterval, placement: String, maxPixels: Int = 192) -> NSImage? {
        let resolved = resolvedAppearance(placement: placement)
        guard let pose = resolved.pet.pose,
              let animation = pose.clips[clip],
              animation.totalFrameCount > 0 else { return nil }
        let loop = clip == "idle" || resolved.pet.loopingClips.contains(clip)
        let index = animation.frameIndex(elapsed: elapsed, looping: loop)
        if let sheet = animation.sheet {
            let ref = AppearanceAssetRef(packageID: resolved.pet.packageID, path: sheet)
            guard let url = resourceURL(ref) else { return nil }
            return images.spriteFrame(
                at: url,
                cellIndex: index,
                columns: animation.columns ?? 1,
                rows: animation.rows ?? 1,
                maxPixels: maxPixels,
                owner: resolved.pet.packageID
            )
        }
        let ref = AppearanceAssetRef(packageID: resolved.pet.packageID, path: animation.frames[index])
        return asset(ref, maxPixels: maxPixels)
    }

    public func delete(id: String) throws {
        guard id != Self.defaultID else { throw PetSkinError.cannotDeleteDefault }
        if builtInCatalog[id] != nil, !hasUserOverride(id: id) {
            throw PetSkinError.cannotDeleteDefault
        }
        guard let url = packages[id] else { throw PetSkinError.unknownSkin }
        if let builtInURL = builtInPackages[id], let builtInManifest = builtInCatalog[id] {
            try FileManager.default.removeItem(at: url)
            validationStamps.removeValue(forKey: id)
            saveValidationStamps()
            packages[id] = builtInURL
            catalogByID[id] = builtInManifest
            if selectedSkin.id == id {
                selectedSkin = builtInManifest
            }
            rebuildSortedSkins()
            invalidatePreparedCaches()
            images.remove(owner: id)
            interfaceImages.remove(owner: "skin/" + id)
            return
        }
        var nextSlots = slotSelection
        nextSlots.sanitizeRemovedPackage(id)
        if nextSlots != slotSelection {
            try persistSelection(slots: nextSlots, overrides: overrides, behaviorEnabled: behaviorEnabled)
            slotSelection = nextSlots
            selectedSkin = catalogByID[nextSlots.petPackageID] ?? Self.defaultSkin
        }
        try FileManager.default.removeItem(at: url)
        validationStamps.removeValue(forKey: id)
        saveValidationStamps()
        packages.removeValue(forKey: id)
        catalogByID.removeValue(forKey: id)
        rebuildSortedSkins()
        invalidatePreparedCaches()
        images.remove(owner: id)
        interfaceImages.remove(owner: "skin/" + id)
    }

    /// `idle` loops; interaction clips clamp to their last frame. Negative/nonfinite time starts at frame zero.
    /// Packages without a `pet` module (or built-in `char.default`) return nil.
    public func image(for id: String, clip: PetSkinClip, elapsed: TimeInterval) -> NSImage? {
        guard let skin = catalogByID[id], let root = packages[id],
              let animation = skin.modules.pet?.clips[clip.rawValue], animation.totalFrameCount > 0 else { return nil }
        let index = animation.frameIndex(elapsed: elapsed, looping: clip == .idle)
        if let sheet = animation.sheet {
            return images.spriteFrame(
                at: root.appendingPathComponent(sheet),
                cellIndex: index,
                columns: animation.columns ?? 1,
                rows: animation.rows ?? 1,
                maxPixels: 192,
                owner: id
            )
        }
        return images.image(at: root.appendingPathComponent(animation.frames[index]), maxPixels: 192, owner: id)
    }

    public func applicationIconURL(for id: String, themeOverride: String? = nil) -> URL? {
        guard let skin = catalogByID[id], let root = packages[id] else { return nil }
        let theme = themeOverride ?? (id == slotSelection.petPackageID ? slotSelection.petThemeID : skin.defaultTheme)
        return skin.pose(placement: "right", theme: theme).appIcon.map { root.appendingPathComponent($0) }
    }

    public func resolvedApplicationIconURL() -> URL? {
        let iconResolved = resolvedAppearance(placement: "right").icon
        if let explicit = iconResolved.explicitIcon {
            return resourceURL(explicit)
        }
        return nil
    }

    public func resolvedIcon(maxPixels: Int = 256) -> NSImage? {
        let iconResolved = resolvedAppearance(placement: "right").icon
        guard iconResolved.packageID != Self.defaultID else { return nil }
        return icon(for: iconResolved.packageID, themeOverride: iconResolved.themeID, maxPixels: maxPixels)
    }

    public func icon(for id: String, themeOverride: String? = nil, maxPixels: Int = 256) -> NSImage? {
        if let url = applicationIconURL(for: id, themeOverride: themeOverride) {
            return interfaceImages.image(at: url, maxPixels: maxPixels, owner: "skin/" + id)
        }
        return interfaceImages.image(key: id + "/derived-icon", maxPixels: maxPixels, owner: "skin/" + id) {
            guard let skin = catalogByID[id],
                  skin.modules.pet != nil,
                  let frame = image(for: id, clip: .edgePeek, elapsed: .greatestFiniteMagnitude) else { return nil }
            return DecodedImageCache.thumbnail(
                PetIconArtwork.rightEdgeIcon(pet: frame, anchor: NSPoint(x: skin.anchor.x, y: 1 - skin.anchor.y)),
                maxPixels: maxPixels
            )
        }
    }

    public static func validatePackage(at source: URL) throws -> PetSkinManifest {
        try AppearanceArchiveIO.withPreparedRoot(
            at: source,
            maxBytes: 64 * 1024 * 1024,
            maxEntries: 2200,
            markerFile: "manifest.json"
        ) { preparedRoot in
            try validateAndNormalizeDirectory(at: preparedRoot).manifest
        }
    }

    static func validateAndNormalizeDirectory(at root: URL) throws -> (manifest: PetSkinManifest, upgradedV3ManifestData: Data?) {
        let result = try validateDirectory(at: root, deepDecode: true)
        return (result.manifest, result.upgradedV3ManifestData)
    }

    private static func validateDirectoryFast(at root: URL) throws -> (manifest: PetSkinManifest, upgradedV3ManifestData: Data?, stamp: ValidationStamp) {
        let result = try validateDirectory(at: root, deepDecode: false)
        guard result.upgradedV3ManifestData == nil else {
            throw PetSkinError.invalid("legacy v2 manifest requires full migration")
        }
        guard let stamp = result.stamp else {
            throw PetSkinError.invalid("manifest metadata unavailable")
        }
        return (result.manifest, result.upgradedV3ManifestData, stamp)
    }

    private static func computeValidationStamp(at root: URL) -> ValidationStamp? {
        let fm = FileManager.default
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let manifestPath = resolvedRoot.appendingPathComponent("manifest.json").path
        var mStat = stat()
        guard manifestPath.withCString({ stat($0, &mStat) }) == 0, mStat.st_size >= 0 else { return nil }
        guard let enumerator = fm.enumerator(at: resolvedRoot, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]) else {
            return nil
        }
        var entryCount = 0
        var totalBytes = 0
        for case let url as URL in enumerator {
            entryCount += 1
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]) else { continue }
            totalBytes += values.fileSize ?? 0
        }
        return ValidationStamp(
            manifestSize: UInt64(mStat.st_size),
            manifestMtimeSec: mStat.st_mtimespec.tv_sec,
            manifestMtimeNsec: mStat.st_mtimespec.tv_nsec,
            entryCount: entryCount,
            totalBytes: totalBytes
        )
    }

    private static func validateDirectory(at root: URL, deepDecode: Bool) throws -> (manifest: PetSkinManifest, upgradedV3ManifestData: Data?, stamp: ValidationStamp?) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        let rootValues = try root.resourceValues(forKeys: keys)
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw PetSkinError.invalid("package must be a real directory")
        }
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else {
            throw PetSkinError.invalid("unreadable package")
        }
        var totalBytes = 0, entries = 0
        var packagePNGs = Set<String>(), otherAssets = Set<String>()
        for case let url as URL in enumerator {
            entries += 1
            let values = try url.resourceValues(forKeys: keys)
            guard entries <= 2200, values.isSymbolicLink != true,
                  values.isDirectory == true || values.isRegularFile == true else {
                throw PetSkinError.invalid("links, special files or too many entries")
            }
            if values.isRegularFile == true {
                let relative = String(url.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
                if url.lastPathComponent == ".DS_Store", (values.fileSize ?? 0) <= 128 * 1024 {
                    totalBytes += values.fileSize ?? 0; continue
                }
                if isWhitelistedDocumentationFile(relative) {
                    guard (values.fileSize ?? 0) <= 256 * 1024 else {
                        throw PetSkinError.invalid("documentation file must be UTF-8 and at most 256 KiB: \(relative)")
                    }
                    if deepDecode {
                        guard let docData = try? Data(contentsOf: url),
                              String(data: docData, encoding: .utf8) != nil else {
                            throw PetSkinError.invalid("documentation file must be UTF-8 and at most 256 KiB: \(relative)")
                        }
                    }
                    totalBytes += values.fileSize ?? 0; continue
                }
                guard relative == "manifest.json" || ["png", "js"].contains(url.pathExtension.lowercased())
                    || PetSkinSound.supportedExtensions.contains(url.pathExtension.lowercased()) else {
                    throw PetSkinError.invalid("unsupported appearance asset: \(relative)")
                }
                if relative.lowercased().hasSuffix(".png") { packagePNGs.insert(relative) }
                else if relative != "manifest.json" { otherAssets.insert(relative) }
            }
            totalBytes += values.fileSize ?? 0
            guard totalBytes <= 64 * 1024 * 1024 else { throw PetSkinError.invalid("package exceeds 64 MiB") }
        }

        let manifestURL = root.appendingPathComponent("manifest.json")
        var mStat = stat()
        let stamp: ValidationStamp? = manifestURL.path.withCString { stat($0, &mStat) } == 0 && mStat.st_size >= 0
            ? ValidationStamp(
                manifestSize: UInt64(mStat.st_size),
                manifestMtimeSec: mStat.st_mtimespec.tv_sec,
                manifestMtimeNsec: mStat.st_mtimespec.tv_nsec,
                entryCount: entries,
                totalBytes: totalBytes
            )
            : nil
        let rawManifestData = try Data(contentsOf: manifestURL)
        guard rawManifestData.count <= 128 * 1024 else { throw PetSkinError.invalid("manifest exceeds 128 KiB") }

        let normalized = try AppearancePackageMigrator.normalizeManifestData(rawManifestData)
        let manifest = try JSONDecoder().decode(PetSkinManifest.self, from: normalized.data)
        guard manifest.schemaVersion == 3 else {
            throw PetSkinError.invalid("unsupported schema version; appearance packages require schemaVersion 3")
        }
        guard manifest.id.range(of: "^[a-z][a-z0-9.-]{1,63}$", options: .regularExpression) != nil,
              !manifest.id.contains(".."),
              !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              manifest.name.count <= 80 else {
            throw PetSkinError.invalid("invalid identity")
        }

        let inventory = try manifest.validateCapabilities()

        for frame in inventory.frames {
            guard safePNGPath(frame) else { throw PetSkinError.invalid("unsafe PNG path: \(frame)") }
        }
        guard otherAssets == inventory.otherAssets else {
            throw PetSkinError.invalid("unreferenced script or sound")
        }
        for path in otherAssets {
            guard safeAssetPath(path) else { throw PetSkinError.invalid("unsafe asset path") }
            let assetURL = root.appendingPathComponent(path)
            if path.lowercased().hasSuffix(".js") {
                if deepDecode {
                    let data = try Data(contentsOf: assetURL)
                    guard data.count <= 128 * 1024, String(data: data, encoding: .utf8) != nil else {
                        throw PetSkinError.invalid("script must be UTF-8 and at most 128 KiB")
                    }
                } else {
                    var info = stat()
                    guard assetURL.path.withCString({ stat($0, &info) }) == 0,
                          info.st_size >= 0, info.st_size <= 128 * 1024 else {
                        throw PetSkinError.invalid("script must be UTF-8 and at most 128 KiB")
                    }
                }
            } else {
                if deepDecode {
                    let data = try Data(contentsOf: assetURL)
                    guard data.count <= 8 * 1024 * 1024,
                          let sound = NSSound(contentsOf: assetURL, byReference: true),
                          sound.duration > 0, sound.duration <= 60 else {
                        throw PetSkinError.invalid("sound must decode and be at most 60s/8 MiB")
                    }
                } else {
                    var info = stat()
                    guard assetURL.path.withCString({ stat($0, &info) }) == 0,
                          info.st_size > 0, info.st_size <= 8 * 1024 * 1024 else {
                        throw PetSkinError.invalid("sound must decode and be at most 60s/8 MiB")
                    }
                }
            }
        }

        func readPNGSize(_ url: URL, maxDimension: Int = 1024) throws -> PetSkinSize {
            deepDecode ? try pngSize(at: url, maxDimension: maxDimension) : try pngHeaderSize(at: url, maxDimension: maxDimension)
        }

        var referencedPNGs = inventory.frames
        var pixels = 0
        if let petSize = manifest.modules.pet?.canvasSize {
            pixels += inventory.frames.count * petSize.width * petSize.height
            for frame in inventory.frames {
                guard try readPNGSize(root.appendingPathComponent(frame)) == petSize else {
                    throw PetSkinError.invalid("frame must match canvas: \(frame)")
                }
            }
            var countedSheets = Set<String>()
            for constraint in inventory.spriteSheets {
                guard safePNGPath(constraint.path) else {
                    throw PetSkinError.invalid("unsafe sprite sheet path: \(constraint.path)")
                }
                let sheetSize = try readPNGSize(root.appendingPathComponent(constraint.path), maxDimension: 4096)
                guard sheetSize.width == petSize.width * constraint.columns,
                      sheetSize.height == petSize.height * constraint.rows else {
                    throw PetSkinError.invalid(
                        "sprite sheet \(constraint.path) (\(sheetSize.width)×\(sheetSize.height)) must equal canvas (\(petSize.width)×\(petSize.height)) × grid (\(constraint.columns)×\(constraint.rows))"
                    )
                }
                if countedSheets.insert(constraint.path).inserted, !referencedPNGs.contains(constraint.path) {
                    pixels += sheetSize.width * sheetSize.height
                }
                referencedPNGs.insert(constraint.path)
            }
        }

        for path in inventory.iconImages {
            guard safePNGPath(path) else { throw PetSkinError.invalid("unsafe appIcon path") }
            let iconSize = try readPNGSize(root.appendingPathComponent(path))
            guard iconSize.width == iconSize.height, [128, 256, 512, 1024].contains(iconSize.width) else {
                throw PetSkinError.invalid("appIcon must be square 128, 256, 512 or 1024 pixels")
            }
            if !referencedPNGs.contains(path) { pixels += iconSize.width * iconSize.height }
            referencedPNGs.insert(path)
        }

        for path in inventory.particleImages {
            guard safePNGPath(path) else { throw PetSkinError.invalid("unsafe particle PNG path") }
            let pSize = try readPNGSize(root.appendingPathComponent(path))
            guard (32...256).contains(pSize.width), (32...256).contains(pSize.height) else {
                throw PetSkinError.invalid("particle image must be 32...256 pixels")
            }
            if !referencedPNGs.contains(path) { pixels += pSize.width * pSize.height }
            referencedPNGs.insert(path)
        }

        for path in inventory.images {
            guard safePNGPath(path) else { throw PetSkinError.invalid("unsafe image path") }
            let dimensions = try readPNGSize(root.appendingPathComponent(path))
            if !referencedPNGs.contains(path) { pixels += dimensions.width * dimensions.height }
            referencedPNGs.insert(path)
        }

        guard referencedPNGs == packagePNGs else {
            throw PetSkinError.invalid("missing or unreferenced PNG assets")
        }
        guard pixels <= 16_777_216 else {
            throw PetSkinError.invalid("more than 16 megapixels across images")
        }

        return (manifest, normalized.migratedFromV2 ? normalized.data : nil, stamp)
    }

    static func pngHeaderSize(at url: URL, maxDimension: Int = 1024) throws -> PetSkinSize {
        let maxFileBytes = maxDimension > 1024 ? 12 * 1024 * 1024 : 4 * 1024 * 1024
        var info = stat()
        guard url.path.withCString({ stat($0, &info) }) == 0,
              info.st_size >= 33, info.st_size <= maxFileBytes else {
            throw PetSkinError.invalid("asset must be a valid single-frame PNG (at most \(maxDimension)px): \(url.lastPathComponent)")
        }
        let fd = url.path.withCString { Darwin.open($0, O_RDONLY) }
        guard fd >= 0 else {
            throw PetSkinError.invalid("asset must be a valid single-frame PNG (at most \(maxDimension)px): \(url.lastPathComponent)")
        }
        defer { Darwin.close(fd) }
        var header = [UInt8](repeating: 0, count: 33)
        let readCount = header.withUnsafeMutableBytes { buf in
            Darwin.read(fd, buf.baseAddress, 33)
        }
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard readCount == 33,
              Array(header[0..<8]) == signature,
              header[8] == 0, header[9] == 0, header[10] == 0, header[11] == 13,
              header[12] == 73, header[13] == 72, header[14] == 68, header[15] == 82 else {
            throw PetSkinError.invalid("asset must be a valid single-frame PNG (at most \(maxDimension)px): \(url.lastPathComponent)")
        }
        let expectedCRC = header[12..<29].withUnsafeBytes { ptr in
            UInt32(truncatingIfNeeded: zlib.crc32(0, ptr.bindMemory(to: Bytef.self).baseAddress, uInt(ptr.count)))
        }
        let storedCRC = (UInt32(header[29]) << 24) | (UInt32(header[30]) << 16) | (UInt32(header[31]) << 8) | UInt32(header[32])
        guard expectedCRC == storedCRC else {
            throw PetSkinError.invalid("corrupt PNG IHDR checksum: \(url.lastPathComponent)")
        }
        let width = Int((UInt32(header[16]) << 24) | (UInt32(header[17]) << 16) | (UInt32(header[18]) << 8) | UInt32(header[19]))
        let height = Int((UInt32(header[20]) << 24) | (UInt32(header[21]) << 16) | (UInt32(header[22]) << 8) | UInt32(header[23]))
        let bitDepth = header[24]
        guard (16...maxDimension).contains(width), (16...maxDimension).contains(height),
              [1, 2, 4, 8, 16].contains(bitDepth) else {
            throw PetSkinError.invalid("asset must be a valid single-frame PNG (at most \(maxDimension)px): \(url.lastPathComponent)")
        }
        return PetSkinSize(width: width, height: height)
    }

    static func safeAssetPath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.hasPrefix("/") && !path.contains("\\") && components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func safePNGPath(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.hasPrefix("/") && !path.contains("\\") && path.hasSuffix(".png") &&
            components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func isWhitelistedDocumentationFile(_ relativePath: String) -> Bool {
        let name = URL(fileURLWithPath: relativePath).lastPathComponent.uppercased()
        guard !relativePath.contains("/") else { return false }
        return name == "README.MD" || name == "README.TXT" || name == "README"
            || name == "LICENSE" || name.hasPrefix("LICENSE.") || name.hasPrefix("LICENSE-")
            || name == "NOTICE" || name.hasPrefix("NOTICE.") || name == "ASSET-NOTICES.MD"
    }

    private static func pngSize(at url: URL, maxDimension: Int = 1024) throws -> PetSkinSize {
        try autoreleasepool {
            let data = try Data(contentsOf: url)
            let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
            let maxFileBytes = maxDimension > 1024 ? 12 * 1024 * 1024 : 4 * 1024 * 1024
            guard data.count >= 33, data.count <= maxFileBytes,
                  Array(data.prefix(8)) == signature, Array(data[12..<16]) == Array("IHDR".utf8),
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) == 1,
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (16...maxDimension).contains(width), (16...maxDimension).contains(height),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                  image.width == width, image.height == height else {
                throw PetSkinError.invalid("asset must be a valid single-frame PNG (at most \(maxDimension)px): \(url.lastPathComponent)")
            }
            return PetSkinSize(width: width, height: height)
        }
    }
}
