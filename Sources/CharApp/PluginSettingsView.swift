import AppKit
import SwiftUI
import CharCore
import CharPluginHost

struct PluginSettingsView: View {
    @ObservedObject var runtime: CompanionRuntime

    private enum FilterMode: String, CaseIterable, Identifiable {
        case all, active, needsAction, cli, desktop
        var id: String { rawValue }
    }

    @State private var filter: FilterMode = .all
    @State private var searchQuery = ""
    @State private var deleteID: String?
    @State private var configEntryID: String?
    @State private var diagnosticsEntryID: String?

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    private var filteredEntries: [IntegrationPluginEntry] {
        runtime.pluginEntries.filter { entry in
            let effective = runtime.effectiveCapabilityEntry(entry)
            let matchesSearch: Bool = {
                let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !q.isEmpty else { return true }
                return entry.plugin.name.lowercased().contains(q)
                    || entry.id.lowercased().contains(q)
                    || (effective.plugin.summary?.lowercased().contains(q) == true)
            }()
            guard matchesSearch else { return false }
            switch filter {
            case .all:
                return true
            case .active:
                return entry.enabled
            case .needsAction:
                guard entry.enabled, let h = runtime.pluginHealth[entry.id] else { return false }
                return h.status != .ready
            case .cli:
                return effective.plugin.clientInterface == .cli
            case .desktop:
                return effective.plugin.clientInterface == .desktop
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbarSection

            if filteredEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(l("没有匹配的 Agent 插件", "No matching Agent plugins"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else {
                VStack(spacing: 12) {
                    ForEach(filteredEntries) { entry in
                        pluginCard(for: entry)
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { configEntryID != nil }, set: { if !$0 { configEntryID = nil } })) {
            if let id = configEntryID, let entry = runtime.pluginEntries.first(where: { $0.id == id }) {
                PluginConfigurationSheet(runtime: runtime, entry: runtime.effectiveCapabilityEntry(entry)) {
                    configEntryID = nil
                }
            }
        }
        .sheet(isPresented: Binding(get: { diagnosticsEntryID != nil }, set: { if !$0 { diagnosticsEntryID = nil } })) {
            if let id = diagnosticsEntryID, let entry = runtime.pluginEntries.first(where: { $0.id == id }) {
                PluginDiagnosticsSheet(runtime: runtime, entry: entry) {
                    diagnosticsEntryID = nil
                }
            }
        }
        .alert(l("删除插件？", "Delete plugin?"), isPresented: Binding(get: { deleteID != nil }, set: { if !$0 { deleteID = nil } })) {
            Button(l("取消", "Cancel"), role: .cancel) { deleteID = nil }
            if let id = deleteID, let entry = runtime.pluginEntries.first(where: { $0.id == id }),
               runtime.effectiveCapabilityEntry(entry).plugin.adapter?.capabilities.contains(.lifecycle) == true {
                Button(l("卸载客户端集成并删除", "Uninstall client hook & delete"), role: .destructive) {
                    runtime.deletePlugin(id, cleanIntegration: true)
                    deleteID = nil
                }
            }
            Button(l("仅从列表中删除", "Delete plugin only"), role: .destructive) {
                if let id = deleteID { runtime.deletePlugin(id) }
                deleteID = nil
            }
        }
        .disabled(runtime.busy)
    }

    // MARK: - Toolbar

    private var toolbarSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(l("搜索 Agent 插件名称或 ID…", "Search Agent plugins…"), text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Spacer()

                Button {
                    runtime.importPlugin()
                } label: {
                    Label(l("导入插件 (.charintegration / .zip)…", "Import Plugin (.zip)…"), systemImage: "plus.circle.fill")
                }

                Button(l("恢复内置插件", "Restore Built-ins")) {
                    runtime.restorePlugins()
                }
            }

            HStack(spacing: 6) {
                filterPill(.all, label: l("全部 (\(runtime.pluginEntries.count))", "All (\(runtime.pluginEntries.count))"))
                filterPill(.active, label: l("已启用", "Enabled"))
                filterPill(.needsAction, label: l("需安装/重载", "Needs Setup"))
                filterPill(.cli, label: "CLI")
                filterPill(.desktop, label: "Desktop")
                Spacer()
                Label(l("终端角标表示 CLI 工作端", "Terminal badge indicates CLI harness"), systemImage: "terminal.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func filterPill(_ mode: FilterMode, label: String) -> some View {
        let selected = filter == mode
        Button(label) {
            filter = mode
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: selected ? .semibold : .regular))
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(selected ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
        .foregroundStyle(selected ? Color.white : Color.primary)
    }

    // MARK: - Rich Plugin Card

    @ViewBuilder
    private func pluginCard(for entry: IntegrationPluginEntry) -> some View {
        let effective = runtime.effectiveCapabilityEntry(entry)
        let plugin = effective.plugin
        let health = runtime.pluginHealth[entry.id]
        let diagLines = runtime.pluginDiagnostics[entry.id] ?? []
        let hasSchema = plugin.adapter?.configSchema?.isEmpty == false
        let hasLifecycle = plugin.adapter?.capabilities.contains(.lifecycle) == true

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                // Agent Icon + CLI Terminal Corner Badge
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: runtime.pluginDisplayIcon(for: effective))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    if plugin.clientInterface == .cli {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(Color.black.opacity(0.82), in: Circle())
                            .offset(x: 3, y: 3)
                    }
                }

                // Identity + Capability Badges
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(plugin.name)
                            .font(.headline)
                        if let version = plugin.version, !version.isEmpty {
                            Text("v\(version)")
                                .font(.caption2.monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.isBuiltIn ? l("内置", "Built-in") : l("外部导入", "Imported"))
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background((entry.isBuiltIn ? Color.secondary : Color.purple).opacity(0.14), in: Capsule())
                            .foregroundStyle(entry.isBuiltIn ? Color.secondary : Color.purple)
                    }

                    if let summary = plugin.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(plugin.id)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    // Explicit Human-Readable Capability Pills
                    HStack(spacing: 6) {
                        if plugin.workEnd != nil {
                            capabilityPill(symbol: "bell.fill", text: l("实时监控", "Monitor"), tint: .blue)
                        }
                        if plugin.adapter?.capabilities.contains(.feedback) == true {
                            capabilityPill(symbol: "text.bubble.fill", text: l("魔法气泡", "Magic Bubble"), tint: .indigo)
                        }
                        if plugin.adapter?.capabilities.contains(.intervention) == true {
                            capabilityPill(symbol: "hand.point.up.left.fill", text: l("介入感知", "Intervention"), tint: .teal)
                        }
                        if plugin.clientInterface == .cli || plugin.adapter?.capabilities.contains(.visit) == true {
                            capabilityPill(symbol: NavigationPresentation.exactSymbol, text: plugin.clientInterface == .cli ? l("Warp 精准跳转", "Warp Exact") : l("会话直达", "Session Visit"), tint: .secondary)
                        }
                        if let bubble = runtime.snapshot.bubbles.first(where: { $0.workEnd == plugin.workEnd }),
                           (bubble.runningCount > 0 || bubble.count > 0) {
                            Text(l("活跃: \(bubble.runningCount) 运行 / \(bubble.count) 待看",
                                   "Live: \(bubble.runningCount) run / \(bubble.count) alert"))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.green.opacity(0.15), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer()

                // Right Controls: Actions Menu + Enable Switch
                HStack(spacing: 8) {
                    if plugin.adapter != nil {
                        Button(l("自检", "Inspect")) {
                            runtime.pluginAction(entry.id, method: "inspect")
                        }
                        .controlSize(.small)
                    }
                    if hasSchema {
                        Button(l("参数…", "Config…")) {
                            configEntryID = entry.id
                        }
                        .controlSize(.small)
                    }

                    Menu {
                        if plugin.adapter != nil {
                            Button(l("立即自检", "Inspect Now")) { runtime.pluginAction(entry.id, method: "inspect") }
                            if hasSchema {
                                Button(l("配置参数…", "Configure…")) { configEntryID = entry.id }
                            }
                            Button(l("诊断日志 (\(diagLines.count))…", "Diagnostics (\(diagLines.count))…")) {
                                diagnosticsEntryID = entry.id
                            }
                        }
                        if hasLifecycle {
                            Divider()
                            Button(l("安装客户端集成", "Install Integration")) { runtime.pluginAction(entry.id, method: "install") }
                            Button(l("更新客户端集成", "Update Integration")) { runtime.pluginAction(entry.id, method: "update") }
                            Button(l("移除客户端集成", "Remove Client Integration")) { runtime.pluginAction(entry.id, method: "uninstall") }
                        }
                        if effective.packageURL != nil {
                            Divider()
                            Button(l("导出插件包 (.zip)…", "Export Package (.zip)…")) {
                                runtime.exportPluginGUI(entry.id)
                            }
                        }
                        Divider()
                        Button(l("删除此插件…", "Delete Plugin…"), role: .destructive) {
                            deleteID = entry.id
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 24)
                    .accessibilityLabel(l("\(plugin.name) 更多操作", "\(plugin.name) actions"))

                    Toggle("", isOn: Binding(
                        get: { entry.enabled },
                        set: { runtime.setPlugin(entry.id, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel(plugin.name)
                }
            }

            // Inline Visible Health & Actionable Setup Banner (Never hidden inside a hover tooltip!)
            if entry.enabled, let health {
                inlineHealthBanner(entry: entry, plugin: plugin, health: health, hasLifecycle: hasLifecycle, hasDiagnostics: !diagLines.isEmpty)
            } else if !entry.enabled {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle").font(.caption).foregroundStyle(.secondary)
                    Text(l("插件已停用，不启动监控进程或处理魔法气泡。", "Plugin disabled; monitoring process is stopped."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(13)
        .background(Color.primary.opacity(entry.enabled ? 0.04 : 0.02), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            if entry.enabled, let health, health.status != .ready {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(statusColor(health.status).opacity(0.45), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private func inlineHealthBanner(
        entry: IntegrationPluginEntry,
        plugin: IntegrationPlugin,
        health: PluginHealth,
        hasLifecycle: Bool,
        hasDiagnostics: Bool
    ) -> some View {
        let tint = statusColor(health.status)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: healthSymbol(health.status))
                    .foregroundStyle(tint)
                Text(healthLabel(health.status))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                if !health.detail.isEmpty {
                    Text("· " + health.detail)
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.85))
                        .textSelection(.enabled)
                }
                Spacer()
                if hasLifecycle && health.status == .notInstalled {
                    Button(l("一键安装集成", "Install Integration")) {
                        runtime.pluginAction(entry.id, method: "install")
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                } else if hasLifecycle && health.status == .reloadRequired {
                    Button(l("更新集成", "Update")) {
                        runtime.pluginAction(entry.id, method: "update")
                    }
                    .controlSize(.small)
                }
                if health.status == .unavailable || hasDiagnostics {
                    Button(l("诊断日志…", "Diagnostics…")) {
                        diagnosticsEntryID = entry.id
                    }
                    .controlSize(.small)
                }
            }
            if let setupHint = plugin.setupHint, !setupHint.isEmpty, health.status != .ready {
                Text(setupHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 22)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder
    private func capabilityPill(symbol: String, text: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9))
            Text(text).font(.system(size: 10, weight: .medium))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(tint.opacity(0.13), in: Capsule())
        .foregroundStyle(tint == .secondary ? Color.secondary : tint)
    }

    private func statusColor(_ status: PluginReadiness) -> Color {
        switch status {
        case .ready: return .green
        case .notInstalled: return .blue
        case .reloadRequired: return .orange
        case .unavailable: return .red
        }
    }

    private func healthSymbol(_ status: PluginReadiness) -> String {
        switch status {
        case .ready: return "checkmark.circle.fill"
        case .notInstalled: return "arrow.down.circle.fill"
        case .reloadRequired: return "arrow.clockwise.circle.fill"
        case .unavailable: return "exclamationmark.triangle.fill"
        }
    }

    private func healthLabel(_ status: PluginReadiness) -> String {
        switch status {
        case .ready: return l("就绪", "Ready")
        case .notInstalled: return l("待安装", "Not Installed")
        case .reloadRequired: return l("需重载/更新", "Reload / Update")
        case .unavailable: return l("不可用", "Unavailable")
        }
    }
}

private struct PluginConfigurationSheet: View {
    @ObservedObject var runtime: CompanionRuntime
    let entry: IntegrationPluginEntry
    let dismiss: () -> Void
    @State private var draft: [String: String]

    init(runtime: CompanionRuntime, entry: IntegrationPluginEntry, dismiss: @escaping () -> Void) {
        self.runtime = runtime
        self.entry = entry
        self.dismiss = dismiss
        _draft = State(initialValue: entry.effectiveConfiguration)
    }

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l("\(entry.plugin.name) 配置", "\(entry.plugin.name) Configuration"))
                .font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(entry.plugin.adapter?.configSchema ?? []) { field in
                        VStack(alignment: .leading, spacing: 4) {
                            switch field.kind {
                            case .boolean:
                                Toggle(field.title, isOn: Binding(
                                    get: { draft[field.key] == "true" },
                                    set: { draft[field.key] = $0 ? "true" : "false" }
                                ))
                            case .choice:
                                Picker(field.title, selection: Binding(
                                    get: { draft[field.key] ?? field.defaultValue ?? field.options?.first ?? "" },
                                    set: { draft[field.key] = $0 }
                                )) {
                                    ForEach(field.options ?? [], id: \.self) { option in
                                        Text(option).tag(option)
                                    }
                                }
                            case .path:
                                Text(field.title).font(.subheadline.weight(.medium))
                                HStack {
                                    TextField(field.placeholder ?? field.defaultValue ?? "", text: Binding(
                                        get: { draft[field.key] ?? "" },
                                        set: { draft[field.key] = $0 }
                                    ))
                                    Button(l("浏览…", "Browse…")) {
                                        let panel = NSOpenPanel()
                                        panel.canChooseFiles = true
                                        panel.canChooseDirectories = true
                                        panel.allowsMultipleSelection = false
                                        if panel.runModal() == .OK, let path = panel.url?.path {
                                            draft[field.key] = path
                                        }
                                    }
                                }
                            case .string:
                                Text(field.title).font(.subheadline.weight(.medium))
                                TextField(field.placeholder ?? field.defaultValue ?? "", text: Binding(
                                    get: { draft[field.key] ?? "" },
                                    set: { draft[field.key] = $0 }
                                ))
                            }
                            if let detail = field.detail, !detail.isEmpty {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 280)

            HStack {
                Button(l("恢复默认", "Reset defaults")) {
                    var defaults: [String: String] = [:]
                    for field in entry.plugin.adapter?.configSchema ?? [] {
                        if let value = entry.plugin.adapter?.configuration?[field.key] ?? field.defaultValue {
                            defaults[field.key] = value
                        }
                    }
                    draft = defaults
                }
                Spacer()
                Button(l("取消", "Cancel")) { dismiss() }
                Button(l("保存并应用", "Save & apply")) {
                    var overrides: [String: String] = [:]
                    let base = entry.plugin.adapter?.configuration ?? [:]
                    for field in entry.plugin.adapter?.configSchema ?? [] {
                        let baseValue = base[field.key] ?? field.defaultValue ?? ""
                        let current = draft[field.key] ?? ""
                        if current != baseValue {
                            overrides[field.key] = current
                        }
                    }
                    runtime.savePluginConfiguration(entry.id, values: overrides)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 440)
    }
}

private struct PluginDiagnosticsSheet: View {
    @ObservedObject var runtime: CompanionRuntime
    let entry: IntegrationPluginEntry
    let dismiss: () -> Void

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    var body: some View {
        let health = runtime.pluginHealth[entry.id]
        let lines = runtime.pluginDiagnostics[entry.id] ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text(l("\(entry.plugin.name) 诊断详情", "\(entry.plugin.name) Diagnostics"))
                .font(.headline)
            if let health {
                LabeledContent(l("状态", "Status"), value: health.status.rawValue + (health.detail.isEmpty ? "" : " · \(health.detail)"))
                    .font(.caption)
            }
            Text(l("最近 stderr 输出（最多保留 32 行，不含会话正文）", "Recent stderr lines (bounded to 32 lines, no conversation text)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            ScrollView {
                if lines.isEmpty {
                    Text(l("暂无错误输出。", "No diagnostic output recorded."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                } else {
                    Text(lines.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
            }
            .frame(height: 200)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button(l("清空记录", "Clear")) { runtime.clearPluginDiagnostics(entry.id) }
                    .disabled(lines.isEmpty)
                Button(l("重新自检", "Re-inspect")) { runtime.pluginAction(entry.id, method: "inspect") }
                Spacer()
                Button(l("关闭", "Close")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 480)
    }
}

struct SelectedPetPreview: NSViewRepresentable {
    let runtime: CompanionRuntime
    let reduceMotion: Bool
    func makeNSView(context: Context) -> PetPreviewView {
        PetPreviewView(runtime: runtime)
    }
    func updateNSView(_ view: PetPreviewView, context: Context) {
        view.configure(reduceMotion: reduceMotion)
    }
    static func dismantleNSView(_ view: PetPreviewView, coordinator: ()) {
        view.stopAnimation()
    }
}

/// Keep the preview clock in AppKit: a frame must not invalidate the SwiftUI Form.
@MainActor final class PetPreviewView: NSView {
    private let pet: GraphicButton
    private let started = ProcessInfo.processInfo.systemUptime
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var reduceMotion = false
    var isAnimating: Bool { timer != nil }
    var animationElapsed: TimeInterval { pet.elapsed }
    var artworkPixelData: Data? { pet.artworkPixelData }

    init(runtime: CompanionRuntime) {
        pet = GraphicButton(kind: .pet, runtime: runtime)
        super.init(frame: .zero)
        pet.isEnabled = false
        pet.setAccessibilityRole(.image)
        addSubview(pet)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        pet.frame = bounds
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }
    func configure(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        pet.reducedMotion = reduceMotion
        pet.setAccessibilityLabel(pet.runtime.localized("当前桌宠形象预览", "Selected pet preview"))
        renderFrame()
        updateAnimation()
    }
    func stopAnimation() {
        timer?.invalidate(); timer = nil; timerInterval = 0
    }
    private func updateAnimation() {
        guard window != nil, !reduceMotion else { stopAnimation(); return }
        let authoredFPS = pet.runtime.appearancePose?.clips["idle"]?.fps ?? 24
        let fps = min(30, max(15, authoredFPS))
        let desiredInterval = 1.0 / fps
        if timer != nil && abs(timerInterval - desiredInterval) < 0.002 { return }
        timer?.invalidate()
        timerInterval = desiredInterval
        let clock = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.occlusionState.contains(.visible) == true,
                      !self.isHiddenOrHasHiddenAncestor, !self.visibleRect.isEmpty else { return }
                self.renderFrame()
            }
        }
        clock.tolerance = min(0.008, desiredInterval * 0.15)
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }
    private func renderFrame() {
        let elapsed = reduceMotion ? 0 : ProcessInfo.processInfo.systemUptime - started
        pet.elapsed = elapsed; pet.clipElapsed = elapsed
        pet.refreshPetArtwork()
    }
}
