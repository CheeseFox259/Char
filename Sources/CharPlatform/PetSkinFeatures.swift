import AppKit
import CharCore

public enum AppearanceSlotKind: String, Codable, CaseIterable, Sendable {
    case pet
    case bubbles
    case effects
    case sounds
    case behavior
    case icon
}

/// Modular v3 capabilities. Any combination of one or more non-empty modules is a valid `.charpet`.
public struct PetSkinModules: Codable, Equatable, Sendable {
    public var pet: PetModule?
    public var bubbles: BubbleModule?
    public var effects: EffectsModule?
    public var sounds: SoundModule?
    public var behavior: BehaviorModule?
    public var icon: IconModule?

    public init(
        pet: PetModule? = nil,
        bubbles: BubbleModule? = nil,
        effects: EffectsModule? = nil,
        sounds: SoundModule? = nil,
        behavior: BehaviorModule? = nil,
        icon: IconModule? = nil
    ) {
        self.pet = pet
        self.bubbles = bubbles
        self.effects = effects
        self.sounds = sounds
        self.behavior = behavior
        self.icon = icon
    }

    public var hasAnyCapability: Bool {
        pet != nil
            || bubbles?.isEmpty == false
            || effects?.isEmpty == false
            || sounds?.isEmpty == false
            || behavior?.isEmpty == false
            || icon?.appIcon != nil
    }
}

public struct PetModule: Codable, Equatable, Sendable {
    public var canvasSize: PetSkinSize
    public var anchor: PetSkinAnchor
    public var clips: [String: PetSkinAnimation]
    public var loopingClips: [String]?
    public var variants: [String: PetSkinVariant]?
    public var tracking: PetSkinTracking?
    public var hitRegions: [PetSkinRegion]?

    public init(
        canvasSize: PetSkinSize,
        anchor: PetSkinAnchor,
        clips: [String: PetSkinAnimation],
        loopingClips: [String]? = nil,
        variants: [String: PetSkinVariant]? = nil,
        tracking: PetSkinTracking? = nil,
        hitRegions: [PetSkinRegion]? = nil
    ) {
        self.canvasSize = canvasSize
        self.anchor = anchor
        self.clips = clips
        self.loopingClips = loopingClips
        self.variants = variants
        self.tracking = tracking
        self.hitRegions = hitRegions
    }
}

public struct PetThemeModule: Codable, Equatable, Sendable {
    public var clips: [String: PetSkinAnimation]?
    public var variants: [String: PetSkinVariant]?
    public var tracking: PetSkinTracking?
    public var hitRegions: [PetSkinRegion]?

    public init(
        clips: [String: PetSkinAnimation]? = nil,
        variants: [String: PetSkinVariant]? = nil,
        tracking: PetSkinTracking? = nil,
        hitRegions: [PetSkinRegion]? = nil
    ) {
        self.clips = clips
        self.variants = variants
        self.tracking = tracking
        self.hitRegions = hitRegions
    }
}

public struct PetBubbleAging: Codable, Equatable, Sendable {
    public var enabled: Bool?
    public var maxScale: Double?
    public var duration: Double?
    public var curve: String? // easeOut, linear, spring

    public init(enabled: Bool? = nil, maxScale: Double? = nil, duration: Double? = nil, curve: String? = nil) {
        self.enabled = enabled
        self.maxScale = maxScale
        self.duration = duration
        self.curve = curve
    }
}

public struct BubbleModule: Codable, Equatable, Sendable {
    public var shell: String?
    public var overflowShell: String?
    public var cliBadge: String?
    public var statusColors: [String: String]?
    public var fontName: String?
    public var fontSize: Double?
    public var aging: PetBubbleAging?

    public init(
        shell: String? = nil,
        overflowShell: String? = nil,
        cliBadge: String? = nil,
        statusColors: [String: String]? = nil,
        fontName: String? = nil,
        fontSize: Double? = nil,
        aging: PetBubbleAging? = nil
    ) {
        self.shell = shell
        self.overflowShell = overflowShell
        self.cliBadge = cliBadge
        self.statusColors = statusColors
        self.fontName = fontName
        self.fontSize = fontSize
        self.aging = aging
    }

    public var isEmpty: Bool {
        shell == nil && overflowShell == nil && cliBadge == nil && (statusColors?.isEmpty != false)
            && fontName == nil && fontSize == nil && aging == nil
    }

    public func merged(with overrideModule: BubbleModule?) -> BubbleModule {
        guard let o = overrideModule else { return self }
        var colors = statusColors ?? [:]
        if let oColors = o.statusColors { colors.merge(oColors) { _, new in new } }
        var mergedAging = aging
        if let oAging = o.aging {
            mergedAging = PetBubbleAging(
                enabled: oAging.enabled ?? aging?.enabled,
                maxScale: oAging.maxScale ?? aging?.maxScale,
                duration: oAging.duration ?? aging?.duration,
                curve: oAging.curve ?? aging?.curve
            )
        }
        return BubbleModule(
            shell: o.shell ?? shell,
            overflowShell: o.overflowShell ?? overflowShell,
            cliBadge: o.cliBadge ?? cliBadge,
            statusColors: colors.isEmpty ? nil : colors,
            fontName: o.fontName ?? fontName,
            fontSize: o.fontSize ?? fontSize,
            aging: mergedAging
        )
    }
}

