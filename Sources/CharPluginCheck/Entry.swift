import Foundation
import CharCore
import CharPluginHost

@main struct PluginTool {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        let validArgs = (args.count == 3 && (args[1] == "inspect" || args[1] == "feedback-check"))
            || (args.count == 4 && (args[1] == "replay" || args[1] == "feedback-check"))
        guard validArgs else {
            fputs("""
            Usage:
              swift run char-plugin-check inspect <package-dir-or-zip>
              swift run char-plugin-check replay <package-dir-or-zip> <events.jsonl>
              swift run char-plugin-check feedback-check <package-dir-or-zip> [feedback-frames.jsonl]
            \n
            """, stderr)
            exit(2)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-plugin-tool-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let catalog = try IntegrationPluginStore(directory: root.appendingPathComponent("catalog"))
            for item in catalog.entries { try catalog.setEnabled(false, for: item.id) }
            let entry = try catalog.importPackage(at: URL(fileURLWithPath: args[2]), replacingExisting: true)
            guard var descriptor = entry.plugin.adapter, entry.plugin.schemaVersion == 3 else {
                throw AdapterFailure.unavailable("Package has no process adapter; use char-package-check for configuration-only packages")
            }
            var plugin = entry.plugin
            var environment = [
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "CHAR_PLUGIN_ID": entry.id,
                "CHAR_WORK_END": plugin.workEnd?.rawValue ?? "",
                "CHAR_PLUGIN_VERSION": plugin.version ?? "1",
                "CHAR_PLUGIN_DIRECTORY": entry.packageURL!.path,
                "CHAR_SUPPORT_DIRECTORY": root.path,
                "CHAR_HOOK_EVENTS": root.appendingPathComponent("events.jsonl").path,
                "CHAR_HOOK_BINARY": "/Applications/Char.app/Contents/MacOS/char-hook",
            ]

            if args[1] == "replay" {
                guard descriptor.capabilities.contains(.monitor) else { throw AdapterFailure.unavailable("Replay requires monitor capability") }
                let data = try Data(contentsOf: URL(fileURLWithPath: args[3]))
                let records = try String(decoding: data, as: UTF8.self).split(separator: "\n").map { line -> [String: Any] in
                    let record = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] ?? [:]
                    let event = record["event"] as? [String: Any] ?? record
                    guard event["workEnd"] as? String == plugin.workEnd?.rawValue else { throw AdapterFailure.unavailable("Replay workEnd differs from manifest") }
                    return ["version": 1, "event": event]
                }
                let encoded = try JSONSerialization.data(withJSONObject: records)
                let script = """
                import {createInterface} from 'node:readline';
                const records=\(String(decoding: encoded, as: UTF8.self));
                createInterface({input:process.stdin}).on('line',l=>{const r=JSON.parse(l);if(r.method==='start')for(const e of records)console.log(JSON.stringify(e));console.log(JSON.stringify({version:1,id:r.id,result:r.method==='hello'?{protocolVersion:1}:r.method==='inspect'?{status:'ready'}:{}}));});
                """
                descriptor = AdapterDescriptor(runtime: .node, entrypoint: "replay.mjs", capabilities: [.monitor])
                plugin.adapter = descriptor
                try Data(script.utf8).write(to: entry.packageURL!.appendingPathComponent(descriptor.entrypoint))
                let process = try AdapterProcess(plugin: plugin, descriptor: descriptor, packageURL: entry.packageURL!, environment: environment)
                defer { process.stop() }
                _ = try await process.request("hello"); _ = try await process.request("start")
                let events = process.drainEvents()
                guard events.count == records.count else { throw AdapterFailure.unavailable("One or more replay events violated the wire contract") }
                let start = events.map(\.timestamp).min() ?? Date()
                let router = AttentionRouter(startedAt: start, settings: CharSettings(filterSeconds: 0, soundEnabled: false))
                router.ingest(events); router.advance(to: events.map(\.timestamp).max() ?? start)
                print("REPLAY: \(events.count) valid events, \(router.snapshot.bubbles.count) bubbles, \(router.snapshot.bubbles.reduce(0) { $0 + $1.count }) attention items (fixture only)")
            } else if args[1] == "feedback-check" {
                guard descriptor.capabilities.contains(.feedback), let workEnd = plugin.workEnd else {
                    throw AdapterFailure.unavailable("feedback-check requires an adapter declaring monitor + feedback + workEnd")
                }
                environment["CHAR_PLUGIN_CONFIG"] = String(data: try JSONSerialization.data(withJSONObject: descriptor.configuration ?? [:]), encoding: .utf8)
                let process = try AdapterProcess(plugin: plugin, descriptor: descriptor, packageURL: entry.packageURL!, environment: environment)
                defer { process.stop() }
                let hello = try await process.request("hello")
                guard hello["protocolVersion"] as? Int == 1 else { throw AdapterFailure.unavailable("Adapter protocol mismatch") }
                process.negotiateInteraction(hello)
                guard process.supportsInteraction, !process.feedbackKinds.isEmpty else {
                    throw AdapterFailure.unavailable("Adapter did not negotiate interaction-v1 with non-empty feedbackKinds")
                }
                // Verify live RPC compliance (< 3s budget) for feedback.check, feedback.submit (stale), and feedback.handoff
                let probeParams: [String: Any] = [
                    "nativeID": "char-probe-session",
                    "requestID": "char-probe-req",
                    "revision": "char-probe-rev",
                ]
                let checkReply = try await process.request("feedback.check", params: probeParams, timeout: 3.0)
                guard checkReply["requestID"] as? String == "char-probe-req",
                      checkReply["revision"] as? String == "char-probe-rev",
                      checkReply["valid"] as? Bool == false else {
                    throw AdapterFailure.unavailable("feedback.check must return valid=false with echoed identity for unknown requests")
                }
                var submitParams = probeParams
                submitParams["submissionID"] = "char-probe-sub"
                submitParams["answers"] = ["decision": ["selected": ["allow"]]]
                let submitReply = try await process.request("feedback.submit", params: submitParams, timeout: 3.0)
                guard let statusRaw = submitReply["status"] as? String,
                      [FeedbackResult.expired, .rejected, .canceled].map(\.rawValue).contains(statusRaw) else {
                    throw AdapterFailure.unavailable("feedback.submit on unissued probe request must fail closed (expired/rejected/canceled)")
                }
                _ = try await process.request("feedback.handoff", params: ["nativeID": "char-probe-session", "requestID": "char-probe-req"], timeout: 1.5)

                var replayedFeedbackCount = 0
                if args.count == 4 {
                    let rawData = try Data(contentsOf: URL(fileURLWithPath: args[3]))
                    let rawFrames = try String(decoding: rawData, as: UTF8.self).split(separator: "\n").map { line -> [String: Any] in
                        let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] ?? [:]
                        if obj["event"] != nil || obj["feedback"] != nil { return ["version": 1].merging(obj) { _, new in new } }
                        return ["version": 1, "feedback": obj]
                    }
                    let encoded = try JSONSerialization.data(withJSONObject: rawFrames)
                    let helloJSON = String(decoding: try JSONSerialization.data(withJSONObject: hello), as: UTF8.self)
                    let simScript = """
                    import {createInterface} from 'node:readline';
                    const frames=\(String(decoding: encoded, as: UTF8.self));
                    createInterface({input:process.stdin}).on('line',l=>{const r=JSON.parse(l);if(r.method==='start')for(const f of frames)console.log(JSON.stringify(f));console.log(JSON.stringify({version:1,id:r.id,result:r.method==='hello'?\(helloJSON):r.method==='inspect'?{status:'ready'}:{}}));});
                    """
                    let simDesc = AdapterDescriptor(runtime: .node, entrypoint: "feedback-replay.mjs", capabilities: [.monitor, .feedback])
                    var simPlugin = plugin; simPlugin.adapter = simDesc
                    try Data(simScript.utf8).write(to: entry.packageURL!.appendingPathComponent(simDesc.entrypoint))
                    let simProc = try AdapterProcess(plugin: simPlugin, descriptor: simDesc, packageURL: entry.packageURL!, environment: environment)
                    defer { simProc.stop() }
                    let simHello = try await simProc.request("hello")
                    simProc.negotiateInteraction(simHello)
                    _ = try await simProc.request("start")
                    let simEvents = simProc.drainEvents()
                    let simFeedback = simProc.drainFeedbackRequests()
                    guard !simFeedback.isEmpty else {
                        throw AdapterFailure.unavailable("No valid feedback frames decoded from \(args[3])")
                    }
                    replayedFeedbackCount = simFeedback.count
                    let router = AttentionRouter(startedAt: simEvents.map(\.timestamp).min() ?? Date(), settings: CharSettings(filterSeconds: 0, soundEnabled: false, inlineFeedbackEnabled: true))
                    router.ingest(simEvents)
                    for req in simFeedback { router.receiveFeedback(req) }
                    router.advance(to: Date().addingTimeInterval(60))
                    _ = router.openFeedback(for: SessionKey(workEnd: workEnd, nativeID: simFeedback[0].occurrence.key.nativeID))
                }
                let kinds = process.feedbackKinds.map(\.rawValue).sorted().joined(separator: ",")
                print("FEEDBACK VALID: \(entry.id), kinds=[\(kinds)], check/submit/handoff probe passed" + (replayedFeedbackCount > 0 ? ", \(replayedFeedbackCount) feedback frames decoded" : ""))
            } else {
                environment["CHAR_PLUGIN_CONFIG"] = String(data: try JSONSerialization.data(withJSONObject: descriptor.configuration ?? [:]), encoding: .utf8)
                let process = try AdapterProcess(plugin: plugin, descriptor: descriptor, packageURL: entry.packageURL!, environment: environment)
                defer { process.stop() }
                let hello = try await process.request("hello")
                guard hello["protocolVersion"] as? Int == 1 else { throw AdapterFailure.unavailable("Adapter protocol mismatch") }
                process.negotiateInteraction(hello)
                let inspected = try await process.request("inspect")
                guard let raw = inspected["status"] as? String, PluginReadiness(rawValue: raw) != nil else { throw AdapterFailure.unavailable("Invalid readiness response") }
                let kinds = process.feedbackKinds.map(\.rawValue).sorted().joined(separator: ",")
                let extra = process.supportsInteraction ? ", interaction-v1=[\(kinds)]" : ""
                print("PROTOCOL VALID: \(entry.id), readiness=\(raw)\(extra); no install/start/navigation was requested")
            }
        } catch { fputs("FAILED: \(error)\n", stderr); exit(1) }
    }
}
