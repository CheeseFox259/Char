import AppKit
import CharCore
import Foundation

/// Identifies a package-owned file asset after cross-package slot composition.
public struct AppearanceAssetRef: Codable, Hashable, Sendable {
    public let packageID: String
    public let path: String

    public init(packageID: String, path: String) {
        self.packageID = packageID
        self.path = path
    }
}

public enum AppearanceSlotSource: Codable, Equatable, Sendable {
    case followPet
    case defaultBuiltIn
    case package(id: String, theme: String? = nil)

    private enum CodingKeys: String, CodingKey { case kind, id, theme }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "followPet":
            self = .followPet
        case "defaultBuiltIn":
            self = .defaultBuiltIn
        case "package":
            let id = try c.decode(String.self, forKey: .id)
            let theme = try c.decodeIfPresent(String.self, forKey: .theme)
            self = .package(id: id, theme: theme?.isEmpty == true ? nil : theme)
        default:
            self = .followPet
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .followPet:
            try c.encode("followPet", forKey: .kind)
        case .defaultBuiltIn:
            try c.encode("defaultBuiltIn", forKey: .kind)
        case let .package(id, theme):
            try c.encode("package", forKey: .kind)
            try c.encode(id, forKey: .id)
            if let theme, !theme.isEmpty { try c.encode(theme, forKey: .theme) }
        }
    }
}

public struct AppearanceSlotSelection: Codable, Equatable, Sendable {
    public var petPackageID: String
    public var petThemeID: String?
    public var bubbles: AppearanceSlotSource
    public var effects: AppearanceSlotSource
    public var sounds: AppearanceSlotSource
    public var behavior: AppearanceSlotSource
    public var icon: AppearanceSlotSource

    public init(
        petPackageID: String = PetSkinStore.defaultID,
        petThemeID: String? = nil,
        bubbles: AppearanceSlotSource = .followPet,
        effects: AppearanceSlotSource = .followPet,
        sounds: AppearanceSlotSource = .followPet,
        behavior: AppearanceSlotSource = .followPet,
        icon: AppearanceSlotSource = .followPet
    ) {
        self.petPackageID = petPackageID
        self.petThemeID = petThemeID?.isEmpty == true ? nil : petThemeID
        self.bubbles = bubbles
        self.effects = effects
        self.sounds = sounds
        self.behavior = behavior
        self.icon = icon
    }

    public subscript(slot: AppearanceSlotKind) -> AppearanceSlotSource {
        get {
            switch slot {
            case .pet:
                return petPackageID == PetSkinStore.defaultID ? .defaultBuiltIn : .package(id: petPackageID, theme: petThemeID)
            case .bubbles: return bubbles
            case .effects: return effects
            case .sounds: return sounds
            case .behavior: return behavior
            case .icon: return icon
            }
        }
        set {
            switch slot {
            case .pet:
                switch newValue {
                case .followPet, .defaultBuiltIn:
                    petPackageID = PetSkinStore.defaultID; petThemeID = nil
                case let .package(id, theme):
                    petPackageID = id; petThemeID = theme?.isEmpty == true ? nil : theme
                }
            case .bubbles: bubbles = newValue
            case .effects: effects = newValue
            case .sounds: sounds = newValue
            case .behavior: behavior = newValue
            case .icon: icon = newValue
            }
        }
    }

    public mutating func sanitizeRemovedPackage(_ removedID: String) {
        if petPackageID == removedID {
            petPackageID = PetSkinStore.defaultID
            petThemeID = nil
        }
        for slot in [AppearanceSlotKind.bubbles, .effects, .sounds, .behavior, .icon] {
            if case let .package(id, _) = self[slot], id == removedID {
                self[slot] = .followPet
            }
        }
    }

