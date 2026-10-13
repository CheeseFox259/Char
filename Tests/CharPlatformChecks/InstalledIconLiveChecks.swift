import AppKit
import CharPlatform
import Foundation
import Security

// Run inside a signed disposable app: an offline bundle check misses the
// deleted executable that breaks open/save panels in the running installation.
func installedIconLiveChild() throws {
    let app = Bundle.main.bundleURL
    let root = app.deletingLastPathComponent()
    func checkIdentity(_ stage: String) throws {
        var code: SecCode?
        let status = SecCodeCopyGuestWithAttributes(nil,
            [kSecGuestAttributePid: ProcessInfo.processInfo.processIdentifier] as CFDictionary, [], &code)
        guard status == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess else {
            throw NSError(domain: "InstalledIconLiveCheck", code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "\(stage): running signed app identity unavailable (\(status))"])
        }
    }
    try checkIdentity("before icon sync")
    let png = try Data(contentsOf: root.appendingPathComponent("icon.png"))
    let archive = root.appendingPathComponent("backups")
    try InstalledAppearanceIcon.synchronize(app: app, png: png, archiveDirectory: archive)
    try checkIdentity("after custom icon")
    try InstalledAppearanceIcon.synchronize(app: app, png: nil, archiveDirectory: archive)
    try checkIdentity("after default icon")
    let retained = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".char-icon-") }
    guard retained.count == 1 else { throw NSError(domain: "InstalledIconLiveCheck", code: 3,
        userInfo: [NSLocalizedDescriptionKey: "Only the loaded bundle should be retained"] ) }
    print("Running app identity survives custom/default installed icon synchronization")
}

@MainActor func installedIconLiveChecks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("Char-live-icon-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let app = root.appendingPathComponent("Char.app")
    let executable = app.appendingPathComponent("Contents/MacOS/Char")
    try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
    try fm.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]), to: executable)
    let plist: [String: Any] = ["CFBundleIdentifier": "com.cheesefox.char", "CFBundleExecutable": "Char",
        "CFBundleName": "Char", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "fixture", "CFBundleVersion": "1"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: app.appendingPathComponent("Contents/Info.plist"))
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("icon.png"))
    let sign = Process(); sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["--force", "--sign", "-", app.path]
    try sign.run(); sign.waitUntilExit()
    guard sign.terminationStatus == 0 else { throw NSError(domain: "InstalledIconLiveCheck", code: 1) }
    let child = Process(); child.executableURL = executable
    child.environment = ProcessInfo.processInfo.environment.merging(["CHAR_ICON_LIVE_CHILD": "1"]) { _, value in value }
    try child.run(); child.waitUntilExit()
    guard child.terminationStatus == 0 else { throw NSError(domain: "InstalledIconLiveCheck", code: 2,
        userInfo: [NSLocalizedDescriptionKey: "Running app identity regression failed"] ) }
    try InstalledAppearanceIcon.synchronize(app: app, png: nil, archiveDirectory: root.appendingPathComponent("backups"))
    guard try !fm.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasPrefix(".char-icon-") }) else {
        throw NSError(domain: "InstalledIconLiveCheck", code: 4,
            userInfo: [NSLocalizedDescriptionKey: "Exited running bundle was not cleaned up"] )
    }
}
