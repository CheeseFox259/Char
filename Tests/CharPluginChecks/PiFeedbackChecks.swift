import Foundation
import CharCore
import CharPluginHost

/// Production Pi bridge → package adapter → Host → Router, with isolated UI promises.
@MainActor func piFeedbackChecks() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("char-pi-host-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let package = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("integrations/pi/packages/pi.charintegration")
    let directory = root.appendingPathComponent("feedback")
    let events = root.appendingPathComponent("events.jsonl")
    let extensionDirectory = root.appendingPathComponent("extension")
    func quote(_ text: String) throws -> String { String(data: try JSONEncoder().encode(text), encoding: .utf8)! }
    let script = """
    import {createFeedbackBridge} from \(try quote(package.appendingPathComponent("feedback-bridge.mjs").absoluteString));
    import {appendObservation,observation,terminalTarget} from \(try quote(package.appendingPathComponent("event-writer.mjs").absoluteString));
    import {writeFileSync,readdirSync,renameSync} from 'node:fs';
    import {join} from 'node:path';
    import {createInterface} from 'node:readline';
    const root=\(try quote(root.path)),dir=\(try quote(directory.path)),events=\(try quote(events.path));
    const nativeID='pi-original-promise';
    const target=terminalTarget({bundleIdentifier:'dev.warp.Warp-Stable',processID:process.pid});
    const original=(kind,opts)=>{appendObservation(events,observation('pi',nativeID,target,Date.now(),kind));return new Promise(r=>opts.signal.addEventListener('abort',()=>r(undefined),{once:true}));};
    const ui={select(title,choices,opts){return original('question',opts);},input(title,placeholder,opts){return original('question',opts);},confirm(title,body,opts){return original('approval',opts).then(Boolean);}};
    const ctx={ui,cwd:root,sessionManager:{getSessionId:()=>nativeID,getSessionFile:()=>join(root,'session.jsonl')}};
    const bridge=await createFeedbackBridge(ctx,dir,()=>true);
    const marker=join(dir,readdirSync(dir).find(n=>n.endsWith('.sock.json')));
    const prompt=()=>ui.select('Choose a color',['Blue','Red']).then(answer=>writeFileSync(join(root,'answer'),String(answer)));
    prompt();writeFileSync(join(root,'ready'),'ready');
    createInterface({input:process.stdin}).on('line',line=>{
      if(line==='hide'){renameSync(marker,marker+'.hidden');writeFileSync(join(root,'phase'),'hidden');}
      if(line==='show'){renameSync(marker+'.hidden',marker);writeFileSync(join(root,'phase'),'visible');}
      if(line==='prompt')prompt();
      if(line==='input')ui.input('Short reply','One sentence').then(answer=>writeFileSync(join(root,'answer'),String(answer)));
      if(line==='confirm')ui.confirm('Allow check?','Run harmless echo once').then(answer=>writeFileSync(join(root,'answer'),String(answer)));
    });
    process.on('SIGTERM',async()=>{await bridge.close();process.exit(0);});
    """
    let source = root.appendingPathComponent("ui.mjs")
    try Data(script.utf8).write(to: source)
    let controller = Process(); let input = Pipe()
    controller.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    controller.arguments = ["node", source.path]
    controller.standardInput = input; controller.standardOutput = FileHandle.nullDevice
    let errors = Pipe()
    controller.standardError = errors
    try controller.run()
    defer { if controller.isRunning { controller.terminate(); controller.waitUntilExit() } }
    var stage = "native fixture readiness"
    func wait(_ predicate: () throws -> Bool) async throws {
        for _ in 0..<80 {
            if try predicate() { return }
            if !controller.isRunning {
                throw Failure.check("Pi UI fixture exited: \(String(data:errors.fileHandleForReading.readDataToEndOfFile(),encoding:.utf8) ?? "")")
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Failure.check("Pi timed out: \(stage)")
    }
    func command(_ text: String) throws { try input.fileHandleForWriting.write(contentsOf: Data((text+"\n").utf8)) }
    try await wait { fm.fileExists(atPath: root.appendingPathComponent("ready").path) }
    let hook = root.appendingPathComponent("char-hook")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: hook)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hook.path)
    var manifest = try JSONDecoder().decode(IntegrationPlugin.self, from: Data(contentsOf: package.appendingPathComponent("manifest.json")))
    manifest.adapter?.configuration = ["feedbackDirectory":directory.path,"extensionDirectory":extensionDirectory.path]
    let entry = IntegrationPluginEntry(plugin:manifest, enabled:true, packageURL:package, isBuiltIn:false)
    let host = CapabilityHost(environment:["PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin","HOME":root.path,
        "CHAR_SUPPORT_DIRECTORY":root.path,"CHAR_HOOK_BINARY":hook.path,"CHAR_HOOK_EVENTS":events.path])
    defer { host.stopAll() }
    await host.configure([entry])
    _ = try await host.lifecycle(entry, method:"install")
    _ = try await host.inspect(entry.id)
    let router = AttentionRouter(settings:CharSettings(filterSeconds:0,inlineFeedbackEnabled:true))
    _ = try await host.request(entry.id, method:"start")
    let key = SessionKey(workEnd:.pi,nativeID:"pi-original-promise")
    func pump() {
        let fresh = host.drainEvents()
        router.ingest(fresh);router.advance(to:Date())
        let requests = host.drainFeedbackRequests()
        for request in requests { router.receiveFeedback(request) }
    }
    stage = "initial pending feedback; health \(host.health)"
    try await wait { pump();return router.openFeedback(for:key) != nil }
    guard let submission = router.submitFeedback(["answer":FeedbackResponse(selected:["0"])]) else { throw Failure.check("Pi initial pending prompt did not open") }
    let result = try await host.submitFeedback(submission)
    router.completeFeedback(submission,result:result)
    try check(result == .accepted,"Pi initial original callback not accepted")
    stage = "initial callback Blue"
    try await wait { (try? String(contentsOf:root.appendingPathComponent("answer"))) == "Blue" }
    host.stopAll();router.remove(workEnd:.pi)
    try command("hide")
    stage = "marker hidden"
    try await wait { (try? String(contentsOf:root.appendingPathComponent("phase"))) == "hidden" }
    await host.configure([entry])
    // Allow the metadata reader to baseline before creating a new native prompt.
    try await Task.sleep(nanoseconds:200_000_000)
    try command("prompt")
    stage = "hook-first reminder"
    try await wait { pump();return router.snapshot.bubbles.first(where:{$0.workEnd == .pi})?.head != nil }
    let occurrence = router.snapshot.bubbles.first(where:{$0.workEnd == .pi})!.head!.occurrence
    try command("show")
    stage = "socket reconnect feedback"
    try await wait { pump();return router.openFeedback(for:key) != nil }
    try check(router.snapshot.inlineWindow?.request.occurrence == occurrence,"Pi reconnect changed the already observed stop identity")
    guard let next = router.submitFeedback(["answer":FeedbackResponse(selected:["1"])]) else { throw Failure.check("Pi hook-first pending prompt did not open") }
    let received = try await host.submitFeedback(next)
    router.completeFeedback(next,result:received)
    try check(received == .accepted,"Pi hook-first original callback not accepted")
    stage = "second callback Red"
    try await wait { (try? String(contentsOf:root.appendingPathComponent("answer"))) == "Red" }
    for (commandName,kind,answer,expected) in [
        ("input",FeedbackKind.shortReply,FeedbackResponse(text:"Host input"),"Host input"),
        ("confirm",FeedbackKind.approval,FeedbackResponse(selected:["no"]),"false")
    ] {
        stage = "\(commandName) feedback"
        try command(commandName)
        var opened: InlineFeedbackRequest?
        try await wait { pump();opened = router.openFeedback(for:key);return opened?.kind == kind }
        guard let reply = router.submitFeedback(["answer":answer]) else { throw Failure.check("Pi \(commandName) did not submit") }
        let receipt = try await host.submitFeedback(reply)
        router.completeFeedback(reply,result:receipt)
        try check(receipt == .accepted,"Pi \(commandName) callback not accepted")
        stage = "\(commandName) original callback"
        try await wait { (try? String(contentsOf:root.appendingPathComponent("answer"))) == expected }
    }
    print("Pi production Host/Router: cold pending prompt, hook-first reconnect, short reply and approval answered the original UI promises")
}