    public var referencedPackageIDs: Set<String> {
        var ids = Set<String>()
        if petPackageID != PetSkinStore.defaultID { ids.insert(petPackageID) }
        for slot in [AppearanceSlotKind.bubbles, .effects, .sounds, .behavior, .icon] {
            if case let .package(id, _) = self[slot], id != PetSkinStore.defaultID {
                ids.insert(id)
            }
        }
        return ids
    }
}

public struct AppearanceOverrides: Codable, Equatable, Sendable {
    // Bubbles & aging
    public var statusColors: [String: String]?
    public var bubbleFontSize: Double?
    public var agingEnabled: Bool?
    public var agingMaxScale: Double?
    public var agingDuration: Double?
    public var agingCurve: String?

    // Effects & particles
    public var hostIdleMotion: Bool?
    public var particlesEnabled: Bool?
    public var particleIntensity: Double?
    public var hoverColor: String?
    public var hoverGlow: Double?
    public var hoverAmplitude: Double?
    public var hoverDuration: Double?
    public var shatterDivisions: Int?
    public var shatterDuration: Double?
    public var shatterTravel: Double?
    public var orbitDuration: Double?
    public var orbitCurve: String?
    public var edgeBoundaryEnabled: Bool?
    public var edgeBoundaryColor: String?
    public var edgeBoundaryWidth: Double?
    public var edgeBoundaryThickness: Double?
    public var edgeBoundaryOpacity: Double?
    public var edgeBoundaryGlowOpacity: Double?
    public var edgeBoundaryGlowRadius: Double?

    // Audio & layout/behavior
    public var masterVolume: Double?
    public var interactionCooldown: Double?
    public var mutedSoundBindings: Set<String>?
    public var customSoundPools: [String: [String]]?
    public var eventVolumes: [String: Double]?
    public var edgeInset: Double?
    public var edgeSnapDistance: Double?
    public var collision: String?
    public var followFocus: Bool?
    public var bubbleArcDegrees: Double?
    public var bubbleStartDegrees: Double?
    public var bubbleClockwise: Bool?

    public init() {}

    public var isEmpty: Bool {
        self == AppearanceOverrides()
    }

    public var hasBubbleOverrides: Bool {
        (statusColors?.isEmpty == false) || bubbleFontSize != nil
            || agingEnabled != nil || agingMaxScale != nil || agingDuration != nil || agingCurve != nil
    }

    public var hasEffectOverrides: Bool {
        hostIdleMotion != nil || particlesEnabled != nil || particleIntensity != nil
            || hoverColor != nil || hoverGlow != nil || hoverAmplitude != nil || hoverDuration != nil
            || shatterDivisions != nil || shatterDuration != nil || shatterTravel != nil
            || orbitDuration != nil || orbitCurve != nil
            || edgeBoundaryEnabled != nil || edgeBoundaryColor != nil || edgeBoundaryWidth != nil
            || edgeBoundaryThickness != nil || edgeBoundaryOpacity != nil
            || edgeBoundaryGlowOpacity != nil || edgeBoundaryGlowRadius != nil
    }

    public var hasSoundOverrides: Bool {
        masterVolume != nil || interactionCooldown != nil
            || (mutedSoundBindings?.isEmpty == false)
            || (customSoundPools?.isEmpty == false)
            || (eventVolumes?.isEmpty == false)
    }

    public var hasLayoutOverrides: Bool {
        edgeInset != nil || edgeSnapDistance != nil || collision != nil || followFocus != nil
            || bubbleArcDegrees != nil || bubbleStartDegrees != nil || bubbleClockwise != nil
    }

    public mutating func resetBubbles() {
        statusColors = nil; bubbleFontSize = nil
        agingEnabled = nil; agingMaxScale = nil; agingDuration = nil; agingCurve = nil
    }