public struct ParticleEmitterSpec: Codable, Equatable, Sendable {
    public static let allowedTriggers: Set<String> = [
        "petClick", "petHover", "bubbleHover", "bubbleShatter",
        "attentionNotified", "attentionEscalated", "returnHome", "edgeAmbient"
    ]
    public static let allowedShapes: Set<String> = ["spark", "circle", "star", "ring"]
    public static let continuousTriggers: Set<String> = ["petHover", "bubbleHover", "edgeAmbient"]

    public var image: String?
    public var shape: String? // spark, circle, star, ring
    public var mode: String? // burst, continuous
    public var count: Int? // 1...48
    public var birthRate: Double? // 0.5...30
    public var lifetime: Double? // 0.15...4.0
    public var lifetimeRange: Double? // 0...2.0
    public var speed: Double? // 0...240
    public var speedRange: Double? // 0...120
    public var angle: Double? // -360...360
    public var spread: Double? // 0...360
    public var accelerationX: Double? // -300...300
    public var accelerationY: Double? // -300...300
    public var scale: Double? // 0.05...2.0
    public var scaleRange: Double? // 0...1.0
    public var scaleSpeed: Double? // -2.0...2.0
    public var alphaSpeed: Double? // -4.0...0.0
    public var spin: Double? // -720...720
    public var color: String? // #RRGGBB or #RRGGBBAA

    public init(
        image: String? = nil,
        shape: String? = nil,
        mode: String? = nil,
        count: Int? = nil,
        birthRate: Double? = nil,
        lifetime: Double? = nil,
        lifetimeRange: Double? = nil,
        speed: Double? = nil,
        speedRange: Double? = nil,
        angle: Double? = nil,
        spread: Double? = nil,
        accelerationX: Double? = nil,
        accelerationY: Double? = nil,
        scale: Double? = nil,
        scaleRange: Double? = nil,
        scaleSpeed: Double? = nil,
        alphaSpeed: Double? = nil,
        spin: Double? = nil,
        color: String? = nil
    ) {
        self.image = image
        self.shape = shape
        self.mode = mode
        self.count = count
        self.birthRate = birthRate
        self.lifetime = lifetime
        self.lifetimeRange = lifetimeRange
        self.speed = speed
        self.speedRange = speedRange
        self.angle = angle
        self.spread = spread
        self.accelerationX = accelerationX
        self.accelerationY = accelerationY
        self.scale = scale
        self.scaleRange = scaleRange
        self.scaleSpeed = scaleSpeed
        self.alphaSpeed = alphaSpeed
        self.spin = spin
        self.color = color
    }
}

/// Native, stationary light at the usable desktop edge. It never intercepts input.
public struct PetSkinEdgeBoundary: Codable, Equatable, Sendable {
    public var color: String? // Hex tint; default #FFFFFF.
    public var width: Double? // Pet-size multiple; default 1.25.
    public var thickness: Double? // Points at 48pt pet size; default 1.2.
    public var opacity: Double? // Default 0.55.
    public var glowOpacity: Double? // Default 0.12.
    public var glowRadius: Double? // Points at 48pt pet size; default 4.

    public init(
        color: String? = nil,
        width: Double? = nil,
        thickness: Double? = nil,
        opacity: Double? = nil,
        glowOpacity: Double? = nil,
        glowRadius: Double? = nil
    ) {
        self.color = color
        self.width = width
        self.thickness = thickness
        self.opacity = opacity
        self.glowOpacity = glowOpacity
        self.glowRadius = glowRadius
    }
}

public struct EffectsModule: Codable, Equatable, Sendable {
    public var hoverColor: String?
    public var hoverGlow: Double?
    public var hoverAmplitude: Double?
    public var hoverDuration: Double?
    public var shatterDuration: Double?
    public var shatterTravel: Double?
    public var shatterDivisions: Int?
    public var orbitDuration: Double?
    public var orbitCurve: String? // smooth or spring
    public var edgeBoundary: PetSkinEdgeBoundary?
    public var hostIdleMotion: Bool?
    public var particles: [String: ParticleEmitterSpec]?

    public init(
        hoverColor: String? = nil,
        hoverGlow: Double? = nil,
        hoverAmplitude: Double? = nil,
        hoverDuration: Double? = nil,
        shatterDuration: Double? = nil,
        shatterTravel: Double? = nil,
        shatterDivisions: Int? = nil,
        orbitDuration: Double? = nil,
        orbitCurve: String? = nil,
        edgeBoundary: PetSkinEdgeBoundary? = nil,
        hostIdleMotion: Bool? = nil,
        particles: [String: ParticleEmitterSpec]? = nil
    ) {
        self.hoverColor = hoverColor
        self.hoverGlow = hoverGlow
        self.hoverAmplitude = hoverAmplitude
        self.hoverDuration = hoverDuration
        self.shatterDuration = shatterDuration
        self.shatterTravel = shatterTravel
        self.shatterDivisions = shatterDivisions
        self.orbitDuration = orbitDuration
        self.orbitCurve = orbitCurve
        self.edgeBoundary = edgeBoundary
        self.hostIdleMotion = hostIdleMotion
        self.particles = particles
    }

