import Foundation
import CharCore
import CharPluginHost

@MainActor func feedbackProtocolChecks() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("char-feedback-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let code = #"""
    import {createInterface} from 'node:readline';
    createInterface({input:process.stdin}).on('line',line=>{
      const r=JSON.parse(line);let result={};
      const mode=JSON.parse(process.env.CHAR_PLUGIN_CONFIG || '{}').mode;
      if(r.method==='hello') result=mode==='old' ? {protocolVersion:1} : {protocolVersion:1,extensions:['interaction-v1'],feedbackKinds:['approval']};
      if(r.method==='inspect') result={status:'ready'};
      if(r.method==='start') {
        const timestamp=new Date().toISOString(), workEnd=process.env.CHAR_WORK_END;
        console.log(JSON.stringify({version:1,event:{workEnd,nativeID:'one',timestamp,state:'stopped',reason:'approval'}}));
        const request={workEnd,nativeID:'one',requestID:'native-one',revision:'1',stoppedAt:timestamp,kind:'approval',title:'Permission',detail:'echo harmless',questions:[{id:'decision',prompt:'Allow?',options:[{id:'allow',title:'Allow once',detail:''}],multiple:false,required:true,allowsText:false,defaults:[]}]};
        console.log(JSON.stringify({version:1,feedback:request}));
        console.log(JSON.stringify({version:1,feedback:{...request,workEnd:'wrong'}}));
      }
      if(r.method==='feedback.check') result={valid:true,requestID:r.params.requestID,revision:r.params.revision};
      if(r.method==='feedback.submit') result={status:'accepted',requestID:r.params.requestID,revision:r.params.revision,submissionID:r.params.submissionID};
      if(mode==='wrongCheck' && r.method==='feedback.check') result.revision='obsolete';
      if(mode==='wrongReceipt' && r.method==='feedback.submit') result.submissionID='foreign';
      const reply=()=>console.log(JSON.stringify({version:1,id:r.id,result}));
      if (JSON.parse(process.env.CHAR_PLUGIN_CONFIG || '{}').slow === 'true' && r.method.startsWith('feedback.')) setTimeout(reply,1800); else reply();
    });
    """#
    try Data(code.utf8).write(to: root.appendingPathComponent("adapter.mjs"))
    let delivered = try JSONDecoder().decode(IntegrationPlugin.self, from: Data(contentsOf: URL(fileURLWithPath:
        "integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration/manifest.json")))
    let end = WorkEnd.codexDesktop
    try check(delivered.workEnd == end && delivered.id == "builtin.agent.codexDesktop", "native package does not address the original Codex bubble")
    let plugin = IntegrationPlugin(schemaVersion: 3, id: delivered.id, name: "Development feedback", workEnd: end,
        bundleIdentifier: "com.example.fixture", version: "1", clientInterface: .desktop,
        adapter: AdapterDescriptor(runtime: .node, entrypoint: "adapter.mjs", capabilities: [.monitor, .feedback]))
    let catalog = try IntegrationPluginStore(directory: root.appendingPathComponent("catalog"))
    let source = root.appendingPathComponent("codex.charintegration")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try Data(code.utf8).write(to: source.appendingPathComponent("adapter.mjs"))
    try JSONEncoder().encode(plugin).write(to: source.appendingPathComponent("manifest.json"))
    let installed = try catalog.importPackage(at: source, replacingExisting: true)
    try check(catalog.entries.filter { $0.enabled && $0.plugin.workEnd == end }.count == 1 && installed.id == delivered.id,
              "import left a competing legacy Codex entry")
    let host = CapabilityHost(environment: ["PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"])
    defer { host.stopAll() }
    await host.configure([installed])
    _ = try await host.request(plugin.id, method: "inspect")
    let requests = host.drainFeedbackRequests()
    try check(requests.count == 1, "unnegotiated or foreign feedback identities accepted")
    let request = requests[0]
    try check(request.instanceID == host.instanceID(plugin.id) && request.pluginID == plugin.id && request.isValid, "feedback not bound to owning adapter instance")
    try check(try await host.validateFeedback(request), "current native request validation failed")
    let router = AttentionRouter(startedAt: request.occurrence.stoppedAt.addingTimeInterval(-1), settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    router.ingest(host.drainEvents()); router.advance(to: Date()); router.receiveFeedback(request)
    try check(router.openFeedback(for: request.occurrence.key) != nil, "protocol request cannot reach public router")
    let submit = router.submitFeedback(["decision":FeedbackResponse(selected:["allow"])])!
    let result = try await host.submitFeedback(submit)
    try check(result == .accepted, "receipt missing native request/submission identity")
    router.completeFeedback(submit, result: result)
    try check(router.nextVisit(for: end) == nil, "accepted answer did not acknowledge occurrence")
    await host.configure([])
    do { _ = try await host.validateFeedback(request); throw Failure.check("old instance could submit after disable") }
    catch let error as Failure { throw error } catch {}

    var slow = plugin
    slow.adapter?.configuration = ["slow": "true"]
    await host.configure([IntegrationPluginEntry(plugin: slow, enabled: true, packageURL: root, isBuiltIn: false)])
    _ = try await host.request(plugin.id, method: "inspect")
    let slowRequest = host.drainFeedbackRequests().first!
    let slowRouter = AttentionRouter(startedAt: slowRequest.occurrence.stoppedAt.addingTimeInterval(-1), settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    slowRouter.ingest(host.drainEvents()); slowRouter.advance(to: Date()); slowRouter.receiveFeedback(slowRequest); _ = slowRouter.openFeedback(for: slowRequest.occurrence.key)
    let slowSubmission = slowRouter.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
    let began = Date()
    do { _ = try await host.submitFeedback(slowSubmission); throw Failure.check("verification and submit received separate full deadlines") }
    catch let error as Failure { throw error } catch {}
    try check(Date().timeIntervalSince(began) < 3.5, "feedback operation exceeded shared ordinary deadline")
    slowRouter.completeFeedback(slowSubmission, result: .unknown)
    try check(slowRouter.nextVisit(for: end) != nil && slowRouter.openFeedback(for: slowRequest.occurrence.key) == nil, "uncertain timeout permitted replay or cleared reminder")
    for mode in ["old", "wrongCheck", "wrongReceipt"] {
        var changed = plugin; changed.adapter?.configuration = ["mode": mode]
        await host.configure([IntegrationPluginEntry(plugin: changed, enabled: true, packageURL: root, isBuiltIn: false)])
        _ = try await host.request(plugin.id, method: "inspect")
        let frames = host.drainFeedbackRequests()
        if mode == "old" {
            try check(frames.isEmpty, "old handshake accepted new feedback event")
            do { _ = try await host.request(plugin.id, method: "feedback.check"); throw Failure.check("old handshake accepted feedback method") }
            catch let error as Failure { throw error } catch {}
            continue
        }
        let current = frames.first!
        let r = AttentionRouter(startedAt: current.occurrence.stoppedAt.addingTimeInterval(-1), settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
        r.ingest(host.drainEvents()); r.advance(to: Date()); r.receiveFeedback(current); _ = r.openFeedback(for: current.occurrence.key)
        let s = r.submitFeedback(["decision": FeedbackResponse(selected: ["allow"])])!
        let result: FeedbackResult
        do { result = try await host.submitFeedback(s) } catch { result = .unknown }
        try check(result == .unknown, "foreign identity was mistaken for a receipt or verified expiry")
        r.completeFeedback(s, result: result)
        try check(r.nextVisit(for: end) != nil && r.openFeedback(for: current.occurrence.key) == nil, "bad native identity permitted replay")
    }
    print("Feedback: real adapter process → router → one correlated submission → receipt; foreign identity and disabled instance rejected (development fixture)")
}