    public mutating func resetEffects() {
        hostIdleMotion = nil; particlesEnabled = nil; particleIntensity = nil
        hoverColor = nil; hoverGlow = nil; hoverAmplitude = nil; hoverDuration = nil
        shatterDivisions = nil; shatterDuration = nil; shatterTravel = nil
        orbitDuration = nil; orbitCurve = nil
        edgeBoundaryEnabled = nil; edgeBoundaryColor = nil; edgeBoundaryWidth = nil
        edgeBoundaryThickness = nil; edgeBoundaryOpacity = nil
        edgeBoundaryGlowOpacity = nil; edgeBoundaryGlowRadius = nil
    }

    public mutating func resetSounds() {
        masterVolume = nil; interactionCooldown = nil; mutedSoundBindings = nil
        customSoundPools = nil; eventVolumes = nil
    }

    public mutating func resetLayout() {
        edgeInset = nil; edgeSnapDistance = nil; collision = nil; followFocus = nil
        bubbleArcDegrees = nil; bubbleStartDegrees = nil; bubbleClockwise = nil
    }
}

public struct ResolvedPetAppearance: Equatable, Sendable {
    public let packageID: String
    public let themeID: String?
    public let canvasSize: PetSkinSize?
    public let pose: PetSkinPose?
    public let loopingClips: Set<String>
    public let hitRegions: [PetSkinRegion]?
}

public struct ResolvedBubbleAppearance: Equatable, Sendable {
    public let packageID: String
    public let shell: AppearanceAssetRef?
    public let overflowShell: AppearanceAssetRef?
    public let cliBadge: AppearanceAssetRef?
    public let statusColors: [String: String]
    public let fontName: String?
    public let fontSize: Double
    public let aging: BubbleAgingStyle
}

public struct ResolvedParticleEmitter: Equatable, Sendable {
    public let trigger: String
    public let image: AppearanceAssetRef?
    public let shape: String
    public let isContinuous: Bool
    public let count: Int
    public let birthRate: Double
    public let lifetime: Double
    public let lifetimeRange: Double
    public let speed: Double
    public let speedRange: Double
    public let angle: Double
    public let spread: Double
    public let accelerationX: Double
    public let accelerationY: Double
    public let scale: Double
    public let scaleRange: Double
    public let scaleSpeed: Double
    public let alphaSpeed: Double
    public let spin: Double
    public let color: String
}

public struct ResolvedEffectsAppearance: Equatable, Sendable {
    public let packageID: String
    public let hostIdleMotion: Bool
    public let hoverColor: String?
    public let hoverGlow: Double
    public let hoverAmplitude: Double
    public let hoverDuration: Double
    public let shatterDivisions: Int
    public let shatterDuration: Double
    public let shatterTravel: Double
    public let orbitDuration: Double
    public let orbitCurve: String
    public let edgeBoundary: PetSkinEdgeBoundary?
    public let particlesEnabled: Bool
    public let particleIntensity: Double
    public let particles: [String: ResolvedParticleEmitter]
}

public struct ResolvedSoundEntry: Equatable, Sendable {
    public let files: [AppearanceAssetRef]
    public let volume: Double
    public let cooldown: Double
}

public struct ResolvedSoundAppearance: Equatable, Sendable {
    public let packageID: String
    public let sounds: [String: ResolvedSoundEntry]
    public let soundBindings: [String: String]
    public let customPools: [String: [String]]
    public let eventVolumes: [String: Double]
    public let masterVolume: Double
    public let mutedBindings: Set<String>
}

public struct ResolvedBehaviorAppearance: Equatable, Sendable {
    public let packageID: String
    public let themeID: String?
    public let preferences: PetSkinBehavior?
    public let bindings: [String: [PetSkinAction]]
    public let script: AppearanceAssetRef?
}

public struct ResolvedIconAppearance: Equatable, Sendable {
    public let packageID: String
    public let themeID: String?
    public let explicitIcon: AppearanceAssetRef?
}

