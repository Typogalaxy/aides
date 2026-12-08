import AidesCore
import Foundation
import Testing

@Test func onlyInteractiveConversationRepliesCanRun() throws {
    var state = AppState()
    #expect(state.threads.isEmpty)
    let secretary = Conversation(title: "Legacy Secretary", role: .secretary)
    let project = Conversation(title: "Project", role: .project)
    let review = WorkItem(title: "Review plan", kind: .review)
    let analysis = WorkItem(title: "Research", kind: .analysis)
    let scheduledAnalysis = WorkItem(title: "Scheduled research", kind: .analysis, scheduleID: UUID())
    let reviewer = WorkItem(title: "Review interpretation", kind: .analysis, parentID: review.id)
    let proposal = WorkItem(title: "Propose a change", kind: .codeProposal)
    state.tasks = [
        WorkItem(title: "Reply to Secretary", threadID: secretary.id, kind: .conversation),
        WorkItem(title: "Reply to Project", threadID: project.id, kind: .conversation),
        WorkItem(title: "Reminder", kind: .reminder, scheduleID: UUID()),
        WorkItem(title: "Old mail job", kind: .retiredMail),
        review, analysis, scheduledAnalysis, reviewer, proposal
    ]

    let restored = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
    #expect(restored.tasks.filter(\.isChatReply).map(\.id) == Array(state.tasks.prefix(2)).map(\.id))
    #expect(restored.tasks.count == state.tasks.count)
}

@Test func storeRestoresTheOriginalConversationAndRevision() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var initial = AppState()
    let thread = Conversation(title: "Existing chat", role: .task)
    initial.threads = [thread]
    let first = try StateStore(directory: directory, defaultState: initial)
    let id = thread.id
    try await first.update { state in
        state.threads[0].messages.append(Message("Preserve this", role: .user))
        state.revision = 1
    }
    let restored = try StateStore(directory: directory, defaultState: AppState())
    let restoredState = await restored.snapshot()
    #expect(restoredState.revision == 1)
    #expect(restoredState.threads[0].id == id)
    #expect(restoredState.threads[0].messages[0].text == "Preserve this")
}

@Test func chatContextIncludesEarlierMessagesAndReplyPreferences() {
    var conversation = Conversation(title: "Offline chat", role: .task)
    let decision = Message("服务器是 Mac Studio M5 Max", role: .user)
    conversation.messages = [decision] + (1...14).map { Message("Filler \($0)", role: .user) }
    conversation.messages.append(Message("我现在的服务器是哪台？", role: .user))
    let excerpt = ContextBuilder.build(
        for: conversation, through: conversation.messages.last?.id, question: "我现在的服务器是哪台？",
        preference: "Use Chinese"
    )
    #expect(excerpt.notes.contains(decision.id.uuidString))
    #expect(excerpt.notes.contains("Use Chinese"))
    #expect(excerpt.recentMessages.last?.text == "我现在的服务器是哪台？")
}
