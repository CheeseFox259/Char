import AppKit
import CharCore
import CharPlatform

@MainActor final class StatusBarController: NSObject {
    private unowned let runtime: CompanionRuntime
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var previous: AttentionSnapshot?
    private var previousSound: Bool?
    private var previousLanguage: AppLanguage?
    private var previousIconPackageID: String?
    private var previousIconThemeID: String?
    private var previousPinned: Bool?
    private var previousPresetsKey: String?
    var iconImage: NSImage? { item.button?.image }
    var representedSkinID: String? { previousIconPackageID }

    init(runtime: CompanionRuntime) {
        self.runtime = runtime
        super.init()
        item.button?.setAccessibilityLabel(runtime.localized("Char 状态栏", "Char menu bar"))
        refresh()
    }

    func refresh() {
        let iconResolved = runtime.resolvedAppearance.icon
        let currentIconPkg = iconResolved.packageID
        let currentIconTheme = iconResolved.themeID ?? ""
        let iconChanged = previousIconPackageID != currentIconPkg || previousIconThemeID != currentIconTheme
        let presetsKey = runtime.presets.map { "\($0.id):\($0.name)" }.joined(separator: "|") + "#\(runtime.activePresetID ?? "")"

        guard previous != runtime.snapshot
            || previousSound != runtime.settings.soundEnabled
            || previousLanguage != runtime.settings.language
            || previousPinned != runtime.isHoldPinned
            || previousPresetsKey != presetsKey
            || iconChanged else { return }

        if iconChanged {
            let image = runtime.softwareIcon(maxPixels: 36).copy() as! NSImage
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = false
            item.button?.image = image
            previousIconPackageID = currentIconPkg
            previousIconThemeID = currentIconTheme
        }
        previous = runtime.snapshot
        previousSound = runtime.settings.soundEnabled
        previousLanguage = runtime.settings.language
        previousPinned = runtime.isHoldPinned
        previousPresetsKey = presetsKey

        item.button?.setAccessibilityLabel(runtime.localized("Char 状态栏", "Char menu bar"))
        let menu = NSMenu()
        add(runtime.localized("显示桌宠", "Show pet"), action: #selector(showPet), to: menu)
        let quick = add(runtime.localized("快速指挥环 · Ctrl+Shift+B", "Quick Command · Ctrl+Shift+B"), action: #selector(quickCommand), to: menu)
        quick.isEnabled = !runtime.busy
        add(runtime.localized("设置…", "Settings…"), action: #selector(settings), to: menu)
        if !runtime.presets.isEmpty {
            let presetSubmenu = NSMenu()
            for preset in runtime.presets {
                let row = NSMenuItem(title: preset.name, action: #selector(selectPreset(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = preset.id
                row.state = runtime.activePresetID == preset.id ? .on : .off
                presetSubmenu.addItem(row)
            }
            let presetRoot = NSMenuItem(title: runtime.localized("外观预设", "Appearance Presets"), action: nil, keyEquivalent: "")
            presetRoot.submenu = presetSubmenu
            menu.addItem(presetRoot)
        }
        let home = add(runtime.localized("回城 · Ctrl+B", "Return · Ctrl+B"), action: #selector(returnHome), to: menu)
        home.isEnabled = runtime.snapshot.hold != nil && !runtime.busy
        let pin = add(runtime.isHoldPinned ? runtime.localized("解除钉住起点", "Unpin return origin") : runtime.localized("钉住当前起点", "Pin return origin"), action: #selector(togglePin), to: menu)
        pin.isEnabled = !runtime.busy
        add(runtime.settings.soundEnabled ? runtime.localized("静音提醒", "Mute notifications") : runtime.localized("取消静音", "Unmute notifications"), action: #selector(mute), to: menu)
        menu.addItem(.separator())
        add(runtime.localized("退出 Char", "Quit Char"), action: #selector(quit), to: menu)
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.toolTip = "Char"
    }

    @discardableResult private func add(_ title: String, action: Selector, to menu: NSMenu) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
        row.target = self; menu.addItem(row); return row
    }
    @objc private func showPet() { runtime.showPet() }
    @objc private func quickCommand() { runtime.toggleQuickCommand() }
    @objc private func settings() { runtime.showSettings() }
    @objc private func selectPreset(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { runtime.applyPreset(id) }
    }
    @objc private func returnHome() { runtime.returnHome() }
    @objc private func togglePin() { runtime.togglePinOrigin() }
    @objc private func mute() { runtime.toggleMute() }
    @objc private func quit() { NSApp.terminate(nil) }
}
