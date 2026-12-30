import AppKit
import SwiftUI
import CharCore
import CharPlatform

struct AppearanceSettingsView: View {
    @ObservedObject var runtime: CompanionRuntime
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum SubTab: String, CaseIterable, Identifiable {
        case presets
        case slots
        case tuning
        case creator
        var id: String { rawValue }
    }

    @State private var activeTab: SubTab = .presets
    @State private var presetSheetMode: PresetNameSheetMode?

    private enum PresetNameSheetMode: Identifiable {
        case create(defaultName: String)
        case rename(id: String, currentName: String)
        var id: String {
            switch self {
            case .create: return "create"
            case let .rename(id, _): return "rename-\(id)"
            }
        }
    }

    private func l(_ zh: String, _ en: String) -> String { runtime.localized(zh, en) }

    private var petCapableSkins: [PetSkinManifest] {
        runtime.skins.filter { $0.id == PetSkinStore.defaultID || $0.modules.pet != nil }
    }

    private var selectedPetManifest: PetSkinManifest? {
        runtime.skins.first { $0.id == runtime.selectedSkinID }
    }

    private var hasSecondarySlotCustomizations: Bool {
        [AppearanceSlotKind.bubbles, .effects, .sounds, .behavior, .icon].contains {
            runtime.slotSelection[$0] != .followPet
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1. Sticky Interactive Stage Preview (Never scrolls out of view!)
            stickyPreviewStage
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // 2. Sub-Tab Selector Bar
            HStack(spacing: 8) {
                subTabButton(.presets, title: l("预设与布局", "Presets & Layout"), symbol: "square.grid.2x2.fill", badge: runtime.isActivePresetModified ? l("已改", "Edited") : nil)
                subTabButton(.slots, title: l("六槽位混搭", "6-Slot Mix"), symbol: "square.stack.3d.up.fill", badge: hasSecondarySlotCustomizations ? l("混搭", "Mix") : nil)
                subTabButton(.tuning, title: l("视觉与气泡微调", "Visual Tuning"), symbol: "slider.horizontal.3", badge: !runtime.appearanceOverrides.isEmpty ? l("已调", "Tuned") : nil)
                subTabButton(.creator, title: l("模块包与创作者", "Packages & Creator"), symbol: "hammer.fill", badge: runtime.devWatchState != .inactive ? l("热重载", "Watch") : nil)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.02))

            Divider()

            // 3. Independent Scrollable Workspace Below Sticky Stage
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch activeTab {
                    case .presets:
                        presetsAndLayoutWorkspace
                    case .slots:
                        modularSlotsWorkspace
                    case .tuning:
                        fineTuningWorkspace
                    case .creator:
                        packagesAndCreatorWorkspace
                    }
                }
                .padding(20)
            }
        }
        .sheet(item: $presetSheetMode) { mode in
            PresetNameSheet(
                runtime: runtime,
                title: {
                    switch mode {
                    case .create: return l("保存当前外观组合为预设", "Save Current Appearance as Preset")
                    case .rename: return l("重命名预设", "Rename Preset")
                    }
                }(),
                initialName: {
                    switch mode {
                    case let .create(name): return name
                    case let .rename(_, name): return name
                    }
                }(),
                onCommit: { newName in
                    switch mode {
                    case .create:
                        _ = runtime.saveCurrentAsPreset(name: newName)
                    case let .rename(id, _):
                        runtime.renamePreset(id, newName: newName)
                    }
                    presetSheetMode = nil
                },
                onCancel: { presetSheetMode = nil }
            )
        }
    }

    @ViewBuilder
    private func subTabButton(_ tab: SubTab, title: String, symbol: String, badge: String?) -> some View {
        let selected = activeTab == tab
        Button {
            activeTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.caption)
                Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                if let badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(selected ? Color.white.opacity(0.25) : Color.accentColor.opacity(0.16), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(selected ? Color.accentColor : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Sticky Interactive Preview Stage

    private var stickyPreviewStage: some View {
        HStack(spacing: 16) {
            // Live Pet Canvas + Optional Creator Anchor & Edge Inset Overlay Guides
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.05))
                SelectedPetPreview(runtime: runtime, reduceMotion: reduceMotion)
                    .frame(width: 84, height: 84)
                if runtime.creatorShowGuides {
                    creatorGuidesOverlay
                        .frame(width: 84, height: 84)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 96, height: 96)

            // Live Bubble Palette & App Icon Stage Preview
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(selectedPetManifest?.name ?? "Char")
                        .font(.subheadline.weight(.semibold))
                    if !runtime.selectedThemeID.isEmpty,
                       let themeName = selectedPetManifest?.themes?[runtime.selectedThemeID]?.name {
                        Text(themeName)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                }

                // Live Bubble Swatches reflecting resolvedBubbles.statusColors + custom shell
                HStack(spacing: 8) {
                    liveBubbleChip(key: "interaction", fallback: .systemBlue, symbol: "questionmark", label: l("需关注", "Ask"))
                    liveBubbleChip(key: "issue", fallback: .systemOrange, symbol: "exclamationmark", label: l("问题", "Issue"))
                    liveBubbleChip(key: "ended", fallback: .systemGreen, symbol: "checkmark", label: l("结束", "Done"))
                    liveBubbleChip(key: "running", fallback: .systemMint, symbol: "ellipsis", label: l("运行", "Run"))
                    Divider().frame(height: 24)
                    HStack(spacing: 5) {
                        Image(nsImage: runtime.softwareIcon(maxPixels: 96))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 28, height: 28)
                        Text(l("图标", "Icon")).font(.caption2).foregroundStyle(.secondary)
                    }
                }

                // Quick Placement Switcher right on the Stage!
                HStack(spacing: 4) {
                    Text(l("位置:", "Edge:")).font(.caption2).foregroundStyle(.secondary)
                    ForEach([(PetPlacement.desktop, l("桌面", "Free")),
                             (.left, l("左", "L")), (.right, l("右", "R")),
                             (.top, l("上", "T")), (.bottom, l("下", "B"))], id: \.0) { place, label in
                        let isCurrent = runtime.petPlacement == place
                        Button(label) {
                            runtime.setPlacement(place)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(isCurrent ? Color.accentColor : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(isCurrent ? Color.white : Color.primary)
                    }
                }
            }

            Spacer(minLength: 4)

            // Interactive Stage Action Triggers (Test animations, particles & creator guides live!)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 6) {
                    Button(l("试发点击", "Test Click")) {
                        runtime.panel?.surface.pressFeedback()
                        runtime.appearanceEvent("click", state: "pet")
                    }
                    .controlSize(.small)
                    Button(l("试发回城", "Test Return")) {
                        runtime.panel?.surface.returnFeedback()
                        runtime.appearanceEvent("return")
                    }
                    .controlSize(.small)
                }
                Toggle(l("显示锚点/裁切线", "Creator Guides"), isOn: $runtime.creatorShowGuides)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 11))
    }

    private var creatorGuidesOverlay: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let anchor = runtime.appearancePose?.anchor ?? PetSkinAnchor(x: 0.5, y: 0.5)
            let ax = CGFloat(anchor.x) * w
            let ay = CGFloat(anchor.y) * h
            let insetFrac = CGFloat(runtime.appearanceBehavior?.edgeInset ?? (8.0 / max(36, runtime.petSize)))

            ZStack {
                // Canvas Border
                Rectangle()
                    .strokeBorder(Color.cyan.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                // Edge Inset Crop Line when docked to an edge
                if runtime.petPlacement != .desktop {
                    Path { p in
                        switch runtime.petPlacement {
                        case .left:
                            let x = insetFrac * w
                            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        case .right:
                            let x = w - insetFrac * w
                            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        case .top:
                            let y = insetFrac * h
                            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                        case .bottom:
                            let y = h - insetFrac * h
                            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                        case .desktop:
                            break
                        }
                    }
                    .stroke(Color.orange, lineWidth: 1.5)
                }

                // Anchor Crosshair
                Path { p in
                    p.move(to: CGPoint(x: ax - 8, y: ay)); p.addLine(to: CGPoint(x: ax + 8, y: ay))
                    p.move(to: CGPoint(x: ax, y: ay - 8)); p.addLine(to: CGPoint(x: ax, y: ay + 8))
                }
                .stroke(Color.pink, lineWidth: 1.5)
                Circle()
                    .strokeBorder(Color.pink, lineWidth: 1.2)
                    .frame(width: 8, height: 8)
                    .position(x: ax, y: ay)
            }
        }
    }

    @ViewBuilder
    private func liveBubbleChip(key: String, fallback: NSColor, symbol: String, label: String) -> some View {
        let bubbles = runtime.resolvedBubbles
        let tint = Color(nsColor: runtime.appearanceColor(bubbles.statusColors[key], fallback: fallback))
        VStack(spacing: 2) {
            ZStack {
                if let shellRef = bubbles.shell, let shellImg = runtime.appearanceAsset(shellRef, maxPixels: 64) {
                    Image(nsImage: shellImg)
                        .resizable()
                        .frame(width: 26, height: 26)
                } else {
                    Circle()
                        .fill(.regularMaterial)
                        .frame(width: 26, height: 26)
                }
                Circle()
                    .strokeBorder(tint, lineWidth: 2)
                    .frame(width: 26, height: 26)
                Image(systemName: symbol)
                    .font(.system(size: CGFloat(max(8, min(12, bubbles.fontSize))), weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }

    // MARK: - Sub-Tab 1: Presets & Layout

    private var presetsAndLayoutWorkspace: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Presets Gallery Card
            card(title: l("外观预设库（一键切换与自包含分享）", "Appearance Presets"), symbol: "bookmark.square.fill") {
                HStack(spacing: 8) {
                    Button {
                        let baseName = selectedPetManifest?.name ?? "Char"
                        presetSheetMode = .create(defaultName: baseName + " " + l("预设", "Preset"))
                    } label: {
                        Label(l("将当前配置保存为新预设…", "Save Current as Preset…"), systemImage: "plus.circle.fill")
                    }
                    if let activeID = runtime.activePresetID,
                       let active = runtime.presets.first(where: { $0.id == activeID }) {
                        Button(l("更新当前预设", "Update Active")) {
                            _ = runtime.saveCurrentAsPreset(name: active.name, replacingID: active.id)
                        }
                        .disabled(!runtime.isActivePresetModified)

                        Button(l("导出预设 (.zip)…", "Export (.zip)…")) {
                            runtime.exportPresetGUI(active.id)
                        }
                    }
                    Spacer()
                    Button {
                        runtime.importAppearanceOrPresetGUI()
                    } label: {
                        Label(l("导入形象或预设…", "Import…"), systemImage: "square.and.arrow.down")
                    }
                }

                if runtime.presets.isEmpty {
                    Text(l("尚未保存预设。你可以在混搭不同模块包、微调气泡颜色或配置好语音池后点击「保存为新预设…」，支持一键导出自包含 .charpreset.zip。",
                           "No saved presets yet. Mix slots, tune colors, or add voice pools, then save a preset or export a self-contained .charpreset.zip."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 195), spacing: 10)], spacing: 10) {
                        ForEach(runtime.presets) { preset in
                            let isActive = runtime.activePresetID == preset.id
                            let isModified = isActive && runtime.isActivePresetModified
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                                    Text(preset.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    if isModified {
                                        Text(l("已修改", "Edited"))
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.2), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                    Menu {
                                        Button(l("应用此预设", "Apply")) { runtime.applyPreset(preset.id) }
                                        if isActive && isModified {
                                            Button(l("用当前改动更新", "Update with Current")) {
                                                _ = runtime.saveCurrentAsPreset(name: preset.name, replacingID: preset.id)
                                            }
                                        }
                                        Button(l("导出自包含包 (.zip)…", "Export (.zip)…")) { runtime.exportPresetGUI(preset.id) }
                                        Button(l("重命名…", "Rename…")) { presetSheetMode = .rename(id: preset.id, currentName: preset.name) }
                                        Button(l("创建副本", "Duplicate")) { runtime.duplicatePreset(preset.id) }
                                        Divider()
                                        Button(l("删除预设", "Delete"), role: .destructive) { runtime.deletePreset(preset.id) }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                    }
                                    .menuStyle(.borderlessButton)
                                    .frame(width: 20)
                                }
                                Text("\(l("主形象", "Pet")): \(preset.slots.petPackageID == PetSkinStore.defaultID ? l("默认", "Default") : preset.slots.petPackageID)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(10)
                            .background(isActive ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(isActive ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.2)
                            }
                            .onTapGesture {
                                runtime.applyPreset(preset.id)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }

            // Primary Pet Quick Selector & Base Geometry Card
            card(title: l("主桌宠角色与尺寸布局", "Primary Companion & Size"), symbol: "pawprint.fill") {
                HStack {
                    Text(l("当前主桌宠形象", "Primary Pet"))
                    Spacer()
                    Picker("", selection: Binding(get: { runtime.selectedSkinID }, set: { runtime.selectSkin($0) })) {
                        ForEach(petCapableSkins, id: \.id) { skin in Text(skin.name).tag(skin.id) }
                    }
                    .labelsHidden()
                    .frame(width: 210)

                    if let themes = selectedPetManifest?.themes, !themes.isEmpty {
                        Picker(l("主题", "Theme"), selection: Binding(get: { runtime.selectedThemeID }, set: { runtime.setAppearanceTheme($0) })) {
                            Text(l("基础", "Base")).tag("")
                            ForEach(themes.keys.sorted(), id: \.self) { id in Text(themes[id]!.name).tag(id) }
                        }
                        .frame(width: 150)
                    }
                }

                if runtime.resolvedAppearance.behavior.packageID != PetSkinStore.defaultID {
                    Toggle(l("启用形象自带的行为与轨道偏好", "Use appearance behavior preferences"),
                           isOn: Binding(get: { runtime.useAppearanceBehavior }, set: { runtime.setAppearanceBehavior($0) }))
                }

                Divider()

                HStack {
                    Text(l("桌宠显示大小", "Pet Size")).frame(width: 100, alignment: .leading)
                    Slider(value: Binding(get: { runtime.petSize }, set: { runtime.setPetSize($0) }), in: 36...88, step: 2)
                    Text("\(Int(runtime.petSize)) pt").font(.caption.monospacedDigit()).frame(width: 44)
                    Button(l("重置", "Reset")) { runtime.setPetSize(48) }.controlSize(.small)
                }
                HStack {
                    Text(l("气泡轨道距离", "Bubble Distance")).frame(width: 100, alignment: .leading)
                    Slider(value: Binding(get: { runtime.effectiveBubbleDistance }, set: { runtime.setBubbleDistance($0) }), in: 8...72, step: 2)
                    Text("\(Int(runtime.effectiveBubbleDistance)) pt").font(.caption.monospacedDigit()).frame(width: 44)
                    Button(l("重置", "Reset")) { runtime.resetBubbleDistance() }.controlSize(.small)
                }
                HStack {
                    Text(l("可见气泡上限", "Bubble Limit"))
                    Spacer()
                    Picker("", selection: Binding(get: { runtime.companionPreferences.bubbleLimit ?? 0 }, set: { runtime.setBubbleLimit($0 == 0 ? nil : $0) })) {
                        Text(l("自动（当前容量 \(runtime.bubbleCapacity)）", "Auto (capacity \(runtime.bubbleCapacity))")).tag(0)
                        ForEach(2...12, id: \.self) { count in Text("\(count)").tag(count) }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
            }
        }
    }

    // MARK: - Sub-Tab 2: 6-Slot Modular Mix & Match

    private var modularSlotsWorkspace: some View {
        card(title: l("六大独立槽位跨包混搭", "6-Slot Modular Mix & Match"), symbol: "square.stack.3d.up.fill") {
            HStack {
                Text(l("保持桌宠形象不变，单独把气泡皮肤、粒子特效、语音包或软件图标替换为任意已安装模块包或宿主默认。",
                       "Keep your companion unchanged while swapping bubble skins, particle VFX, voice packs, or app icons independently."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if hasSecondarySlotCustomizations {
                    Button(l("全部恢复跟随主形象", "Reset All to Follow Pet")) {
                        for slot in [AppearanceSlotKind.bubbles, .effects, .sounds, .behavior, .icon] {
                            runtime.setSlotSource(slot, source: .followPet)
                        }
                    }
                    .controlSize(.small)
                }
            }

            Divider()
            primaryPetSlotRow
            Divider()
            slotRow(.bubbles, symbol: "circle.hexagongrid.fill", title: l("气泡皮肤槽位", "Bubble Skin"), detail: l("底壳贴图、+N 折叠泡、CLI 角标与默认状态色", "Shell artwork, +N overflow shell, CLI badge & colors"))
            Divider()
            slotRow(.effects, symbol: "sparkles", title: l("粒子与动效槽位", "Particles & VFX"), detail: l("8 类触发粒子、破碎网格、果冻悬停与贴边柔光", "CAEmitterLayer particles, shatter, hover & edge glow"))
            Divider()
            slotRow(.sounds, symbol: "waveform", title: l("音效与语音槽位", "Sounds & Voice"), detail: l("提醒音与互动随机语音池（可在「音效与语音」页细调）", "Alert sounds & voice pools (editable in Audio Studio)"))
            Divider()
            slotRow(.behavior, symbol: "wand.and.stars", title: l("行为与脚本槽位", "Behavior & Script"), detail: l("事件动作绑定、纯净进程外 JS 状态机与轨道偏好", "Declarative bindings & isolated out-of-process JS"))
            Divider()
            slotRow(.icon, symbol: "app.badge.fill", title: l("软件图标槽位", "App Icon"), detail: runtime.installedIconStatus.isEmpty ? l("同步运行中 Dock / 状态栏及可写 App 图标", "Updates Dock, menu bar & writable bundle icon") : runtime.installedIconStatus)
        }
    }

    private var primaryPetSlotRow: some View {
        HStack {
            Image(systemName: "pawprint.circle.fill").foregroundStyle(Color.accentColor).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(l("主桌宠角色槽位", "Primary Pet Body")).font(.subheadline.weight(.medium))
                Text(l("7 组动作帧或 Sprite Sheet、四边姿态与眼神/转头分层跟随", "Clips or Sprite Sheets, edge poses & gaze tracking"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: Binding(get: { runtime.selectedSkinID }, set: { runtime.selectSkin($0) })) {
                ForEach(petCapableSkins, id: \.id) { skin in Text(skin.name).tag(skin.id) }
            }
            .labelsHidden()
            .frame(width: 190)

            if let themes = selectedPetManifest?.themes, !themes.isEmpty {
                Picker("", selection: Binding(get: { runtime.selectedThemeID }, set: { runtime.setAppearanceTheme($0) })) {
                    Text(l("基础", "Base")).tag("")
                    ForEach(themes.keys.sorted(), id: \.self) { id in Text(themes[id]!.name).tag(id) }
                }
                .labelsHidden()
                .frame(width: 110)
            }
        }
    }

    @ViewBuilder
    private func slotRow(_ slot: AppearanceSlotKind, symbol: String, title: String, detail: String) -> some View {
        let currentSource = runtime.slotSelection[slot]
        let candidates = runtime.skins.filter { $0.id != PetSkinStore.defaultID && $0.providedSlots.contains(slot) }
        let selectedKey: String = {
            switch currentSource {
            case .followPet: return "__follow__"
            case .defaultBuiltIn: return "__builtin__"
            case let .package(id, _): return id
            }
        }()

        HStack {
            Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Picker("", selection: Binding<String>(
                get: { selectedKey },
                set: { nextKey in
                    if nextKey == "__follow__" {
                        runtime.setSlotSource(slot, source: .followPet)
                    } else if nextKey == "__builtin__" {
                        runtime.setSlotSource(slot, source: .defaultBuiltIn)
                    } else {
                        let defaultTheme = runtime.skins.first { $0.id == nextKey }?.defaultTheme
                        runtime.setSlotSource(slot, source: .package(id: nextKey, theme: defaultTheme))
                    }
                }
            )) {
                Text(l("跟随主形象", "Follow Pet")).tag("__follow__")
                Text(l("宿主默认", "Host Default")).tag("__builtin__")
                ForEach(candidates, id: \.id) { pkg in
                    Text(pkg.name).tag(pkg.id)
                }
            }
            .labelsHidden()
            .frame(width: 190)

            if case let .package(pkgID, pkgTheme) = currentSource,
               let pkg = runtime.skins.first(where: { $0.id == pkgID }),
               let themes = pkg.themes, !themes.isEmpty, slot != .behavior {
                Picker("", selection: Binding<String>(
                    get: { pkgTheme ?? "" },
                    set: { nextTheme in
                        runtime.setSlotSource(slot, source: .package(id: pkgID, theme: nextTheme.isEmpty ? "" : nextTheme))
                    }
                )) {
                    Text(l("基础", "Base")).tag("")
                    ForEach(themes.keys.sorted(), id: \.self) { tid in
                        Text(themes[tid]!.name).tag(tid)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }
        }
    }

    // MARK: - Sub-Tab 3: Fine-Grained Visual & Bubble Tuning

    private var fineTuningWorkspace: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(l("所有单项微调均实时反映在上方置顶舞台与桌面桌宠，并支持保存进预设或直接免代码导出为 .charpet.zip 模块包。",
                       "All fine-grained tweaks update the sticky stage live and can be saved in presets or exported as standalone .charpet.zip modules."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button(l("导出气泡配色模块包 (.charpet.zip)…", "Export Bubble Module (.zip)…")) {
                        runtime.exportAppearanceModuleGUI(kind: .bubbles, defaultName: "Custom Bubbles")
                    }
                    Button(l("导出粒子与动效模块包 (.charpet.zip)…", "Export Effects Module (.zip)…")) {
                        runtime.exportAppearanceModuleGUI(kind: .effects, defaultName: "Custom Effects")
                    }
                    Button(l("导出综合外观模块包 (.charpet.zip)…", "Export Combined Module (.zip)…")) {
                        runtime.exportAppearanceModuleGUI(kind: .combined, defaultName: "Custom Style Pack")
                    }
                } label: {
                    Label(l("免代码导出模块包…", "Export Module…"), systemImage: "shippingbox.and.arrow.backward.fill")
                }
                .controlSize(.small)

                if !runtime.appearanceOverrides.isEmpty {
                    Button(l("重置全部微调", "Reset All")) {
                        runtime.resetAppearanceOverrides()
                    }
                    .controlSize(.small)
                }
            }

            card(title: l("气泡配色、等待放大与每-Agent 视觉风格", "Bubble Colors, Aging & Per-Agent Style"), symbol: "circle.hexagongrid") {
                bubbleTuningGroup
                Divider()
                perAgentBubbleStyleDisclosure
            }

            card(title: l("粒子特效、破碎网格与贴边柔光", "Particles, Motion & Edge Light"), symbol: "sparkles") {
                effectsTuningGroup
            }

            card(title: l("贴边探出比例与轨道几何", "Edge Exposure & Orbit Geometry"), symbol: "angle") {
                layoutTuningGroup
            }
        }
    }

    private var bubbleTuningGroup: some View {
        let bubbles = runtime.resolvedBubbles
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 14) {
                    statusColorControl("interaction", label: l("需关注", "Interact"), fallback: .systemBlue)
                    statusColorControl("issue", label: l("问题", "Issue"), fallback: .systemOrange)
                    statusColorControl("ended", label: l("结束", "Ended"), fallback: .systemGreen)
                    statusColorControl("running", label: l("运行", "Run"), fallback: .systemMint)
                    statusColorControl("pending", label: l("待确认", "Wait"), fallback: .systemGray)
                }
                Spacer()
                if runtime.appearanceOverrides.hasBubbleOverrides {
                    Button(l("重置本组", "Reset")) { runtime.resetAppearanceOverrides(group: "bubbles") }
                        .controlSize(.small)
                }
            }
            HStack {
                Text(l("角标与计数文字大小", "Badge Font Size"))
                Slider(value: Binding(
                    get: { bubbles.fontSize },
                    set: { val in runtime.updateAppearanceOverrides { $0.bubbleFontSize = val } }
                ), in: 8...14, step: 0.5)
                Text(String(format: "%.1f pt", bubbles.fontSize)).font(.caption.monospacedDigit()).frame(width: 48)
            }
            Toggle(l("未查看气泡随等待时长平滑放大", "Grow waiting bubbles over time"), isOn: Binding(
                get: { bubbles.aging.enabled },
                set: { val in runtime.updateAppearanceOverrides { $0.agingEnabled = val } }
            ))
            if bubbles.aging.enabled {
                HStack(spacing: 14) {
                    Text(l("最大倍率", "Max Scale")).font(.caption)
                    Slider(value: Binding(
                        get: { bubbles.aging.maxScale },
                        set: { val in runtime.updateAppearanceOverrides { $0.agingMaxScale = val } }
                    ), in: 1.0...2.0, step: 0.05)
                    Text(String(format: "%.2f×", bubbles.aging.maxScale)).font(.caption.monospacedDigit()).frame(width: 44)

                    Text(l("周期", "Duration")).font(.caption)
                    Slider(value: Binding(
                        get: { bubbles.aging.duration },
                        set: { val in runtime.updateAppearanceOverrides { $0.agingDuration = val } }
                    ), in: 30...600, step: 15)
                    Text("\(Int(bubbles.aging.duration))s").font(.caption.monospacedDigit()).frame(width: 40)

                    Picker("", selection: Binding<String>(
                        get: { bubbles.aging.curve.rawValue },
                        set: { val in runtime.updateAppearanceOverrides { $0.agingCurve = val } }
                    )) {
                        Text("Ease Out").tag("easeOut")
                        Text("Linear").tag("linear")
                        Text("Spring").tag("spring")
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
            }
        }
    }

    private var perAgentBubbleStyleDisclosure: some View {
        DisclosureGroup(l("各 Agent 工作端气泡渲染风格（跟随默认 / 标准矢量 / 像素风，随预设保存）",
                          "Per-Agent Bubble Visual Style (Default / Standard / Pixel, saved in presets)")) {
            let allEnds: [WorkEnd] = {
                var seen = Set<WorkEnd>()
                return ([WorkEnd.loungeCuckoo] + WorkEnd.allCases + runtime.pluginEntries.compactMap(\.plugin.workEnd))
                    .filter { seen.insert($0).inserted }
            }()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 8) {
                ForEach(allEnds, id: \.rawValue) { end in
                    let label = end.isLoungeManaged
                        ? "Lounge"
                        : (runtime.pluginEntries.first(where: { $0.plugin.workEnd == end })?.plugin.name ?? end.rawValue)
                    HStack {
                        Text(label).font(.caption).lineLimit(1)
                        Spacer()
                        Picker("", selection: Binding<BubbleVisualStyle?>(
                            get: { runtime.settings.agentBubbleStyles[end.rawValue] },
                            set: { newValue in
                                if let newValue {
                                    runtime.settings.agentBubbleStyles[end.rawValue] = newValue
                                } else {
                                    runtime.settings.agentBubbleStyles.removeValue(forKey: end.rawValue)
                                }
                                runtime.saveSettings()
                            }
                        )) {
                            Text(l("默认", "Default")).tag(Optional<BubbleVisualStyle>.none)
                            Text(l("标准", "Standard")).tag(Optional(BubbleVisualStyle.standard))
                            Text(l("像素", "Pixel")).tag(Optional(BubbleVisualStyle.pixel))
                        }
                        .labelsHidden()
                        .frame(width: 95)
                    }
                }
            }
            .padding(.top, 6)
        }
        .font(.caption.weight(.medium))
    }

    private func statusColorControl(_ key: String, label: String, fallback: NSColor) -> some View {
        let current = runtime.appearanceColor(runtime.resolvedBubbles.statusColors[key], fallback: fallback)
        return ColorPicker(label, selection: Binding<Color>(
            get: { Color(nsColor: current) },
            set: { newColor in
                let hex = runtime.hexString(from: NSColor(newColor))
                runtime.updateAppearanceOverrides {
                    var dict = $0.statusColors ?? [:]
                    dict[key] = hex
                    $0.statusColors = dict
                }
            }
        ), supportsOpacity: true)
        .font(.caption)
    }

    private var effectsTuningGroup: some View {
        let fx = runtime.resolvedEffects
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle(l("保留宿主默认呼吸微动", "Host ambient breathing bob"), isOn: Binding(
                    get: { fx.hostIdleMotion },
                    set: { val in runtime.updateAppearanceOverrides { $0.hostIdleMotion = val } }
                ))
                Spacer()
                Toggle(l("启用粒子特效", "Enable particles"), isOn: Binding(
                    get: { fx.particlesEnabled },
                    set: { val in runtime.updateAppearanceOverrides { $0.particlesEnabled = val } }
                ))
                if runtime.appearanceOverrides.hasEffectOverrides {
                    Button(l("重置本组", "Reset")) { runtime.resetAppearanceOverrides(group: "effects") }
                        .controlSize(.small)
                }
            }
            if fx.particlesEnabled {
                HStack {
                    Text(l("粒子发射密度倍率", "Particle Intensity"))
                    Slider(value: Binding(
                        get: { fx.particleIntensity },
                        set: { val in runtime.updateAppearanceOverrides { $0.particleIntensity = val } }
                    ), in: 0.2...2.0, step: 0.1)
                    Text("\(Int(round(fx.particleIntensity * 100)))%").font(.caption.monospacedDigit()).frame(width: 48)
                }
            }
            HStack {
                ColorPicker(l("气泡悬停轮廓色", "Hover Rim"), selection: Binding<Color>(
                    get: { Color(nsColor: runtime.appearanceColor(fx.hoverColor, fallback: NSColor(calibratedWhite: 0.46, alpha: 0.88))) },
                    set: { col in runtime.updateAppearanceOverrides { $0.hoverColor = runtime.hexString(from: NSColor(col)) } }
                ), supportsOpacity: true)
                Spacer()
                Text(l("悬停果冻振幅", "Hover Bounce")).font(.caption)
                Slider(value: Binding(
                    get: { fx.hoverAmplitude },
                    set: { val in runtime.updateAppearanceOverrides { $0.hoverAmplitude = val } }
                ), in: 0...0.2, step: 0.01)
                .frame(width: 120)
            }
            HStack {
                Picker(l("气泡破碎网格", "Shatter Grid"), selection: Binding<Int>(
                    get: { fx.shatterDivisions },
                    set: { val in runtime.updateAppearanceOverrides { $0.shatterDivisions = val } }
                )) {
                    ForEach(1...4, id: \.self) { n in Text("\(n)×\(n)").tag(n) }
                }
                .frame(width: 160)
                Spacer()
                Text(l("飞散距离", "Travel")).font(.caption)
                Slider(value: Binding(
                    get: { fx.shatterTravel },
                    set: { val in runtime.updateAppearanceOverrides { $0.shatterTravel = val } }
                ), in: 0...40, step: 1)
                .frame(width: 110)
                Text("\(Int(fx.shatterTravel))pt").font(.caption.monospacedDigit()).frame(width: 38)
            }
            HStack {
                Picker(l("轨道轮换曲线", "Orbit Curve"), selection: Binding<String>(
                    get: { fx.orbitCurve },
                    set: { val in runtime.updateAppearanceOverrides { $0.orbitCurve = val } }
                )) {
                    Text("Smooth").tag("smooth")
                    Text("Spring").tag("spring")
                }
                .frame(width: 170)
                Spacer()
                Text(l("时长", "Time")).font(.caption)
                Slider(value: Binding(
                    get: { fx.orbitDuration },
                    set: { val in runtime.updateAppearanceOverrides { $0.orbitDuration = val } }
                ), in: 0.12...0.7, step: 0.02)
                .frame(width: 110)
                Text(String(format: "%.2fs", fx.orbitDuration)).font(.caption.monospacedDigit()).frame(width: 42)
            }
            HStack {
                Toggle(l("贴边边界柔光", "Edge Boundary Glow"), isOn: Binding(
                    get: { fx.edgeBoundary != nil },
                    set: { enabled in runtime.updateAppearanceOverrides { $0.edgeBoundaryEnabled = enabled } }
                ))
                if let edge = fx.edgeBoundary {
                    Spacer()
                    ColorPicker(l("光色", "Tint"), selection: Binding<Color>(
                        get: { Color(nsColor: runtime.appearanceColor(edge.color, fallback: .white)) },
                        set: { col in runtime.updateAppearanceOverrides { $0.edgeBoundaryColor = runtime.hexString(from: NSColor(col)) } }
                    ), supportsOpacity: false)
                    Text(l("柔光半径", "Radius")).font(.caption)
                    Slider(value: Binding(
                        get: { edge.glowRadius ?? 4.0 },
                        set: { val in runtime.updateAppearanceOverrides { $0.edgeBoundaryGlowRadius = val } }
                    ), in: 0...10, step: 0.5)
                    .frame(width: 90)
                }
            }
        }
    }

    private var layoutTuningGroup: some View {
        let beh = runtime.appearanceBehavior
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(l("贴边内缩比例", "Edge Inset"))
                Slider(value: Binding(
                    get: { beh?.edgeInset ?? (8.0 / max(36, runtime.petSize)) },
                    set: { val in runtime.updateAppearanceOverrides { $0.edgeInset = val } }
                ), in: 0...0.5, step: 0.01)
                Text(String(format: "%.2f×", beh?.edgeInset ?? (8.0 / max(36, runtime.petSize)))).font(.caption.monospacedDigit()).frame(width: 46)
                if runtime.appearanceOverrides.hasLayoutOverrides {
                    Button(l("重置本组", "Reset")) { runtime.resetAppearanceOverrides(group: "layout") }
                        .controlSize(.small)
                }
            }
            HStack {
                Text(l("贴边气泡扇形角", "Edge Bubble Arc"))
                Slider(value: Binding(
                    get: { beh?.bubbleArcDegrees ?? 140 },
                    set: { val in runtime.updateAppearanceOverrides { $0.bubbleArcDegrees = val } }
                ), in: 60...140, step: 5)
                Text("\(Int(beh?.bubbleArcDegrees ?? 140))°").font(.caption.monospacedDigit()).frame(width: 46)
            }
            HStack {
                Picker(l("拖拽屏幕边界", "Drag Bounds"), selection: Binding<String>(
                    get: { beh?.collision ?? "free" },
                    set: { val in runtime.updateAppearanceOverrides { $0.collision = val } }
                )) {
                    Text(l("自由越界 (Free)", "Free")).tag("free")
                    Text(l("限制屏内 (Clamp)", "Clamp")).tag("clamp")
                }
                .frame(width: 220)
                Spacer()
                Toggle(l("顺时针排列气泡", "Clockwise Orbit"), isOn: Binding(
                    get: { beh?.bubbleClockwise ?? false },
                    set: { val in runtime.updateAppearanceOverrides { $0.bubbleClockwise = val } }
                ))
            }
        }
    }

    // MARK: - Sub-Tab 4: Installed Packages & Creator Live-Reload Workbench

    private var packagesAndCreatorWorkspace: some View {
        let customPackages = runtime.skins.filter { $0.id != PetSkinStore.defaultID }
        return VStack(alignment: .leading, spacing: 16) {
            // Creator Live-Reload Watch Mode Card
            card(title: l("创作者实时热重载工作台（免 CLI 实时校验与预览）", "Creator Live-Reload Watch Mode"), symbol: "bolt.horizontal.circle.fill") {
                Text(l("选择正在编辑的本地 .charpet 目录后，每当你保存 manifest.json、Sprite Sheet 精灵图（支持任意 RGB/索引色/RGBA PNG）或音频文件，Char 会在 0.5 秒内自动校验并热刷新桌宠与上方预览舞台，报错直接内联显示，无需安装 Xcode 运行命令行工具。",
                       "Mount a local .charpet folder to auto-validate and hot-reload edits to manifest.json, Sprite Sheets, PNGs, or audio within 0.5s—no CLI required."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button {
                        runtime.mountAppearanceDevDirectoryGUI()
                    } label: {
                        Label(l("挂载本地 .charpet 开发目录…", "Watch Local .charpet Folder…"), systemImage: "folder.badge.gearshape")
                    }
                    if runtime.devWatchState != .inactive {
                        Button(l("立即重载", "Reload Now")) { runtime.devWatcher?.reloadNow() }
                        Button(l("停止热重载", "Stop Watching")) { runtime.stopAppearanceDevWatch() }
                    }
                    Spacer()
                    Toggle(l("舞台显示锚点与裁切辅助线", "Show Anchor & Crop Guides"), isOn: $runtime.creatorShowGuides)
                        .font(.caption)
                }

                switch runtime.devWatchState {
                case .inactive:
                    EmptyView()
                case let .active(path, pkgID, count, lastAt):
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l("实时校验通过 · \(pkgID)（已自动热重载 \(count) 次）", "Valid · \(pkgID) (hot-reloaded \(count)×)"))
                                .font(.caption.weight(.semibold)).foregroundStyle(.green)
                            Text("\(path) · \(lastAt.formatted(date: .omitted, time: .standard))")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                case let .failed(path, message, _):
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l("包校验未通过（已保留上一版正常外观）", "Validation failed (previous valid appearance preserved)"))
                                .font(.caption.weight(.semibold)).foregroundStyle(.red)
                            Text(message).font(.caption).textSelection(.enabled)
                            Text(path).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            // Installed Appearance Module Packages Card
            card(title: l("已安装外观模块包（\(customPackages.count)）", "Installed Appearance Packages (\(customPackages.count))"), symbol: "shippingbox.fill") {
                HStack {
                    Button {
                        runtime.importAppearanceOrPresetGUI()
                    } label: {
                        Label(l("导入 .charpet / .charpreset / .zip…", "Import Package or .zip…"), systemImage: "plus")
                    }
                    .controlSize(.small)
                    Spacer()
                }

                if customPackages.isEmpty {
                    Text(l("当前仅使用内置默认外观。可导入全能角色包或纯气泡/纯粒子/纯语音模块包。",
                           "Only the built-in appearance is active. Import full character skins or standalone bubble/effect/voice modules."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(customPackages, id: \.id) { pkg in
                            HStack(spacing: 12) {
                                if let thumb = runtime.skinStore?.previewImage(for: pkg.id, maxPixels: 96) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .interpolation(.high)
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 40, height: 40)
                                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                                } else {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.primary.opacity(0.05))
                                        .frame(width: 40, height: 40)
                                        .overlay { Image(systemName: "sparkles").foregroundStyle(.secondary) }
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    let isBuiltInPkg = runtime.skinStore?.isBuiltIn(id: pkg.id) == true
                                    let isOverriddenBuiltIn = runtime.skinStore?.hasUserOverride(id: pkg.id) == true
                                    HStack(spacing: 6) {
                                        Text(pkg.name).font(.subheadline.weight(.semibold))
                                        if let ver = pkg.version, !ver.isEmpty {
                                            Text("v\(ver)").font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Text(isBuiltInPkg && !isOverriddenBuiltIn ? l("内置", "Built-in") : (isOverriddenBuiltIn ? l("已覆盖内置", "Overridden") : l("外部导入", "Imported")))
                                            .font(.system(size: 10, weight: .medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background((isBuiltInPkg && !isOverriddenBuiltIn ? Color.secondary : Color.purple).opacity(0.14), in: Capsule())
                                            .foregroundStyle(isBuiltInPkg && !isOverriddenBuiltIn ? Color.secondary : Color.purple)
                                        if let author = pkg.author, !author.isEmpty {
                                            Text("· \(author)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    HStack(spacing: 4) {
                                        Text(pkg.id).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                        ForEach(slotBadges(pkg.providedSlots), id: \.self) { label in
                                            Text(label)
                                                .font(.system(size: 9, weight: .medium))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.accentColor.opacity(0.13), in: Capsule())
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    if let desc = pkg.description, !desc.isEmpty {
                                        Text(desc).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }

                                Spacer()

                                if pkg.modules.pet != nil && runtime.selectedSkinID != pkg.id {
                                    Button(l("设为主形象", "Use Pet")) {
                                        runtime.selectSkin(pkg.id)
                                    }
                                    .controlSize(.small)
                                }

                                if runtime.skinStore?.isBuiltIn(id: pkg.id) == true {
                                    if runtime.skinStore?.hasUserOverride(id: pkg.id) == true {
                                        Button {
                                            runtime.deleteSkin(pkg.id)
                                        } label: {
                                            Label(l("恢复内置", "Restore"), systemImage: "arrow.uturn.backward.circle")
                                        }
                                        .controlSize(.small)
                                    }
                                } else {
                                    Button(role: .destructive) {
                                        runtime.deleteSkin(pkg.id)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(l("删除 \(pkg.name)", "Delete \(pkg.name)"))
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func card<Content: View>(title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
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

    private func slotBadges(_ slots: Set<AppearanceSlotKind>) -> [String] {
        let labels: [(AppearanceSlotKind, String)] = [
            (.pet, l("桌宠", "Pet")),
            (.bubbles, l("气泡", "Bubbles")),
            (.effects, l("特效", "VFX")),
            (.sounds, l("音效", "Audio")),
            (.behavior, l("行为", "Behavior")),
            (.icon, l("图标", "Icon")),
        ]
        return labels.compactMap { slots.contains($0.0) ? $0.1 : nil }
    }
}

private struct PresetNameSheet: View {
    let runtime: CompanionRuntime
    let title: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void
    @State private var name: String

    init(runtime: CompanionRuntime, title: String, initialName: String, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.runtime = runtime
        self.title = title
        self.onCommit = onCommit
        self.onCancel = onCancel
        _name = State(initialValue: initialName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            TextField(runtime.localized("预设名称", "Preset name"), text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(runtime.localized("取消", "Cancel")) { onCancel() }
                Button(runtime.localized("保存", "Save")) {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onCommit(trimmed) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}