    public var isEmpty: Bool {
        hoverColor == nil && hoverGlow == nil && hoverAmplitude == nil && hoverDuration == nil
            && shatterDuration == nil && shatterTravel == nil && shatterDivisions == nil
            && orbitDuration == nil && orbitCurve == nil && edgeBoundary == nil
            && hostIdleMotion == nil && (particles?.isEmpty != false)
    }

    public func merged(with overrideModule: EffectsModule?) -> EffectsModule {
        guard let o = overrideModule else { return self }
        var mergedEdge = edgeBoundary
        if let oe = o.edgeBoundary {
            mergedEdge = PetSkinEdgeBoundary(
                color: oe.color ?? edgeBoundary?.color,
                width: oe.width ?? edgeBoundary?.width,
                thickness: oe.thickness ?? edgeBoundary?.thickness,
                opacity: oe.opacity ?? edgeBoundary?.opacity,
                glowOpacity: oe.glowOpacity ?? edgeBoundary?.glowOpacity,
                glowRadius: oe.glowRadius ?? edgeBoundary?.glowRadius
            )
        }
        var mergedParticles = particles ?? [:]
        if let op = o.particles {
            mergedParticles.merge(op) { _, new in new }
        }
        return EffectsModule(
            hoverColor: o.hoverColor ?? hoverColor,
            hoverGlow: o.hoverGlow ?? hoverGlow,
            hoverAmplitude: o.hoverAmplitude ?? hoverAmplitude,
            hoverDuration: o.hoverDuration ?? hoverDuration,
            shatterDuration: o.shatterDuration ?? shatterDuration,
            shatterTravel: o.shatterTravel ?? shatterTravel,
            shatterDivisions: o.shatterDivisions ?? shatterDivisions,
            orbitDuration: o.orbitDuration ?? orbitDuration,
            orbitCurve: o.orbitCurve ?? orbitCurve,
            edgeBoundary: mergedEdge,
            hostIdleMotion: o.hostIdleMotion ?? hostIdleMotion,
            particles: mergedParticles.isEmpty ? nil : mergedParticles
        )
    }
}

public struct SoundModule: Codable, Equatable, Sendable {
    public static let allowedBindings: Set<String> = [
        "interaction", "issue", "ended", "petClick",
        "bubbleClick", "panelOpen", "returnHome", "hoverEnter"
    ]
    public var sounds: [String: PetSkinSound]?
    public var soundBindings: [String: String]?

    public init(sounds: [String: PetSkinSound]? = nil, soundBindings: [String: String]? = nil) {
        self.sounds = sounds
        self.soundBindings = soundBindings
    }

    public var isEmpty: Bool {
        (sounds?.isEmpty != false) && (soundBindings?.isEmpty != false)
    }

    public func merged(with overrideModule: SoundModule?) -> SoundModule {
        guard let o = overrideModule else { return self }
        var s = sounds ?? [:]
        if let os = o.sounds { s.merge(os) { _, new in new } }
        var b = soundBindings ?? [:]
        if let ob = o.soundBindings { b.merge(ob) { _, new in new } }
        return SoundModule(sounds: s.isEmpty ? nil : s, soundBindings: b.isEmpty ? nil : b)
    }
}

public struct BehaviorModule: Codable, Equatable, Sendable {
    public static let events: Set<String> = [
        "select", "theme", "hoverEnter", "hoverLeave", "dragStart", "dragEnd",
        "click", "attention", "attentionNotified", "attentionEscalated",
        "spaceChanged", "return", "placement"
    ]
    public var behavior: PetSkinBehavior?
    public var bindings: [String: [PetSkinAction]]?
    public var script: String?

    public init(behavior: PetSkinBehavior? = nil, bindings: [String: [PetSkinAction]]? = nil, script: String? = nil) {
        self.behavior = behavior
        self.bindings = bindings
        self.script = script
    }

    public var isEmpty: Bool {
        behavior == nil && (bindings?.isEmpty != false) && script == nil
    }
}

public struct IconModule: Codable, Equatable, Sendable {
    public var appIcon: String?

    public init(appIcon: String? = nil) {
        self.appIcon = appIcon
    }
}

public struct PetSkinVariant: Codable, Equatable, Sendable {
    public var clips: [String: PetSkinAnimation]?
    public var anchor: PetSkinAnchor?
    /// Explicit degrees replace the host edge rotation. Omit to rotate bottom-facing artwork automatically.
    public var rotation: Double?
    public var mirrorX: Bool?
    public var tracking: PetSkinTracking?

    public init(
        clips: [String: PetSkinAnimation]? = nil,
        anchor: PetSkinAnchor? = nil,
        rotation: Double? = nil,
        mirrorX: Bool? = nil,
        tracking: PetSkinTracking? = nil
    ) {
        self.clips = clips
        self.anchor = anchor
        self.rotation = rotation
        self.mirrorX = mirrorX
        self.tracking = tracking
    }
}

public struct PetSkinTheme: Codable, Equatable, Sendable {
    public var name: String
    public var pet: PetThemeModule?
    public var bubbles: BubbleModule?
    public var effects: EffectsModule?
    public var sounds: SoundModule?
    public var icon: IconModule?

