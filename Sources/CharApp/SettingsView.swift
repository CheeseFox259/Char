import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CharCore
import CharPlatform

enum SettingsSectionID: String, CaseIterable, Identifiable {
    case general
    case appearance
    case audio
    case plugins
    case attention
    case `return`
    case performance

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintbrush.pointed.fill"
        case .audio: return "waveform"
        case .plugins: return "puzzlepiece.extension.fill"
        case .attention: return "sparkles.rectangle.stack.fill"
        case .return: return "arrow.uturn.backward.circle.fill"
        case .performance: return "gauge.with.dots.needle.33percent"
        }
    }

    @MainActor
    func title(_ runtime: CompanionRuntime) -> String {
        switch self {
        case .general: return runtime.localized("通用", "General")
        case .appearance: return runtime.localized("外观与预设", "Appearance")
        case .audio: return runtime.localized("音效与语音", "Audio & Voice")
        case .plugins: return runtime.localized("Agent 插件", "Agent Plugins")
        case .attention: return runtime.localized("注意力与魔法气泡", "Attention")
        case .return: return runtime.localized("回城与快捷键", "Return & Keys")
        case .performance: return runtime.localized("性能与诊断", "Diagnostics")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var runtime: CompanionRuntime
    @State private var dropTargeted = false

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    private var activeSection: SettingsSectionID {
        SettingsSectionID(rawValue: runtime.settings.selectedSettingsSection) ?? .appearance
    }

    private func selectSection(_ section: SettingsSectionID) {
        guard runtime.settings.selectedSettingsSection != section.rawValue else { return }
        runtime.settings.selectedSettingsSection = section.rawValue
        runtime.saveSettings()
    }

    private func sidebarBadge(for section: SettingsSectionID) -> (text: String, tint: Color)? {
        switch section {
        case .appearance:
            if runtime.devWatchState != .inactive {
                return (l("热重载", "Watch"), .purple)
            }
            if let pid = runtime.activePresetID,
               let preset = runtime.presets.first(where: { $0.id == pid }) {
                return (String(preset.name.prefix(8)), .accentColor)
            }
            let mixed = [AppearanceSlotKind.bubbles, .effects, .sounds, .behavior, .icon].contains {
                runtime.slotSelection[$0] != .followPet
            }
            if mixed { return (l("混搭", "Mix"), .accentColor) }
            return nil
        case .audio:
            if !runtime.settings.soundEnabled { return (l("静音", "Muted"), .secondary) }
            let customCount = runtime.resolvedSounds.customPools.count
            return customCount > 0 ? ("\(customCount)", .accentColor) : nil
        case .plugins:
            let enabled = runtime.pluginEntries.filter(\.enabled)
            let needsAttention = enabled.contains {
                if let h = runtime.pluginHealth[$0.id] { return h.status != .ready }
                return false
            }
            if needsAttention {
                return ("!", .orange)
            }
            return enabled.isEmpty ? nil : ("\(enabled.count)", .secondary)
        case .return:
            if let hold = runtime.snapshot.hold {
                return (hold.isPinned ? l("已钉住", "Pinned") : "Hold", hold.isPinned ? .accentColor : .green)
            }
            return nil
        case .performance:
            return runtime.performanceMonitor.enabled ? (l("采集中", "Live"), .green) : nil
        default:
            return nil
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebarPane
            Divider()
            detailPane
        }
        .frame(minWidth: 780, minHeight: 560)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                    .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down.on.square.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.accentColor)
                            Text(l("松开以导入外观模块包 (.charpet)、预设 (.charpreset) 或 Agent 插件 (.charintegration / .zip)",
                                   "Drop to import .charpet, .charpreset, or .charintegration (.zip)"))
                                .font(.headline)
                        }
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleFileDrop(providers)
        }
        .onChange(of: runtime.setupMessage) { newMessage in
            guard !newMessage.isEmpty,
                  let target = SettingsSectionID(rawValue: runtime.setupSection) else { return }
            selectSection(target)
        }
        .onChange(of: runtime.settings.filterSeconds) { _ in runtime.saveSettings() }
        .onChange(of: runtime.settings.graceSeconds) { _ in runtime.saveSettings() }
        .onDisappear { runtime.saveSettings() }
    }

    // MARK: - Left Sidebar Directory

    private var sidebarPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            // App Identity Header
            HStack(spacing: 10) {
                Image(nsImage: runtime.softwareIcon(maxPixels: 64))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Char").font(.headline)
                    Text(l("Agent 注意力与定制中心", "Attention & Customization"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider().padding(.horizontal, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sidebarGroup(l("系统", "SYSTEM"), items: [.general])
                    sidebarGroup(l("两大自定义生态", "ECOSYSTEMS"), items: [.appearance, .audio, .plugins])
                    sidebarGroup(l("路由与交互", "ROUTING & FLOW"), items: [.attention, .return])
                    sidebarGroup(l("诊断", "DIAGNOSTICS"), items: [.performance])
                }
                .padding(10)
            }

            Spacer(minLength: 0)
            Divider().padding(.horizontal, 10)

            // Quick Import & Drag-Drop Footer
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(l("支持直接拖入 .zip 包导入", "Drop .zip packages anywhere"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Button {
                        runtime.importAppearanceOrPresetGUI()
                    } label: {
                        Text(l("导入外观…", "Import Skin…"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)

                    Button {
                        runtime.importPlugin()
                    } label: {
                        Text(l("导入插件…", "Import Plugin…"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                }
            }
            .padding(12)
        }
        .frame(width: 218)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    @ViewBuilder
    private func sidebarGroup(_ header: String, items: [SettingsSectionID]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(header)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            ForEach(items) { section in
                let isSelected = activeSection == section
                let hasError = !runtime.setupMessage.isEmpty && runtime.setupSection == section.rawValue
                Button {
                    selectSection(section)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                            .frame(width: 18)
                        Text(section.title(runtime))
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if hasError {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(isSelected ? Color.white : Color.red)
                        } else if let badge = sidebarBadge(for: section) {
                            Text(badge.text)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    isSelected ? Color.white.opacity(0.24) : badge.tint.opacity(0.15),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? Color.white : badge.tint)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isSelected ? Color.accentColor : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Right Detail Workspace

    @ViewBuilder
    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Section Title + Inline Error Banner
            HStack {
                Label(activeSection.title(runtime), systemImage: activeSection.symbol)
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if !runtime.setupMessage.isEmpty && runtime.setupSection == activeSection.rawValue {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(runtime.setupMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        runtime.setupMessage = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l("关闭提示", "Dismiss message"))
                }
                .padding(10)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            Divider()

            // Appearance manages its own Sticky Top Stage + internal ScrollView; other tabs scroll cleanly.
            switch activeSection {
            case .appearance:
                AppearanceSettingsView(runtime: runtime)
            case .audio:
                ScrollView {
                    AudioSettingsView(runtime: runtime)
                        .padding(20)
                }
            case .plugins:
                ScrollView {
                    PluginSettingsView(runtime: runtime)
                        .padding(20)
                }
            case .general:
                ScrollView {
                    generalPage
                        .padding(20)
                }
            case .attention:
                ScrollView {
                    attentionPage
                        .padding(20)
                }
            case .return:
                ScrollView {
                    returnAndShortcutsPage
                        .padding(20)
                }
            case .performance:
                ScrollView {
                    performancePage
                        .padding(20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - General Page

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: l("语言与系统启动", "Language & Startup"), symbol: "macwindow") {
                HStack {
                    Text(l("界面语言", "Language"))
                    Spacer()
                    Picker("", selection: Binding(get: { runtime.settings.language }, set: runtime.setLanguage)) {
                        Text("中文").tag(AppLanguage.chinese)
                        Text("English").tag(AppLanguage.english)
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
                Divider()
                Toggle(l("登录 macOS 时自动启动 Char", "Launch Char at login"), isOn: Binding(
                    get: { runtime.settings.launchAtLogin },
                    set: runtime.setLogin
                ))
                .disabled(runtime.demo || !runtime.canManageLoginAtLogin)

                HStack {
                    Text(l("当前启动项状态", "Login item status")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(runtime.loginStatus).font(.caption).foregroundStyle(.secondary)
                }
                if let failure = runtime.loginFailure {
                    Text(failure.message(language: runtime.settings.language))
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            settingsCard(title: l("生态快捷入口", "Customization Shortcuts"), symbol: "sparkles") {
                Text(l("Char 的所有桌宠形象、气泡皮肤、粒子特效、8 事件随机语音池与 Agent 工作端插件均支持免编译热导入（目录或 .zip 压缩包），直接拖入本设置窗口即可完成安装。",
                       "All pet skins, bubble styles, particles, 8-event random voice pools, and Agent plugins support zero-compile hot import (.zip or folder). Drop packages anywhere into this window."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(l("前往外观与预设工作台 →", "Open Appearance Studio →")) { selectSection(.appearance) }
                    Button(l("前往音效与语音工作台 →", "Open Audio Studio →")) { selectSection(.audio) }
                    Button(l("管理 Agent 插件 →", "Manage Agent Plugins →")) { selectSection(.plugins) }
                }
            }
        }
    }

    // MARK: - Attention & Magic Bubble Page

    private func sample(_ group: AttentionPresentationGroup, past: Bool = false) -> some View {
        let color: NSColor = group == .interaction ? .systemBlue : group == .issue ? .systemOrange : .systemGreen
        return Image(nsImage: AttentionArtwork.sample(group: group, past: past, color: color))
            .accessibilityLabel(past ? l("已恢复", "Resumed") : runtime.localizedTitle(group))
    }

    private var attentionPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: l("魔法气泡（就地回答与审批）", "Magic Bubble (Inline Feedback)"), symbol: "text.bubble.fill") {
                Toggle(l("启用魔法气泡", "Enable Magic Bubble"), isOn: $runtime.settings.inlineFeedbackEnabled)
                    .onChange(of: runtime.settings.inlineFeedbackEnabled) { _ in runtime.saveSettings() }
                Text(l("默认开启：点击支持就地反馈的 Agent 气泡时，直接在圆角魔法气泡内展开当前工具审批、单选/多选问卷或短回复；若点击「进入 Agent」、直接切回原终端或关闭此开关，所有阻塞式 CLI Hook 均会立即（0ms）交回原终端提示。关闭窗口不保留未提交输入。",
                       "Enabled by default: expands verified current approvals, questionnaires, or short replies directly inside the bubble. Clicking Open Agent, focusing the terminal, or disabling this toggle immediately hands blocking CLI hooks back to the native prompt."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l("停顿过滤时间（秒）", "Stop filter threshold (seconds)"))
                        Text(l("过滤极短的工具衔接闪烁；有实时在途审批/提问时自动跳过等待立即亮泡。", "Filters brief tool transitions; verified live approvals/questions bypass the filter immediately."))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField(l("秒", "Seconds"), value: $runtime.settings.filterSeconds, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 76)
                        .accessibilityLabel(l("停顿过滤，秒", "Stop filter, seconds"))
                }
            }

            settingsCard(title: l("分级免打扰与提醒投递策略", "Graded Do-Not-Disturb & Delivery"), symbol: "bell.badge.fill") {
                ForEach(AttentionPresentationGroup.allCases, id: \.self) { group in
                    HStack(spacing: 10) {
                        sample(group)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(runtime.localizedTitle(group)).font(.subheadline.weight(.medium))
                            Text(groupDescription(group)).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding<AttentionDeliveryMode>(
                            get: { runtime.settings.deliveryMode(for: group) },
                            set: { mode in
                                if mode == .standard {
                                    runtime.settings.groupPolicies.removeValue(forKey: group.rawValue)
                                } else {
                                    runtime.settings.groupPolicies[group.rawValue] = mode
                                }
                                runtime.saveSettings()
                            }
                        )) {
                            Text(l("标准提醒（发声+放大）", "Standard (sound + grow)")).tag(AttentionDeliveryMode.standard)
                            Text(l("静音放大", "Silent growth")).tag(AttentionDeliveryMode.silent)
                            Text(l("仅静默亮泡", "Quiet badge")).tag(AttentionDeliveryMode.quietBadge)
                        }
                        .labelsHidden()
                        .frame(width: 170)

                        Button(l("试听", "Preview")) {
                            runtime.previewAttentionSound(group)
                        }
                        .controlSize(.small)
                        .disabled(!runtime.settings.soundEnabled || runtime.demo)
                    }
                    if group != AttentionPresentationGroup.allCases.last {
                        Divider()
                    }
                }

                HStack {
                    HStack(spacing: 6) {
                        sample(.interaction, past: true)
                        Text(l("已恢复状态：Agent 已继续运行，保留可点击入口但停止放大和重复提醒。", "Resumed: Agent continued running; keeps clickable entry without growth or repeat alerts."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(l("在「音效与语音」中定制提示音 →", "Customize sounds in Audio Studio →")) {
                        selectSection(.audio)
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }
        }
    }

    private func groupDescription(_ group: AttentionPresentationGroup) -> String {
        switch group {
        case .interaction: return l("Agent 正在等待你的审批授权或回答提问", "Agent is waiting for tool approval or question reply")
        case .issue: return l("执行失败、触发速率限制或上下文窗口耗尽", "Failure, rate limit, or context window exhausted")
        case .ended: return l("当前一轮对话回复结束（高频时建议设为仅静默亮泡）", "Current turn completed (Quiet badge recommended for high volume)")
        }
    }

    // MARK: - Return & Shortcuts Page (Includes Precise Return Enhancers!)

    private var vscodeExtensionConnected: Bool {
        let dir = URL(fileURLWithPath: "/tmp/char-vscode-\(getuid())", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.contains { $0.lastPathComponent.hasPrefix("bridge-") && $0.pathExtension == "sock" }
    }

    private var returnAndShortcutsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: l("回城锚点与 Ctrl+B 快捷键", "Return Origin & Ctrl+B"), symbol: "arrow.uturn.backward.circle") {
                HStack {
                    Text(l("返回起点记录策略", "Return origin policy"))
                    Spacer()
                    Picker("", selection: $runtime.settings.originPolicy) {
                        Text(l("首次起点（连续切多个 Agent 仍回原工作处）", "First origin")).tag(CharSettings.OriginPolicy.original)
                        Text(l("最近起点（每次点击前更新）", "Latest origin")).tag(CharSettings.OriginPolicy.latest)
                        Text(l("不记录起点", "Disabled")).tag(CharSettings.OriginPolicy.disabled)
                    }
                    .labelsHidden()
                    .frame(width: 280)
                    .onChange(of: runtime.settings.originPolicy) { _ in runtime.saveSettings() }
                }
                Toggle(l("允许通用应用级回城（对微信、浏览器、文档等全系统任意存活应用自动生效）",
                         "Allow universal application origins (works automatically for any live macOS app)"),
                       isOn: $runtime.settings.applicationOrigins)
                    .onChange(of: runtime.settings.applicationOrigins) { _ in runtime.saveSettings() }
                HStack {
                    Text(l("离开 Agent 后的 Hold 宽限期（秒）", "Hold grace period after leaving Agent (seconds)"))
                    Spacer()
                    TextField(l("秒", "Seconds"), value: $runtime.settings.graceSeconds, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 76)
                }
                Divider()
                HStack {
                    if let hold = runtime.snapshot.hold {
                        Label(
                            hold.isPinned
                                ? l("当前起点已钉住（跨轮次回城持久保留）", "Active origin pinned (persists across returns)")
                                : l("当前存在活动返回锚点（可钉住为固定基地）", "Active return origin held"),
                            systemImage: hold.isPinned ? "pin.fill" : "pin"
                        )
                        .font(.caption)
                        Spacer()
                        Button(hold.isPinned ? l("解除钉住", "Unpin") : l("钉住起点", "Pin origin")) {
                            runtime.togglePinOrigin()
                        }
                        .controlSize(.small)
                        Button(l("清除 Hold", "End Hold")) { runtime.endHold() }
                            .controlSize(.small)
                    } else {
                        Text(l("当前无 Hold 锚点。可从状态栏、桌宠右键菜单或快速指挥环（P 键）随时钉住当前窗口。",
                               "No active Hold. Pin any frontmost workspace from the menu bar, pet context menu, or Quick Command Ring (P)."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                HStack {
                    Text(runtime.homeShortcutStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(l("重试 Ctrl+B 注册", "Retry Ctrl+B")) { runtime.retryHomeShortcut() }
                        .controlSize(.small)
                        .disabled(runtime.snapshot.hold == nil)
                }
            }

            settingsCard(title: l("快速指挥环（Ctrl+Shift+B）", "Quick Command Ring (Ctrl+Shift+B)"), symbol: "command.circle.fill") {
                Toggle(l("启用全局快速指挥环快捷键", "Enable Quick Command Ring shortcut"), isOn: $runtime.settings.quickCommandEnabled)
                    .onChange(of: runtime.settings.quickCommandEnabled) { _ in runtime.saveSettings() }
                HStack {
                    Text(runtime.quickCommandShortcutStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(l("立即打开指挥环", "Open Ring")) { runtime.toggleQuickCommand() }
                        .controlSize(.small)
                    Button(l("重试快捷键", "Retry shortcut")) { runtime.retryQuickCommandShortcut() }
                        .controlSize(.small)
                        .disabled(!runtime.settings.quickCommandEnabled)
                }
            }

            settingsCard(title: l("精准回城增强与系统权限（非 Agent 工作宿主）", "Precise Return Enhancers & Permissions"), symbol: "scope") {
                Text(l("普通 macOS 应用默认使用零配置「应用级回城」；开启下方增强后，从浏览器或编辑器点击气泡切去 Agent 再回城时，可精确切回离开前的具体标签页。",
                       "All macOS apps get zero-config application return automatically. Enable enhancers below to return to the exact browser or editor tab you left."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                // Accessibility
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l("macOS 辅助功能权限", "macOS Accessibility")).font(.subheadline.weight(.medium))
                        Text(runtime.accessibilityStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(l("授权辅助功能…", "Authorize…")) { runtime.requestAccessibility() }
                        .controlSize(.small)
                        .disabled(runtime.demo)
                }

                Divider()

                // Tabbit Browser Exact Tab Return
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(l("Tabbit 浏览器：精准标签页回城", "Tabbit Browser: Exact Tab Return"),
                           isOn: $runtime.settings.preciseTabbitReturnEnabled)
                        .onChange(of: runtime.settings.preciseTabbitReturnEnabled) { _ in runtime.saveSettings() }
                    HStack {
                        Text(l("自动化授权状态：\(runtime.automationStatus)（仅读取不透明 Tab ID，不读取网址或正文）",
                               "Automation: \(runtime.automationStatus) (opaque tab IDs only; never reads URLs or page content)"))
                            .font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button(l("授权 Tabbit 自动化…", "Authorize Tabbit…")) { runtime.requestAutomation() }
                            .controlSize(.small)
                            .disabled(runtime.demo || !runtime.settings.preciseTabbitReturnEnabled)
                    }
                }

                Divider()

                // VS Code Exact Editor Tab / Terminal Return
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(l("VS Code：精准编辑器标签与终端回城", "VS Code: Exact Editor Tab & Terminal Return"),
                           isOn: $runtime.settings.preciseVSCodeReturnEnabled)
                        .onChange(of: runtime.settings.preciseVSCodeReturnEnabled) { _ in runtime.saveSettings() }
                    HStack {
                        Circle()
                            .fill(vscodeExtensionConnected ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 7, height: 7)
                        Text(vscodeExtensionConnected
                             ? l("已检测到活跃的 VS Code Char 桥接套接字", "Active VS Code Char socket bridge detected")
                             : l("未检测到运行中的 VS Code 桥接扩展（未安装扩展时自动降级为应用级回城）", "No active VS Code bridge socket (falls back to application return)"))
                            .font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button(l("刷新状态", "Refresh")) { runtime.refreshStatus() }
                            .controlSize(.small)
                    }
                }

                Divider()

                HStack(spacing: 14) {
                    Label(l("准确回城", "Exact"), systemImage: NavigationPresentation.exactSymbol)
                    Label(l("应用级回城", "App fallback"), systemImage: NavigationPresentation.applicationSymbol)
                    Label(l("目标已关闭", "Unavailable"), systemImage: NavigationPresentation.unavailableSymbol)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Performance & Diagnostics Page

    private var performancePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsCard(title: l("进程与外观解码缓存实时仪表盘", "Process & Appearance Cache Telemetry"), symbol: "speedometer") {
                PerformanceSettingsView(runtime: runtime, monitor: runtime.performanceMonitor)
            }
            settingsCard(title: l("桌宠呈现时间线追踪", "Companion Presentation Timeline"), symbol: "waveform.path.ecg") {
                Toggle(l("记录桌宠通知与空间切换时间线", "Record companion notification & Space timeline"), isOn: $runtime.presentationTracing)
                Text(l("仅记录窗口可见性、Space 变化和拖动状态，绝不记录任何会话正文。Char 重启后自动关闭。",
                       "Records window visibility, Space transitions, and drag state only; never logs conversation text. Resets on restart."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(l("在 Finder 中显示记录文件", "Reveal trace in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([runtime.presentationTraceURL])
                }
                .controlSize(.small)
                .disabled(runtime.presentationTraceCount == 0)
            }
        }
    }

    // MARK: - Shared Card Builder & Drop Handler

    @ViewBuilder
    private func settingsCard<Content: View>(title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = {
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    if let url = item as? URL { return url }
                    return nil
                }()
                guard let url = resolvedURL else { return }
                Task { @MainActor in
                    _ = runtime.handleDroppedPackageURLs([url])
                }
            }
        }
        return true
    }
}
