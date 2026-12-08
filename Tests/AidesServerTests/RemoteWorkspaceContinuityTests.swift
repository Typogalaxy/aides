import AidesCore
import Foundation
import Testing
@testable import AidesServer

struct RemoteWorkspaceContinuityTests {
    @Test func pairingAgainReturnsChatAndKeepsRetiredWorkOnDisk() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "aides-remote-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try Host(environment: ["AIDES_DATA_DIR": directory.path])
        let service = try await AidesService(host: host)
        let firstPairing = try await service.pair(code: host.createInvite(), name: "Temporary client")
        let seeded = try await service.state(deviceID: firstPairing.deviceID)
        #expect(seeded.threads.isEmpty)
        let conversation = Conversation(title: "Fixture chat", role: .task)
        let message = Message("Keep this conversation on its server", role: .user)
        let task = WorkItem(title: "Keep this scheduled task", threadID: conversation.id, scheduledAt: .distantFuture)
        try await service.store.update { state in
            state.app.threads.append(conversation)
            state.app.threads[0].messages.append(message)
            state.app.tasks.append(task)
            state.revise()
        }

        // A client switch drops its local pairing only. The remote workspace is untouched.
        let secondPairing = try await service.pair(code: host.createInvite(), name: "Temporary client")
        let synced = try await service.state(deviceID: secondPairing.deviceID)
        #expect(secondPairing.deviceID != firstPairing.deviceID)
        #expect(synced.threads.first?.id == conversation.id)
        #expect(synced.threads.first?.messages.map(\.id) == [message.id])
        #expect(synced.tasks.isEmpty)
        #expect(await service.store.snapshot().app.tasks.first?.id == task.id)
    }
}