    public init(
        name: String,
        pet: PetThemeModule? = nil,
        bubbles: BubbleModule? = nil,
        effects: EffectsModule? = nil,
        sounds: SoundModule? = nil,
        icon: IconModule? = nil
    ) {
        self.name = name
        self.pet = pet
        self.bubbles = bubbles
        self.effects = effects
        self.sounds = sounds
        self.icon = icon
    }
}

public struct PetSkinRegion: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var shape: String? // rect or ellipse

    public init(x: Double, y: Double, width: Double, height: Double, shape: String? = nil) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.shape = shape
    }

    public func contains(_ point: NSPoint) -> Bool {
        guard point.x >= x, point.y >= y, point.x <= x + width, point.y <= y + height else { return false }
        if shape == "ellipse" {
            return pow((point.x - x - width / 2) / (width / 2), 2) + pow((point.y - y - height / 2) / (height / 2), 2) <= 1
        }
        return true
    }
}

public struct PetSkinTrackingLayer: Codable, Equatable, Sendable {
    public var image: String
    public var rect: PetSkinRegion
    public var clipRegion: PetSkinRegion?
    public var travelX: Double?
    public var travelY: Double?
}

public struct PetSkinHead: Codable, Equatable, Sendable {
    public var rect: PetSkinRegion
    /// center, n, ne, e, se, s, sw, w, nw. Missing directions use center.
    public var poses: [String: String]
}

public struct PetSkinTracking: Codable, Equatable, Sendable {
    public var eyes: [PetSkinTrackingLayer]?
    public var head: PetSkinHead?
    public var states: [String: PetSkinTrackingState]?
}

public struct PetSkinTrackingState: Codable, Equatable, Sendable {
    public var eyes: [PetSkinTrackingLayer]?
    public var head: PetSkinHead?
}

public struct PetSkinTrackingFrame: Codable, Equatable, Sendable {
    /// Forward affine map [a,b,c,d,tx,ty], normalized top-left canvas coordinates.
    public var transform: [Double]?
    public var opacity: Double?
    public var state: String?
}

public extension PetSkinAnimation {
    func validateTrackingFrames() throws {
        guard let trackingFrames else { return }
        guard trackingFrames.count == totalFrameCount else { throw PetSkinError.invalid("trackingFrames must match frame count") }
        for frame in trackingFrames {
            if let t = frame.transform {
                guard t.count == 6, t.allSatisfy({ $0.isFinite && abs($0) <= 4 }) else {
                    throw PetSkinError.invalid("invalid tracking affine transform")
                }
            }
            if let opacity = frame.opacity, !opacity.isFinite || !(0...1).contains(opacity) {
                throw PetSkinError.invalid("invalid tracking opacity")
            }
            if let state = frame.state, state.range(of: "^[a-zA-Z][a-zA-Z0-9]{0,39}$", options: .regularExpression) == nil {
                throw PetSkinError.invalid("invalid tracking state")
            }
        }
    }
}

public struct PetSkinSound: Codable, Equatable, Sendable {
    /// Core Audio containers; import still requires NSSound to decode the actual file.
    public static let supportedExtensions: Set<String> = ["wav", "wave", "aiff", "aif", "aifc", "m4a", "mp3", "aac", "caf", "flac"]
    public var file: String?
    public var files: [String]?
    public var paths: [String] { files ?? file.map { [$0] } ?? [] }
    public var volume: Double?
    public var cooldown: Double?

    public init(file: String? = nil, files: [String]? = nil, volume: Double? = nil, cooldown: Double? = nil) {
        self.file = file; self.files = files; self.volume = volume; self.cooldown = cooldown
    }
}

public struct PetSkinBehavior: Codable, Equatable, Sendable {
    public var bubbleClick: String? // visit, ignore, none
    public var bubbleCapacity: Int?
    public var bubbleArcDegrees: Double?
    public var bubbleStartDegrees: Double?
    public var bubbleClockwise: Bool?
    public var click: String? // default, settings, return, none
    public var returnPolicy: String? // user, original, latest, disabled
    public var followFocus: Bool?
    public var edgeSnapDistance: Double?
    public var edgeInset: Double? // Pet-size fraction inside the usable desktop edge.
    public var collision: String? // clamp, free
    public var bubbleDistance: Double?

    public init(
        bubbleClick: String? = nil,
        bubbleCapacity: Int? = nil,
        bubbleArcDegrees: Double? = nil,
        bubbleStartDegrees: Double? = nil,
        bubbleClockwise: Bool? = nil,
        click: String? = nil,
        returnPolicy: String? = nil,
        followFocus: Bool? = nil,
        edgeSnapDistance: Double? = nil,
        edgeInset: Double? = nil,
        collision: String? = nil,
        bubbleDistance: Double? = nil
    ) {
        self.bubbleClick = bubbleClick
        self.bubbleCapacity = bubbleCapacity
        self.bubbleArcDegrees = bubbleArcDegrees
        self.bubbleStartDegrees = bubbleStartDegrees
        self.bubbleClockwise = bubbleClockwise
        self.click = click
        self.returnPolicy = returnPolicy
        self.followFocus = followFocus
        self.edgeSnapDistance = edgeSnapDistance
        self.edgeInset = edgeInset
        self.collision = collision
        self.bubbleDistance = bubbleDistance
    }
}

