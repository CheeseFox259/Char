import Foundation
import CharCore
import CharPlatform

let arguments = CommandLine.arguments
guard arguments.count == 3, ["integration", "skin", "preset"].contains(arguments[1]) else {
    FileHandle.standardError.write(Data("Usage: swift run char-package-check <integration|skin|preset> <package-directory-or-zip>\n".utf8))
    exit(2)
}
let source = URL(fileURLWithPath: arguments[2])
do {
    switch arguments[1] {
    case "skin":
        let manifest = try PetSkinStore.validatePackage(at: source)
        let slots = AppearanceSlotKind.allCases.filter { manifest.providedSlots.contains($0) }.map(\.rawValue).joined(separator: ",")
        print("VALID skin: \(manifest.id), schemaVersion \(manifest.schemaVersion), slots=[\(slots)], \(manifest.clips.count) clips")
    case "preset":
        let (preset, bundled) = try AppearancePresetStore.validatePresetPackage(at: source)
        print("VALID preset: \(preset.id) (\(preset.name)), \(bundled.count) bundled packages")
    default:
        let plugin = try IntegrationPluginStore.validatePackage(at: source)
        print("VALID integration: \(plugin.id)")
        print("Temporary catalog only; installed catalog conflicts are checked on import.")
    }
} catch {
    FileHandle.standardError.write(Data("INVALID: \(error)\n".utf8))
    exit(1)
}
