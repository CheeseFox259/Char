import Foundation

/// Deterministically upgrades legacy `schemaVersion: 2` manifests into unified `schemaVersion: 3` modular manifests.
public enum AppearancePackageMigrator {
    private static let v2BubbleVisualKeys: Set<String> = ["shell", "cliBadge", "statusColors", "fontName", "fontSize"]
    private static let v2BubbleEffectKeys: Set<String> = [
        "hoverColor", "hoverGlow", "hoverAmplitude", "hoverDuration",
        "shatterDuration", "shatterTravel", "shatterDivisions",
        "orbitDuration", "orbitCurve"
    ]

    public static func normalizeManifestData(_ data: Data) throws -> (data: Data, migratedFromV2: Bool) {
        try PetSkinJSONContract.validate(data)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = root["schemaVersion"] as? Int else {
            throw PetSkinError.invalid("manifest must be a JSON object")
        }
        if version == 3 {
            return (data, false)
        }
        guard version == 2 else {
            throw PetSkinError.invalid("unsupported schema version \(version)")
        }
        let v3Object = try migrateV2Object(root)
        let v3Data = try JSONSerialization.data(withJSONObject: v3Object, options: [.prettyPrinted, .sortedKeys])
        guard v3Data.count <= 128 * 1024 else {
            throw PetSkinError.invalid("migrated manifest exceeds 128 KiB")
        }
        try PetSkinJSONContract.validateV3(v3Data)
        return (v3Data, true)
    }

    private static func splitV2Bubbles(_ raw: Any?) -> (bubbles: [String: Any]?, effects: [String: Any]?) {
        guard let dict = raw as? [String: Any], !dict.isEmpty else { return (nil, nil) }
        var bubbles: [String: Any] = [:]
        var effects: [String: Any] = [:]
        for (k, v) in dict where !(v is NSNull) {
            if v2BubbleVisualKeys.contains(k) { bubbles[k] = v }
            else if v2BubbleEffectKeys.contains(k) { effects[k] = v }
        }
        return (bubbles.isEmpty ? nil : bubbles, effects.isEmpty ? nil : effects)
    }

    private static func migrateV2Object(_ root: [String: Any]) throws -> [String: Any] {
        var v3: [String: Any] = ["schemaVersion": 3]
        if let id = root["id"] { v3["id"] = id }
        if let name = root["name"] { v3["name"] = name }

        let features = (root["features"] as? [String: Any]) ?? [:]
        var modules: [String: Any] = [:]

        // v2 packages always define a pet character at top level.
        var pet: [String: Any] = [:]
        if let canvasSize = root["canvasSize"], !(canvasSize is NSNull) { pet["canvasSize"] = canvasSize }
        if let anchor = root["anchor"], !(anchor is NSNull) { pet["anchor"] = anchor }
        if let clips = root["clips"], !(clips is NSNull) { pet["clips"] = clips }
        for key in ["loopingClips", "variants", "tracking", "hitRegions"] {
            if let val = features[key], !(val is NSNull) { pet[key] = val }
        }
        modules["pet"] = pet

        let (baseBubbles, bubbleEffects) = splitV2Bubbles(features["bubbles"])
        if let baseBubbles {
            modules["bubbles"] = baseBubbles
        }

        var effects = bubbleEffects ?? [:]
        if let edge = features["edgeBoundary"], !(edge is NSNull) {
            effects["edgeBoundary"] = edge
        }
        if !effects.isEmpty {
            modules["effects"] = effects
        }

        var soundsModule: [String: Any] = [:]
        if let sounds = features["sounds"], !(sounds is NSNull) { soundsModule["sounds"] = sounds }
        if let soundBindings = features["soundBindings"], !(soundBindings is NSNull) { soundsModule["soundBindings"] = soundBindings }
        if !soundsModule.isEmpty {
            modules["sounds"] = soundsModule
        }

        var behaviorModule: [String: Any] = [:]
        if let behavior = features["behavior"], !(behavior is NSNull) { behaviorModule["behavior"] = behavior }
        if let bindings = features["bindings"], !(bindings is NSNull) { behaviorModule["bindings"] = bindings }
        if let script = features["script"], !(script is NSNull) { behaviorModule["script"] = script }
        if !behaviorModule.isEmpty {
            modules["behavior"] = behaviorModule
        }

        if let appIcon = root["appIcon"], !(appIcon is NSNull) {
            modules["icon"] = ["appIcon": appIcon]
        }

        v3["modules"] = modules

        if let rawThemes = features["themes"] as? [String: Any] {
            var migratedThemes: [String: Any] = [:]
            for (themeID, rawTheme) in rawThemes {
                guard let themeDict = rawTheme as? [String: Any] else {
                    throw PetSkinError.invalid("theme must be an object")
                }
                var t: [String: Any] = [:]
                if let name = themeDict["name"] { t["name"] = name }
                var tPet: [String: Any] = [:]
                for key in ["clips", "variants", "tracking"] {
                    if let val = themeDict[key], !(val is NSNull) { tPet[key] = val }
                }
                if !tPet.isEmpty { t["pet"] = tPet }
                let (tBubbles, tEffects) = splitV2Bubbles(themeDict["bubbles"])
                if let tBubbles { t["bubbles"] = tBubbles }
                if let tEffects { t["effects"] = tEffects }
                if let tIcon = themeDict["appIcon"], !(tIcon is NSNull) {
                    t["icon"] = ["appIcon": tIcon]
                }
                migratedThemes[themeID] = t
            }
            v3["themes"] = migratedThemes
        }
        if let defaultTheme = features["defaultTheme"], !(defaultTheme is NSNull) {
            v3["defaultTheme"] = defaultTheme
        }
        return v3
    }
}
