import Foundation

public enum ConversationRole: String, Codable, Sendable {
    case secretary, area, project, task
}

public enum MessageRole: String, Codable, Sendable {
    case user, assistant, system
}

public enum NotificationKind: String, Codable, Sendable {
    case reminder, sourceUpdate
}

public struct Message: Codable, Identifiable, Sendable {
    public let id: UUID
    public let text: String
    public let role: MessageRole
    public let createdAt: Date

    public let scheduleSuggestion: ScheduleSuggestion?
    private let toolkitSuggestion: LegacyWorkspaceValue?
    private let toolkitMailSuggestion: LegacyWorkspaceValue?
    public let notificationKind: NotificationKind?
    public let hasComputerObservation: Bool?
    public let attachments: [ChatAttachmentLabel]?

    public init(
        _ text: String, role: MessageRole, now: Date = .now,
        scheduleSuggestion: ScheduleSuggestion? = nil, notificationKind: NotificationKind? = nil,
        hasComputerObservation: Bool? = nil, attachments: [ChatAttachmentLabel]? = nil, id: UUID = UUID()
    ) {
        self.id = id
        self.text = text
        self.role = role
        createdAt = now
        self.scheduleSuggestion = scheduleSuggestion
        toolkitSuggestion = nil
        toolkitMailSuggestion = nil
        self.notificationKind = notificationKind
        self.hasComputerObservation = hasComputerObservation
        self.attachments = attachments
    }

    public var forChatClient: Message {
        guard scheduleSuggestion != nil || toolkitSuggestion != nil || toolkitMailSuggestion != nil ||
                hasComputerObservation != nil else { return self }
        return Message(text, role: role, now: createdAt, notificationKind: notificationKind,
                       attachments: attachments, id: id)
    }
}

public struct ReplyPreview: Codable, Identifiable, Sendable {
    public let id: UUID
    public let attemptID: UUID
    public let threadID: UUID
    public let originMessageID: UUID
    public let text: String

    public init(id: UUID, attemptID: UUID, threadID: UUID, originMessageID: UUID, text: String) {
        self.id = id
        self.attemptID = attemptID
        self.threadID = threadID
        self.originMessageID = originMessageID
        self.text = text
    }
}

public struct ReplyPreviewUpdate: Codable, Sendable {
    public let preview: ReplyPreview?

    public init(preview: ReplyPreview?) {
        self.preview = preview
    }
}

public struct Conversation: Codable, Identifiable, Sendable {
    public let id: UUID
    public private(set) var title: String
    public var role: ConversationRole
    public let projectID: UUID?
    public var messages: [Message]
    public var modelID: UUID?
    public var archivedAt: Date?
    public var report: String?

    public init(title: String, role: ConversationRole, projectID: UUID? = nil) {
        id = UUID()
        self.title = title
        self.role = role
        self.projectID = projectID
        messages = []
    }

    public var hasLegacySecretaryTitle: Bool {
        role == .secretary && (title == "Secretary" || title == "秘书")
    }

    public mutating func retireSecretary() {
        guard role == .secretary else { return }
        if hasLegacySecretaryTitle { title = "Conversation" }
        role = .task
    }
}

public struct Project: Codable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let directory: String?
    public let createdAt: Date
    public var watching: Bool?

    public init(name: String, directory: String?, now: Date = .now) {
        id = UUID()
        self.name = name
        self.directory = directory
        createdAt = now
    }
}

public enum WorkStatus: String, Codable, Sendable {
    case queued, scheduled, running, waitingApproval, waiting, completed, failed, cancelled

    public var isTerminal: Bool {
        self == .completed || self == .failed || self == .cancelled
    }
}

public enum WorkKind: String, Codable, Sendable {
    case conversation, analysis, reminder, review, codeProposal
    // Retain the serialized kind for historical records from older builds.
    case retiredMail = "mail"
}

