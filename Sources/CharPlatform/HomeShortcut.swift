import Carbon
import Foundation

public enum HomeShortcutStatus: Equatable, Sendable {
    case inactive, registered, failed(Int32)
}

@MainActor public protocol HomeHotKeyService: AnyObject {
    func register(_ action: @escaping @MainActor () -> Void) -> Int32
    func unregister() -> Int32
}

/// Holds Ctrl+B only while a return anchor exists. A failed registration is explicitly retryable.
@MainActor public final class HomeShortcutController {
    private let service: any HomeHotKeyService
    private let action: @MainActor () -> Void
    private var hasHold = false
    private var registered = false
    public private(set) var status: HomeShortcutStatus = .inactive

    public init(service: any HomeHotKeyService, action: @escaping @MainActor () -> Void) {
        self.service = service; self.action = action
    }
    public convenience init(action: @escaping @MainActor () -> Void) {
        self.init(service: CarbonHomeHotKeyService(), action: action)
    }
    public func updateHold(_ active: Bool) {
        let began = active && !hasHold
        hasHold = active
        if active {
            if registered { status = .registered }
            else if began { register() }
        } else if registered {
            let result = service.unregister()
            if result == noErr { registered = false; status = .inactive }
            else { status = .failed(result) }
        } else { status = .inactive }
    }
    public func retry() {
        guard hasHold, !registered else { return }
        register()
    }
    private func register() {
        let result = service.register { [weak self] in
            guard let self, self.hasHold, self.registered else { return }
            self.action()
        }
        registered = result == noErr
        status = registered ? .registered : .failed(result)
    }
}

/// Manages the companion global shortcut (Ctrl+Shift+B) for the Quick Command Ring.
@MainActor public final class QuickCommandShortcutController {
    private let service: any HomeHotKeyService
    private let action: @MainActor () -> Void
    private var enabled = false
    private var registered = false
    public private(set) var status: HomeShortcutStatus = .inactive

    public init(service: any HomeHotKeyService, action: @escaping @MainActor () -> Void) {
        self.service = service; self.action = action
    }
    public convenience init(action: @escaping @MainActor () -> Void) {
        self.init(service: CarbonHomeHotKeyService.quickCommand(), action: action)
    }
    public func setEnabled(_ active: Bool) {
        let began = active && !enabled
        enabled = active
        if active {
            if registered { status = .registered }
            else if began { register() }
        } else if registered {
            let result = service.unregister()
            if result == noErr { registered = false; status = .inactive }
            else { status = .failed(result) }
        } else { status = .inactive }
    }
    public func retry() {
        guard enabled, !registered else { return }
        register()
    }
    private func register() {
        let result = service.register { [weak self] in
            guard let self, self.enabled, self.registered else { return }
            self.action()
        }
        registered = result == noErr
        status = registered ? .registered : .failed(result)
    }
}

/// Apple CarbonEvents.h specifies exclusive registration and reports eventHotKeyExistsErr for conflicts.
/// These main-thread APIs require no event tap, global key monitor or keyboard permission request.
@MainActor public final class CarbonHomeHotKeyService: HomeHotKeyService {
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var action: (@MainActor () -> Void)?
    private let keyCode: UInt32
    private let modifiers: UInt32
    private let hotKeyID: UInt32
    private static let signature: OSType = 0x43686172 // Char

    public init(keyCode: UInt32 = UInt32(kVK_ANSI_B), modifiers: UInt32 = UInt32(controlKey), hotKeyID: UInt32 = 1) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.hotKeyID = hotKeyID
    }

    public static func quickCommand() -> CarbonHomeHotKeyService {
        CarbonHomeHotKeyService(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | shiftKey), hotKeyID: 2)
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    public func register(_ action: @escaping @MainActor () -> Void) -> Int32 {
        if hotKey != nil { self.action = action; return noErr }
        self.action = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Register and receive at the toolbox dispatcher; success alone does not prove physical key delivery.
        let handlerResult = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                          nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            let service = Unmanaged<CarbonHomeHotKeyService>.fromOpaque(context).takeUnretainedValue()
            guard result == noErr, identifier.signature == 0x43686172, identifier.id == service.hotKeyID else {
                return OSStatus(eventNotHandledErr)
            }
            MainActor.assumeIsolated { service.action?() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard handlerResult == noErr else { self.action = nil; return handlerResult }
        let result = RegisterEventHotKey(keyCode, modifiers,
            EventHotKeyID(signature: Self.signature, id: hotKeyID), GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &hotKey)
        if result != noErr { removeHandler(); self.action = nil }
        return result
    }
    public func unregister() -> Int32 {
        guard let hotKey else { removeHandler(); action = nil; return noErr }
        let result = UnregisterEventHotKey(hotKey)
        if result == noErr { self.hotKey = nil; removeHandler(); action = nil }
        return result
    }
    private func removeHandler() {
        if let eventHandler { RemoveEventHandler(eventHandler); self.eventHandler = nil }
    }
}
