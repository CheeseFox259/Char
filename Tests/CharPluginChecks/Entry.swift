import Foundation
import Darwin
import CharCore
import CharPluginHost

enum Failure: Error { case check(String) }
func check(_ value: Bool, _ message: String) throws { if !value { throw Failure.check(message) } }
@main struct PluginChecks {
    @MainActor static func main() async throws {
        try await codexAsyncCardChecks()
        try await feedbackProtocolChecks()
        try await piFeedbackChecks()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("char-capability-check-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("new.charintegration")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let script = #"""
        import {createInterface} from 'node:readline';
        import {writeFileSync} from 'node:fs';
        const config=JSON.parse(process.env.CHAR_PLUGIN_CONFIG||'{}');
        let active=false;
        createInterface({input:process.stdin}).on('line',line=>{
          const r=JSON.parse(line), p=r.params||{};
          if(p.hang) return;
          if(p.malformed) { console.log('broken-frame'); return; }
          let result={};
          switch(r.method) {
          case 'hello': result={protocolVersion:config.badVersion?'9':1}; break;
          case 'burst': case 'wakeBurst': case 'burstExit':
            for(let index=0;index<9000;index++)
              console.log(JSON.stringify({version:1,event:{workEnd:process.env.CHAR_WORK_END,nativeID:r.method==='wakeBurst'?'wake-session':String(index),timestamp:new Date(Date.now()+index).toISOString(),state:r.method==='wakeBurst'?(index===8999?'running':'stopped'):(index%2?'running':'stopped'),reason:'question'}}));
            if(r.method==='burstExit') { console.log(JSON.stringify({version:1,id:r.id,result:{}})); process.stdout.end(()=>process.exit(0)); return; }
            break;
          case 'feedbackBurst':
            for(let index=0;index<129;index++)
              console.log(JSON.stringify({version:1,feedback:{workEnd:process.env.CHAR_WORK_END,nativeID:'feedback-session',requestID:'feedback-'+index,revision:'1',kind:'shortReply',title:'Reply',detail:'',stoppedAt:new Date().toISOString(),questions:[{id:'answer',prompt:'Answer?',options:[],multiple:false,required:true,allowsText:true,defaults:[]}]}}));
            break;
          case 'feedback.check': result={requestID:p.requestID,revision:p.revision,valid:true}; break;
          case 'inspect': result={status:'ready'}; break;
          case 'start':
            console.error('diag-home: ' + process.env.HOME + '/private/config');
            for(let d=0; d<40; d++) console.error('diag-line-' + d + '-' + 'x'.repeat(260));
            for(const [workEnd,isChild] of [[process.env.CHAR_WORK_END,false],['other.client',false],[process.env.CHAR_WORK_END,true]])
              console.log(JSON.stringify({version:1,event:{workEnd,nativeID:isChild?'child':'root',timestamp:new Date().toISOString(),state:'stopped',reason:'question',isChild,liveSnapshot:config.liveSnapshot==='true',target:{bundleIdentifier:'spoofed.app',terminalSessionUUID:'c7598b11de4d4560877a5e3881619aaa',terminalIdentityObserved:true}}}));
            break;
          case 'capture': result={token:'opaque',processID:p.processID}; break;
          case 'check': result={valid:true,active}; break;
          case 'focus': active=true; result={outcome:'exact',verified:true}; break;
          case 'visit': if(p.fail) {console.log(JSON.stringify({version:1,id:r.id,error:'fixture failure'})); return;} result={outcome:'exact',verified:true}; break;
          case 'install': case 'update': case 'uninstall':
            if(config.receipt) writeFileSync(config.receipt,r.method); result={status:r.method==='uninstall'?'notInstalled':'reloadRequired'}; break;
          }
          console.log(JSON.stringify({version:1,id:r.id,result}));
        });
        """#
        try Data(script.utf8).write(to: source.appendingPathComponent("adapter.mjs"))
        let end = WorkEnd(rawValue: "vendor.new.desktop")!
        var manifest = IntegrationPlugin(schemaVersion: 3, id: "vendor.new", name: "Independent client", workEnd: end,
            bundleIdentifier: "com.example.independent", version: "1", clientInterface: .desktop,
            adapter: AdapterDescriptor(runtime: .node, entrypoint: "adapter.mjs", capabilities: Set(PluginCapability.allCases), configuration: ["receipt":root.appendingPathComponent("receipt").path]))
        func save() throws { try JSONEncoder().encode(manifest).write(to: source.appendingPathComponent("manifest.json")) }
        try save()
        let store = try IntegrationPluginStore(directory: root.appendingPathComponent("catalog"))
        var entry = try store.importPackage(at: source)
        let environment = ["PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME":root.path]
        let host = CapabilityHost(environment: environment)
        var wakeCount = 0
        host.onDataAvailable = { wakeCount += 1 }
        defer { host.stopAll() }
        await host.configure([entry])
        try check(host.health[entry.id]?.status == .ready, "handshake/inspect")
        _ = try await host.request(entry.id, method: "inspect")
        let events = host.drainEvents()
        for _ in 0..<20 {
            if (host.diagnostics[entry.id]?.count ?? 0) == AdapterProcess.maximumDiagnosticLines { break }
            try await Task.sleep(nanoseconds: 15_000_000)
            _ = host.drainEvents()
        }
        let diag = host.diagnostics[entry.id] ?? []
        try check(diag.count == AdapterProcess.maximumDiagnosticLines, "stderr diagnostics must cap at 32 lines (got \(diag.count))")
        try check(diag.allSatisfy { $0.count <= AdapterProcess.maximumDiagnosticLineLength && !$0.contains(root.path) },
                  "stderr diagnostics exceeded line length or leaked HOME path")
        host.clearDiagnostics(for: entry.id)
        try check(host.diagnostics[entry.id] == nil, "clearDiagnostics did not purge plugin diagnostics")
        try check(wakeCount > 0, "pushed events must wake the host without a polling timer")
        try check(host.monitoringStartedAt[end].map { began in events.allSatisfy { $0.timestamp >= began.addingTimeInterval(-0.001) } } == true, "monitor start is bound to the live provider before its first snapshot")
        try check(events.count == 2 && events.allSatisfy { $0.key.workEnd == end && $0.target.bundleIdentifier == manifest.bundleIdentifier }, "event identity authority")
        try check(events.allSatisfy { $0.target.terminalSessionUUID == "c7598b11de4d4560877a5e3881619aaa" && $0.target.terminalIdentityObserved == true }, "capability monitor preserves direct-terminal identity")
        let router = AttentionRouter(startedAt: events.map(\.timestamp).min()!.addingTimeInterval(-1), settings: CharSettings(filterSeconds: 0))
        router.ingest(events); router.advance(to: Date())
        try check(router.snapshot.bubbles.count == 1 && router.snapshot.bubbles.first?.head?.key.nativeID == "root", "new client aggregation/child suppression")
        let visit = try await host.request(entry.id, method: "visit", params: ["nativeID":"root"])
        try check(visit["outcome"] as? String == "exact", "visit")
        let origin = try await host.request(entry.id, method: "capture", params:["processID":123])
        try check(origin["token"] as? String == "opaque", "capture")
        let before = try await host.request(entry.id, method: "check")
        try check(before["active"] as? Bool == false, "origin initially inactive")
        _ = try await host.request(entry.id, method: "focus")
        let after = try await host.request(entry.id, method: "check")
        try check(after["active"] as? Bool == true, "verified origin arrival")
        for method in ["install","update","uninstall"] {
            _ = try await host.lifecycle(entry, method: method)
            try check(try String(contentsOf: root.appendingPathComponent("receipt"), encoding:.utf8) == method, "lifecycle \(method)")
        }
        do { _ = try await host.request(entry.id, method:"visit", params:["fail":true]); throw Failure.check("failure accepted") } catch let error as Failure { throw error } catch {}
        if CommandLine.arguments.contains("--measure") {
            let pid = host.runningProcessIDs.first!
            func sample() throws -> (Double, Double) {
                let task = Process(); let pipe = Pipe()
                task.executableURL = URL(fileURLWithPath:"/bin/ps");task.arguments = ["-p",String(pid),"-o","time=,rss="];task.standardOutput = pipe
                try task.run();let text = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self);task.waitUntilExit()
                let values = text.split(whereSeparator: \.isWhitespace)
                let clock = values[0].split(separator:":").map { Double($0)! }
                return (clock.dropLast().reduce(0) { $0*60+$1 }*60+clock.last!,Double(values[1])!/1024)
            }
            let before = try sample(), start = ProcessInfo.processInfo.systemUptime
            try await Task.sleep(nanoseconds:20_000_000_000)
            let after = try sample(), elapsed = ProcessInfo.processInfo.systemUptime-start
            print(String(format:"Adapter idle sample: %.2fs, %.3f%% single-core CPU, RSS %.2f → %.2f MiB (Node fixture; no live client)", elapsed,(after.0-before.0)/elapsed*100,before.1,after.1))
        }
        let originalPIDs = host.runningProcessIDs
        let originalInstance = host.instanceID(entry.id)
        try store.setEnabled(false, for: entry.id); await host.configure(store.entries.filter { $0.id == entry.id })
        try check(host.runningProcessIDs.isEmpty && host.drainEvents().isEmpty, "disable cleanup")
        try await Task.sleep(nanoseconds:100_000_000)
        try check(originalPIDs.allSatisfy { kill($0,0) != 0 }, "disabled process still exists in OS")
        let disabled = IntegrationPluginEntry(plugin:manifest,enabled:false,packageURL:source,isBuiltIn:false)
        _ = try await host.lifecycle(disabled,method:"inspect")
        try check(host.runningProcessIDs.isEmpty,"disabled lifecycle process leaked")
        let operation = Task { try await host.lifecycle(disabled,method:"install",params:["hang":true]) }
        for _ in 0..<30 { if !host.runningProcessIDs.isEmpty { break }; try await Task.sleep(nanoseconds:10_000_000) }
        let maintenancePIDs = host.runningProcessIDs
        try check(!maintenancePIDs.isEmpty,"disabled maintenance was not owned by host")
        host.stopAll()
        do { _ = try await operation.value; throw Failure.check("stopped maintenance succeeded") } catch let error as Failure { throw error } catch {}
        try await Task.sleep(nanoseconds:100_000_000)
        try check(maintenancePIDs.allSatisfy { kill($0,0) != 0 },"maintenance process survived host exit")
        manifest.version = "2"; try save()
        entry = try store.importPackage(at: source, replacingExisting:true)
        try check(!entry.enabled, "update preserves disabled state")
        try store.setEnabled(true, for: entry.id)
        await host.configure(store.entries.filter { $0.id == entry.id })
        let preConfigInstance = host.instanceID(entry.id)
        try check(preConfigInstance != originalInstance, "update replaces process generation")
        try store.setConfiguration(["liveSnapshot": "true"], for: entry.id)
        await host.configure(store.entries.filter { $0.id == entry.id })
        try check(host.instanceID(entry.id) != preConfigInstance, "user configuration update must restart adapter with new CHAR_PLUGIN_CONFIG")
        let liveSnapshotEvents = host.drainEvents()
        try check(liveSnapshotEvents.contains { $0.isLiveSnapshot }, "user configuration did not propagate to CHAR_PLUGIN_CONFIG or decode liveSnapshot")
        try store.remove(id: entry.id); await host.configure(store.entries.filter { $0.id == entry.id })
        try check(host.runningProcessIDs.isEmpty, "delete cleanup")
        let direct = try AdapterProcess(plugin:manifest,descriptor:manifest.adapter!,packageURL:source,environment:environment.merging(["CHAR_WORK_END":end.rawValue]) { _, new in new })
        do { _ = try await direct.request("visit",params:["hang":true],timeout:0.1); throw Failure.check("timeout missing") } catch let error as Failure { throw error } catch {}
        _ = try await direct.request("hello")
        let burst = Task { try await direct.request("burst", timeout: 10) }
        _ = try await burst.value // RPC replies must pass an undrained event burst.
        try check(direct.hasPendingData, "queued transitions must block business time advancement")
        let confirmed = try await direct.request("feedback.check", params: ["requestID":"open-request", "revision":"1"])
        try check(confirmed["valid"] as? Bool == true && confirmed["requestID"] as? String == "open-request", "event overflow blocked a valid feedback confirmation")
        var burstEvents: [ObservationEvent] = []
        for _ in 0..<100 {
            burstEvents += direct.drainEvents()
            if burstEvents.count == 9000 { break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        try check(!direct.hasPendingData, "fully drained transport still reports pending data")
        try check(burstEvents.map { $0.key.nativeID } == (0..<9000).map(String.init), "transport capacity must preserve all 9000 transitions in order (received \(burstEvents.count))")
        direct.negotiateInteraction(["extensions":["interaction-v1"], "feedbackKinds":["shortReply"]])
        let feedbackBurst = Task { try await direct.request("feedbackBurst", timeout: 10) }
        _ = try await feedbackBurst.value // Feedback capacity must not block protocol replies.
        var burstFeedback: [InlineFeedbackRequest] = []
        for _ in 0..<100 {
            burstFeedback += direct.drainFeedbackRequests()
            if burstFeedback.count == 129 { break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        _ = try await feedbackBurst.value
        try check(burstFeedback.map(\.requestID) == (0..<129).map { "feedback-\($0)" }, "feedback queue capacity lost requests")
        _ = try await direct.request("wakeBurst", timeout: 10)
        let wakeRouter = AttentionRouter(startedAt: Date().addingTimeInterval(-1), settings: CharSettings(filterSeconds: 0))
        var wakeEventCount = 0
        repeat {
            let chunk = direct.drainEvents(); wakeEventCount += chunk.count; wakeRouter.ingest(chunk)
            if !direct.hasPendingData { wakeRouter.advance(to: Date().addingTimeInterval(20)) }
            try check(wakeRouter.snapshot.bubbles.flatMap(\.items).isEmpty && wakeRouter.drainEffects().isEmpty, "partial wake batch emitted an intermediate reminder")
        } while direct.hasPendingData
        try check(wakeEventCount == 9000, "wake batch lost transitions")
        let exiting = try AdapterProcess(plugin:manifest,descriptor:manifest.adapter!,packageURL:source,environment:environment.merging(["CHAR_WORK_END":end.rawValue]) { _, new in new })
        _ = try await exiting.request("burstExit", timeout: 10)
        try await Task.sleep(nanoseconds: 100_000_000)
        var exitedEvents: [ObservationEvent] = []
        for _ in 0..<100 {
            exitedEvents += exiting.drainEvents()
            if !exiting.hasPendingData { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try check(!exiting.hasPendingData, "exited adapter stream never finished draining")
        try check(exitedEvents.map { $0.key.nativeID } == (0..<9000).map(String.init), "process exit discarded buffered transitions")
        exiting.stop()
        let spoolDirectory = root.appendingPathComponent("spool")
        try fm.createDirectory(at: spoolDirectory, withIntermediateDirectories: true)
        let damaged = try AdapterProcess(plugin:manifest,descriptor:manifest.adapter!,packageURL:source,environment:environment.merging(["CHAR_WORK_END":end.rawValue]) { _, new in new },backlogDirectory:spoolDirectory)
        _ = try await damaged.request("burst", timeout: 10)
        let spool = try fm.contentsOfDirectory(at: spoolDirectory, includingPropertiesForKeys: nil).first!
        let truncated = try FileHandle(forWritingTo: spool); try truncated.truncate(atOffset: 0); try truncated.close()
        let preserved = damaged.drainEvents()
        try check(preserved.count == 4096 && !damaged.hasPendingData && damaged.failureDetail == "Adapter backlog read failed", "corrupt backlog did not release recovery while preserving decoded events")
        damaged.stop()
        let limited = try AdapterProcess(plugin:manifest,descriptor:manifest.adapter!,packageURL:source,environment:environment.merging(["CHAR_WORK_END":end.rawValue]) { _, new in new },backlogDirectory:spoolDirectory,backlogByteLimit:1024)
        do { _ = try await limited.request("burst", timeout: 10); throw Failure.check("backlog budget was not enforced") } catch let error as Failure { throw error } catch {}
        _ = limited.drainEvents(); _ = limited.drainFeedbackRequests()
        try check(!limited.hasPendingData && limited.failureDetail?.contains("exceeds 1024 bytes") == true, "full backlog blocked provider recovery")
        limited.stop()
        try check(try fm.contentsOfDirectory(atPath: spoolDirectory.path).isEmpty, "temporary backlog file survived cleanup")
        do { _ = try await direct.request("visit",params:["malformed":true]); throw Failure.check("invalid frame accepted") } catch let error as Failure { throw error } catch {}
        direct.stop()
        manifest.adapter?.configuration = ["badVersion":"yes"]; try save()
        entry = try store.importPackage(at:source)
        await host.configure([entry])
        try check(host.health[entry.id]?.status == .unavailable && host.runningProcessIDs.isEmpty, "version mismatch cleanup")
        print("CharPluginHost: imported new client, monitor, visit, origin, lifecycle, update/disable/delete, timeout, malformed frame and version checks passed")
    }
}
