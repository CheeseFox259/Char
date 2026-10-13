import Foundation
import CharCore
import CharPlatform

private struct NativeWarpFailure: Error { let message: String }

// Explicit opt-in: supply a disposable native pane UUID, never a user's working pane.
@MainActor func nativeWarpSessionCheck(uuid: String) async throws {
    let control = WarpControl()
    if ProcessInfo.processInfo.environment["CHAR_NATIVE_WARP_EXPECT_CLOSED"] == "1" {
        let pane = await control.find(uuid: uuid, bundleID: "dev.warp.WarpOss", until: Date().addingTimeInterval(3))
        guard pane == nil else { throw NativeWarpFailure(message: "closed pane still resolved") }
        let result = await MacOSPlatform().activate(workEnd: .claudeCode, target: SessionTarget(bundleIdentifier: "dev.warp.WarpOss", terminalSessionUUID: uuid))
        guard result == .fallback else { throw NativeWarpFailure(message: "closed target claimed exact access") }
        print("Native Warp: closed persistent UUID refused; application fallback only")
        return
    }
    guard let pane = await control.find(uuid: uuid, bundleID: "dev.warp.WarpOss", until: Date().addingTimeInterval(3)) else {
        throw NativeWarpFailure(message: "persistent UUID was not uniquely resolved")
    }
    let platform = MacOSPlatform()
    let result = await platform.activate(workEnd: .claudeCode, target: SessionTarget(bundleIdentifier: "dev.warp.WarpOss", terminalSessionUUID: uuid))
    guard result == .exact, await platform.focusedWarpSessionUUID() == uuid else {
        throw NativeWarpFailure(message: "existing pane did not receive verified foreground keyboard focus")
    }
    let missing = await control.find(uuid: String(repeating: "0", count: 32), bundleID: "dev.warp.WarpOss", until: Date().addingTimeInterval(3))
    guard missing == nil else { throw NativeWarpFailure(message: "nonexistent UUID resolved") }
    let start = ProcessPerformanceSample.read(ProcessInfo.processInfo.processIdentifier)!
    var latency: [Double] = []
    for _ in 0..<40 {
        let before = Date()
        guard await control.focusedUUID(bundleID: "dev.warp.WarpOss", processID: pane.processID, until: before.addingTimeInterval(1)) == uuid else {
            throw NativeWarpFailure(message: "focus changed or native query failed during measurement")
        }
        latency.append(Date().timeIntervalSince(before) * 1000)
        let remaining = max(0, 0.5 - Date().timeIntervalSince(before))
        try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
    }
    let end = ProcessPerformanceSample.read(ProcessInfo.processInfo.processIdentifier)!
    let duration = end.timestamp - start.timestamp
    let cpu = (end.cpuSeconds - start.cpuSeconds) / duration * 100
    let sorted = latency.sorted()
    let report: [String: Any] = ["verified": true, "samples": latency.count, "duration_seconds": duration,
        "average_ms": latency.reduce(0, +) / Double(latency.count), "p95_ms": sorted[37],
        "single_core_cpu_percent": cpu, "resident_bytes": end.residentBytes,
        "physical_footprint_bytes": end.physicalFootprintBytes ?? 0, "helper_processes": 0]
    print(String(data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
}

@MainActor private final class TestWarp: WarpControlling {
    var pane: WarpPaneReference?
    var focusedUUID: String?
    var focusSucceeds = true
    func find(uuid: String, bundleID: String, until: Date) async -> WarpPaneReference? { pane }
    func focus(_ pane: WarpPaneReference, until: Date) async -> Bool { focusSucceeds }
    func focusedUUID(bundleID: String, processID: Int32, until: Date) async -> String? { focusedUUID }
}

@MainActor func warpSessionChecks() async throws {
    let apps = MockApps(); apps.live = [77]
    let warp = TestWarp()
    let uuid = "c7598b11de4d4560877a5e3881619aaa"
    warp.pane = WarpPaneReference(instanceID: "instance-a", processID: 77, windowID: "window-a", tabID: "tab-a", paneID: "pane-b", uuid: uuid)
    warp.focusedUUID = uuid
    let platform = MacOSPlatform(apps: apps, tabbit: MockTabbit(), vscode: MockVSCode(), warp: warp)
    let target = SessionTarget(bundleIdentifier: "dev.warp.WarpOss", terminalSessionUUID: uuid)
    let result = await platform.activate(workEnd: .claudeCode, target: target)
    assert(result == .exact && apps.activations.last?.0 == "dev.warp.WarpOss" && apps.activations.last?.1 == 77)
    let focus = await platform.focusedWarpSessionUUID()
    assert(focus == uuid)
    warp.focusedUUID = nil
    let selectedOnly = await platform.activate(workEnd: .claudeCode, target: target)
    assert(selectedOnly == .fallback, "pane selection without keyboard focus must not claim exact")
    apps.current = ForegroundSnapshot(bundleIdentifier: "com.test.editor", processID: 20)
    let background = await platform.focusedWarpSessionUUID()
    assert(background == nil, "a background Warp pane must not count as user intervention")
    warp.pane = nil
    let missing = await platform.activate(workEnd: .claudeCode, target: target)
    assert(missing == .fallback && apps.activations.last?.0 == "dev.warp.WarpOss")
    try await boundedWarpTransportChecks()
    print("CharPlatform: Warp target identity, exact keyboard focus, background and missing-pane fallback passed")
}

@MainActor private func boundedWarpTransportChecks() async throws {
    let previous = ProcessInfo.processInfo.environment["WARP_LOCAL_CONTROL_DISCOVERY_DIR"]
    defer {
        if let previous { setenv("WARP_LOCAL_CONTROL_DISCOVERY_DIR", previous, 1) }
        else { unsetenv("WARP_LOCAL_CONTROL_DISCOVERY_DIR") }
    }
    for mode in ["broker-trickle", "http-trickle", "oversize"] {
        // Darwin's Unix socket path limit is shorter than the per-user temp path.
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("char-warp-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/warp-control.py").path, directory.path, mode]
        let output = Pipe(); process.standardOutput = output; process.standardError = FileHandle.standardError
        try process.run()
        defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
        guard output.fileHandleForReading.availableData == Data("ready\n".utf8) else { throw NativeWarpFailure(message: "transport fixture did not start") }
        setenv("WARP_LOCAL_CONTROL_DISCOVERY_DIR", directory.path, 1)
        let start = Date()
        let budget: TimeInterval = mode == "oversize" ? 3 : 0.15
        let result = await WarpControl().focusedUUID(bundleID: "dev.warp.WarpOss", processID: process.processIdentifier, until: start.addingTimeInterval(budget))
        guard result == nil, Date().timeIntervalSince(start) < (mode == "oversize" ? 1.5 : 0.75) else {
            throw NativeWarpFailure(message: "\(mode) exceeded bounded query or accepted invalid response")
        }
        if mode == "oversize" {
            let summary = directory.appendingPathComponent("summary.json")
            for _ in 0..<25 {
                if FileManager.default.fileExists(atPath: summary.path) { break }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            let record = try JSONSerialization.jsonObject(with: Data(contentsOf: summary)) as! [String: Int]
            guard record["chunksSent"]! < 40 else { throw NativeWarpFailure(message: "oversized chunked body was fully consumed") }
        }
    }
    print("Warp transport: trickling broker/HTTP respect total deadline; oversized chunked response cancels before full download")
}
