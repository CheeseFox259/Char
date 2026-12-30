import AppKit
import CharCore
import CharPlatform
import UniformTypeIdentifiers

extension CompanionRuntime {
    private static let fallbackResolvedAppearance = AppearanceComposer.resolve(
        catalog: [:],
        selection: AppearanceSlotSelection(),
        overrides: AppearanceOverrides(),
        placement: "desktop",
        useBehavior: true
    )

    var resolvedAppearance: ResolvedAppearance {
        resolvedAppearance(for: petPlacement)
    }

    func resolvedAppearance(for placement: PetPlacement) -> ResolvedAppearance {
        skinStore?.resolvedAppearance(placement: placement.rawValue) ?? Self.fallbackResolvedAppearance
    }

    var resolvedBubbles: ResolvedBubbleAppearance { resolvedAppearance.bubbles }
    var resolvedEffects: ResolvedEffectsAppearance { resolvedAppearance.effects }
    var resolvedSounds: ResolvedSoundAppearance { resolvedAppearance.sounds }

    var appearancePose: PetSkinPose? { appearancePose(for: petPlacement) }
    func appearancePose(for placement: PetPlacement) -> PetSkinPose? {
        resolvedAppearance(for: placement).pet.pose
    }

    var appearanceBehavior: PetSkinBehavior? {
        resolvedAppearance.behavior.preferences
    }

