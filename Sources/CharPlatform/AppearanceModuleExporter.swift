import AppKit
import CharCore
import Foundation

public enum ExportableAppearanceModuleKind: String, CaseIterable, Sendable {
    case sounds
    case bubbles
    case effects
    case combined
}

/// Generates spec-validated, zero-code `.charpet` / `.charpet.zip` module packages from the user's current tuning & custom audio pools.
public enum AppearanceModuleExporter {
    @discardableResult
    public static func exportModulePackage(
        id: String,
        name: String,
        author: String? = nil,
        kind: ExportableAppearanceModuleKind,
        skinStore: PetSkinStore,
        destinationURL: URL,
        asZip: Bool = true
    ) throws -> PetSkinManifest {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= 80 else {
            throw PetSkinError.invalid("package name must be 1...80 characters")
        }
        let cleanID = sanitizePackageID(id, fallbackName: trimmedName)
        let resolved = skinStore.resolvedAppearance(placement: "desktop")
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("char-module-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let pkgDir = tempRoot.appendingPathComponent("\(cleanID).charpet", isDirectory: true)
        try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)

        var bubbleMod: BubbleModule?
        var effectsMod: EffectsModule?
        var soundMod: SoundModule?

        if kind == .bubbles || kind == .combined {
            let b = resolved.bubbles
            var shellRel: String?
            var overflowRel: String?
            var badgeRel: String?
            if let ref = b.shell, let url = skinStore.resourceURL(ref), fm.fileExists(atPath: url.path) {
                try fm.createDirectory(at: pkgDir.appendingPathComponent("bubbles"), withIntermediateDirectories: true)
                shellRel = "bubbles/shell.png"
                try fm.copyItem(at: url, to: pkgDir.appendingPathComponent(shellRel!))
            }
            if let ref = b.overflowShell, let url = skinStore.resourceURL(ref), fm.fileExists(atPath: url.path) {
                try fm.createDirectory(at: pkgDir.appendingPathComponent("bubbles"), withIntermediateDirectories: true)
                overflowRel = "bubbles/overflow.png"
                try fm.copyItem(at: url, to: pkgDir.appendingPathComponent(overflowRel!))
            }
            if let ref = b.cliBadge, let url = skinStore.resourceURL(ref), fm.fileExists(atPath: url.path) {
                try fm.createDirectory(at: pkgDir.appendingPathComponent("bubbles"), withIntermediateDirectories: true)
                badgeRel = "bubbles/cli-badge.png"
                try fm.copyItem(at: url, to: pkgDir.appendingPathComponent(badgeRel!))
            }
            bubbleMod = BubbleModule(
                shell: shellRel,
                overflowShell: overflowRel,
                cliBadge: badgeRel,
                statusColors: b.statusColors.isEmpty ? ["interaction": "#0A84FF"] : b.statusColors,
                fontName: b.fontName,
                fontSize: b.fontSize,
                aging: PetBubbleAging(
                    enabled: b.aging.enabled,
                    maxScale: b.aging.maxScale,
                    duration: b.aging.duration,
                    curve: b.aging.curve.rawValue
                )
            )
        }

        if kind == .effects || kind == .combined {
            let fx = resolved.effects
            var exportedParticles: [String: ParticleEmitterSpec] = [:]
            for (trigger, p) in fx.particles {
                var imgRel: String?
                if let ref = p.image, let url = skinStore.resourceURL(ref), fm.fileExists(atPath: url.path) {
                    try fm.createDirectory(at: pkgDir.appendingPathComponent("particles"), withIntermediateDirectories: true)
                    imgRel = "particles/\(trigger).png"
                    if !fm.fileExists(atPath: pkgDir.appendingPathComponent(imgRel!).path) {
                        try fm.copyItem(at: url, to: pkgDir.appendingPathComponent(imgRel!))
                    }
                }
                exportedParticles[trigger] = ParticleEmitterSpec(
                    image: imgRel,
                    shape: imgRel == nil ? p.shape : nil,
                    mode: p.isContinuous ? "continuous" : "burst",
                    count: min(48, max(1, p.count)),
                    birthRate: min(30.0, max(0.5, p.birthRate)),
                    lifetime: p.lifetime,
                    lifetimeRange: p.lifetimeRange,
                    speed: p.speed,
                    speedRange: p.speedRange,
                    angle: p.angle,
                    spread: p.spread,
                    accelerationX: p.accelerationX,
                    accelerationY: p.accelerationY,
                    scale: p.scale,
                    scaleRange: p.scaleRange,
                    scaleSpeed: p.scaleSpeed,
                    alphaSpeed: p.alphaSpeed,
                    spin: p.spin,
                    color: p.color
                )
            }
            effectsMod = EffectsModule(
                hoverColor: fx.hoverColor,
                hoverGlow: fx.hoverGlow,
                hoverAmplitude: fx.hoverAmplitude,
                hoverDuration: fx.hoverDuration,
                shatterDuration: fx.shatterDuration,
                shatterTravel: fx.shatterTravel,
                shatterDivisions: fx.shatterDivisions,
                orbitDuration: fx.orbitDuration,
                orbitCurve: fx.orbitCurve,
                edgeBoundary: fx.edgeBoundary,
                hostIdleMotion: fx.hostIdleMotion,
                particles: exportedParticles.isEmpty ? nil : exportedParticles
            )
        }

        if kind == .sounds || kind == .combined {
            let snd = resolved.sounds
            var soundsDict: [String: PetSkinSound] = [:]
            var bindingsDict: [String: String] = [:]

            for binding in SoundModule.allowedBindings.sorted() {
                if snd.mutedBindings.contains(binding) { continue }
                let eventVol = min(1.0, max(0.0, (snd.eventVolumes[binding] ?? 1.0) * snd.masterVolume))
                var sourceURLs: [URL] = []
                if let customPaths = snd.customPools[binding], !customPaths.isEmpty {
                    sourceURLs = customPaths.map { URL(fileURLWithPath: $0) }.filter { fm.fileExists(atPath: $0.path) }
                } else if let boundID = snd.soundBindings[binding], let entry = snd.sounds[boundID] {
                    sourceURLs = entry.files.compactMap { skinStore.resourceURL($0) }.filter { fm.fileExists(atPath: $0.path) }
                }
                guard !sourceURLs.isEmpty else { continue }

                try fm.createDirectory(at: pkgDir.appendingPathComponent("audio"), withIntermediateDirectories: true)
                var relPaths: [String] = []
                for (idx, srcURL) in sourceURLs.prefix(24).enumerated() {
                    let ext = srcURL.pathExtension.lowercased()
                    guard PetSkinSound.supportedExtensions.contains(ext) else { continue }
                    let rel = "audio/\(binding)-\(idx).\(ext)"
                    try fm.copyItem(at: srcURL, to: pkgDir.appendingPathComponent(rel))
                    relPaths.append(rel)
                }
                guard !relPaths.isEmpty else { continue }
                let soundID = "snd_\(binding)"
                if relPaths.count == 1 {
                    soundsDict[soundID] = PetSkinSound(file: relPaths[0], volume: eventVol, cooldown: 0.25)
                } else {
                    soundsDict[soundID] = PetSkinSound(files: relPaths, volume: eventVol, cooldown: 0.25)
                }
                bindingsDict[binding] = soundID
            }

            if !soundsDict.isEmpty {
                soundMod = SoundModule(sounds: soundsDict, soundBindings: bindingsDict)
            } else if kind == .sounds {
                throw PetSkinError.invalid("no active custom or slot audio files available to export")
            }
        }

        let modules = PetSkinModules(
            pet: nil,
            bubbles: bubbleMod,
            effects: effectsMod,
            sounds: soundMod,
            behavior: nil,
            icon: nil
        )
        guard modules.hasAnyCapability else {
            throw PetSkinError.invalid("selected module has no customized resources to export")
        }

        let manifest = PetSkinManifest(
            schemaVersion: 3,
            id: cleanID,
            name: trimmedName,
            author: author?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? String(author!.prefix(80)) : nil,
            version: "1.0.0",
            modules: modules
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: pkgDir.appendingPathComponent("manifest.json"), options: .atomic)

        let verified = try PetSkinStore.validatePackage(at: pkgDir)
        if asZip {
            try AppearanceArchiveIO.createZip(from: pkgDir, to: destinationURL)
        } else {
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: pkgDir)
            } else {
                try fm.moveItem(at: pkgDir, to: destinationURL)
            }
        }
        return verified
    }

    public static func sanitizePackageID(_ raw: String, fallbackName: String) -> String {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if candidate.range(of: "^[a-z][a-z0-9.-]{1,63}$", options: .regularExpression) != nil,
           !candidate.contains(".."), candidate != PetSkinStore.defaultID {
            return candidate
        }
        let ascii = fallbackName.lowercased().map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber)) ? ch : "-"
        }
        var slug = String(ascii).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        if slug.isEmpty || !(slug.first?.isLetter == true) {
            slug = "pack-" + String(UUID().uuidString.lowercased().prefix(6))
        }
        let full = String(("custom." + slug).prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return full.count >= 2 ? full : "custom.module"
    }
}