public struct PetSkinAction: Codable, Equatable, Sendable {
    public var type: String
    public var value: String?
    public var steps: Int?
    public init(type: String, value: String? = nil, steps: Int? = nil) {
        self.type = type; self.value = value; self.steps = steps
    }
}

public struct PetSkinPose: Equatable, Sendable {
    public var clips: [String: PetSkinAnimation]
    public var anchor: PetSkinAnchor
    public var rotation: Double?
    public var mirrorX = false
    public var tracking: PetSkinTracking?
    public var hitRegions: [PetSkinRegion]?
    public var bubbles: BubbleModule?
    public var effects: EffectsModule?
    public var sounds: SoundModule?
    public var appIcon: String?
}

public extension PetSkinManifest {
    var providedSlots: Set<AppearanceSlotKind> {
        var slots = Set<AppearanceSlotKind>()
        if modules.pet != nil {
            slots.insert(.pet)
            slots.insert(.icon) // Pet module provides at least a derived edgePeek icon.
        }
        if modules.bubbles?.isEmpty == false || themes?.values.contains(where: { $0.bubbles?.isEmpty == false }) == true {
            slots.insert(.bubbles)
        }
        if modules.effects?.isEmpty == false || themes?.values.contains(where: { $0.effects?.isEmpty == false }) == true {
            slots.insert(.effects)
        }
        if modules.sounds?.isEmpty == false || themes?.values.contains(where: { $0.sounds?.isEmpty == false }) == true {
            slots.insert(.sounds)
        }
        if modules.behavior?.isEmpty == false {
            slots.insert(.behavior)
        }
        if modules.icon?.appIcon != nil || themes?.values.contains(where: { $0.icon?.appIcon != nil }) == true {
            slots.insert(.icon)
        }
        return slots
    }

    func pose(placement: String, theme: String?) -> PetSkinPose {
        var pose = PetSkinPose(
            clips: modules.pet?.clips ?? [:],
            anchor: modules.pet?.anchor ?? PetSkinAnchor(x: 0.5, y: 0.5),
            tracking: modules.pet?.tracking,
            hitRegions: modules.pet?.hitRegions,
            bubbles: modules.bubbles,
            effects: modules.effects,
            sounds: modules.sounds,
            appIcon: modules.icon?.appIcon
        )
        func apply(_ variant: PetSkinVariant?) {
            guard let variant else { return }
            if let clips = variant.clips { pose.clips.merge(clips) { _, new in new } }
            if let anchor = variant.anchor { pose.anchor = anchor }
            if let rotation = variant.rotation { pose.rotation = rotation }
            if let mirror = variant.mirrorX { pose.mirrorX = mirror }
            if let tracking = variant.tracking { pose.tracking = tracking }
        }
        apply(modules.pet?.variants?[placement])
        if let theme, let data = themes?[theme] {
            if let clips = data.pet?.clips { pose.clips.merge(clips) { _, new in new } }
            if let tracking = data.pet?.tracking { pose.tracking = tracking }
            if let hitRegions = data.pet?.hitRegions { pose.hitRegions = hitRegions }
            if let tBubbles = data.bubbles {
                pose.bubbles = (pose.bubbles ?? BubbleModule()).merged(with: tBubbles)
            }
            if let tEffects = data.effects {
                pose.effects = (pose.effects ?? EffectsModule()).merged(with: tEffects)
            }
            if let tSounds = data.sounds {
                pose.sounds = (pose.sounds ?? SoundModule()).merged(with: tSounds)
            }
            if let icon = data.icon?.appIcon { pose.appIcon = icon }
            apply(data.pet?.variants?[placement])
        }
        return pose
    }

    func allDeclaredClips() -> Set<String> {
        var all = Set(modules.pet?.clips.keys.map { $0 } ?? [])
        for v in modules.pet?.variants?.values ?? [:].values { all.formUnion(v.clips?.keys ?? [:].keys) }
        for t in themes?.values ?? [:].values {
            all.formUnion(t.pet?.clips?.keys ?? [:].keys)
            for v in t.pet?.variants?.values ?? [:].values { all.formUnion(v.clips?.keys ?? [:].keys) }
        }
        return all
    }

    func allDeclaredSounds() -> Set<String> {
        var all = Set(modules.sounds?.sounds?.keys.map { $0 } ?? [])
        for t in themes?.values ?? [:].values {
            all.formUnion(t.sounds?.sounds?.keys ?? [:].keys)
        }
        return all
    }

