import Foundation
import CharCore
import CharPluginHost

/// Final Python package → native wire fixture → production host decoder → router.
/// Never connects to the user's Desktop, creates a chat, or sends a model request.
@MainActor func codexAsyncCardChecks() async throws {
    for kind in ["questionnaire", "approval", "command"] {
    let approval = kind != "questionnaire"
    let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("char-codex-async-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let broker = Process(), input = Pipe(), output = Pipe()
    broker.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    broker.arguments = ["-u", "integrations/codex-desktop-feedback/tests/host_fixture.py", root.path, kind]
    broker.standardInput = input; broker.standardOutput = output
    try broker.run()
    defer { try? input.fileHandleForWriting.close(); broker.waitUntilExit() }
    let configuration = try JSONDecoder().decode([String: String].self, from: output.fileHandleForReading.availableData)
    let package = root.appendingPathComponent("Moved package.charintegration")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "integrations/codex-desktop-feedback/packages/codex-desktop-feedback.charintegration"), to: package)
    var plugin = try JSONDecoder().decode(IntegrationPlugin.self, from: Data(contentsOf: package.appendingPathComponent("manifest.json")))
    plugin.adapter?.configuration = configuration
    let host = CapabilityHost(environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": root.path])
    defer { host.stopAll() }
    let entry = IntegrationPluginEntry(plugin: plugin, enabled: true, packageURL: package, isBuiltIn: true)
    if kind == "questionnaire" {
        // Char starts first; Desktop's private socket becomes available later.
        let socket = URL(fileURLWithPath: configuration["socketPath"]!)
        let parked = socket.appendingPathExtension("parked")
        try FileManager.default.moveItem(at: socket, to: parked)
        await host.configure([entry])
        var providers = ObservationGeneration(enabled: [.codexDesktop])
        providers.configure(enabled: [.codexDesktop], externallyMonitored: host.monitoredWorkEnds, at: Date())
        try check(providers.localEnabled.contains(.codexDesktop), "unavailable default suppressed legacy monitor")
        try FileManager.default.moveItem(at: parked, to: socket)
        _ = try await host.inspect(entry.id)
        try check(host.monitoredWorkEnds.isEmpty, "self-check alone claimed a started monitor")
    }
    await host.configure([entry])
    try check(host.monitoredWorkEnds.contains(.codexDesktop), "default monitor did not recover after Desktop appeared")
    try check(!FileManager.default.fileExists(atPath: package.appendingPathComponent("__pycache__").path),
              "Python modified its app-owned runtime package")
    var requests: [InlineFeedbackRequest] = []
    let deadline = Date().addingTimeInterval(2)
    while requests.isEmpty && Date() < deadline {
        requests = host.drainFeedbackRequests()
        if requests.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
    }
    try check(requests.count == 1, "native async card feedback was rejected by production host decoder")
    let request = requests[0]
    try check(request.isValid && request.kind == (approval ? .approval : .questionnaire), "native feedback kind or host schema invalid")
    try check(request.questions[0].id == (approval ? "decision" : #"["request_user_input_async","call-async",0]"#),
              "native feedback question identity invalid")
    let router = AttentionRouter(startedAt: request.occurrence.stoppedAt.addingTimeInterval(-1),
                                 settings: CharSettings(filterSeconds: 0, inlineFeedbackEnabled: true))
    router.ingest(host.drainEvents()); router.advance(to: Date()); router.receiveFeedback(request)
    try check(router.openFeedback(for: request.occurrence.key) != nil, "Codex bubble cannot expand to native async feedback")
    let choice = kind == "command" ? "accept" : approval ? "turn" : "0"
    guard let submission = router.submitFeedback([request.questions[0].id: FeedbackResponse(selected: [choice])]) else {
        throw Failure.check("router rejected native async answer")
    }
    let result = try await host.submitFeedback(submission)
    try check(result == .accepted, "native async receipt did not cross production host")
    router.completeFeedback(submission, result: result)
    try check(router.nextVisit(for: .codexDesktop) == nil, "accepted async answer left reminder unacknowledged")
    await host.configure([])
    print("Codex \(kind): final Python package → host decoder → bubble router → correlated receipt (native wire fixture)")
    }
}