public struct WorkItem: Codable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let threadID: UUID?
    public let projectID: UUID?
    public var modelID: UUID?
    public var cloudCredentialRevision: Int?
    public let kind: WorkKind
    public let parentID: UUID?
    public let scheduleID: UUID?
    public let instruction: String
    public var approvedCloud: Bool
    public var sharedMemories: [MemoryRecord]?
    public var computerObservationID: UUID?
    private var toolkitGrant: LegacyWorkspaceValue?
    private var toolkitMailGrant: LegacyWorkspaceValue?
    private var toolkitMailSuggestion: LegacyWorkspaceValue?
    private var toolkitReceipt: LegacyWorkspaceValue?
    private var toolkitLocalSelection: LegacyWorkspaceValue?
    private var toolkitLocalDeviceID: LegacyWorkspaceValue?
    private var toolkitSuggestion: LegacyWorkspaceValue?
    private var toolkitSuggestionMessageID: LegacyWorkspaceValue?
    public var status: WorkStatus
    public var scheduledAt: Date?
    public var result: String?
    public var error: String?
    public let createdAt: Date
    public var updatedAt: Date

    public var isChatReply: Bool {
        kind == .conversation && threadID != nil && parentID == nil && scheduleID == nil && scheduledAt == nil &&
            computerObservationID == nil && toolkitGrant == nil && toolkitMailGrant == nil &&
            toolkitReceipt == nil && toolkitLocalSelection == nil && sharedMemories?.isEmpty != false
    }

    public init(
        title: String, instruction: String? = nil, threadID: UUID? = nil, projectID: UUID? = nil,
        modelID: UUID? = nil, kind: WorkKind = .analysis, parentID: UUID? = nil,
        scheduleID: UUID? = nil, approvedCloud: Bool = false, scheduledAt: Date? = nil, now: Date = .now
    ) {
        id = UUID()
        self.title = title
        self.instruction = instruction ?? title
        self.threadID = threadID
        self.projectID = projectID
        self.modelID = modelID
        self.kind = kind
        self.parentID = parentID
        self.scheduleID = scheduleID
        self.approvedCloud = approvedCloud
        self.scheduledAt = scheduledAt
        status = scheduledAt.map { $0 > now } == true ? .scheduled : .queued
        createdAt = now
        updatedAt = now
    }
}

public enum ProviderKind: String, Codable, Sendable {
    case mlx, ollama, openAI, chatGPT, claude, codex, claudeCode, mock
    case xAI, gemini, deepSeek, qwen, miniMax

    public var isLocal: Bool {
        self == .mlx || self == .ollama || self == .mock
    }

    public var needsAPIKey: Bool {
        !isLocal && self != .chatGPT && !isLegacyCLI
    }

    public var isLegacyCLI: Bool { self == .codex || self == .claudeCode }

    public var supportsConversation: Bool {
        !isLegacyCLI && self != .ollama
    }
}

public struct ModelProfile: Codable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let kind: ProviderKind
    public let endpoint: String
    public let model: String
    public let connectionID: UUID?
    public var hasCredential: Bool
    public var supportsVision: Bool?
    public var downloadAvailable: Bool?
    public var contextLength: Int?
    public var keepLoaded: Bool?

    public var needsMLXReplacement: Bool { kind == .ollama }
    public var canRun: Bool {
        switch kind {
        case .mlx: downloadAvailable == true
        case .ollama, .codex, .claudeCode: false
        case .mock:
            #if DEBUG
            true
            #else
            false
            #endif
        default: true
        }
    }
    public var supportsLocalReview: Bool { kind == .mlx && canRun }
    public var supportsLocalFiles: Bool { kind == .mlx && canRun }
    public var acceptsLocalImages: Bool { supportsLocalFiles && supportsVision == true }

    public init(
        id: UUID = UUID(), name: String, kind: ProviderKind, endpoint: String, model: String,
        hasCredential: Bool = false, connectionID: UUID? = nil,
        supportsVision: Bool? = nil, downloadAvailable: Bool? = nil,
        contextLength: Int? = nil, keepLoaded: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.endpoint = endpoint
        self.model = model
        self.connectionID = connectionID
        self.hasCredential = hasCredential
        self.supportsVision = supportsVision
        self.downloadAvailable = downloadAvailable
        self.contextLength = contextLength
        self.keepLoaded = keepLoaded
    }
}

public struct PairedDevice: Codable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let createdAt: Date

    public init(name: String, now: Date = .now) {
        id = UUID()
        self.name = name
        createdAt = now
    }
}

public struct PreferenceSettings: Codable, Sendable {
    public var defaultModelID: UUID?
    public var reviewModelID: UUID?
    public var preference: String = ""
    public var preferenceRevision: Int = 0

    public init() {}
}

public struct UsageMetrics: Codable, Sendable {
    public var requests: Int = 0
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var storageBytes: Int = 0
    public var networkBytes: Int = 0
    public var processMemoryBytes: Int = 0

    public init() {}
}

public struct AppState: Codable, Sendable {
    public var revision: Int = 0
    public var threads: [Conversation] = []
    public var projects: [Project] = []
    public var tasks: [WorkItem] = []
    public var models: [ModelProfile] = []
    public var chatGPTAccount: String?
    public var cloudConnections: [CloudConnection]?
    public var devices: [PairedDevice] = []
    public var settings = PreferenceSettings()
    public var metrics = UsageMetrics()
    public var schedules: [WorkSchedule] = []

    public init() {}
}
