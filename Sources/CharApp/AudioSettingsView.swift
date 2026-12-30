import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CharCore
import CharPlatform

struct AudioSettingsView: View {
    @ObservedObject var runtime: CompanionRuntime
    @State private var dropTargetBinding: String?

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    private struct AudioEventSpec: Identifiable {
        let key: String
        let symbol: String
        let zhTitle: String
        let enTitle: String
        let zhDetail: String
        let enDetail: String
        var id: String { key }
    }

    private let attentionEvents: [AudioEventSpec] = [
        AudioEventSpec(key: "interaction", symbol: "questionmark.bubble.fill",
                       zhTitle: "需关注（提问与审批）", enTitle: "Needs Attention (Question / Approval)",
                       zhDetail: "Agent 等待审批授权或提问回答时触发", enDetail: "Played when an Agent awaits approval or question input"),
        AudioEventSpec(key: "issue", symbol: "exclamationmark.triangle.fill",
                       zhTitle: "异常与问题", enTitle: "Issue / Rate Limit / Failure",
                       zhDetail: "执行报错、触发限流或上下文耗尽时触发", enDetail: "Played on execution failure, rate limit, or context overflow"),
        AudioEventSpec(key: "ended", symbol: "checkmark.circle.fill",
                       zhTitle: "轮次回复结束", enTitle: "Turn Ended",
                       zhDetail: "后台会话完成当前轮次回复且处于标准提醒策略时触发", enDetail: "Played when a background turn finishes under Standard delivery"),
    ]

    private let interactionEvents: [AudioEventSpec] = [
        AudioEventSpec(key: "petClick", symbol: "hand.tap.fill",
                       zhTitle: "点击桌宠", enTitle: "Pet Click",
                       zhDetail: "左键点击桌宠互动（可配置多条角色语音随机播放）", enDetail: "Left-clicking the companion (supports multi-clip random voice pool)"),
        AudioEventSpec(key: "returnHome", symbol: "arrow.uturn.backward.circle.fill",
                       zhTitle: "触发回城", enTitle: "Return Home",
                       zhDetail: "点击桌宠或按 Ctrl+B 回城到原工作窗口时播放", enDetail: "Returning to the held workspace via pet click or Ctrl+B"),
        AudioEventSpec(key: "bubbleClick", symbol: "bubble.left.and.bubble.right.fill",
                       zhTitle: "点击注意力气泡", enTitle: "Bubble Click",
                       zhDetail: "点击工作端气泡展开或跳转时播放（默认静默，按需开启）", enDetail: "Clicking an attention bubble (silent unless bound)"),
        AudioEventSpec(key: "panelOpen", symbol: "rectangle.expand.vertical",
                       zhTitle: "展开面板", enTitle: "Panel Open",
                       zhDetail: "打开交互面板时播放", enDetail: "Opening an interactive companion panel"),
        AudioEventSpec(key: "hoverEnter", symbol: "cursorarrow.motionlines",
                       zhTitle: "鼠标悬停桌宠", enTitle: "Pet Hover Enter",
                       zhDetail: "光标移入桌宠时播放轻柔互动音", enDetail: "Cursor entering the companion"),
    ]

    private var soundCapablePackages: [PetSkinManifest] {
        runtime.skins.filter { $0.id != PetSkinStore.defaultID && $0.providedSlots.contains(.sounds) }
    }

    private var currentSoundSlotKey: String {
        switch runtime.slotSelection[.sounds] {
        case .followPet: return "__follow__"
        case .defaultBuiltIn: return "__builtin__"
        case let .package(id, _): return id
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            masterAudioHeaderCard
            eventGroupCard(title: l("Agent 注意力提醒音效（3 类）", "Agent Attention Alert Sounds"), symbol: "bell.and.waves.left.and.right.fill", specs: attentionEvents)
            eventGroupCard(title: l("桌宠互动与回城语音池（5 类）", "Companion & Return Voice Pools"), symbol: "person.wave.2.fill", specs: interactionEvents)
        }
    }

    // MARK: - Master Audio Controls & Zero-Code Sound Pack Export

