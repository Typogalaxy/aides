import AidesCore
import Foundation
import Vapor

extension AidesService {
    func cancelTask(_ id: UUID) async throws -> AppState {
        let (app, wasRunning) = try await store.update { state in
            guard let index = state.app.tasks.firstIndex(where: { $0.id == id && state.isReply($0) }) else {
                throw Abort(.notFound)
            }
            let reply = state.app.tasks[index]
            if reply.status == .cancelled { return (state.chatState, false) }
            guard !reply.status.isTerminal else {
                throw Abort(.conflict, reason: "The reply has already finished.")
            }
            state.app.tasks[index].status = .cancelled
            state.app.tasks[index].approvedCloud = false
            state.app.tasks[index].updatedAt = .now
            state.discardChatAttachments(for: id)
            state.revise()
            return (state.chatState, reply.status == .running)
        }
        if wasRunning { await jobs.cancel(id) }
        return app
    }

    func resumeTask(_ id: UUID) async throws -> AppState {
        try await change { state in
            guard let index = state.app.tasks.firstIndex(where: { $0.id == id && state.isReply($0) }) else {
                throw Abort(.notFound)
            }
            let reply = state.app.tasks[index]
            guard reply.status == .waiting,
                  state.app.threads.contains(where: { $0.id == reply.threadID && $0.archivedAt == nil }) else {
                throw Abort(.conflict, reason: "Only interrupted replies in active conversations can be retried.")
            }
            guard let model = state.app.models.first(where: { $0.id == reply.modelID }),
                  state.app.canUse(model, interactively: true) else {
                if state.app.models.contains(where: { $0.id == reply.modelID && $0.needsMLXReplacement }) {
                    throw Abort(.conflict, reason: LocalModelMigration.required)
                }
                throw Abort(.conflict, reason: "The original model is unavailable. Send a new message to use another model.")
            }
            guard model.kind.isLocal || reply.approvedCloud else {
                throw Abort(.conflict, reason: "Send a new message to authorize the selected cloud model.")
            }
            state.app.tasks[index].status = .queued
            state.app.tasks[index].error = nil
            state.app.tasks[index].updatedAt = .now
        }
    }

    func rebindTaskModel(_ id: UUID, to modelID: UUID) async throws -> AppState {
        try await change { state in
            guard let index = state.app.tasks.firstIndex(where: { $0.id == id && state.isReply($0) }) else {
                throw Abort(.notFound)
            }
            let reply = state.app.tasks[index]
            guard reply.status == .waiting,
                  state.app.models.contains(where: { $0.id == reply.modelID && $0.needsMLXReplacement }),
                  state.app.models.contains(where: { $0.id == modelID && $0.supportsLocalFiles }) else {
                throw Abort(.conflict, reason: "This reply cannot be rebound to the selected MLX model.")
            }
            state.app.tasks[index].modelID = modelID
            state.app.tasks[index].approvedCloud = false
            state.app.tasks[index].error = "The replacement model is ready. Retry to continue."
            state.app.tasks[index].updatedAt = .now
        }
    }
}
