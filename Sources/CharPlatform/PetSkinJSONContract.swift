import Foundation

/// Report spelling errors instead of silently dropping an author's requested capability.
enum PetSkinJSONContract {
    static func validate(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PetSkinError.invalid("manifest must be a JSON object")
        }
        switch root["schemaVersion"] as? Int {
        case 3:
            try validateV3Object(root)
        case 2:
            try validateV2Object(root)
        default:
            throw PetSkinError.invalid("unsupported schema version; appearance packages require schemaVersion 3 (or 2 for automatic migration)")
        }
    }

    static func validateV3(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["schemaVersion"] as? Int == 3 else {
            throw PetSkinError.invalid("unsupported schema version; expected schemaVersion 3")
        }
        try validateV3Object(root)
    }

    static func validateV2(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["schemaVersion"] as? Int == 2 else {
            throw PetSkinError.invalid("unsupported schema version; expected schemaVersion 2")
        }
        try validateV2Object(root)
    }

    private static func keys(_ value: Any?, _ allowed: Set<String>, _ path: String) throws -> [String: Any] {
        guard let value, !(value is NSNull) else { return [:] }
        guard let object = value as? [String: Any] else { throw PetSkinError.invalid("\(path) must be an object") }
        let unknown = Set(object.keys).subtracting(allowed)
        guard unknown.isEmpty else { throw PetSkinError.invalid("unknown \(path) fields: \(unknown.sorted().joined(separator: ", "))") }
        return object
    }

    private static func region(_ value: Any?) throws {
        _ = try keys(value, ["x", "y", "width", "height", "shape"], "region")
    }

    private static func trackingLayers(_ t: [String: Any]) throws {
        for eye in t["eyes"] as? [Any] ?? [] {
            let e = try keys(eye, ["image", "rect", "clipRegion", "travelX", "travelY"], "eye")
            try region(e["rect"])
            try region(e["clipRegion"])
        }
        let h = try keys(t["head"], ["rect", "poses"], "head")
        try region(h["rect"])
    }

    private static func tracking(_ value: Any?) throws {
        let t = try keys(value, ["eyes", "head", "states"], "tracking")
        try trackingLayers(t)
        for state in (t["states"] as? [String: Any] ?? [:]).values {
            try trackingLayers(keys(state, ["eyes", "head"], "tracking state"))
        }
    }

    private static func clips(_ value: Any?) throws {
        for clip in (value as? [String: Any] ?? [:]).values {
            let c = try keys(clip, ["frames", "sheet", "columns", "rows", "frameCount", "fps", "trackingFrames"], "clip")
            for frame in c["trackingFrames"] as? [Any] ?? [] {
                _ = try keys(frame, ["transform", "opacity", "state"], "tracking frame")
            }
        }
    }

    private static func variants(_ value: Any?) throws {
        for variant in (value as? [String: Any] ?? [:]).values {
            let v = try keys(variant, ["clips", "anchor", "rotation", "mirrorX", "tracking"], "variant")
            _ = try keys(v["anchor"], ["x", "y"], "anchor")
            try clips(v["clips"])
            try tracking(v["tracking"])
        }
    }

    private static func validateV2Object(_ root: [String: Any]) throws {
        func bubblesV2(_ value: Any?) throws {
            _ = try keys(value, [
                "shell", "cliBadge", "statusColors", "fontName", "fontSize",
                "hoverColor", "hoverGlow", "hoverAmplitude", "hoverDuration",
                "shatterDuration", "shatterTravel", "shatterDivisions", "orbitDuration", "orbitCurve"
            ], "bubbles")
        }
        _ = try keys(root, ["schemaVersion", "id", "name", "canvasSize", "anchor", "clips", "appIcon", "features"], "manifest")
        _ = try keys(root["canvasSize"], ["width", "height"], "canvasSize")
        _ = try keys(root["anchor"], ["x", "y"], "anchor")
        try clips(root["clips"])
        let f = try keys(root["features"], [
            "variants", "themes", "defaultTheme", "tracking", "bubbles", "edgeBoundary",
            "sounds", "soundBindings", "bindings", "behavior", "hitRegions", "script", "loopingClips"
        ], "features")
        _ = try keys(f["edgeBoundary"], ["width", "thickness", "opacity", "glowOpacity", "glowRadius"], "edgeBoundary")
        try variants(f["variants"])
        try tracking(f["tracking"])
        try bubblesV2(f["bubbles"])
        for theme in (f["themes"] as? [String: Any] ?? [:]).values {
            let t = try keys(theme, ["name", "clips", "variants", "tracking", "bubbles", "appIcon"], "theme")
            try clips(t["clips"])
            try variants(t["variants"])
            try tracking(t["tracking"])
            try bubblesV2(t["bubbles"])
        }
        for sound in (f["sounds"] as? [String: Any] ?? [:]).values {
            _ = try keys(sound, ["file", "files", "volume", "cooldown"], "sound")
        }
        for actions in (f["bindings"] as? [String: Any] ?? [:]).values {
            for action in actions as? [Any] ?? [] {
                _ = try keys(action, ["type", "value", "steps"], "action")
            }
        }
        _ = try keys(f["behavior"], [
            "click", "bubbleClick", "returnPolicy", "followFocus", "edgeSnapDistance", "edgeInset",
            "collision", "bubbleDistance", "bubbleCapacity", "bubbleArcDegrees", "bubbleStartDegrees", "bubbleClockwise"
        ], "behavior")
        for r in f["hitRegions"] as? [Any] ?? [] { try region(r) }
    }

    private static func validateV3Object(_ root: [String: Any]) throws {
        func bubblesV3(_ value: Any?) throws {
            let b = try keys(value, ["shell", "overflowShell", "cliBadge", "statusColors", "fontName", "fontSize", "aging"], "bubbles")
            _ = try keys(b["aging"], ["enabled", "maxScale", "duration", "curve"], "bubbles.aging")
        }
        func effectsV3(_ value: Any?) throws {
            let e = try keys(value, [
                "hoverColor", "hoverGlow", "hoverAmplitude", "hoverDuration",
                "shatterDuration", "shatterTravel", "shatterDivisions",
                "orbitDuration", "orbitCurve", "edgeBoundary", "hostIdleMotion", "particles"
            ], "effects")
            _ = try keys(e["edgeBoundary"], ["color", "width", "thickness", "opacity", "glowOpacity", "glowRadius"], "effects.edgeBoundary")
            for emitter in (e["particles"] as? [String: Any] ?? [:]).values {
                _ = try keys(emitter, [
                    "image", "shape", "mode", "count", "birthRate", "lifetime", "lifetimeRange",
                    "speed", "speedRange", "angle", "spread", "accelerationX", "accelerationY",
                    "scale", "scaleRange", "scaleSpeed", "alphaSpeed", "spin", "color"
                ], "particle emitter")
            }
        }
        func soundsV3(_ value: Any?) throws {
            let s = try keys(value, ["sounds", "soundBindings"], "sounds")
            for sound in (s["sounds"] as? [String: Any] ?? [:]).values {
                _ = try keys(sound, ["file", "files", "volume", "cooldown"], "sound")
            }
        }
        func behaviorV3(_ value: Any?) throws {
            let b = try keys(value, ["behavior", "bindings", "script"], "behavior")
            _ = try keys(b["behavior"], [
                "click", "bubbleClick", "returnPolicy", "followFocus", "edgeSnapDistance", "edgeInset",
                "collision", "bubbleDistance", "bubbleCapacity", "bubbleArcDegrees", "bubbleStartDegrees", "bubbleClockwise"
            ], "behavior.preferences")
            for actions in (b["bindings"] as? [String: Any] ?? [:]).values {
                for action in actions as? [Any] ?? [] {
                    _ = try keys(action, ["type", "value", "steps"], "action")
                }
            }
        }
        func iconV3(_ value: Any?) throws {
            _ = try keys(value, ["appIcon"], "icon")
        }

        _ = try keys(root, [
            "schemaVersion", "id", "name", "author", "version", "description", "license", "preview",
            "modules", "themes", "defaultTheme"
        ], "manifest")
        guard root["modules"] != nil, !(root["modules"] is NSNull) else {
            throw PetSkinError.invalid("v3 manifest requires a modules object")
        }
        let m = try keys(root["modules"], ["pet", "bubbles", "effects", "sounds", "behavior", "icon"], "modules")
        if let petVal = m["pet"], !(petVal is NSNull) {
            let pet = try keys(petVal, ["canvasSize", "anchor", "clips", "loopingClips", "variants", "tracking", "hitRegions"], "modules.pet")
            _ = try keys(pet["canvasSize"], ["width", "height"], "modules.pet.canvasSize")
            _ = try keys(pet["anchor"], ["x", "y"], "modules.pet.anchor")
            try clips(pet["clips"])
            try variants(pet["variants"])
            try tracking(pet["tracking"])
            for r in pet["hitRegions"] as? [Any] ?? [] { try region(r) }
        }
        try bubblesV3(m["bubbles"])
        try effectsV3(m["effects"])
        try soundsV3(m["sounds"])
        try behaviorV3(m["behavior"])
        try iconV3(m["icon"])

        for theme in (root["themes"] as? [String: Any] ?? [:]).values {
            let t = try keys(theme, ["name", "pet", "bubbles", "effects", "sounds", "icon"], "theme")
            if let petVal = t["pet"], !(petVal is NSNull) {
                let pet = try keys(petVal, ["clips", "variants", "tracking", "hitRegions"], "theme.pet")
                try clips(pet["clips"])
                try variants(pet["variants"])
                try tracking(pet["tracking"])
                for r in pet["hitRegions"] as? [Any] ?? [] { try region(r) }
            }
            try bubblesV3(t["bubbles"])
            try effectsV3(t["effects"])
            try soundsV3(t["sounds"])
            try iconV3(t["icon"])
        }
    }
}
