import Foundation

public enum RepeatRule: String, Codable, Sendable {
    case once, daily, weekly
}

public struct WorkSchedule: Codable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let chatID: UUID?
    public let projectID: UUID?
    public var modelID: UUID?
    public let kind: WorkKind
    public let repeatRule: RepeatRule
    public let timeZone: String
    public let firstRun: Date
    public var nextRun: Date?
    public var paused: Bool

    private enum CodingKeys: String, CodingKey {
        case id, title, chatID = "threadID", projectID, modelID, kind, repeatRule
        case timeZone, firstRun, nextRun, paused
    }

    public init(
        title: String, chatID: UUID?, projectID: UUID?, modelID: UUID?, kind: WorkKind,
        repeatRule: RepeatRule, timeZone: TimeZone, firstRun: Date
    ) {
        id = UUID()
        self.title = title
        self.chatID = chatID
        self.projectID = projectID
        self.modelID = modelID
        self.kind = kind
        self.repeatRule = repeatRule
        self.timeZone = timeZone.identifier
        self.firstRun = firstRun
        nextRun = firstRun
        paused = false
    }

}

public struct ScheduleSuggestion: Codable, Sendable {
    public let title: String
    public let firstRun: Date
    public let timeZone: String
    public let repeatRule: RepeatRule
    public let kind: WorkKind
}
