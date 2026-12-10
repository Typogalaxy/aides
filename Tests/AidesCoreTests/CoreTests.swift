import AidesCore
import Foundation
import Testing

@Test func onlyInteractiveChatRepliesCanRun() throws {
    var state = AppState()
    #expect(state.chats.isEmpty)
    let secretary = Chat(title: "Legacy Secretary", role: .secretary)
    let project = Chat(title: "Project", role: .project)
    let review = WorkItem(title: "Review plan", kind: .review)
    let analysis = WorkItem(title: "Research", kind: .analysis)
    let scheduledAnalysis = WorkItem(title: "Scheduled research", kind: .analysis, scheduleID: UUID())
    let reviewer = WorkItem(title: "Review interpretation", kind: .analysis, parentID: review.id)
    let proposal = WorkItem(title: "Propose a change", kind: .codeProposal)
    state.tasks = [
        WorkItem(title: "Reply to Secretary", chatID: secretary.id, kind: .chat),
        WorkItem(title: "Reply to Project", chatID: project.id, kind: .chat),
        WorkItem(title: "Reminder", kind: .reminder, scheduleID: UUID()),
        WorkItem(title: "Old mail job", kind: .retiredMail),
        review, analysis, scheduledAnalysis, reviewer, proposal
    ]

    let restored = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
    #expect(restored.tasks.filter(\.isChatReply).map(\.id) == Array(state.tasks.prefix(2)).map(\.id))
    #expect(restored.tasks.count == state.tasks.count)
}

@Test func storeRestoresTheOriginalChatAndRevision() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var initial = AppState()
    let chat = Chat(title: "Existing chat", role: .task)
    initial.chats = [chat]
    let first = try StateStore(directory: directory, defaultState: initial)
    let id = chat.id
    try await first.update { state in
        state.chats[0].messages.append(Message("Preserve this", role: .user))
        state.revision = 1
    }
    let restored = try StateStore(directory: directory, defaultState: AppState())
    let restoredState = await restored.snapshot()
    #expect(restoredState.revision == 1)
    #expect(restoredState.chats[0].id == id)
    #expect(restoredState.chats[0].messages[0].text == "Preserve this")
}

@Test func opensLegacyWorkspaceWithOriginalChatAndProjectIDs() async throws {
    struct LegacyState: Codable, Sendable {
        var revision = 17
        var threads: [Chat]
        var projects: [Project]
        var tasks: [WorkItem]
        var models: [ModelProfile] = []
        var devices: [PairedDevice] = []
        var settings = PreferenceSettings()
        var metrics = UsageMetrics()
        var schedules: [WorkSchedule] = []
    }

    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let project = Project(name: "Legacy project", directory: nil)
    var chat = Chat(title: "Legacy chat", role: .task, projectID: project.id)
    let message = Message("Keep this history", role: .user)
    chat.messages = [message]
    let reply = WorkItem(title: "Legacy reply", chatID: chat.id, kind: .chat)
    let legacy = LegacyState(threads: [chat], projects: [project], tasks: [reply])
    _ = try StateStore(directory: directory, defaultState: legacy)
    let migrated = try StateStore(directory: directory, defaultState: AppState())
    let snapshot = await migrated.snapshot()
    #expect(snapshot.revision == 17)
    #expect(snapshot.projects.first?.id == project.id)
    #expect(snapshot.chats.first?.id == chat.id)
    #expect(snapshot.chats.first?.projectID == project.id)
    #expect(snapshot.chats.first?.messages.first?.id == message.id)
    #expect(snapshot.chats.first?.messages.first?.text == "Keep this history")
    #expect(snapshot.tasks.first?.id == reply.id)

    let json = try #require(JSONSerialization.jsonObject(with: AppJSON.encoder().encode(snapshot)) as? [String: Any])
    let tasks = try #require(json["tasks"] as? [[String: Any]])
    #expect(json["threads"] != nil)
    #expect(tasks.first?["threadID"] as? String == chat.id.uuidString)
    #expect(tasks.first?["kind"] as? String == "conversation")
}

@Test func chatContextRetainsExcerptProvenanceAndCurrentMessage() throws {
    var chat = Chat(title: "Offline chat", role: .task)
    let decision = Message("服务器是 Mac Studio M5 Max", role: .user)
    chat.messages = [decision] + (1...14).map { Message("Filler \($0)", role: .user) }
    chat.messages.append(Message("我现在的服务器是哪台？", role: .user))
    let excerpt = ContextBuilder.build(
        for: chat, through: chat.messages.last?.id, question: "我现在的服务器是哪台？",
        preference: "Use Chinese"
    )
    let selected = try #require(excerpt.excerpts.first { $0.messageID == decision.id })
    #expect(selected.chatID == chat.id)
    #expect(selected.text == decision.text)
    #expect(excerpt.recentMessages.last?.text == "我现在的服务器是哪台？")
}