    private var masterAudioHeaderCard: some View {
        let snd = runtime.resolvedSounds
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Toggle(l("启用全局声音播放", "Enable All Sounds"), isOn: $runtime.settings.soundEnabled)
                    .font(.headline)
                    .onChange(of: runtime.settings.soundEnabled) { _ in runtime.saveSettings() }
                Spacer()
                if runtime.appearanceOverrides.hasSoundOverrides {
                    Button(l("重置全部音效微调", "Reset Audio Overrides")) {
                        runtime.resetAppearanceOverrides(group: "sounds")
                    }
                    .controlSize(.small)
                }
                Button {
                    let base = runtime.skins.first(where: { $0.id == runtime.selectedSkinID })?.name ?? "Custom"
                    runtime.exportAppearanceModuleGUI(kind: .sounds, defaultName: "\(base) Voice Pack")
                } label: {
                    Label(l("导出为纯音效包 (.charpet.zip)…", "Export Sound Pack (.zip)…"), systemImage: "square.and.arrow.up")
                }
                .controlSize(.small)
                .disabled(snd.sounds.isEmpty && snd.customPools.isEmpty)
            }

            HStack(spacing: 16) {
                Text(l("音效槽位来源", "Sound Slot Source")).font(.subheadline)
                Picker("", selection: Binding<String>(
                    get: { currentSoundSlotKey },
                    set: { key in
                        if key == "__follow__" { runtime.setSlotSource(.sounds, source: .followPet) }
                        else if key == "__builtin__" { runtime.setSlotSource(.sounds, source: .defaultBuiltIn) }
                        else {
                            let defTheme = runtime.skins.first { $0.id == key }?.defaultTheme
                            runtime.setSlotSource(.sounds, source: .package(id: key, theme: defTheme))
                        }
                    }
                )) {
                    Text(l("跟随主桌宠形象", "Follow Primary Pet")).tag("__follow__")
                    Text(l("宿主系统默认音", "Host System Default")).tag("__builtin__")
                    ForEach(soundCapablePackages, id: \.id) { pkg in
                        Text(pkg.name).tag(pkg.id)
                    }
                }
                .labelsHidden()
                .frame(width: 210)

                Spacer()

                Text(l("总音量倍率", "Master Volume")).font(.subheadline)
                Slider(value: Binding(
                    get: { snd.masterVolume },
                    set: { val in runtime.updateAppearanceOverrides { $0.masterVolume = val } }
                ), in: 0...1.5, step: 0.05)
                .frame(width: 140)
                Text("\(Int(round(snd.masterVolume * 100)))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 44, alignment: .trailing)
            }

            Text(l("可将单个或多个本地音频（WAV / MP3 / M4A / AIFF / FLAC / CAF，≤60 秒）直接拖入下方任意事件卡片组成随机语音池；保存外观预设并导出 .charpreset.zip 时会自动内嵌全部自定义音频。",
                   "Drop one or multiple audio files onto any event below to create a random voice pool. Saving and exporting a .charpreset.zip automatically bundles all custom audio files."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Event Group Matrix

    @ViewBuilder
    private func eventGroupCard(title: String, symbol: String, specs: [AudioEventSpec]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
            VStack(spacing: 10) {
                ForEach(specs) { spec in
                    audioEventRow(spec)
                }
            }
        }
    }

    @ViewBuilder
    private func audioEventRow(_ spec: AudioEventSpec) -> some View {
        let snd = runtime.resolvedSounds
        let isEnabled = !snd.mutedBindings.contains(spec.key)
        let customPool = snd.customPools[spec.key] ?? []
        let eventVol = snd.eventVolumes[spec.key] ?? 1.0
        let isTargeted = dropTargetBinding == spec.key

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { isEnabled },
                    set: { enabled in
                        runtime.updateAppearanceOverrides {
                            var muted = $0.mutedSoundBindings ?? []
                            if enabled { muted.remove(spec.key) } else { muted.insert(spec.key) }
                            $0.mutedSoundBindings = muted.isEmpty ? nil : muted
                        }
                    }
                ))
                .labelsHidden()
                .help(l("启用或静音此事件音效", "Enable or mute this sound event"))

                Image(systemName: spec.symbol)
                    .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(l(spec.zhTitle, spec.enTitle))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isEnabled ? .primary : .secondary)
                        sourceBadge(for: spec.key, customPool: customPool, soundConfig: snd)
                    }
                    Text(l(spec.zhDetail, spec.enDetail))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                // Per-event volume multiplier
                HStack(spacing: 4) {
                    Image(systemName: "speaker.wave.2")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { eventVol },
                        set: { v in
                            runtime.updateAppearanceOverrides {
                                var vols = $0.eventVolumes ?? [:]
                                if abs(v - 1.0) < 0.02 { vols.removeValue(forKey: spec.key) }
                                else { vols[spec.key] = v }
                                $0.eventVolumes = vols.isEmpty ? nil : vols
                            }
                        }
                    ), in: 0.2...1.5, step: 0.05)
                    .frame(width: 82)
                    .disabled(!isEnabled)
                    Text("\(Int(round(eventVol * 100)))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }

                Button(l("试听", "Preview")) {
                    runtime.previewUnifiedSoundBinding(spec.key)
                }
                .controlSize(.small)
                .disabled(!runtime.settings.soundEnabled || !isEnabled || runtime.demo)

                Button(customPool.isEmpty ? l("选音频…", "Choose…") : l("追加语音…", "Add…")) {
                    runtime.chooseCustomSoundPoolGUI(for: spec.key, appending: !customPool.isEmpty)
                }
                .controlSize(.small)
                .disabled(runtime.demo)

                if !customPool.isEmpty {
                    Button(l("恢复默认", "Reset")) {
                        runtime.clearCustomSoundPool(for: spec.key)
                    }
                    .controlSize(.small)
                }
            }

            if !customPool.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(customPool.enumerated()), id: \.offset) { idx, path in
                            HStack(spacing: 4) {
                                Image(systemName: "music.note")
                                    .font(.system(size: 10))
                                Text(cleanAudioDisplayName(path))
                                    .font(.caption2)
                                    .lineLimit(1)
                                Button {
                                    runtime.removeCustomSoundFile(for: spec.key, at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(11)
        .background(
            isTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 9)
        )
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { dropTargetBinding == spec.key },
            set: { targeted in dropTargetBinding = targeted ? spec.key : (dropTargetBinding == spec.key ? nil : dropTargetBinding) }
        )) { providers in
            handleAudioDrop(providers, for: spec.key, appending: !customPool.isEmpty)
        }
    }

    @ViewBuilder
    private func sourceBadge(for key: String, customPool: [String], soundConfig: ResolvedSoundAppearance) -> some View {
        if !customPool.isEmpty {
            Text(customPool.count > 1 ? l("自定义随机池 (\(customPool.count))", "Custom Pool (\(customPool.count))") : l("自定义音频", "Custom Audio"))
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(Color.accentColor)
        } else {
            let fallbackMap = ["petClick": "click", "returnHome": "return", "hoverEnter": "hoverEnter", "panelOpen": "panelOpen"]
            let boundID = soundConfig.soundBindings[key]
                ?? (AttentionPresentationGroup(rawValue: key) != nil ? "notification" : fallbackMap[key])
            if let id = boundID, let entry = soundConfig.sounds[id] {
                let pkgName = runtime.skins.first(where: { $0.id == soundConfig.packageID })?.name ?? soundConfig.packageID
                let countText = entry.files.count > 1 ? " · \(entry.files.count)" : ""
                Text("\(pkgName)\(countText)")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .foregroundStyle(.secondary)
            } else {
                let isAttention = AttentionPresentationGroup(rawValue: key) != nil
                Text(isAttention ? l("系统提示音", "System Ping") : l("默认无声", "Silent by default"))
                    .font(.system(size: 10))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func cleanAudioDisplayName(_ path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        // Strip leading 8-char UUID prefix if staged in CustomAudio/
        if name.count > 10, name[name.index(name.startIndex, offsetBy: 8)] == "-" {
            return String(name.dropFirst(9))
        }
        return name
    }

    private func handleAudioDrop(_ providers: [NSItemProvider], for binding: String, appending: Bool) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = {
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    if let u = item as? URL { return u }
                    return nil
                }()
                guard let url else { return }
                Task { @MainActor in
                    _ = runtime.importCustomSoundFiles(for: binding, urls: [url], appending: true)
                }
            }
        }
        return true
    }
}
