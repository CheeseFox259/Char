import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case chinese = "zh-Hans", english = "en"
    public static func preferred(for languages: [String]) -> AppLanguage {
        languages.first?.lowercased().hasPrefix("zh") == true ? .chinese : .english
    }
    public static var systemDefault: AppLanguage { preferred(for: Locale.preferredLanguages) }
}

public enum AttentionDeliveryMode: String, Codable, CaseIterable, Sendable {
    case standard
    case silent
    case quietBadge
}

public struct CharSettings: Equatable, Codable, Sendable {
    public enum OriginPolicy: String, Codable, CaseIterable, Sendable { case original, latest, disabled }
    public var originPolicy: OriginPolicy
    public var applicationOrigins: Bool
    public var filterSeconds: TimeInterval
    public var graceSeconds: TimeInterval
    public var soundEnabled: Bool
    public var audioFilePath: String?
    public var attentionAudioPaths: [String: String]
    public var groupPolicies: [String: AttentionDeliveryMode]
    public var collapsedSettingsSections: Set<String>
    public var launchAtLogin: Bool
    public var language: AppLanguage
    public var inlineFeedbackEnabled: Bool
    public var quickCommandEnabled: Bool
    public var agentBubbleStyles: [String: BubbleVisualStyle]
    public var preciseTabbitReturnEnabled: Bool
    public var preciseVSCodeReturnEnabled: Bool
    public var selectedSettingsSection: String

    public init(filterSeconds: TimeInterval = 10, graceSeconds: TimeInterval = 300,
                soundEnabled: Bool = true, audioFilePath: String? = nil, launchAtLogin: Bool = true, language: AppLanguage = .systemDefault,
                originPolicy: OriginPolicy = .original, applicationOrigins: Bool = true,
                attentionAudioPaths: [String: String]? = nil, collapsedSettingsSections: Set<String> = ["general", "return", "plugins", "performance"], inlineFeedbackEnabled: Bool = true,
                agentBubbleStyles: [String: BubbleVisualStyle] = [:],
                groupPolicies: [String: AttentionDeliveryMode] = [:],
                quickCommandEnabled: Bool = true,
                preciseTabbitReturnEnabled: Bool = true,
                preciseVSCodeReturnEnabled: Bool = true,
                selectedSettingsSection: String = "appearance") {
        self.originPolicy = originPolicy; self.applicationOrigins = applicationOrigins
        self.filterSeconds = filterSeconds
        self.graceSeconds = graceSeconds
        self.soundEnabled = soundEnabled
        self.audioFilePath = audioFilePath
        self.attentionAudioPaths = attentionAudioPaths ?? Dictionary(uniqueKeysWithValues: AttentionPresentationGroup.allCases.compactMap { group in audioFilePath.map { (group.rawValue, $0) } })
        self.groupPolicies = groupPolicies
        self.collapsedSettingsSections = collapsedSettingsSections
        self.launchAtLogin = launchAtLogin
        self.language = language
        self.inlineFeedbackEnabled = inlineFeedbackEnabled
        self.quickCommandEnabled = quickCommandEnabled
        self.agentBubbleStyles = agentBubbleStyles
        self.preciseTabbitReturnEnabled = preciseTabbitReturnEnabled
        self.preciseVSCodeReturnEnabled = preciseVSCodeReturnEnabled
        self.selectedSettingsSection = selectedSettingsSection.isEmpty ? "appearance" : selectedSettingsSection
        self = normalized()
    }

    public func deliveryMode(for group: AttentionPresentationGroup) -> AttentionDeliveryMode {
        groupPolicies[group.rawValue] ?? .standard
    }

    public var effectiveGroupPolicies: [AttentionPresentationGroup: AttentionDeliveryMode] {
        Dictionary(uniqueKeysWithValues: AttentionPresentationGroup.allCases.map { ($0, deliveryMode(for: $0)) })
    }

