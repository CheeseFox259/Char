import AppKit
import SwiftUI
import CharCore
import CharPlatform

extension CompanionRuntime {
    func runAppearanceV2Check() async throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw PetSkinError.invalid(message) } }
        guard demo, let skinStore, let path = ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_PACKAGE"] else { throw PetSkinError.invalid("isolated fixture required") }
        let root = store.fileURL.deletingLastPathComponent()
        defer { appearanceScript?.stop(); try? FileManager.default.removeItem(at: root) }
        let manifest = try skinStore.importPackage(at: URL(fileURLWithPath: path))
        selectSkin(manifest.id)
        let pet = GraphicButton(kind: .pet,runtime: self); pet.frame = NSRect(x: 0,y: 0,width: 76,height: 76)
        pet.gaze = NSPoint(x: -1,y: 0); pet.refreshPetArtwork(); let left = pet.artworkPixelData
        pet.gaze = NSPoint(x: 1,y: 0); pet.refreshPetArtwork()
        try require(left != pet.artworkPixelData,"native eye/head tracking did not change raster")
        let day = pet.artworkPixelData
        let dayIcon = appearanceMenuBarIcon?.tiffRepresentation
        setAppearanceTheme("night"); pet.refreshPetArtwork()
        try require(day != pet.artworkPixelData,"theme change retained old raster")
        try require(dayIcon != nil && dayIcon != appearanceMenuBarIcon?.tiffRepresentation,"theme change retained old menu bar icon")
        setAppearanceTheme("day")
        try require(dayIcon == appearanceMenuBarIcon?.tiffRepresentation,"theme change did not restore menu bar icon")
        for placement in PetPlacement.allCases {
            pet.placement = placement; pet.feedbackElapsed = nil; pet.clip = "idle"; pet.refreshPetArtwork()
            try require(pet.artworkPixelData != nil,"missing independent edge raster")
        }
        pet.placement = .desktop
        try require(!pet.containsInteractivePoint(.zero) && pet.containsInteractivePoint(NSPoint(x: 38,y: 38)),"authored hit region not applied")
        appearanceEvent("hoverEnter",workEnd: "pi")
        try require(panel.surface.pet.feedbackClip == "celebrate","manifest binding not dispatched")
        try require(bubbleCapacity == 4 && effectiveBubbleDistance == 24,"appearance layout preferences not applied")
        setBubbleDistance(40)
        setBubbleLimit(2)
        try require(effectiveBubbleDistance == 40 && bubbleCapacity == 2 && useAppearanceBehavior,"manual layout did not override appearance preferences independently")
        try require(panel.surface.canCycle && panel.surface.buttons.filter { !$0.isHidden && !$0.miniature }.count == 1,"bubble limit did not immediately fold the native layout")
        let savedLayout = try JSONDecoder().decode(CompanionPreferences.self, from: Data(contentsOf: root.appendingPathComponent("companion.json")))
        try require(savedLayout.effectiveBubbleDistance(appearanceDistance: 24) == 40 && savedLayout.bubbleLimit == 2,"manual layout was not persisted")
        setAppearanceBehavior(false)
        try require(effectiveBubbleDistance == 40 && bubbleCapacity == 2,"behavior toggle lost manual layout")
        setAppearanceBehavior(true)
        resetBubbleDistance()
        setBubbleLimit(nil)
        try require(effectiveBubbleDistance == 24 && bubbleCapacity == 4,"layout reset did not restore appearance preferences")
        try require(panel.surface.canCycle && panel.surface.buttons.filter { !$0.isHidden && !$0.miniature }.count == 3,"reset did not restore the native layout capacity")
        if let output = ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_OUTPUT"] {
            let directory = URL(fileURLWithPath: output); try FileManager.default.createDirectory(at: directory,withIntermediateDirectories: true)
            for placement in PetPlacement.allCases {
                pet.placement = placement; pet.feedbackElapsed = nil; pet.refreshPetArtwork()
                guard let image = pet.artworkCGImage else { throw PetSkinError.invalid("missing raster") }
                try NSBitmapImageRep(cgImage: image).representation(using: .png,properties: [:])!.write(to: directory.appendingPathComponent("\(placement.rawValue).png"))
            }
            for (index,button) in panel.surface.buttons.enumerated() where index < 3 {
                button.refreshArtwork()
                if let image = button.artworkCGImage { try NSBitmapImageRep(cgImage: image).representation(using: .png,properties: [:])!.write(to: directory.appendingPathComponent("bubble-\(index).png")) }
            }
        }
        try require(appearanceClick() && settingsWindow?.isVisible == true,"custom click did not open settings")
        try await Task.sleep(nanoseconds: 250_000_000)
        if let output = ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_OUTPUT"],let content = settingsWindow?.contentView,
           let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds,to: bitmap)
            try bitmap.representation(using: .png,properties: [:])?.write(to: URL(fileURLWithPath: output).appendingPathComponent("settings.png"))
        }
        performanceMonitor.setEnabled(true)
        try await Task.sleep(nanoseconds: 1_300_000_000)
        try require(performanceMonitor.rows.first?.statistics.physicalFootprintBytes != nil && performanceMonitor.rows.first?.statistics.averagePhysicalFootprintBytes != nil && performanceMonitor.rows.first?.statistics.averageCPUPercent != nil,"performance dashboard did not sample real host")
        let shapeRow = performanceMonitor.rows.first { $0.target.id == "skin/"+manifest.id }
        try require(shapeRow?.target.imageCacheBytes == skinStore.cachedImageBytes(for:manifest.id)+panel.surface.pet.petArtworkCacheBytes,"shape cached pixels not attributed to the shape")
        if let output = ProcessInfo.processInfo.environment["CHAR_APPEARANCE_CHECK_OUTPUT"] {
            let view = NSHostingView(rootView: ScrollView { PerformanceSettingsView(runtime: self,monitor: performanceMonitor).padding(16) }.frame(width: 530,height: 650).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 530,height: 650),styleMask: [.titled],backing: .buffered,defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view; window.orderFrontRegardless()
            try await Task.sleep(nanoseconds: 250_000_000)
            view.layoutSubtreeIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds,to: bitmap)
                try bitmap.representation(using: .png,properties: [:])?.write(to: URL(fileURLWithPath: output).appendingPathComponent("performance.png"))
            }
            window.close(); window.contentView = nil
        }
        performanceMonitor.setEnabled(false)
        let frozen = performanceMonitor.rows.first?.statistics.sampleCount
        try await Task.sleep(nanoseconds: 1_200_000_000)
        try require(performanceMonitor.rows.first?.statistics.sampleCount == frozen,"disabled performance monitor kept sampling")
        performanceMonitor.reset()
        try require(performanceMonitor.rows.isEmpty,"performance dashboard reset failed")
        let viewReleased = { [weak view = settingsWindow?.contentView] in view == nil }
        settingsWindow?.close()
        try await Task.sleep(nanoseconds:250_000_000)
        try require(settingsWindow == nil && viewReleased(),"closed settings retained its hosting view")
        let executable = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("char-appearance-script")
        let script = try AppearanceScriptHost(executable: executable,source: "let count=0; function onEvent(e){count++; return [{type:'playClip',value:String(count)}]} ")
        let one = try await script.event(["name":"click"]), two = try await script.event(["name":"click"])
        try require(one.first?.value == "1" && two.first?.value == "2","script state not persistent"); script.stop()
        let unsafe = try AppearanceScriptHost(executable: executable,source: "function onEvent(e){return [{type:'playClip',value:[typeof require,typeof fetch,typeof process,typeof ObjC].join(',')}]} ")
        let restricted = try await unsafe.event(["name":"click"]); unsafe.stop()
        try require(restricted.first?.value == "undefined,undefined,undefined,undefined","OS bridge exposed")
        let hang = try AppearanceScriptHost(executable: executable,source: "function onEvent(e){while(true){}}")
        let start = ProcessInfo.processInfo.systemUptime
        let unexpected = try? await hang.event(["name":"click"])
        try require(unexpected == nil && ProcessInfo.processInfo.systemUptime-start < 1.5,"script deadline did not terminate helper")

        // Exercise v3 modular mix-and-match, particle emitters, hostIdleMotion override, and self-contained preset .zip round-trip.
        if !panel.surface.reducesMotionForDiagnostics {
            panel.surface.emitParticleBurst("petClick")
            try require(panel.surface.activeParticleBurstCount > 0, "v3 particle burst did not spawn emitter layer")
        }
        updateAppearanceOverrides {
            $0.hostIdleMotion = false
            $0.statusColors = ["running": "#12E2A3"]
        }
        try require(resolvedEffects.hostIdleMotion == false && panel.surface.sceneLayer?.animation(forKey: "scene-idle") == nil,
                    "hostIdleMotion=false did not disable default scene breathing")
        try require(resolvedBubbles.statusColors["running"] == "#12E2A3", "statusColor UI override did not apply")

        let standaloneBubbles = root.appendingPathComponent("mix-bubbles.charpet")
        try FileManager.default.createDirectory(at: standaloneBubbles, withIntermediateDirectories: true)
        try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("alternate.png")).write(to: standaloneBubbles.appendingPathComponent("alt-shell.png"))
        let standaloneManifest: [String: Any] = [
            "schemaVersion": 3,
            "id": "fixture.mix-bubbles",
            "name": "Mix Bubbles",
            "modules": ["bubbles": ["shell": "alt-shell.png", "overflowShell": "alt-shell.png"]]
        ]
        try JSONSerialization.data(withJSONObject: standaloneManifest).write(to: standaloneBubbles.appendingPathComponent("manifest.json"))
        _ = try skinStore.importPackage(at: standaloneBubbles)
        setSlotSource(.bubbles, source: .package(id: "fixture.mix-bubbles"))
        try require(resolvedAppearance.pet.packageID == manifest.id && resolvedBubbles.packageID == "fixture.mix-bubbles",
                    "slot mix-and-match failed to decouple bubbles from pet")

        guard let savedPreset = saveCurrentAsPreset(name: "Smoke Mix") else {
            throw PetSkinError.invalid("failed to save preset")
        }
        try require(!isActivePresetModified, "newly saved preset reported modified")
        updateAppearanceOverrides { $0.shatterDivisions = 2 }
        try require(isActivePresetModified, "override mutation did not mark active preset modified")
        applyPreset(savedPreset.id)
        try require(!isActivePresetModified && resolvedEffects.shatterDivisions == 4, "applying preset did not revert overrides")

        let exportedZip = root.appendingPathComponent("smoke-mix.charpreset.zip")
        try presetStore?.exportPreset(id: savedPreset.id, skinStore: skinStore, to: exportedZip, asZip: true)
        deletePreset(savedPreset.id)
        deleteSkin("fixture.mix-bubbles")
        importAppearanceOrPreset(at: exportedZip, interactive: false)
        try require(resolvedBubbles.packageID == "fixture.mix-bubbles" && resolvedEffects.hostIdleMotion == false,
                    "importing self-contained .charpreset.zip did not restore mixed modules and overrides")

        print("Char appearance v2/v3 check passed: native gaze/theme/five-edge rendering, modular slot mix, particles, overrides, self-contained preset .zip and restricted scripts")
    }
}