public struct ResolvedAppearance: Equatable, Sendable {
    public let pet: ResolvedPetAppearance
    public let bubbles: ResolvedBubbleAppearance
    public let effects: ResolvedEffectsAppearance
    public let sounds: ResolvedSoundAppearance
    public let behavior: ResolvedBehaviorAppearance
    public let icon: ResolvedIconAppearance
    public let activePackageIDs: Set<String>
}

/// Deep module combining 6 independent package slots, theme inheritance, and user parameter overrides.
public enum AppearanceComposer {
    public static func resolveSlotTarget(
        slot: AppearanceSlotKind,
        selection: AppearanceSlotSelection,
        catalog: [String: PetSkinManifest]
    ) -> (packageID: String, themeID: String?) {
        func normalize(id: String, requestedTheme: String?) -> (String, String?) {
            guard id != PetSkinStore.defaultID, let manifest = catalog[id] else {
                return (PetSkinStore.defaultID, nil)
            }
            if let requestedTheme {
                if requestedTheme.isEmpty { return (id, nil) }
                if manifest.themes?[requestedTheme] != nil { return (id, requestedTheme) }
            }
            return (id, manifest.defaultTheme)
        }

        if slot == .pet {
            return normalize(id: selection.petPackageID, requestedTheme: selection.petThemeID)
        }
        switch selection[slot] {
        case .followPet:
            return normalize(id: selection.petPackageID, requestedTheme: selection.petThemeID)
        case .defaultBuiltIn:
            return (PetSkinStore.defaultID, nil)
        case let .package(id, theme):
            return normalize(id: id, requestedTheme: theme)
        }
    }

