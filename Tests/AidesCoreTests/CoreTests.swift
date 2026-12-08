import AidesCore
import Foundation
import Testing

@Test func workerRunsOnlyIncludeDelegatedModelWork() throws {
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
    #expect(restored.workerRuns.map(\.id) == [analysis.id, scheduledAnalysis.id, reviewer.id, proposal.id])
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

@Test func contextIncludesUsefulHistoryAndExcludesOtherProjectMemories() {
    let projectID = UUID()
    var conversation = Conversation(title: "Engine", role: .project, projectID: projectID)
    let decision = Message("The task scheduler uses Melbourne time", role: .user)
    conversation.messages = [decision] + (1...14).map { Message("Filler \($0)", role: .user) }
    conversation.messages.append(Message("What was the scheduler decision?", role: .user))
    let records = [
        MemoryRecord(key: "scheduler", value: "Prefer calendar time", scope: "project:\(projectID.uuidString.lowercased())", source: "sample"),
        MemoryRecord(key: "scheduler", value: "PRIVATE_OTHER_PROJECT", scope: "project:\(UUID().uuidString.lowercased())", source: "sample")
    ]
    let excerpt = ContextBuilder.build(for: conversation, through: conversation.messages.last?.id,
                                       question: conversation.messages.last!.text, records: records, preference: "Use Chinese")
    #expect(excerpt.notes.contains(decision.id.uuidString))
    #expect(excerpt.notes.contains("Prefer calendar time"))
    #expect(!excerpt.notes.contains("PRIVATE_OTHER_PROJECT"))
    #expect(excerpt.recentMessages.last?.text == "What was the scheduler decision?")
}

@Test func retrievesChineseFactsWithDifferentWording() {
    let conversation = Conversation(title: "秘书", role: .secretary)
    let records = [
        MemoryRecord(key: "服务器配置", value: "机器是 Mac Studio M5 Max", source: "用户确认"),
        MemoryRecord(key: "健身习惯", value: "每周两次", source: "用户确认")
    ]
    let context = ContextBuilder.build(
        for: conversation, through: nil, question: "我现在的服务器是哪台？", records: records, preference: ""
    )
    #expect(context.notes.contains("Mac Studio M5 Max"))
    #expect(!context.notes.contains("每周两次"))
}