    func validateAction(_ action: PetSkinAction) throws {
        let clips = allDeclaredClips()
        let sounds = allDeclaredSounds()
        let hasPet = modules.pet != nil
        let hasSounds = modules.sounds?.sounds != nil || themes?.values.contains(where: { $0.sounds?.sounds != nil }) == true
        let identPattern = "^[a-zA-Z][a-zA-Z0-9._-]{0,39}$"
        let valid: Bool
        switch action.type {
        case "playClip":
            if hasPet {
                valid = action.steps == nil && action.value.map { clips.contains($0) } ?? false
            } else {
                valid = action.steps == nil && action.value?.range(of: "^[a-zA-Z][a-zA-Z0-9]{0,39}$", options: .regularExpression) != nil
            }
        case "setTheme":
            valid = action.steps == nil && action.value.map { $0.isEmpty || themes?[$0] != nil } ?? false
        case "playSound":
            if hasSounds {
                valid = action.steps == nil && action.value.map { sounds.contains($0) } ?? false
            } else {
                valid = action.steps == nil && action.value?.range(of: identPattern, options: .regularExpression) != nil
            }
        case "setPlacement":
            valid = action.steps == nil && ["desktop", "left", "right", "top", "bottom"].contains(action.value ?? "")
        case "visitAgent", "ignoreAgent":
            valid = action.value?.range(of: "^[a-zA-Z][a-zA-Z0-9._-]{0,79}$", options: .regularExpression) != nil && action.steps == nil
        case "returnHome", "showSettings", "endHold":
            valid = action.value == nil && action.steps == nil
        case "cycleBubbles":
            valid = action.value == nil && [-1, 1].contains(action.steps ?? 0)
        default:
            valid = false
        }
        guard valid else { throw PetSkinError.invalid("invalid Char action: \(action.type)") }
    }
}

extension PetSkinManifest {
    struct SpriteSheetConstraint: Hashable {
        let path: String
        let columns: Int
        let rows: Int
    }

    struct ValidationInventory {
        var frames: Set<String> = []
        var spriteSheets: Set<SpriteSheetConstraint> = []
        var images: Set<String> = []
        var particleImages: Set<String> = []
        var iconImages: Set<String> = []
        var otherAssets: Set<String> = []
        var frameReferences: Int = 0
    }