    private enum CodingKeys: String, CodingKey {
        case filterSeconds, graceSeconds, soundEnabled, audioFilePath, attentionAudioPaths, groupPolicies, collapsedSettingsSections
        case launchAtLogin, language, originPolicy, applicationOrigins, inlineFeedbackEnabled, quickCommandEnabled, agentBubbleStyles
        case preciseTabbitReturnEnabled, preciseVSCodeReturnEnabled, selectedSettingsSection
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        struct LossyStyle: Decodable {
            let value: BubbleVisualStyle?
            init(from decoder: Decoder) {
                let raw = try? decoder.singleValueContainer().decode(String.self)
                value = raw.flatMap(BubbleVisualStyle.init(rawValue:))
            }
        }
        struct LossyDelivery: Decodable {
            let value: AttentionDeliveryMode?
            init(from decoder: Decoder) {
                let raw = try? decoder.singleValueContainer().decode(String.self)
                value = raw.flatMap(AttentionDeliveryMode.init(rawValue:))
            }
        }
        let rawStyles = (try? values.decodeIfPresent([String: LossyStyle].self, forKey: .agentBubbleStyles)) ?? [:]
        let decodedStyles = rawStyles.compactMapValues(\.value)
        let rawPolicies = (try? values.decodeIfPresent([String: LossyDelivery].self, forKey: .groupPolicies)) ?? [:]
        let decodedPolicies = rawPolicies.compactMapValues(\.value)
        self.init(filterSeconds: try values.decode(TimeInterval.self, forKey: .filterSeconds),
                  graceSeconds: try values.decode(TimeInterval.self, forKey: .graceSeconds),
                  soundEnabled: try values.decode(Bool.self, forKey: .soundEnabled),
                  audioFilePath: try values.decodeIfPresent(String.self, forKey: .audioFilePath),
                  launchAtLogin: try values.decode(Bool.self, forKey: .launchAtLogin),
                  language: try values.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .systemDefault,
                  originPolicy: try values.decodeIfPresent(OriginPolicy.self, forKey: .originPolicy) ?? .original,
                  applicationOrigins: try values.decodeIfPresent(Bool.self, forKey: .applicationOrigins) ?? true,
                  attentionAudioPaths: try values.decodeIfPresent([String: String].self, forKey: .attentionAudioPaths),
                  collapsedSettingsSections: try values.decodeIfPresent(Set<String>.self, forKey: .collapsedSettingsSections) ?? ["general", "return", "plugins", "performance"],
                  inlineFeedbackEnabled: try values.decodeIfPresent(Bool.self, forKey: .inlineFeedbackEnabled) ?? true,
                  agentBubbleStyles: decodedStyles,
                  groupPolicies: decodedPolicies,
                  quickCommandEnabled: try values.decodeIfPresent(Bool.self, forKey: .quickCommandEnabled) ?? true,
                  preciseTabbitReturnEnabled: try values.decodeIfPresent(Bool.self, forKey: .preciseTabbitReturnEnabled) ?? true,
                  preciseVSCodeReturnEnabled: try values.decodeIfPresent(Bool.self, forKey: .preciseVSCodeReturnEnabled) ?? true,
                  selectedSettingsSection: try values.decodeIfPresent(String.self, forKey: .selectedSettingsSection) ?? "appearance")
    }

    /// Invalid durations revert to their defaults. Zero is a valid immediate threshold.
    public func normalized() -> CharSettings {
        var result = self
        if !filterSeconds.isFinite || filterSeconds < 0 { result.filterSeconds = 10 }
        if !graceSeconds.isFinite || graceSeconds < 0 { result.graceSeconds = 300 }
        return result
    }
}

/// Stores preferences only. Session state and return anchors are deliberately transient.
public struct CharSettingsStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Char", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    /// A missing file uses defaults; corrupt or unreadable preferences report their error to the caller.
    public func load() throws -> CharSettings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return CharSettings() }
        return try JSONDecoder().decode(CharSettings.self, from: Data(contentsOf: fileURL)).normalized()
    }

    public func save(_ settings: CharSettings) throws {
        let data = try JSONEncoder().encode(settings.normalized())
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }
}