    func setAppearanceBehavior(_ enabled: Bool) {
        do {
            try skinStore?.setBehaviorEnabled(enabled)
            useAppearanceBehavior = enabled
            bumpAppearanceStyleRevision()
            router.updateSettings(effectiveSettings)
            panel?.surface.refresh()
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    var effectiveBubbleDistance: Double {
        companionPreferences.effectiveBubbleDistance(appearanceDistance: appearanceBehavior?.bubbleDistance)
    }
    var effectiveBubbleLimit: Int? {
        companionPreferences.bubbleLimit ?? appearanceBehavior?.bubbleCapacity
    }
    var effectiveOriginPolicy: CharSettings.OriginPolicy {
        guard let value = appearanceBehavior?.returnPolicy, value != "user",
              let policy = CharSettings.OriginPolicy(rawValue: value) else { return settings.originPolicy }
        return policy
    }
    var effectiveSettings: CharSettings {
        var value = settings; value.originPolicy = effectiveOriginPolicy; return value
    }

    func appearanceCapacity(for placement: PetPlacement) -> Int {
        CompanionGeometry.capacity(
            placement: placement,
            petSize: petSize,
            bubbleDistance: effectiveBubbleDistance,
            limit: effectiveBubbleLimit,
            arcDegrees: appearanceBehavior?.bubbleArcDegrees ?? 140
        )
    }

    func appearanceBubbleClick(_ end: WorkEnd) {
        appearanceEvent("click", workEnd: end.rawValue, state: "bubble")
        switch appearanceBehavior?.bubbleClick {
        case "ignore": ignore(end)
        case "none": break
        default: visit(end)
        }
    }

    func appearanceOrbitProgress(_ fraction: Double) -> Double {
        let t = min(1, max(0, fraction))
        if resolvedEffects.orbitCurve == "spring" {
            return 1 - pow(1 - t, 3) * (cos(t * 2 * Double.pi) * 0.15 + 0.85)
        }
        return CompanionGeometry.orbitProgress(t)
    }

    func appearanceAsset(_ ref: AppearanceAssetRef?, maxPixels: Int? = nil) -> NSImage? {
        guard let ref else { return nil }
        return skinStore?.asset(ref, maxPixels: maxPixels ?? Int(ceil(petSize * 2.2)))
    }

    func appearanceAsset(_ petRelativePath: String?) -> NSImage? {
        guard let path = petRelativePath else { return nil }
        let pkgID = resolvedAppearance.pet.packageID
        guard pkgID != PetSkinStore.defaultID else { return nil }
        return skinStore?.asset(AppearanceAssetRef(packageID: pkgID, path: path), maxPixels: Int(ceil(petSize * 2.2)))
    }

    func appearanceColor(_ hex: String?, fallback: NSColor) -> NSColor {
        guard let hex, hex.hasPrefix("#"), let bits = UInt64(hex.dropFirst(), radix: 16) else { return fallback }
        let rgba = hex.count == 9 ? bits : (bits << 8) | 255
        return NSColor(
            calibratedRed: Double((rgba >> 24) & 255) / 255,
            green: Double((rgba >> 16) & 255) / 255,
            blue: Double((rgba >> 8) & 255) / 255,
            alpha: Double(rgba & 255) / 255
        )
    }

    func hexString(from color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(min(1, max(0, rgb.redComponent)) * 255))
        let g = Int(round(min(1, max(0, rgb.greenComponent)) * 255))
        let b = Int(round(min(1, max(0, rgb.blueComponent)) * 255))
        let a = Int(round(min(1, max(0, rgb.alphaComponent)) * 255))
        return a >= 254 ? String(format: "#%02X%02X%02X", r, g, b) : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    func setAppearanceTheme(_ id: String) {
        guard id != selectedThemeID else { return }
        do {
            try skinStore?.selectTheme(id)
            refreshSkins()
            appearanceEvent("theme")
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    func setSlotSource(_ slot: AppearanceSlotKind, source: AppearanceSlotSource) {
        do {
            try skinStore?.setSlotSource(slot, source: source)
            refreshSkins()
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    func updateAppearanceOverrides(_ mutate: (inout AppearanceOverrides) -> Void) {
        guard let skinStore else { return }
        var next = skinStore.overrides
        mutate(&next)
        guard next != skinStore.overrides else { return }
        do {
            try skinStore.setOverrides(next)
            appearanceOverrides = next
            bumpAppearanceStyleRevision()
            router.updateSettings(effectiveSettings)
            if let screen = panel?.screen ?? NSScreen.main {
                position(on: screen, center: companionPreferences.center(in: screen.visibleFrame), placement: petPlacement, animated: false)
            }
            panel?.surface.refresh()
            refreshAppearanceStatusBar()
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    func resetAppearanceOverrides(group: String? = nil) {
        updateAppearanceOverrides { current in
            switch group {
            case "bubbles": current.resetBubbles()
            case "effects": current.resetEffects()
            case "sounds": current.resetSounds()
            case "layout": current.resetLayout()
            default: current = AppearanceOverrides()
            }
        }
    }

    func bumpAppearanceStyleRevision() {
        appearanceGeneration += 1
        appearanceStyleRevision = "\(appearanceGeneration)"
    }

    func prepareAppearance(emitSelect: Bool = true) {
        appearanceScript?.stop(); appearanceScript = nil
        loadedScriptRef = nil
        bumpAppearanceStyleRevision()
        audio.stop()
        appearanceEventRevision += 1
        appearanceAudioRevision += 1
        useAppearanceBehavior = skinStore?.behaviorEnabled ?? true
        selectedThemeID = skinStore?.selectedTheme ?? ""
        slotSelection = skinStore?.slotSelection ?? AppearanceSlotSelection()
        appearanceOverrides = skinStore?.overrides ?? AppearanceOverrides()
        router.updateSettings(effectiveSettings)

        if let scriptRef = resolvedAppearance.behavior.script,
           let url = skinStore?.resourceURL(scriptRef) {
            do {
                let executable = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("char-appearance-script")
                appearanceScript = try AppearanceScriptHost(executable: executable, source: String(contentsOf: url, encoding: .utf8))
                loadedScriptRef = scriptRef
            } catch {
                setupSection = "appearance"
                setupMessage = localized("形象脚本无法启动：\(error)", "Could not start appearance script: \(error)")
            }
        }

        let iconResolved = resolvedAppearance.icon
        loadedIconSignature = "\(iconResolved.packageID)/\(iconResolved.themeID ?? "")"
        scheduleInstalledIcon()
        if emitSelect {
            appearanceEvent("select")
        }
    }

    func syncAppearanceRuntime() {
        useAppearanceBehavior = skinStore?.behaviorEnabled ?? true
        selectedThemeID = skinStore?.selectedTheme ?? ""
        slotSelection = skinStore?.slotSelection ?? AppearanceSlotSelection()
        appearanceOverrides = skinStore?.overrides ?? AppearanceOverrides()
        router.updateSettings(effectiveSettings)

        let nextPetID = resolvedAppearance.pet.packageID
        let nextScriptRef = resolvedAppearance.behavior.script
        let iconResolved = resolvedAppearance.icon
        let nextIconSig = "\(iconResolved.packageID)/\(iconResolved.themeID ?? "")"

        if loadedAppearanceID != nextPetID || loadedScriptRef != nextScriptRef {
            loadedAppearanceID = nextPetID
            prepareAppearance(emitSelect: true)
            return
        }

        bumpAppearanceStyleRevision()
        if loadedIconSignature != nextIconSig {
            loadedIconSignature = nextIconSig
            scheduleInstalledIcon()
        }
    }

    @discardableResult
    func playBoundAppearanceSound(_ bindingKey: String, fallbackSoundID: String? = nil) -> Bool {
        guard !demo, settings.soundEnabled else { return false }
        let soundConfig = resolvedSounds
        guard !soundConfig.mutedBindings.contains(bindingKey) else { return false }
        let eventVol = soundConfig.eventVolumes[bindingKey] ?? 1.0
        if let pool = soundConfig.customPools[bindingKey],
           let path = pool.randomElement(),
           let sound = audio.sound(at: path) {
            let vol = Float(min(1.0, max(0.0, soundConfig.masterVolume * eventVol)))
            return audio.interaction(id: bindingKey, sound: sound, volume: vol, cooldown: appearanceOverrides.interactionCooldown ?? 0.25)
        }
        if let boundID = soundConfig.soundBindings[bindingKey] {
            return playAppearanceSound(boundID, volumeMultiplier: eventVol)
        }
        if let fallback = fallbackSoundID {
            return playAppearanceSound(fallback, volumeMultiplier: eventVol)
        }
        return false
    }

    func appearanceEvent(
        _ name: String,
        workEnd: String? = nil,
        state: String? = nil,
        metadata: [String: String] = [:],
        allowSound: Bool = true
    ) {
        guard !appearanceApplyingActions else { return }
        let current = resolvedAppearance
        let hasAnyResponder = !current.sounds.sounds.isEmpty
            || !current.sounds.customPools.isEmpty
            || !current.behavior.bindings.isEmpty
            || appearanceScript != nil
        guard hasAnyResponder else { return }

        appearanceApplyingActions = true
        if allowSound {
            if name == "click", state == "pet" {
                _ = playBoundAppearanceSound("petClick", fallbackSoundID: "click")
            } else if name == "click", state == "bubble" {
                _ = playBoundAppearanceSound("bubbleClick", fallbackSoundID: nil)
            } else if name == "return" {
                _ = playBoundAppearanceSound("returnHome", fallbackSoundID: "return")
            } else if name == "panelOpen" {
                _ = playBoundAppearanceSound("panelOpen", fallbackSoundID: "panelOpen")
            } else if name == "hoverEnter", state == "pet" {
                _ = playBoundAppearanceSound("hoverEnter", fallbackSoundID: "hoverEnter")
            } else if name != "click" {
                _ = playAppearanceSound(name)
            }
        }
        for action in current.behavior.bindings[name] ?? [] where action.type != "playSound" || allowSound {
            applyAppearanceAction(action)
        }
        appearanceApplyingActions = false

        guard let script = appearanceScript else { return }
        let generation = appearanceGeneration
        appearanceEventRevision += 1
        let revision = appearanceEventRevision
        let audioRevision = appearanceAudioRevision
        var event = [
            "name": name,
            "placement": petPlacement.rawValue,
            "theme": skinStore?.selectedTheme ?? "",
            "hold": snapshot.hold == nil ? "false" : "true"
        ]
        if let workEnd { event["workEnd"] = workEnd }
        if let state { event["state"] = state }
        event.merge(metadata) { _, new in new }
        let behaviorManifest = skinStore?.skins.first { $0.id == current.behavior.packageID }
        Task {
            do {
                let actions = try await script.event(event)
                guard generation == appearanceGeneration, appearanceScript === script else { return }
                for action in actions {
                    if let behaviorManifest {
                        try behaviorManifest.validateAction(action)
                    } else {
                        try PetSkinStore.defaultSkin.validateAction(action)
                    }
                }
                appearanceApplyingActions = true
                defer { appearanceApplyingActions = false }
                for action in actions {
                    if action.type == "playClip", revision != appearanceEventRevision { continue }
                    if action.type == "playSound", !allowSound || audioRevision != appearanceAudioRevision { continue }
                    applyAppearanceAction(action)
                }
            } catch {
                guard generation == appearanceGeneration else { return }
                script.stop()
                setupSection = "appearance"
                setupMessage = localized("形象脚本已停止：\(error)", "Appearance script stopped: \(error)")
                appearanceScript = nil
            }
        }
    }

    func applyAppearanceAction(_ action: PetSkinAction) {
        switch action.type {
        case "playClip":
            if let clip = action.value, appearancePose?.clips[clip] != nil {
                panel?.surface.appearanceFeedback(clip)
            }
        case "setTheme":
            if let theme = action.value { setAppearanceTheme(theme) }
        case "playSound":
            if let sound = action.value { _ = playAppearanceSound(sound) }
        case "setPlacement":
            if let value = action.value, let placement = PetPlacement(rawValue: value), placement != petPlacement {
                setPlacement(placement)
            }
        case "visitAgent":
            if let value = action.value, let end = WorkEnd(rawValue: value) { visit(end) }
        case "ignoreAgent":
            if let value = action.value, let end = WorkEnd(rawValue: value) { ignore(end) }
        case "endHold":
            endHold()
        case "returnHome":
            returnHome()
        case "showSettings":
            showSettings()
        case "cycleBubbles":
            _ = panel?.surface.cycleBubbles(by: action.steps ?? 0)
        default:
            break
        }
    }

    @discardableResult
    func appearanceClick() -> Bool {
        appearanceEvent("click", state: "pet")
        switch appearanceBehavior?.click {
        case "settings": showSettings(); return true
        case "return": returnHome(); return true
        case "none": return true
        default: return false
        }
    }

    @discardableResult
    func playAppearanceSound(_ id: String, volumeMultiplier: Double = 1.0) -> Bool {
        guard !demo, settings.soundEnabled,
              let entry = resolvedSounds.sounds[id],
              let ref = entry.files.randomElement(),
              let url = skinStore?.resourceURL(ref),
              let sound = audio.sound(at: url.path) else { return false }
        let vol = Float(min(1.0, max(0.0, entry.volume * volumeMultiplier)))
        return audio.interaction(id: id, sound: sound, volume: vol, cooldown: entry.cooldown)
    }

    func attentionSound(_ group: AttentionPresentationGroup) -> (NSSound, Float)? {
        let key = group.rawValue
        let soundConfig = resolvedSounds
        if soundConfig.mutedBindings.contains(key) {
            return nil
        }
        let eventVol = soundConfig.eventVolumes[key] ?? 1.0
        if let pool = soundConfig.customPools[key],
           let path = pool.randomElement(),
           let sound = audio.sound(at: path) {
            return (sound, Float(min(1.0, max(0.0, soundConfig.masterVolume * eventVol))))
        }
        if let path = settings.attentionAudioPaths[key], let sound = audio.sound(at: path) {
            return (sound, Float(min(1.0, max(0.0, soundConfig.masterVolume * eventVol))))
        }
        let id = soundConfig.soundBindings[key] ?? "notification"
        if let entry = soundConfig.sounds[id],
           let ref = entry.files.randomElement(),
           let url = skinStore?.resourceURL(ref),
           let sound = audio.sound(at: url.path) {
            return (sound, Float(min(1.0, max(0.0, entry.volume * eventVol))))
        }
        return NSSound(named: NSSound.Name("Ping")).map { ($0, Float(min(1.0, max(0.0, soundConfig.masterVolume * eventVol)))) }
    }

    func previewAttentionSound(_ group: AttentionPresentationGroup) {
        guard settings.soundEnabled, let (sound, volume) = attentionSound(group) else { return }
        _ = audio.interaction(id: "preview", sound: sound, volume: volume, cooldown: 0)
    }

    func previewUnifiedSoundBinding(_ bindingKey: String) {
        guard !demo, settings.soundEnabled else { return }
        if let group = AttentionPresentationGroup(rawValue: bindingKey) {
            previewAttentionSound(group)
            return
        }
        let soundConfig = resolvedSounds
        let eventVol = soundConfig.eventVolumes[bindingKey] ?? 1.0
        if let pool = soundConfig.customPools[bindingKey],
           let path = pool.randomElement(),
           let sound = audio.sound(at: path) {
            _ = audio.interaction(id: "preview-\(bindingKey)", sound: sound, volume: Float(min(1.0, max(0.0, soundConfig.masterVolume * eventVol))), cooldown: 0)
            return
        }
        let fallbackMap = ["petClick": "click", "returnHome": "return", "hoverEnter": "hoverEnter", "panelOpen": "panelOpen"]
        let boundID = soundConfig.soundBindings[bindingKey] ?? fallbackMap[bindingKey]
        if let id = boundID,
           let entry = soundConfig.sounds[id],
           let ref = entry.files.randomElement(),
           let url = skinStore?.resourceURL(ref),
           let sound = audio.sound(at: url.path) {
            _ = audio.interaction(id: "preview-\(bindingKey)", sound: sound, volume: Float(min(1.0, max(0.0, entry.volume * eventVol))), cooldown: 0)
            return
        }
        if let tink = NSSound(named: NSSound.Name("Tink")) {
            _ = audio.interaction(id: "preview-\(bindingKey)", sound: tink, volume: Float(min(1.0, max(0.0, 0.7 * soundConfig.masterVolume * eventVol))), cooldown: 0)
        }
    }

    func migrateLegacyAttentionAudioIfNeeded() {
        guard let skinStore, !settings.attentionAudioPaths.isEmpty else { return }
        var migratedAny = false
        for (groupKey, rawPath) in settings.attentionAudioPaths where SoundModule.allowedBindings.contains(groupKey) {
            if skinStore.overrides.customSoundPools?[groupKey]?.isEmpty == false { continue }
            let url = URL(fileURLWithPath: rawPath)
            if FileManager.default.fileExists(atPath: url.path),
               (try? skinStore.stageCustomSoundFiles(for: groupKey, urls: [url], appending: false)) != nil {
                migratedAny = true
            }
        }
        if migratedAny {
            settings.attentionAudioPaths.removeAll()
            try? store.save(settings)
            appearanceOverrides = skinStore.overrides
        }
    }

    func scheduleInstalledIcon() {
        appearanceIconTask?.cancel()
        guard !demo, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let iconResolved = resolvedAppearance.icon
        let isDefault = iconResolved.packageID == PetSkinStore.defaultID
        let explicitIconURL = isDefault ? nil : skinStore?.resolvedApplicationIconURL()
        let app = Bundle.main.bundleURL
        let archive = store.fileURL.deletingLastPathComponent().appendingPathComponent("ReleaseBackups/AppearanceIcons")
        appearanceIconTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
                guard let self, !Task.isCancelled else { return }
                // Skip loading/re-encoding 1024px icon bytes on startup when Info.plist already matches.
                let data: Data?
                if isDefault {
                    let plistURL = app.appendingPathComponent("Contents/Info.plist")
                    if let plist = try? PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as? [String: Any],
                       plist["CharAppearanceIcon"] == nil {
                        return
                    }
                    data = nil
                } else if let url = explicitIconURL {
                    data = try? Data(contentsOf: url)
                } else {
                    data = autoreleasepool {
                        self.skinStore?.resolvedIcon(maxPixels: 1024)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                            .flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
                    }
                }
                guard isDefault || data != nil, !Task.isCancelled else { return }
                try await AppearanceIconWorker.shared.synchronize(app: app, png: isDefault ? nil : data, archive: archive)
                if !Task.isCancelled { self.installedIconStatus = self.localized("安装图标已同步", "Installed icon synchronized") }
            } catch is CancellationError {
            } catch {
                if let self, !Task.isCancelled {
                    self.installedIconStatus = self.localized("图标同步失败：\(error.localizedDescription)", "Icon sync failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Map view-space gaze into the authored canvas after edge orientation/mirroring.
    func authoredGaze(_ gaze: NSPoint, placement: PetPlacement? = nil) -> NSPoint {
        let placement = placement ?? petPlacement
        let pose = appearancePose(for: placement)
        let angle = (pose?.rotation ?? CompanionPlayback.edgeRotation(placement: placement)) * .pi / 180
        let x = gaze.x * cos(angle) + gaze.y * sin(angle), y = -gaze.x * sin(angle) + gaze.y * cos(angle)
        return NSPoint(x: pose?.mirrorX == true ? -x : x, y: y)
    }

    func trackingFrameIndex(clip: String, elapsed: Double, placement: PetPlacement) -> Int {
        let resolvedPet = resolvedAppearance(for: placement).pet
        return resolvedPet.pose?.clips[clip]?.frameIndex(
            elapsed: elapsed,
            looping: clip == "idle" || resolvedPet.loopingClips.contains(clip)
        ) ?? 0
    }

    func drawAppearanceTracking(in rect: NSRect, gaze: NSPoint, placement: PetPlacement, clip: String, elapsed: Double) {
        guard let pose = appearancePose(for: placement), let tracking = pose.tracking else { return }
        let index = trackingFrameIndex(clip: clip, elapsed: elapsed, placement: placement)
        let frameData = pose.clips[clip]?.trackingFrames?[index]
        let opacity = max(0, min(1, frameData?.opacity ?? 1))
        guard opacity > 0 else { return }
        let state = frameData?.state.flatMap { tracking.states?[$0] }
        let head = frameData?.state == nil ? tracking.head : state?.head
        let eyes = frameData?.state == nil ? tracking.eyes : state?.eyes
        var g = authoredGaze(gaze, placement: placement)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let context = NSGraphicsContext.current?.cgContext {
            if let t = frameData?.transform {
                let affine = CGAffineTransform(a: t[0], b: t[1], c: t[2], d: t[3], tx: t[4], ty: t[5])
                guard abs(affine.a * affine.d - affine.b * affine.c) > 0.000001 else { return }
                context.translateBy(x: rect.minX, y: rect.maxY); context.scaleBy(x: rect.width, y: -rect.height)
                context.concatenate(affine)
                context.scaleBy(x: 1 / rect.width, y: -1 / rect.height); context.translateBy(x: -rect.minX, y: -rect.maxY)
                let inv = affine.inverted()
                g = NSPoint(x: inv.a * g.x - inv.c * g.y, y: -inv.b * g.x + inv.d * g.y)
                g.x = min(1, max(-1, g.x)); g.y = min(1, max(-1, g.y))
            }
        }
        func frame(_ r: PetSkinRegion) -> NSRect {
            NSRect(x: rect.minX + r.x * rect.width, y: rect.minY + (1 - r.y - r.height) * rect.height,
                   width: r.width * rect.width, height: r.height * rect.height)
        }
        if let head {
            let horizontal = g.x > 0.25 ? "e" : g.x < -0.25 ? "w" : ""
            let vertical = g.y > 0.25 ? "n" : g.y < -0.25 ? "s" : ""
            let direction = vertical + horizontal
            appearanceAsset(head.poses[direction.isEmpty ? "center" : direction] ?? head.poses["center"])?
                .draw(in: frame(head.rect), from: .zero, operation: .sourceOver, fraction: opacity)
        }
        for eye in eyes ?? [] {
            NSGraphicsContext.saveGraphicsState()
            if let clip = eye.clipRegion {
                let region = frame(clip)
                (clip.shape == "ellipse" ? NSBezierPath(ovalIn: region) : NSBezierPath(rect: region)).addClip()
            }
            var target = frame(eye.rect)
            target.origin.x += g.x * (eye.travelX ?? 0.025) * rect.width
            target.origin.y += g.y * (eye.travelY ?? 0.025) * rect.height
            appearanceAsset(eye.image)?.draw(in: target, from: .zero, operation: .sourceOver, fraction: opacity)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    // MARK: - Presets Management & Self-Contained Import / Export

    var isActivePresetModified: Bool {
        guard let presetStore, let activeID = activePresetID,
              let active = presets.first(where: { $0.id == activeID }) else { return false }
        let currentLayout = currentPresetLayoutSnapshot()
        let expectedOverrides = presetStore.hydratedOverrides(for: active)
        return active.slots != slotSelection
            || expectedOverrides != appearanceOverrides
            || active.useAppearanceBehavior != useAppearanceBehavior
            || active.layout != currentLayout
    }

    func currentPresetLayoutSnapshot() -> PresetLayoutSnapshot {
        PresetLayoutSnapshot(
            petSize: companionPreferences.petSize,
            bubbleDistance: companionPreferences.bubbleDistance,
            customBubbleDistance: companionPreferences.customBubbleDistance,
            bubbleLimit: companionPreferences.bubbleLimit,
            agentBubbleStyles: settings.agentBubbleStyles
        )
    }

    @discardableResult
    func saveCurrentAsPreset(name: String, replacingID: String? = nil) -> AppearancePreset? {
        guard let presetStore, let skinStore else { return nil }
        do {
            let preset = try presetStore.savePreset(
                id: replacingID,
                name: name,
                slots: skinStore.slotSelection,
                overrides: skinStore.overrides,
                useAppearanceBehavior: skinStore.behaviorEnabled,
                layout: currentPresetLayoutSnapshot(),
                externalAttentionAudioPaths: settings.attentionAudioPaths
            )
            presets = presetStore.presets
            activePresetID = presetStore.activePresetID
            refreshAppearanceStatusBar()
            return preset
        } catch {
            setupSection = "appearance"
            setupMessage = localized("无法保存预设：\(error.localizedDescription)", "Could not save preset: \(error.localizedDescription)")
            return nil
        }
    }

    func applyPreset(_ id: String) {
        guard let presetStore, let skinStore,
              let preset = presetStore.presets.first(where: { $0.id == id }) else { return }
        do {
            let hydrated = presetStore.hydratedOverrides(for: preset)
            try skinStore.applyComposition(
                slots: preset.slots,
                overrides: hydrated,
                behaviorEnabled: preset.useAppearanceBehavior
            )
            setPetSize(preset.layout.petSize)
            if preset.layout.customBubbleDistance {
                setBubbleDistance(preset.layout.bubbleDistance)
            } else {
                resetBubbleDistance()
            }
            setBubbleLimit(preset.layout.bubbleLimit)
            settings.agentBubbleStyles = preset.layout.agentBubbleStyles
            settings.attentionAudioPaths.removeAll()
            saveSettings()
            presetStore.setActivePreset(id: preset.id)
            presets = presetStore.presets
            activePresetID = presetStore.activePresetID
            refreshSkins()
        } catch {
            setupSection = "appearance"
            setupMessage = localized("无法应用预设：\(error.localizedDescription)", "Could not apply preset: \(error.localizedDescription)")
        }
    }

    func renamePreset(_ id: String, newName: String) {
        guard let presetStore else { return }
        do {
            _ = try presetStore.renamePreset(id: id, newName: newName)
            presets = presetStore.presets
            refreshAppearanceStatusBar()
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    // MARK: - Unified Audio Studio & Creator Tooling

    func chooseCustomSoundPoolGUI(for binding: String, appending: Bool = false) {
        guard !demo, skinStore != nil else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        picker.allowedContentTypes = [.audio]
        picker.title = localized("选择音频文件（可多选组成随机语音池）", "Choose Audio Files (multi-select for random voice pool)")
        picker.prompt = localized("添加", "Add")
        if picker.runModal() == .OK, !picker.urls.isEmpty {
            _ = importCustomSoundFiles(for: binding, urls: picker.urls, appending: appending)
        }
    }

    @discardableResult
    func importCustomSoundFiles(for binding: String, urls: [URL], appending: Bool = false) -> Bool {
        guard let skinStore else { return false }
        do {
            try skinStore.stageCustomSoundFiles(for: binding, urls: urls, appending: appending)
            setupMessage = ""
            refreshSkins()
            return true
        } catch {
            setupSection = "audio"
            setupMessage = localized("音频导入失败：\(error.localizedDescription)", "Audio import failed: \(error.localizedDescription)")
            return false
        }
    }

    func removeCustomSoundFile(for binding: String, at index: Int) {
        guard let skinStore else { return }
        do {
            try skinStore.removeCustomSoundFile(for: binding, at: index)
            refreshSkins()
        } catch {
            setupSection = "audio"
            setupMessage = error.localizedDescription
        }
    }

    func clearCustomSoundPool(for binding: String) {
        guard let skinStore else { return }
        do {
            try skinStore.clearCustomSoundPool(for: binding)
            if AttentionPresentationGroup(rawValue: binding) != nil {
                settings.attentionAudioPaths.removeValue(forKey: binding)
                saveSettings()
            }
            refreshSkins()
        } catch {
            setupSection = "audio"
            setupMessage = error.localizedDescription
        }
    }

    func exportAppearanceModuleGUI(kind: ExportableAppearanceModuleKind, defaultName: String) {
        guard !demo, let skinStore else { return }
        let panel = NSSavePanel()
        let slug = AppearanceModuleExporter.sanitizePackageID("", fallbackName: defaultName)
        panel.nameFieldStringValue = "\(slug).charpet.zip"
        panel.title = localized("导出外观模块包 (.charpet.zip)", "Export Appearance Module (.charpet.zip)")
        panel.prompt = localized("导出", "Export")
        if panel.runModal() == .OK, let url = panel.url {
            do {
                _ = try AppearanceModuleExporter.exportModulePackage(
                    id: slug,
                    name: defaultName,
                    kind: kind,
                    skinStore: skinStore,
                    destinationURL: url,
                    asZip: true
                )
                setupMessage = ""
            } catch {
                setupSection = kind == .sounds ? "audio" : "appearance"
                setupMessage = localized("导出模块包失败：\(error.localizedDescription)", "Module export failed: \(error.localizedDescription)")
            }
        }
    }

    func mountAppearanceDevDirectoryGUI() {
        guard !demo else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.title = localized("选择本地 .charpet 开发目录（自动校验与实时热重载）", "Choose Local .charpet Development Folder (Live Reload)")
        picker.prompt = localized("挂载热重载", "Watch Folder")
        if picker.runModal() == .OK, let url = picker.url {
            startAppearanceDevWatch(at: url)
        }
    }

    func startAppearanceDevWatch(at url: URL) {
        if devWatcher == nil {
            devWatcher = AppearanceDevWatcher { [weak self] result in
                guard let self, let skinStore = self.skinStore else { return }
                self.devWatchState = self.devWatcher?.state ?? .inactive
                if case .success = result {
                    do {
                        let imported = try skinStore.importPackage(at: url, replacingExisting: true)
                        if imported.modules.pet != nil && self.selectedSkinID == PetSkinStore.defaultID {
                            try skinStore.select(id: imported.id)
                        }
                        self.setupMessage = ""
                        self.refreshSkins()
                    } catch {
                        self.setupSection = "appearance"
                        self.setupMessage = error.localizedDescription
                    }
                }
            }
        }
        devWatcher?.startWatching(directory: url)
        devWatchState = devWatcher?.state ?? .inactive
    }

    func stopAppearanceDevWatch() {
        devWatcher?.stop()
        devWatchState = .inactive
    }

    @discardableResult
    func handleDroppedPackageURLs(_ urls: [URL]) -> Bool {
        var handled = false
        for url in urls {
            let lower = url.lastPathComponent.lowercased()
            if lower.hasSuffix(".charintegration") || lower.hasSuffix(".charintegration.zip") {
                if importPluginPackage(from: url) { handled = true }
                continue
            }
            if lower.hasSuffix(".charpet") || lower.hasSuffix(".charpet.zip")
                || lower.hasSuffix(".charpreset") || lower.hasSuffix(".charpreset.zip") {
                if importAppearanceOrPreset(at: url, interactive: !demo) { handled = true }
                continue
            }
            if lower.hasSuffix(".zip") {
                // Inspect marker file inside generic .zip (preset.json vs manifest.json with modules vs integration manifest.json)
                if (try? AppearancePresetStore.validatePresetPackage(at: url)) != nil ||
                   (try? PetSkinStore.validatePackage(at: url)) != nil {
                    if importAppearanceOrPreset(at: url, interactive: !demo) { handled = true }
                } else if (try? IntegrationPluginStore.validatePackage(at: url)) != nil {
                    if importPluginPackage(from: url) { handled = true }
                }
            }
        }
        return handled
    }

    func duplicatePreset(_ id: String) {
        guard let presetStore else { return }
        do {
            _ = try presetStore.duplicatePreset(id: id)
            presets = presetStore.presets
            activePresetID = presetStore.activePresetID
            refreshAppearanceStatusBar()
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    func deletePreset(_ id: String) {
        guard let presetStore else { return }
        do {
            try presetStore.deletePreset(id: id)
            presets = presetStore.presets
            activePresetID = presetStore.activePresetID
            refreshAppearanceStatusBar()
        } catch {
            setupSection = "appearance"
            setupMessage = error.localizedDescription
        }
    }

    func exportPresetGUI(_ id: String) {
        guard let presetStore, let skinStore,
              let preset = presetStore.presets.first(where: { $0.id == id }) else { return }
        let savePanel = NSSavePanel()
        savePanel.title = localized("导出自包含外观预设包", "Export Self-Contained Appearance Preset")
        savePanel.prompt = localized("导出", "Export")
        savePanel.nameFieldStringValue = "\(preset.id).charpreset.zip"
        savePanel.canCreateDirectories = true
        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                let asZip = url.pathExtension.lowercased() == "zip"
                try presetStore.exportPreset(id: preset.id, skinStore: skinStore, to: url, asZip: asZip)
            } catch {
                setupSection = "appearance"
                setupMessage = localized("预设导出失败：\(error.localizedDescription)", "Preset export failed: \(error.localizedDescription)")
            }
        }
    }

    func importAppearanceOrPresetGUI() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.title = localized("导入形象包或预设（.charpet / .charpreset / .zip）", "Import Appearance or Preset (.charpet / .charpreset / .zip)")
        picker.prompt = localized("导入", "Import")
        if picker.runModal() == .OK, let url = picker.url {
            importAppearanceOrPreset(at: url, interactive: !demo)
        }
    }

    @discardableResult
    func importAppearanceOrPreset(at url: URL, interactive: Bool = false) -> Bool {
        guard let skinStore else { return false }
        // First probe whether it's a preset bundle (`preset.json`) or a modular appearance package (`manifest.json`).
        if let validatedPreset = try? AppearancePresetStore.validatePresetPackage(at: url), let presetStore {
            let hasScripts = validatedPreset.bundledManifests.contains { $0.modules.behavior?.script != nil }
            var allowScript = true
            if interactive, hasScripts {
                let alert = NSAlert()
                alert.messageText = localized("启用预设中的形象脚本？", "Enable appearance script in preset?")
                alert.informativeText = localized("脚本仅能调用 Char 的事件与动作接口；选择“跳过脚本”仍会应用全部视觉、特效与音效。", "Scripts can use only Char events and actions. Choosing Skip still applies all visuals, effects, and sounds.")
                alert.addButton(withTitle: localized("导入并启用", "Import & Enable"))
                alert.addButton(withTitle: localized("跳过脚本", "Skip Script"))
                alert.addButton(withTitle: localized("取消", "Cancel"))
                let response = alert.runModal()
                if response == .alertThirdButtonReturn { return false }
                allowScript = (response == .alertFirstButtonReturn)
            }
            do {
                let imported = try presetStore.importPreset(at: url, into: skinStore, replacingExisting: true)
                presets = presetStore.presets
                applyPreset(imported.id)
                if !allowScript {
                    setSlotSource(.behavior, source: .defaultBuiltIn)
                }
                setupMessage = ""
                return true
            } catch {
                setupSection = "appearance"
                setupMessage = localized("预设导入失败：\(error.localizedDescription)", "Preset import failed: \(error.localizedDescription)")
                return false
            }
        }

        do {
            let manifest = try PetSkinStore.validatePackage(at: url)
            if interactive, manifest.modules.behavior?.script != nil {
                let alert = NSAlert()
                alert.messageText = localized("启用形象脚本？", "Enable appearance script?")
                alert.informativeText = localized("脚本仅能调用 Char 的事件与动作接口。", "Scripts can use only Char events and actions.")
                alert.addButton(withTitle: localized("导入", "Import"))
                alert.addButton(withTitle: localized("取消", "Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return false }
            }
            let skin = try skinStore.importPackage(at: url, replacingExisting: true)
            // Automatically bind the newly imported package to the primary slot it provides!
            if skin.modules.pet != nil {
                try skinStore.select(id: skin.id)
            } else if skin.providedSlots.contains(.bubbles) {
                try skinStore.setSlotSource(.bubbles, source: .package(id: skin.id))
            } else if skin.providedSlots.contains(.effects) {
                try skinStore.setSlotSource(.effects, source: .package(id: skin.id))
            } else if skin.providedSlots.contains(.sounds) {
                try skinStore.setSlotSource(.sounds, source: .package(id: skin.id))
            } else if skin.providedSlots.contains(.behavior) {
                try skinStore.setSlotSource(.behavior, source: .package(id: skin.id))
            } else if skin.providedSlots.contains(.icon) {
                try skinStore.setSlotSource(.icon, source: .package(id: skin.id))
            }
            setupMessage = ""
            refreshSkins()
            return true
        } catch {
            setupSection = "appearance"
            setupMessage = localized("形象导入失败：\(error.localizedDescription)", "Appearance import failed: \(error.localizedDescription)")
            return false
        }
    }
}