    func validateCapabilities() throws -> ValidationInventory {
        func require(_ condition: Bool, _ reason: String) throws {
            if !condition { throw PetSkinError.invalid(reason) }
        }
        func range(_ value: Double?, _ bounds: ClosedRange<Double>) throws {
            if let value { try require(value.isFinite && bounds.contains(value), "v3 numeric value out of range") }
        }
        func intRange(_ value: Int?, _ bounds: ClosedRange<Int>) throws {
            if let value { try require(bounds.contains(value), "v3 integer value out of range") }
        }
        func hexColor(_ value: String?) throws {
            if let value {
                try require(value.range(of: "^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$", options: .regularExpression) != nil,
                            "colors must be #RRGGBB or #RRGGBBAA")
            }
        }
        func region(_ r: PetSkinRegion) throws {
            try require(
                [r.x, r.y, r.width, r.height].allSatisfy(\.isFinite)
                    && r.x >= 0 && r.y >= 0 && r.width > 0 && r.height > 0
                    && r.x + r.width <= 1 && r.y + r.height <= 1
                    && [nil, "rect", "ellipse"].contains(r.shape),
                "invalid normalized region"
            )
        }

        try require(modules.hasAnyCapability || themes?.isEmpty == false, "package must declare at least one capability module")
        try require((author?.count ?? 0) <= 80, "author exceeds 80 characters")
        try require((version?.count ?? 0) <= 40, "version exceeds 40 characters")
        try require((description?.count ?? 0) <= 300, "description exceeds 300 characters")
        try require((license?.count ?? 0) <= 80, "license exceeds 80 characters")

        var inv = ValidationInventory()
        if let preview {
            inv.images.insert(preview)
        }

        func validateClips(_ values: [String: PetSkinAnimation]?) throws {
            for (name, clip) in values ?? [:] {
                try require(name.range(of: "^[a-zA-Z][a-zA-Z0-9]{0,39}$", options: .regularExpression) != nil, "invalid clip name")
                if let sheet = clip.sheet {
                    try require(clip.frames.isEmpty, "clip cannot declare both frames and sheet: \(name)")
                    let cols = clip.columns ?? 0
                    let rows = clip.rows ?? 1
                    try require((1...64).contains(cols) && (1...64).contains(rows), "invalid sprite sheet grid: \(name)")
                    let maxCells = cols * rows
                    let count = clip.frameCount ?? maxCells
                    try require(clip.fps.isFinite && (1...60).contains(clip.fps) && (2...120).contains(count) && count <= maxCells,
                                "invalid sprite sheet frameCount or fps: \(name)")
                    try clip.validateTrackingFrames()
                    inv.spriteSheets.insert(SpriteSheetConstraint(path: sheet, columns: cols, rows: rows))
                    inv.frameReferences += count
                } else {
                    try require(clip.columns == nil && clip.rows == nil && clip.frameCount == nil,
                                "sprite sheet grid fields require sheet path: \(name)")
                    try require(clip.fps.isFinite && (1...60).contains(clip.fps) && (2...120).contains(clip.frames.count),
                                "invalid clip duration or frame rate: \(name)")
                    try clip.validateTrackingFrames()
                    inv.frames.formUnion(clip.frames)
                    inv.frameReferences += clip.frames.count
                }
            }
        }
        func validateTrackingLayers(_ eyes: [PetSkinTrackingLayer]?, _ head: PetSkinHead?) throws {
            try require((eyes?.count ?? 0) <= 8, "too many tracking layers")
            for eye in eyes ?? [] {
                inv.images.insert(eye.image)
                try region(eye.rect)
                if let clip = eye.clipRegion { try region(clip) }
                try range(eye.travelX, 0...0.15)
                try range(eye.travelY, 0...0.15)
            }
            if let head {
                try region(head.rect)
                try require(
                    head.poses["center"] != nil && Set(head.poses.keys).isSubset(of: ["center", "n", "ne", "e", "se", "s", "sw", "w", "nw"]),
                    "head requires center and only eight directions"
                )
                inv.images.formUnion(head.poses.values)
            }
        }
        func validateTracking(_ value: PetSkinTracking?) throws {
            try validateTrackingLayers(value?.eyes, value?.head)
            try require((value?.states?.count ?? 0) <= 16, "too many tracking states")
            for (id, state) in value?.states ?? [:] {
                try require(id.range(of: "^[a-zA-Z][a-zA-Z0-9]{0,39}$", options: .regularExpression) != nil, "invalid tracking state name")
                try validateTrackingLayers(state.eyes, state.head)
            }
        }
        func validateVariants(_ values: [String: PetSkinVariant]?) throws {
            try require(Set(values?.keys ?? [:].keys).isSubset(of: ["desktop", "left", "right", "top", "bottom"]), "unknown placement variant")
            for v in values?.values ?? [:].values {
                try validateClips(v.clips)
                try validateTracking(v.tracking)
                try range(v.rotation, -360...360)
                if let a = v.anchor { try range(a.x, 0...1); try range(a.y, 0...1) }
            }
        }
        func validateBubbles(_ b: BubbleModule?) throws {
            guard let b else { return }
            if let path = b.shell { inv.images.insert(path) }
            if let path = b.overflowShell { inv.images.insert(path) }
            if let path = b.cliBadge { inv.images.insert(path) }
            try require(Set(b.statusColors?.keys ?? [:].keys).isSubset(of: ["pending", "running", "issue", "interaction", "ended"]), "unknown status color")
            for color in b.statusColors?.values ?? [:].values { try hexColor(color) }
            try require((b.fontName?.count ?? 0) <= 80, "font name too long")
            try range(b.fontSize, 8...14)
            if let aging = b.aging {
                try range(aging.maxScale, 1.0...2.0)
                try range(aging.duration, 30...900)
                try require([nil, "easeOut", "linear", "spring"].contains(aging.curve), "invalid bubble aging curve")
            }
        }
        func validateEffects(_ e: EffectsModule?) throws {
            guard let e else { return }
            try hexColor(e.hoverColor)
            try range(e.hoverGlow, 0...0.5)
            try range(e.hoverAmplitude, 0...0.2)
            try range(e.hoverDuration, 0.4...4)
            try range(e.shatterDuration, 0.15...1)
            try range(e.shatterTravel, 0...40)
            try intRange(e.shatterDivisions, 1...4)
            try range(e.orbitDuration, 0.12...0.7)
            try require([nil, "smooth", "spring"].contains(e.orbitCurve), "invalid orbit curve")
            if let edge = e.edgeBoundary {
                try hexColor(edge.color)
                try range(edge.width, 0.5...2)
                try range(edge.thickness, 0.5...3)
                try range(edge.opacity, 0...1)
                try range(edge.glowOpacity, 0...0.3)
                try range(edge.glowRadius, 0...10)
            }
            if let particles = e.particles {
                try require(particles.count <= 12, "too many particle emitters")
                try require(Set(particles.keys).isSubset(of: ParticleEmitterSpec.allowedTriggers), "unknown particle trigger")
                for (_, spec) in particles {
                    if let img = spec.image { inv.particleImages.insert(img) }
                    if let shape = spec.shape {
                        try require(ParticleEmitterSpec.allowedShapes.contains(shape), "unknown particle shape: \(shape)")
                    }
                    try require([nil, "burst", "continuous"].contains(spec.mode), "invalid particle mode")
                    try intRange(spec.count, 1...48)
                    try range(spec.birthRate, 0.5...30)
                    try range(spec.lifetime, 0.15...4.0)
                    try range(spec.lifetimeRange, 0...2.0)
                    try range(spec.speed, 0...240)
                    try range(spec.speedRange, 0...120)
                    try range(spec.angle, -360...360)
                    try range(spec.spread, 0...360)
                    try range(spec.accelerationX, -300...300)
                    try range(spec.accelerationY, -300...300)
                    try range(spec.scale, 0.05...2.0)
                    try range(spec.scaleRange, 0...1.0)
                    try range(spec.scaleSpeed, -2.0...2.0)
                    try range(spec.alphaSpeed, -4.0...0.0)
                    try range(spec.spin, -720...720)
                    try hexColor(spec.color)
                }
            }
        }
        func validateSounds(_ s: SoundModule?, combinedPool: Set<String>) throws {
            guard let s else { return }
            try require((s.sounds?.count ?? 0) <= 48, "too many sounds")
            for (_, descriptor) in s.sounds ?? [:] {
                try require((descriptor.file == nil) != (descriptor.files == nil) && (1...24).contains(descriptor.paths.count),
                            "sound requires one file or a nonempty pool")
                try require(Set(descriptor.paths).count == descriptor.paths.count, "duplicate sound pool file")
                for path in descriptor.paths {
                    try require(PetSkinSound.supportedExtensions.contains(URL(fileURLWithPath: path).pathExtension.lowercased()),
                                "unsupported sound format")
                    inv.otherAssets.insert(path)
                }
                try range(descriptor.volume, 0...1)
                try range(descriptor.cooldown, 0...60)
            }
            try require(Set(s.soundBindings?.keys ?? [:].keys).isSubset(of: SoundModule.allowedBindings), "unknown sound binding")
            try require((s.soundBindings?.values ?? [:].values).allSatisfy { combinedPool.contains($0) }, "unknown bound sound")
        }

        if let pet = modules.pet {
            try require((32...512).contains(pet.canvasSize.width) && (32...512).contains(pet.canvasSize.height), "invalid canvas")
            try range(pet.anchor.x, 0...1)
            try range(pet.anchor.y, 0...1)
            try require(Set(PetSkinClip.allCases.map(\.rawValue)).isSubset(of: Set(pet.clips.keys)), "seven base clips must be present")
            try validateClips(pet.clips)
            try validateVariants(pet.variants)
            try validateTracking(pet.tracking)
            try require((pet.hitRegions?.count ?? 0) <= 16 && pet.hitRegions?.isEmpty != true, "invalid hit region count")
            for r in pet.hitRegions ?? [] { try region(r) }
        }

        try validateBubbles(modules.bubbles)
        try validateEffects(modules.effects)
        let baseSounds = Set(modules.sounds?.sounds?.keys.map { $0 } ?? [])
        try validateSounds(modules.sounds, combinedPool: baseSounds)
        if let appIcon = modules.icon?.appIcon { inv.iconImages.insert(appIcon) }

        try require((themes?.count ?? 0) <= 12, "too many themes")
        for (id, t) in themes ?? [:] {
            try require(
                id.range(of: "^[a-z][a-z0-9-]{0,39}$", options: .regularExpression) != nil
                    && !t.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && t.name.count <= 80,
                "invalid theme"
            )
            if let tPet = t.pet {
                try require(modules.pet != nil, "theme pet overrides require a base modules.pet")
                try validateClips(tPet.clips)
                try validateVariants(tPet.variants)
                try validateTracking(tPet.tracking)
                try require((tPet.hitRegions?.count ?? 0) <= 16 && tPet.hitRegions?.isEmpty != true, "invalid hit region count")
                for r in tPet.hitRegions ?? [] { try region(r) }
            }
            try validateBubbles(t.bubbles)
            try validateEffects(t.effects)
            let themePool = baseSounds.union(Set(t.sounds?.sounds?.keys.map { $0 } ?? []))
            try validateSounds(t.sounds, combinedPool: themePool)
            if let icon = t.icon?.appIcon { inv.iconImages.insert(icon) }
        }
        try require(defaultTheme == nil || themes?[defaultTheme!] != nil, "unknown default theme")

        if let pet = modules.pet {
            let allClips = allDeclaredClips()
            try require(Set(pet.loopingClips ?? []).isSubset(of: allClips), "unknown looping clip")
            for theme in [String?](arrayLiteral: nil) + (themes?.keys.map { Optional($0) } ?? []) {
                for placement in ["desktop", "left", "right", "top", "bottom"] {
                    let resolved = pose(placement: placement, theme: theme)
                    for animation in resolved.clips.values {
                        for frame in animation.trackingFrames ?? [] {
                            if let state = frame.state {
                                try require(resolved.tracking?.states?[state] != nil, "unknown tracking state in resolved pose")
                            }
                        }
                    }
                }
            }
        }

        if let behaviorMod = modules.behavior {
            if let script = behaviorMod.script {
                try require(script.hasSuffix(".js"), "script must be JavaScript")
                inv.otherAssets.insert(script)
            }
            try require(Set(behaviorMod.bindings?.keys ?? [:].keys).isSubset(of: BehaviorModule.events), "unknown appearance event")
            for actions in behaviorMod.bindings?.values ?? [:].values {
                try require(actions.count <= 16, "too many actions")
                for action in actions { try validateAction(action) }
            }
            let pref = behaviorMod.behavior
            try require([nil, "visit", "ignore", "none"].contains(pref?.bubbleClick), "invalid bubble click behavior")
            try require(pref?.bubbleCapacity == nil || (3...20).contains(pref!.bubbleCapacity!), "invalid bubble capacity")
            try range(pref?.bubbleArcDegrees, 60...140)
            try range(pref?.bubbleStartDegrees, -360...360)
            try require([nil, "default", "settings", "return", "none"].contains(pref?.click), "invalid click behavior")
            try require([nil, "user", "original", "latest", "disabled"].contains(pref?.returnPolicy), "invalid return policy")
            try require([nil, "clamp", "free"].contains(pref?.collision), "invalid collision mode")
            try range(pref?.edgeInset, 0...0.5)
            try range(pref?.edgeSnapDistance, 0...100)
            try range(pref?.bubbleDistance, 8...72)
        }

        try require(inv.frameReferences <= 2048, "too many frame references")
        return inv
    }
}
