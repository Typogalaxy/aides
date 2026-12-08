import AidesCore
import Foundation
import Testing
import Vapor
@testable import AidesServer

struct LocalModelMigrationTests {
    @Test(arguments: [#"{"allowed":false}"#, #"{"allowed":true,"action":"unexpected"}"#,
                      #"{"allowed":"true"}"#, #"{"allowed":true}{"allowed":false}"#])
    func localReviewStillFailsClosed(_ output: String) {
        #expect(throws: StorageError.self) { try LocalReview.validateDecision(output) }
    }

    @Test func localReviewAcceptsOneExplicitApproval() throws {
        try LocalReview.validateDecision(#"{"allowed":true}"#)
    }

    @Test func upgradeKeepsReferencesAndNeverQueuesMigratedWork() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "aides-upgrade-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = try Host(environment: [
            "AIDES_DATA_DIR": root.appending(path: "workspace").path,
            "AIDES_MODEL_CACHE_DIR": root.appending(path: "weights").path
        ])
        let old = ModelProfile(name: "Previous 27B", kind: .ollama, endpoint: "http://127.0.0.1:11434",
                               model: "previous-27b", contextLength: 32_768, keepLoaded: true)
        let cloud = CloudConnection(method: .openAIKey, isEnabled: true, modelCount: 1)
        let draft = Message("Existing conversation", role: .user)
        let store = try StateStore(directory: host.directory, defaultState: ServerState())
        let expected = try await store.update { state -> (UUID, UUID, UUID, UUID) in
            state.app.threads = [Conversation(title: "Secretary", role: .secretary)]
            let thread = state.app.threads[0].id
            let project = Project(name: "Preserved project", directory: nil)
            state.app.projects.append(project)
            state.app.threads[0].messages = [draft]
            state.app.threads[0].modelID = old.id
            state.app.threads.append(Conversation(title: "秘书", role: .secretary))
            state.app.threads.append(Conversation(title: "Secretary", role: .task))
            state.app.models = [old]
            state.app.settings.defaultModelID = old.id
            state.app.settings.reviewModelID = old.id
            state.app.settings.preference = "Preserve this preference"
            state.app.cloudConnections = [cloud]
            state.memory = [.init(key: "Fixture", value: "Preserve memory", scope: "global", source: "Fixture", sensitivity: .localOnly)]
            let schedule = WorkSchedule(
                title: "Preserved schedule", threadID: thread, projectID: nil, modelID: old.id, kind: .analysis,
                repeatRule: .once, timeZone: .gmt, firstRun: .distantFuture
            )
            state.app.schedules = [schedule]
            let pending = WorkItem(title: "Pending", threadID: thread, modelID: old.id, kind: .conversation)
            state.replyMessages[pending.id] = draft.id
            let retired = WorkItem(title: "Legacy worker", threadID: thread, modelID: old.id)
            var completed = WorkItem(title: "History", threadID: thread, modelID: old.id)
            completed.status = .completed
            completed.result = "Original result"
            state.app.tasks = [pending, completed, retired]
            return (project.id, schedule.id, pending.id, completed.id)
        }
        try host.saveAPIKey("fixture-key", for: cloud.id)

        let migrated = try await AidesService(host: host)
        let snapshot = await migrated.store.snapshot()
        #expect(snapshot.app.threads.map(\.title) == ["Conversation", "Secretary"])
        #expect(snapshot.app.threads[0].messages.first?.id == draft.id)
        #expect(snapshot.app.threads[0].role == .task)
        #expect(snapshot.app.schedules.first?.threadID == snapshot.app.threads[0].id)
        #expect(snapshot.app.threads[0].modelID == old.id)
        #expect(snapshot.app.projects.first?.id == expected.0)
        #expect(snapshot.app.schedules.first?.id == expected.1)
        #expect(snapshot.app.schedules.first?.modelID == old.id)
        #expect(snapshot.memory.first?.value == "Preserve memory")
        #expect(snapshot.app.settings.defaultModelID == old.id)
        #expect(snapshot.app.settings.reviewModelID == old.id)
        #expect(snapshot.app.settings.preference == "Preserve this preference")
        #expect(snapshot.app.cloudConnections?.first?.id == cloud.id)
        #expect(try host.apiKey(for: cloud.id) == "fixture-key")
        #expect(snapshot.app.models.first?.contextLength == 32_768)
        #expect(snapshot.app.models.first?.keepLoaded == true)
        #expect(snapshot.app.conversationModels.isEmpty)
        #expect(snapshot.app.tasks.first(where: { $0.id == expected.2 })?.status == .waiting)
        #expect(snapshot.app.tasks.first(where: { $0.id == expected.3 })?.result == "Original result")
        #expect(snapshot.app.tasks.first { $0.title == "Legacy worker" }?.status == .cancelled)
        #expect(snapshot.chatState.tasks.map(\.id) == [expected.2])
        #expect(snapshot.chatState.projects.isEmpty && snapshot.chatState.schedules.isEmpty)
        await #expect(throws: Abort.self) { try await migrated.resumeTask(expected.2) }

        let restarted = try await AidesService(host: host)
        #expect(await restarted.store.snapshot().app.revision == snapshot.app.revision)
        let mlx = ModelProfile(name: "Verified fixture profile", kind: .mlx, endpoint: "", model: "fixture",
                               supportsVision: false, downloadAvailable: true)
        try await restarted.store.update { $0.app.models.append(mlx) }
        let rebound = try await restarted.rebindTaskModel(expected.2, to: mlx.id)
        #expect(rebound.tasks.first(where: { $0.id == expected.2 })?.modelID == mlx.id)
        let pending = rebound.tasks.first { $0.id == expected.2 }
        #expect(pending?.status == WorkStatus.waiting)
        #expect(await restarted.store.snapshot().app.tasks.first(where: { $0.id == expected.3 })?.modelID == old.id)
    }
}
