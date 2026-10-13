import Foundation

/// A selected native target and the particular reminder the click may acknowledge.
public struct SessionVisit: Equatable, Sendable {
    public let key: SessionKey
    public let target: SessionTarget
    public let occurrence: AttentionOccurrence?
    public let observedAt: Date
    public let state: SessionState
    public init(key: SessionKey, target: SessionTarget, occurrence: AttentionOccurrence?, observedAt: Date, state: SessionState = .running) {
        self.key = key; self.target = target; self.occurrence = occurrence; self.observedAt = observedAt
        self.state = state
    }
    public var name: String { target.sessionName?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? String(key.nativeID.prefix(8)) }
    public var project: String? { target.projectPath }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