    public static func resolve(
        catalog: [String: PetSkinManifest],
        selection: AppearanceSlotSelection,
        overrides: AppearanceOverrides,
        placement: String,
        useBehavior: Bool
    ) -> ResolvedAppearance {
        var activeIDs = Set<String>()
        func markActive(_ id: String) {
            if id != PetSkinStore.defaultID { activeIDs.insert(id) }
        }

        // 1. Pet slot
        let (petPkgID, petThemeID) = resolveSlotTarget(slot: .pet, selection: selection, catalog: catalog)
        let petManifest = catalog[petPkgID]
        let hasPetArtwork = petPkgID != PetSkinStore.defaultID && petManifest?.modules.pet != nil
        if hasPetArtwork { markActive(petPkgID) }
        let petPose = hasPetArtwork ? petManifest?.pose(placement: placement, theme: petThemeID) : nil
        let resolvedPet = ResolvedPetAppearance(
            packageID: hasPetArtwork ? petPkgID : PetSkinStore.defaultID,
            themeID: hasPetArtwork ? petThemeID : nil,
            canvasSize: hasPetArtwork ? petManifest?.modules.pet?.canvasSize : nil,
            pose: petPose,
            loopingClips: Set(petManifest?.modules.pet?.loopingClips ?? []),
            hitRegions: petPose?.hitRegions
        )

        // 2. Bubbles slot
        let (bubblePkgID, bubbleThemeID) = resolveSlotTarget(slot: .bubbles, selection: selection, catalog: catalog)
        let bubblePose = bubblePkgID != PetSkinStore.defaultID ? catalog[bubblePkgID]?.pose(placement: placement, theme: bubbleThemeID) : nil
        let bubbleMod = bubblePose?.bubbles
        if bubbleMod != nil { markActive(bubblePkgID) }
        var colors = bubbleMod?.statusColors ?? [:]
        if let oColors = overrides.statusColors {
            for (k, v) in oColors where !v.isEmpty { colors[k] = v }
        }
        let curveRaw = overrides.agingCurve ?? bubbleMod?.aging?.curve ?? "easeOut"
        let agingStyle = BubbleAgingStyle(
            enabled: overrides.agingEnabled ?? bubbleMod?.aging?.enabled ?? true,
            maxScale: overrides.agingMaxScale ?? bubbleMod?.aging?.maxScale ?? 1.5,
            duration: overrides.agingDuration ?? bubbleMod?.aging?.duration ?? 300,
            curve: BubbleAgingCurve(rawValue: curveRaw) ?? .easeOut
        )
        let resolvedBubbles = ResolvedBubbleAppearance(
            packageID: bubbleMod != nil ? bubblePkgID : PetSkinStore.defaultID,
            shell: bubbleMod?.shell.map { AppearanceAssetRef(packageID: bubblePkgID, path: $0) },
            overflowShell: bubbleMod?.overflowShell.map { AppearanceAssetRef(packageID: bubblePkgID, path: $0) },
            cliBadge: bubbleMod?.cliBadge.map { AppearanceAssetRef(packageID: bubblePkgID, path: $0) },
            statusColors: colors,
            fontName: bubbleMod?.fontName,
            fontSize: clamp(overrides.bubbleFontSize ?? bubbleMod?.fontSize ?? 10, 8...14),
            aging: agingStyle
        )

        // 3. Effects & Particles slot
        let (fxPkgID, fxThemeID) = resolveSlotTarget(slot: .effects, selection: selection, catalog: catalog)
        let fxPose = fxPkgID != PetSkinStore.defaultID ? catalog[fxPkgID]?.pose(placement: placement, theme: fxThemeID) : nil
        let fxMod = fxPose?.effects
        if fxMod != nil { markActive(fxPkgID) }

        let resolvedEdge: PetSkinEdgeBoundary? = {
            if overrides.edgeBoundaryEnabled == false { return nil }
            let base = fxMod?.edgeBoundary
            guard base != nil || overrides.edgeBoundaryEnabled == true else { return nil }
            return PetSkinEdgeBoundary(
                color: overrides.edgeBoundaryColor ?? base?.color ?? "#FFFFFF",
                width: clamp(overrides.edgeBoundaryWidth ?? base?.width ?? 1.25, 0.5...2.0),
                thickness: clamp(overrides.edgeBoundaryThickness ?? base?.thickness ?? 1.2, 0.5...3.0),
                opacity: clamp(overrides.edgeBoundaryOpacity ?? base?.opacity ?? 0.55, 0...1),
                glowOpacity: clamp(overrides.edgeBoundaryGlowOpacity ?? base?.glowOpacity ?? 0.12, 0...0.3),
                glowRadius: clamp(overrides.edgeBoundaryGlowRadius ?? base?.glowRadius ?? 4.0, 0...10.0)
            )
        }()

        let particlesEnabled = overrides.particlesEnabled ?? true
        let particleIntensity = clamp(overrides.particleIntensity ?? 1.0, 0...2.0)
        var resolvedParticles: [String: ResolvedParticleEmitter] = [:]
        if particlesEnabled, particleIntensity > 0.001, let rawParticles = fxMod?.particles {
            for (trigger, spec) in rawParticles {
                let isCont = spec.mode.map { $0 == "continuous" } ?? ParticleEmitterSpec.continuousTriggers.contains(trigger)
                resolvedParticles[trigger] = ResolvedParticleEmitter(
                    trigger: trigger,
                    image: spec.image.map { AppearanceAssetRef(packageID: fxPkgID, path: $0) },
                    shape: spec.shape ?? "spark",
                    isContinuous: isCont,
                    count: max(1, min(96, Int(round(Double(spec.count ?? 10) * particleIntensity)))),
                    birthRate: clamp((spec.birthRate ?? 6.0) * particleIntensity, 0.2...60.0),
                    lifetime: clamp(spec.lifetime ?? 0.75, 0.15...4.0),
                    lifetimeRange: clamp(spec.lifetimeRange ?? 0.2, 0...2.0),
                    speed: clamp(spec.speed ?? (isCont ? 22 : 52), 0...240),
                    speedRange: clamp(spec.speedRange ?? 16, 0...120),
                    angle: clamp(spec.angle ?? 90, -360...360),
                    spread: clamp(spec.spread ?? (isCont ? 120 : 360), 0...360),
                    accelerationX: clamp(spec.accelerationX ?? 0, -300...300),
                    accelerationY: clamp(spec.accelerationY ?? (isCont ? 12 : -28), -300...300),
                    scale: clamp(spec.scale ?? 0.45, 0.05...2.0),
                    scaleRange: clamp(spec.scaleRange ?? 0.15, 0...1.0),
                    scaleSpeed: clamp(spec.scaleSpeed ?? -0.35, -2.0...2.0),
                    alphaSpeed: clamp(spec.alphaSpeed ?? -1.2, -4.0...0.0),
                    spin: clamp(spec.spin ?? 45, -720...720),
                    color: spec.color ?? "#FFFFFF"
                )
            }
        }

        let resolvedEffects = ResolvedEffectsAppearance(
            packageID: fxMod != nil ? fxPkgID : PetSkinStore.defaultID,
            hostIdleMotion: overrides.hostIdleMotion ?? fxMod?.hostIdleMotion ?? true,
            hoverColor: overrides.hoverColor ?? fxMod?.hoverColor,
            hoverGlow: clamp(overrides.hoverGlow ?? fxMod?.hoverGlow ?? 0.16, 0...0.5),
            hoverAmplitude: clamp(overrides.hoverAmplitude ?? fxMod?.hoverAmplitude ?? 0.075, 0...0.2),
            hoverDuration: clamp(overrides.hoverDuration ?? fxMod?.hoverDuration ?? 1.6, 0.4...4.0),
            shatterDivisions: max(1, min(4, overrides.shatterDivisions ?? fxMod?.shatterDivisions ?? 3)),
            shatterDuration: clamp(overrides.shatterDuration ?? fxMod?.shatterDuration ?? 0.4, 0.15...1.0),
            shatterTravel: clamp(overrides.shatterTravel ?? fxMod?.shatterTravel ?? 17.0, 0...40.0),
            orbitDuration: clamp(overrides.orbitDuration ?? fxMod?.orbitDuration ?? 0.24, 0.12...0.7),
            orbitCurve: ["smooth", "spring"].contains(overrides.orbitCurve ?? "") ? overrides.orbitCurve! : (fxMod?.orbitCurve ?? "smooth"),
            edgeBoundary: resolvedEdge,
            particlesEnabled: particlesEnabled,
            particleIntensity: particleIntensity,
            particles: resolvedParticles
        )

        // 4. Sounds slot
        let (soundPkgID, soundThemeID) = resolveSlotTarget(slot: .sounds, selection: selection, catalog: catalog)
        let soundPose = soundPkgID != PetSkinStore.defaultID ? catalog[soundPkgID]?.pose(placement: placement, theme: soundThemeID) : nil
        let soundMod = soundPose?.sounds
        if soundMod != nil { markActive(soundPkgID) }
        let masterVol = clamp(overrides.masterVolume ?? 1.0, 0...1.5)
        var resolvedSounds: [String: ResolvedSoundEntry] = [:]
        for (id, desc) in soundMod?.sounds ?? [:] {
            resolvedSounds[id] = ResolvedSoundEntry(
                files: desc.paths.map { AppearanceAssetRef(packageID: soundPkgID, path: $0) },
                volume: clamp((desc.volume ?? 1.0) * masterVol, 0...1.0),
                cooldown: clamp(overrides.interactionCooldown ?? desc.cooldown ?? 0.3, 0...60.0)
            )
        }
        var sanitizedCustomPools: [String: [String]] = [:]
        for (binding, paths) in overrides.customSoundPools ?? [:] where SoundModule.allowedBindings.contains(binding) {
            let nonEmpty = paths.filter { !$0.isEmpty }
            if !nonEmpty.isEmpty { sanitizedCustomPools[binding] = Array(nonEmpty.prefix(24)) }
        }
        var sanitizedEventVolumes: [String: Double] = [:]
        for (binding, vol) in overrides.eventVolumes ?? [:] where SoundModule.allowedBindings.contains(binding) && vol.isFinite {
            sanitizedEventVolumes[binding] = clamp(vol, 0...1.5)
        }
        let resolvedSoundAppearance = ResolvedSoundAppearance(
            packageID: soundMod != nil ? soundPkgID : PetSkinStore.defaultID,
            sounds: resolvedSounds,
            soundBindings: soundMod?.soundBindings ?? [:],
            customPools: sanitizedCustomPools,
            eventVolumes: sanitizedEventVolumes,
            masterVolume: masterVol,
            mutedBindings: overrides.mutedSoundBindings ?? []
        )

        // 5. Behavior & Script slot
        let (behPkgID, behThemeID) = resolveSlotTarget(slot: .behavior, selection: selection, catalog: catalog)
        let behMod = behPkgID != PetSkinStore.defaultID ? catalog[behPkgID]?.modules.behavior : nil
        if behMod != nil { markActive(behPkgID) }
        let mergedPreferences: PetSkinBehavior? = {
            let base = useBehavior ? behMod?.behavior : nil
            guard base != nil || overrides.hasLayoutOverrides else { return nil }
            return PetSkinBehavior(
                bubbleClick: base?.bubbleClick,
                bubbleCapacity: base?.bubbleCapacity,
                bubbleArcDegrees: overrides.bubbleArcDegrees ?? base?.bubbleArcDegrees,
                bubbleStartDegrees: overrides.bubbleStartDegrees ?? base?.bubbleStartDegrees,
                bubbleClockwise: overrides.bubbleClockwise ?? base?.bubbleClockwise,
                click: base?.click,
                returnPolicy: base?.returnPolicy,
                followFocus: overrides.followFocus ?? base?.followFocus,
                edgeSnapDistance: overrides.edgeSnapDistance ?? base?.edgeSnapDistance,
                edgeInset: overrides.edgeInset ?? base?.edgeInset,
                collision: overrides.collision ?? base?.collision,
                bubbleDistance: base?.bubbleDistance
            )
        }()
        let resolvedBehavior = ResolvedBehaviorAppearance(
            packageID: behMod != nil ? behPkgID : PetSkinStore.defaultID,
            themeID: behMod != nil ? behThemeID : nil,
            preferences: mergedPreferences,
            bindings: behMod?.bindings ?? [:],
            script: behMod?.script.map { AppearanceAssetRef(packageID: behPkgID, path: $0) }
        )

        // 6. Icon slot
        let (iconPkgID, iconThemeID) = resolveSlotTarget(slot: .icon, selection: selection, catalog: catalog)
        let iconManifest = iconPkgID != PetSkinStore.defaultID ? catalog[iconPkgID] : nil
        let iconPose = iconManifest?.pose(placement: "right", theme: iconThemeID)
        let canProvideIcon = iconPose?.appIcon != nil || iconManifest?.modules.pet != nil
        if canProvideIcon, iconPkgID != PetSkinStore.defaultID { markActive(iconPkgID) }
        let resolvedIcon = ResolvedIconAppearance(
            packageID: canProvideIcon ? iconPkgID : PetSkinStore.defaultID,
            themeID: canProvideIcon ? iconThemeID : nil,
            explicitIcon: iconPose?.appIcon.map { AppearanceAssetRef(packageID: iconPkgID, path: $0) }
        )

        return ResolvedAppearance(
            pet: resolvedPet,
            bubbles: resolvedBubbles,
            effects: resolvedEffects,
            sounds: resolvedSoundAppearance,
            behavior: resolvedBehavior,
            icon: resolvedIcon,
            activePackageIDs: activeIDs
        )
    }

    private static func clamp(_ value: Double, _ bounds: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return bounds.lowerBound }
        return min(bounds.upperBound, max(bounds.lowerBound, value))
    }
}
