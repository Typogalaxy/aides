import AidesCore
import Foundation

struct PendingChatAttachments: Codable, Sendable {
    static let maximumPendingMessages = 16

    let deviceID: UUID
    let files: [ChatFileAttachment]
}

struct ServerState: Codable, Sendable {
    var app = AppState()
    var tokenOwners: [String: UUID] = [:]
    var memory: [MemoryRecord] = []
    var replyMessages: [UUID: UUID] = [:]
    var pendingChatAttachments: [UUID: PendingChatAttachments]?
    var watchedProjects: [UUID: ProjectFileSnapshot]?
    var proposals: [UUID: PendingCodeProposal]?
    var deviceFiles: DeviceFileState?
    var computerRuns: [UUID: ComputerStoredRun]?
    var toolkitAudit: [ToolkitAuditEntry]?
    var toolkitGitHubWrites: [UUID: ToolkitGitHubWrite]?
    var toolkitGitHubRetiredWriteIDs: Set<UUID>?
    var toolkitFeeds: [ToolkitFeed]?
    var toolkitCommandRuns: [UUID: ToolkitCommandRun]?
    var toolkitMailWatches: [ToolkitMailWatch]?
    var toolkitMailArchives: [UUID: ToolkitMailArchive]?
    var toolkitMailRetiredArchiveIDs: Set<UUID>?
    var toolkitMailDrafts: [UUID: ToolkitMailDraft]?
    var toolkitMailRetiredDraftIDs: Set<UUID>?
    var acceptedScheduleSuggestions: [UUID: UUID]?
    // Legacy connections fall back to per-model key files until their key is replaced.
    var cloudCredentialIDs: [UUID: UUID]?

    func containsUserData(ignoringLocalDevice deviceID: UUID?) -> Bool {
        let emptyDefaultConversation = app.threads.count == 1 && app.threads.allSatisfy {
            $0.role == .secretary && $0.title == "Secretary" && $0.projectID == nil && $0.messages.isEmpty &&
                $0.modelID == nil && $0.archivedAt == nil && $0.report == nil
        }
        let hasWorkspaceContent = !emptyDefaultConversation || !app.projects.isEmpty || !app.tasks.isEmpty ||
            !app.models.isEmpty || app.chatGPTAccount != nil || app.cloudConnections?.isEmpty == false ||
            !app.schedules.isEmpty || !memory.isEmpty || !replyMessages.isEmpty ||
            app.settings.defaultModelID != nil || app.settings.reviewModelID != nil ||
            !app.settings.preference.isEmpty || app.settings.preferenceRevision != 0 || app.metrics.requests != 0
        let hasPairingsOrActivity = app.devices.contains { $0.id != deviceID } ||
            tokenOwners.values.contains { $0 != deviceID } || pendingChatAttachments?.isEmpty == false ||
            watchedProjects?.isEmpty == false || proposals?.isEmpty == false ||
            computerRuns?.isEmpty == false || acceptedScheduleSuggestions?.isEmpty == false ||
            deviceFiles?.grants.isEmpty == false || deviceFiles?.jobs.isEmpty == false ||
            deviceFiles?.retiredInvocationIDs?.isEmpty == false
        let hasToolkitData = toolkitAudit?.isEmpty == false || toolkitGitHubWrites?.isEmpty == false ||
            toolkitGitHubRetiredWriteIDs?.isEmpty == false || toolkitFeeds?.isEmpty == false ||
            toolkitCommandRuns?.isEmpty == false || toolkitMailWatches?.isEmpty == false ||
            toolkitMailArchives?.isEmpty == false || toolkitMailRetiredArchiveIDs?.isEmpty == false ||
            toolkitMailDrafts?.isEmpty == false || toolkitMailRetiredDraftIDs?.isEmpty == false ||
            cloudCredentialIDs?.isEmpty == false
        return hasWorkspaceContent || hasPairingsOrActivity || hasToolkitData
    }

    mutating func discardChatAttachments(for taskID: UUID) {
        pendingChatAttachments?.removeValue(forKey: taskID)
        if pendingChatAttachments?.isEmpty == true { pendingChatAttachments = nil }
    }

    mutating func revokeChatAttachments(from deviceID: UUID) -> [UUID] {
        let affected = Set((pendingChatAttachments ?? [:]).compactMap { taskID, attachments in
            attachments.deviceID == deviceID ? taskID : nil
        })
        for taskID in affected { discardChatAttachments(for: taskID) }
        var running: [UUID] = []
        for index in app.tasks.indices where affected.contains(app.tasks[index].id) && !app.tasks[index].status.isTerminal {
            if app.tasks[index].status == .running { running.append(app.tasks[index].id) }
            app.tasks[index].status = .cancelled
            app.tasks[index].updatedAt = .now
            app.tasks[index].error = "The device that attached these files was revoked."
        }
        return running
    }

    mutating func revise() {
        app.revision += 1
    }
}
