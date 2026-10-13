import Foundation
import CharCore
import ServiceManagement
import CoreServices

public enum LoginItemState: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable(LoginItemUnavailability)
}

public enum LoginItemUnavailability: Equatable, Sendable {
    case notPackaged, unsupportedInstallLocation, unknownStatus
    public func message(language: AppLanguage) -> String {
        switch self {
        case .notPackaged: return language == .chinese ? "登录时启动需要打包的 Char.app。" : "Launch-at-login requires the packaged Char.app."
        case .unsupportedInstallLocation: return language == .chinese ? "仅安装在 /Applications 或 ~/Applications 的 Char.app 可管理登录时启动。" : "Only Char.app installed in /Applications or ~/Applications can manage launch at login."
        case .unknownStatus: return language == .chinese ? "ServiceManagement 状态未知。" : "Unknown ServiceManagement status."
        }
    }
}

public enum LoginItemError: LocalizedError, Equatable {
    case notPackaged
    case failed(String)
    case unavailable(LoginItemUnavailability)

    public var errorDescription: String? { message(language: .systemDefault) }
    public func message(language: AppLanguage) -> String {
        switch self {
        case .notPackaged: return LoginItemUnavailability.notPackaged.message(language: language)
        case let .unavailable(reason): return reason.message(language: language)
        case let .failed(diagnostic):
            return (language == .chinese ? "无法更新登录时启动：" : "Could not update launch-at-login: ") + diagnostic
        }
    }
}

@MainActor public protocol LoginService {
    var canManage: Bool { get }
    var state: LoginItemState { get }
    func register() throws
    func unregister() throws
}

@MainActor public final class LoginItemController {
    private let service: any LoginService

    public init(service: any LoginService) { self.service = service }
    public convenience init() { self.init(service: MainAppLoginService()) }

    /// The actual ServiceManagement state, never a stored preference's requested value.
    public var status: LoginItemState { service.state }
    public var canManage: Bool { service.canManage }

    @discardableResult public func setEnabled(_ enabled: Bool) throws -> LoginItemState {
        if !service.canManage {
            if case let .unavailable(reason) = status { throw LoginItemError.unavailable(reason) }
            throw LoginItemError.unavailable(.unsupportedInstallLocation)
        }
        if enabled && status == .enabled { return status }
        if enabled && status == .requiresApproval { return status }
        if !enabled && status == .disabled { return status }
        if case let .unavailable(reason) = status { throw LoginItemError.unavailable(reason) }
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch let error as LoginItemError {
            throw error
        } catch {
            throw LoginItemError.failed(error.localizedDescription)
        }
        return status
    }
}

@MainActor public final class MainAppLoginService: LoginService {
    public init() {}

    public var canManage: Bool {
        Self.isSupportedInstall(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            bundleURL: Bundle.main.bundleURL,
            applicationsDirectories: Self.supportedApplicationsDirectories
        )
    }

    public var state: LoginItemState {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return .unavailable(.notPackaged)
        }
        guard canManage else { return .unavailable(.unsupportedInstallLocation) }
        return Self.state(for: SMAppService.mainApp.status)
    }

    public static func isSupportedInstall(bundleIdentifier: String?, bundleURL: URL, applicationsDirectories: [URL]) -> Bool {
        guard bundleIdentifier == "com.cheesefox.char",
              bundleURL.lastPathComponent == "Char.app",
              bundleURL.pathExtension == "app" else { return false }
        let standardizedBundleURL = bundleURL.standardizedFileURL
        return applicationsDirectories.contains { directory in
            standardizedBundleURL.deletingLastPathComponent() == directory.standardizedFileURL
        }
    }

    private static var supportedApplicationsDirectories: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    public static func state(for status: SMAppService.Status) -> LoginItemState {
        switch status {
        case .enabled: return .enabled
        case .notRegistered: return .disabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .disabled
        @unknown default: return .unavailable(.unknownStatus)
        }
    }

    public func register() throws {
        guard canManage else { throw LoginItemError.unavailable(.unsupportedInstallLocation) }
        // Refresh registration for this installed bundle before ServiceManagement resolves mainApp.
        let result = LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        guard result == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        guard canManage else { throw LoginItemError.unavailable(.unsupportedInstallLocation) }
        try SMAppService.mainApp.unregister()
    }
}
