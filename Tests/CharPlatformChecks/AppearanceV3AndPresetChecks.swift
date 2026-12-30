import AppKit
import CharCore
import CharPlatform
import Foundation
import zlib

@MainActor func appearanceV3AndPresetChecks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("char-v3-preset-check-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    func writeRGBA(_ url: URL, size: Int, rgba: (UInt8, UInt8, UInt8, UInt8)) throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: size * 4,
            bitsPerPixel: 32
        )!
        if let ptr = rep.bitmapData {
            for i in 0..<(size * size) {
                ptr[i * 4 + 0] = rgba.0
                ptr[i * 4 + 1] = rgba.1
                ptr[i * 4 + 2] = rgba.2
                ptr[i * 4 + 3] = rgba.3
            }
        }
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }

    func writeWav(_ url: URL) throws {
        var data = Data()
        let samples = 400
        let dataBytes = UInt32(samples * 2)
        let riffBytes = 36 + dataBytes
        data.append(contentsOf: Array("RIFF".utf8))
        var le32 = riffBytes.littleEndian; data.append(Data(bytes: &le32, count: 4))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        le32 = UInt32(16).littleEndian; data.append(Data(bytes: &le32, count: 4))
        var le16 = UInt16(1).littleEndian; data.append(Data(bytes: &le16, count: 2)) // PCM
        le16 = UInt16(1).littleEndian; data.append(Data(bytes: &le16, count: 2)) // mono
        le32 = UInt32(8000).littleEndian; data.append(Data(bytes: &le32, count: 4))
        le32 = UInt32(16000).littleEndian; data.append(Data(bytes: &le32, count: 4))
        le16 = UInt16(2).littleEndian; data.append(Data(bytes: &le16, count: 2))
        le16 = UInt16(16).littleEndian; data.append(Data(bytes: &le16, count: 2))
        data.append(contentsOf: Array("data".utf8))
        le32 = dataBytes.littleEndian; data.append(Data(bytes: &le32, count: 4))
        for i in 0..<samples {
            var sample = Int16(sin(Double(i) * 0.25) * 2000).littleEndian
            data.append(Data(bytes: &sample, count: 2))
        }
        try data.write(to: url)
    }

    // 1. Standalone Bubble-only v3 package (NO pet clips required!)
    let bubblePkg = root.appendingPathComponent("neon-bubbles.charpet", isDirectory: true)
    try fm.createDirectory(at: bubblePkg, withIntermediateDirectories: true)
    try writeRGBA(bubblePkg.appendingPathComponent("shell.png"), size: 64, rgba: (40, 200, 255, 180))
    try writeRGBA(bubblePkg.appendingPathComponent("overflow.png"), size: 64, rgba: (90, 120, 255, 200))
    let bubbleManifest: [String: Any] = [
        "schemaVersion": 3,
        "id": "studio.neon-bubbles",
        "name": "Neon Bubbles",
        "modules": [
            "bubbles": [
                "shell": "shell.png",
                "overflowShell": "overflow.png",
                "statusColors": ["running": "#11AAFF", "issue": "#FF4466"],
                "fontSize": 11,
                "aging": ["enabled": true, "maxScale": 1.75, "duration": 180, "curve": "spring"]
            ]
        ]
    ]
    try JSONSerialization.data(withJSONObject: bubbleManifest, options: [.prettyPrinted]).write(to: bubblePkg.appendingPathComponent("manifest.json"))
    let validatedBubbles = try PetSkinStore.validatePackage(at: bubblePkg)
    assert(validatedBubbles.schemaVersion == 3)
    assert(validatedBubbles.providedSlots == [.bubbles])
    assert(validatedBubbles.modules.pet == nil)

    // 2. Standalone Particle VFX-only v3 package + ZIP direct import
    let fxPkg = root.appendingPathComponent("starlight-fx.charpet", isDirectory: true)
    try fm.createDirectory(at: fxPkg, withIntermediateDirectories: true)
    try writeRGBA(fxPkg.appendingPathComponent("star.png"), size: 32, rgba: (255, 235, 140, 255))
    let fxManifest: [String: Any] = [
        "schemaVersion": 3,
        "id": "studio.starlight-fx",
        "name": "Starlight VFX",
        "modules": [
            "effects": [
                "hostIdleMotion": false,
                "shatterDivisions": 4,
                "shatterTravel": 28,
                "orbitCurve": "spring",
                "edgeBoundary": ["color": "#7BD8FF", "width": 1.5, "thickness": 1.6, "opacity": 0.7, "glowOpacity": 0.2, "glowRadius": 6],
                "particles": [
                    "petClick": ["image": "star.png", "mode": "burst", "count": 14, "lifetime": 0.9, "speed": 64, "color": "#FFE885"],
                    "edgeAmbient": ["shape": "spark", "mode": "continuous", "birthRate": 5.0, "lifetime": 1.2, "color": "#9FE7FF"]
                ]
            ]
        ]
    ]
    try JSONSerialization.data(withJSONObject: fxManifest, options: [.prettyPrinted]).write(to: fxPkg.appendingPathComponent("manifest.json"))
    let fxZip = root.appendingPathComponent("starlight-fx.charpet.zip")
    try AppearanceArchiveIO.createZip(from: fxPkg, to: fxZip)

    // 3. Standalone Audio-only v3 package
    let soundPkg = root.appendingPathComponent("chime-pack.charpet", isDirectory: true)
    try fm.createDirectory(at: soundPkg, withIntermediateDirectories: true)
    try writeWav(soundPkg.appendingPathComponent("tap.wav"))
    let soundManifest: [String: Any] = [
        "schemaVersion": 3,
        "id": "studio.chime-pack",
        "name": "Chime Pack",
        "modules": [
            "sounds": [
                "sounds": ["tap": ["file": "tap.wav", "volume": 0.6, "cooldown": 0.1]],
                "soundBindings": ["petClick": "tap", "bubbleClick": "tap"]
            ]
        ]
    ]
    try JSONSerialization.data(withJSONObject: soundManifest, options: [.prettyPrinted]).write(to: soundPkg.appendingPathComponent("manifest.json"))

    // 4. Import into PetSkinStore (including .zip and hot-replace!) and compose with built-in vector pet!
    let storeDir = root.appendingPathComponent("skins-store", isDirectory: true)
    let skinStore = try PetSkinStore(directory: storeDir)
    try skinStore.importPackage(at: bubblePkg)
    try skinStore.importPackage(at: fxZip) // Direct .zip import!
    try skinStore.importPackage(at: soundPkg)
    // Hot-update same ID with replacingExisting: true
    try skinStore.importPackage(at: fxZip, replacingExisting: true)

    // Mix & Match: Default built-in pet + Neon Bubbles + Starlight VFX + Chime Pack + UI overrides!
    try skinStore.setSlotSource(.bubbles, source: .package(id: "studio.neon-bubbles"))
    try skinStore.setSlotSource(.effects, source: .package(id: "studio.starlight-fx"))
    try skinStore.setSlotSource(.sounds, source: .package(id: "studio.chime-pack"))

    var overrides = AppearanceOverrides()
    overrides.statusColors = ["running": "#00FF88"] // Override just one status color!
    overrides.particleIntensity = 1.5
    overrides.masterVolume = 0.5
    try skinStore.setOverrides(overrides)

    let resolved = skinStore.resolvedAppearance(placement: "left")
    assert(resolved.pet.packageID == PetSkinStore.defaultID && resolved.pet.pose == nil, "default vector pet must stay active")
    assert(resolved.bubbles.shell == AppearanceAssetRef(packageID: "studio.neon-bubbles", path: "shell.png"))
    assert(resolved.bubbles.overflowShell == AppearanceAssetRef(packageID: "studio.neon-bubbles", path: "overflow.png"))
    assert(resolved.bubbles.statusColors["running"] == "#00FF88", "UI override must win over package color")
    assert(resolved.bubbles.statusColors["issue"] == "#FF4466", "unoverridden package color must remain")
    assert(resolved.bubbles.aging.maxScale == 1.75 && resolved.bubbles.aging.curve == .spring)
    assert(resolved.effects.hostIdleMotion == false)
    assert(resolved.effects.edgeBoundary?.color == "#7BD8FF")
    assert(resolved.effects.particles["petClick"]?.count == 21, "14 * 1.5 intensity must scale burst count")
    assert(abs((resolved.sounds.sounds["tap"]?.volume ?? 0) - 0.3) < 0.0001, "0.6 * 0.5 masterVolume must compose")
    assert(resolved.activePackageIDs == ["studio.neon-bubbles", "studio.starlight-fx", "studio.chime-pack"])

    // 5. Save as Preset, Export Self-Contained .charpreset.zip, and Import on a Fresh Blank Profile!
    let customAlertWav = root.appendingPathComponent("custom-alert.wav")
    try writeWav(customAlertWav)

    let presetStore = try AppearancePresetStore(directory: root.appendingPathComponent("presets-store", isDirectory: true))
    let savedPreset = try presetStore.savePreset(
        name: "Cyber Mix",
        slots: skinStore.slotSelection,
        overrides: skinStore.overrides,
        useAppearanceBehavior: true,
        layout: PresetLayoutSnapshot(petSize: 60, bubbleDistance: 28, customBubbleDistance: true, bubbleLimit: 5, agentBubbleStyles: ["pi": .pixel]),
        externalAttentionAudioPaths: [AttentionPresentationGroup.interaction.rawValue: customAlertWav.path]
    )
    assert(presetStore.activePresetID == savedPreset.id)

    let exportedPresetZip = root.appendingPathComponent("cyber-mix.charpreset.zip")
    try presetStore.exportPreset(id: savedPreset.id, skinStore: skinStore, to: exportedPresetZip, asZip: true)

    let validatedExport = try AppearancePresetStore.validatePresetPackage(at: exportedPresetZip)
    assert(validatedExport.preset.name == "Cyber Mix")
    assert(Set(validatedExport.bundledManifests.map(\.id)) == ["studio.neon-bubbles", "studio.starlight-fx", "studio.chime-pack"])

    // Fresh machine simulation (empty skins store + empty presets store, original customAlertWav deleted!)
    try fm.removeItem(at: customAlertWav)
    let targetSkinStore = try PetSkinStore(directory: root.appendingPathComponent("fresh-skins", isDirectory: true))
    let targetPresetStore = try AppearancePresetStore(directory: root.appendingPathComponent("fresh-presets", isDirectory: true))
    let importedPreset = try targetPresetStore.importPreset(at: exportedPresetZip, into: targetSkinStore)
    try targetSkinStore.applyComposition(
        slots: importedPreset.slots,
        overrides: targetPresetStore.hydratedOverrides(for: importedPreset),
        behaviorEnabled: importedPreset.useAppearanceBehavior
    )

    let freshResolved = targetSkinStore.resolvedAppearance(placement: "left")
    assert(freshResolved.bubbles == resolved.bubbles && freshResolved.effects == resolved.effects,
           "self-contained preset import on fresh machine must reproduce exact bubble & effect composition")
    assert(freshResolved.sounds.customPools[AttentionPresentationGroup.interaction.rawValue]?.count == 1,
           "bundled custom alert audio must hydrate into unified customPools cleanly")
    let restoredAudio = targetPresetStore.resolvedAttentionAudioPaths(for: importedPreset)
    assert(restoredAudio[AttentionPresentationGroup.interaction.rawValue] != nil, "legacy resolvedAttentionAudioPaths remains compatible")
    assert(targetSkinStore.asset(freshResolved.bubbles.shell!) != nil, "bundled bubble shell PNG must decode on fresh store")

    // 6. Sprite Sheet clip + 24-bit RGB PNG normalization + README/LICENSE whitelist + Zero-code Sound Module export + DevWatcher!
    let spritePkg = root.appendingPathComponent("sprite-hero.charpet", isDirectory: true)
    try fm.createDirectory(at: spritePkg, withIntermediateDirectories: true)
    try Data("# Sprite Hero\nLicensed under MIT.\n".utf8).write(to: spritePkg.appendingPathComponent("README.md"))
    try Data("MIT License".utf8).write(to: spritePkg.appendingPathComponent("LICENSE"))
    // Write a 24-bit RGB (no alpha channel, color type 2!) 128x32 4-column sprite strip!
    let stripRep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 32,
        bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 128 * 3, bitsPerPixel: 24
    )!
    if let ptr = stripRep.bitmapData {
        for y in 0..<32 {
            for x in 0..<128 {
                let cell = x / 32
                let idx = (y * 128 + x) * 3
                ptr[idx + 0] = UInt8(40 + cell * 50)
                ptr[idx + 1] = UInt8(100)
                ptr[idx + 2] = UInt8(220 - cell * 40)
            }
        }
    }
    try stripRep.representation(using: .png, properties: [:])!.write(to: spritePkg.appendingPathComponent("strip.png"))
    let sheetClip: [String: Any] = ["sheet": "strip.png", "columns": 4, "rows": 1, "frameCount": 4, "fps": 8]
    let spriteManifestObj: [String: Any] = [
        "schemaVersion": 3,
        "id": "studio.sprite-hero",
        "name": "Sprite Hero",
        "author": "Pixel Studio",
        "version": "1.2.0",
        "description": "4-frame RGB sprite strip pet",
        "license": "MIT",
        "modules": [
            "pet": [
                "canvasSize": ["width": 32, "height": 32],
                "anchor": ["x": 0.5, "y": 0.5],
                "clips": Dictionary(uniqueKeysWithValues: PetSkinClip.allCases.map { ($0.rawValue, sheetClip) })
            ]
        ]
    ]
    try JSONSerialization.data(withJSONObject: spriteManifestObj, options: [.prettyPrinted])
        .write(to: spritePkg.appendingPathComponent("manifest.json"))

    var watchedEvents: [Result<PetSkinManifest, Error>] = []
    let watcher = AppearanceDevWatcher { watchedEvents.append($0) }
    watcher.startWatching(directory: spritePkg, interval: 0.2)
    assert(watchedEvents.count == 1)
    if case let .active(_, pkgID, count, _) = watcher.state {
        assert(pkgID == "studio.sprite-hero" && count == 1)
    } else {
        assertionFailure("DevWatcher failed on valid sprite sheet package: \(watcher.state)")
    }
    watcher.stop()

    let spriteManifest = try targetSkinStore.importPackage(at: spritePkg)
    assert(spriteManifest.author == "Pixel Studio" && spriteManifest.license == "MIT")
    try targetSkinStore.select(id: "studio.sprite-hero")
    let cell0 = targetSkinStore.image(clip: "idle", elapsed: 0.0, placement: "desktop", maxPixels: 64)?.tiffRepresentation
    let cell2 = targetSkinStore.image(clip: "idle", elapsed: 0.26, placement: "desktop", maxPixels: 64)?.tiffRepresentation
    assert(cell0 != nil && cell2 != nil && cell0 != cell2, "sprite sheet cells must crop distinct frames")

    // Test zero-code sound module exporter (.charpet.zip) from staged custom voice pool!
    let v1 = root.appendingPathComponent("v1.wav"); let v2 = root.appendingPathComponent("v2.wav")
    try writeWav(v1); try writeWav(v2)
    try targetSkinStore.stageCustomSoundFiles(for: "petClick", urls: [v1, v2], appending: false)
    let exportedSoundZip = root.appendingPathComponent("my-voices.charpet.zip")
    let exportedSoundManifest = try AppearanceModuleExporter.exportModulePackage(
        id: "custom.my-voices",
        name: "My Voice Pool",
        author: "User",
        kind: .sounds,
        skinStore: targetSkinStore,
        destinationURL: exportedSoundZip,
        asZip: true
    )
    assert(exportedSoundManifest.providedSlots == [.sounds])
    assert(exportedSoundManifest.modules.sounds?.sounds?["snd_petClick"]?.paths.count == 2)

    // Deleting a secondary slot package sanitizes that slot back to .followPet without breaking others
    try targetSkinStore.delete(id: "studio.neon-bubbles")
    let afterDeleteResolved = targetSkinStore.resolvedAppearance(placement: "left")
    assert(afterDeleteResolved.bubbles.shell == nil)
    assert(afterDeleteResolved.effects.edgeBoundary?.color == "#7BD8FF", "other mixed slots must survive deletion")

    // Built-in bundled appearance packages load automatically, prune redundant user-dir copies, refuse deletion, and restore after override
    let builtInUserDir = root.appendingPathComponent("builtin-user-skins", isDirectory: true)
    try fm.createDirectory(at: builtInUserDir, withIntermediateDirectories: true)
    try fm.copyItem(at: soundPkg, to: builtInUserDir.appendingPathComponent("studio.chime-pack.charpet"))
    let builtInStore = try PetSkinStore(directory: builtInUserDir, bundledPackageURLs: [soundPkg])
    assert(builtInStore.isBuiltIn(id: "studio.chime-pack") && !builtInStore.hasUserOverride(id: "studio.chime-pack"),
           "identical user-dir copy of built-in package should be auto-pruned in favor of bundled built-in")
    assert(!fm.fileExists(atPath: builtInUserDir.appendingPathComponent("studio.chime-pack.charpet").path))
    do {
        try builtInStore.delete(id: "studio.chime-pack")
        assertionFailure("pure built-in package must refuse deletion")
    } catch PetSkinError.cannotDeleteDefault {}

    let overridePkg = root.appendingPathComponent("chime-override.charpet", isDirectory: true)
    try fm.copyItem(at: soundPkg, to: overridePkg)
    var overrideManifestObj = soundManifest
    overrideManifestObj["version"] = "2.0.0"
    overrideManifestObj["name"] = "Chime Pack Custom"
    try JSONSerialization.data(withJSONObject: overrideManifestObj, options: [.prettyPrinted])
        .write(to: overridePkg.appendingPathComponent("manifest.json"))
    _ = try builtInStore.importPackage(at: overridePkg, replacingExisting: true)
    assert(builtInStore.hasUserOverride(id: "studio.chime-pack"))
    assert(builtInStore.skins.first(where: { $0.id == "studio.chime-pack" })?.name == "Chime Pack Custom")
    try builtInStore.delete(id: "studio.chime-pack")
    assert(!builtInStore.hasUserOverride(id: "studio.chime-pack"))
    assert(builtInStore.skins.first(where: { $0.id == "studio.chime-pack" })?.name == "Chime Pack",
           "deleting user override must restore bundled built-in appearance")

    // Reject empty v3 modules object
    let invalidEmpty = root.appendingPathComponent("empty.charpet", isDirectory: true)
    try fm.createDirectory(at: invalidEmpty, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: ["schemaVersion": 3, "id": "bad.empty", "name": "Empty", "modules": [:] as [String: Any]]).write(to: invalidEmpty.appendingPathComponent("manifest.json"))
    do {
        _ = try PetSkinStore.validatePackage(at: invalidEmpty)
        assertionFailure("empty v3 package should be rejected")
    } catch {}

    // Verify fast-path validation stamp persists and detects corrupt PNG IHDR checksums
    let stampedStoreDir = root.appendingPathComponent("stamped-store", isDirectory: true)
    let stampedStore = try PetSkinStore(directory: stampedStoreDir)
    _ = try stampedStore.importPackage(at: bubblePkg)
    assert(fm.fileExists(atPath: stampedStoreDir.appendingPathComponent(".validated-stamps.json").path),
           "import must record fast-validation stamp")
    let reloadedStamped = try PetSkinStore(directory: stampedStoreDir)
    assert(reloadedStamped.skins.contains { $0.id == "studio.neon-bubbles" },
           "reloading store with valid stamp must succeed")
    let corruptShell = stampedStoreDir.appendingPathComponent("studio.neon-bubbles.charpet/shell.png")
    var corruptBytes = try Data(contentsOf: corruptShell)
    corruptBytes[30] ^= 0xFF
    try corruptBytes.write(to: corruptShell)
    let reloadedCorrupt = try PetSkinStore(directory: stampedStoreDir)
    assert(!reloadedCorrupt.skins.contains { $0.id == "studio.neon-bubbles" },
           "corrupted PNG IHDR CRC32 must be rejected on reload")

    print("Appearance v3: standalone modules, .zip import, hot-replace, 6-slot composer, overrides and self-contained presets passed")
}
