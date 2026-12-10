import AidesCore
import AidesExecution
import Foundation

actor JobRunner {
    private let host: Host
    private let store: StateStore<ServerState>
    private let chatGPT: ChatGPTConnection
    private let localModels: LocalModelLibrary
    private let client = ModelClient()
    private var running: (id: UUID, handle: Task<Void, Never>)?
    private var replyDraft: ReplyDraft?

    private struct ReplyDraft: Sendable {
        let id: UUID
        let attemptID = UUID()
        let chatID: UUID
        let originMessageID: UUID
        var text = ""

        var preview: ReplyPreview? {
            guard !text.isEmpty else { return nil }
            return ReplyPreview(
                id: id, attemptID: attemptID, chatID: chatID, originMessageID: originMessageID, text: text
            )
        }

    }

    init(host: Host, store: StateStore<ServerState>, chatGPT: ChatGPTConnection, localModels: LocalModelLibrary) {
        self.host = host
        self.store = store
        self.chatGPT = chatGPT
        self.localModels = localModels
    }

    func start() async {
        defer { running?.handle.cancel() }
        while !Task.isCancelled {
            do {
                if running == nil, let job = try await claim() {
                    running = (job.id, Task { await run(job) })
                }
                try await Task.sleep(for: .milliseconds(300))
            } catch is CancellationError {
                return
            } catch {
                // Do not print job payloads or provider errors into service logs.
                FileHandle.standardError.write(Data("Task queue could not update local state.\n".utf8))
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func replyPreview(after attemptID: UUID?, byteCount: Int) async throws -> ReplyPreviewUpdate {
        let deadline = ContinuousClock.now + .seconds(12)
        while true {
            let current = replyDraft?.preview
            if current?.attemptID != attemptID || (current?.text.utf8.count ?? 0) != byteCount || .now >= deadline {
                return ReplyPreviewUpdate(preview: current)
            }
            try await Task.sleep(for: current == nil ? .milliseconds(160) : .milliseconds(65))
        }
    }

    func cancel(_ id: UUID) {
        if running?.id == id { running?.handle.cancel() }
    }

    private func claim() async throws -> WorkItem? {
        let snapshot = await store.snapshot()
        guard snapshot.app.tasks.contains(where: { snapshot.isReply($0) && $0.status == .queued }) else { return nil }
        return try await store.update { state in
            guard let index = state.app.tasks.firstIndex(where: { state.isReply($0) && $0.status == .queued }) else { return nil }
            state.app.tasks[index].status = .running
            state.app.tasks[index].updatedAt = .now
            state.app.tasks[index].error = nil
            state.revise()
            return state.app.tasks[index]
        }
    }

    private func run(_ work: WorkItem) async {
        defer {
            replyDraft = nil
            running = nil
        }
        do {
            let snapshot = await store.snapshot()
            guard let model = snapshot.app.models.first(where: { $0.id == work.modelID }),
                  snapshot.app.canUse(model, interactively: true) else {
                throw StorageError("The pinned model is unavailable.")
            }
            let output = try await generate(work, model: model, snapshot: snapshot)
            try Task.checkCancellation()
            try await finish(work, status: .completed, output: output)
        } catch is CancellationError {
            // The submitting service records cancellation. A shutdown is reconciled on restart.
        } catch let error as ModelExecutionError {
            let status: WorkStatus = [.rateLimited, .unavailable, .unauthorized].contains(error) ? .waiting : .failed
            try? await finish(work, status: status, error: error.errorDescription)
        } catch MLXRuntimeError.contextExceeded {
            try? await finish(work, status: .failed, error: MLXRuntimeError.contextExceeded.errorDescription)
        } catch {
            try? await finish(work, status: .waiting, error: (error as? StorageError)?.errorDescription ??
                              (error as? MLXRuntimeError)?.errorDescription ?? "The task could not complete.")
        }
    }

    private func generate(
        _ work: WorkItem, model: ModelProfile, snapshot: ServerState
    ) async throws -> ModelOutput {
        let context = try ChatContextPreparation.prepare(
            work: work, model: model, snapshot: snapshot, attachmentState: await store.snapshot()
        )
        let dispatchState: ServerState
        if model.kind.isLocal {
            dispatchState = snapshot
        } else {
            let reviewedText = try context.reviewableText()
            try CloudBoundary.validate(reviewedText)
            try await LocalReview.check("Send approved material to \(model.kind.rawValue)", data: reviewedText,
                                        in: snapshot, library: localModels)
            try Task.checkCancellation()
            dispatchState = await store.snapshot()
            try Self.checkCloudDispatch(work, reviewedState: snapshot, current: dispatchState)
        }
        guard let activeModel = dispatchState.app.models.first(where: { $0.id == model.id }),
              dispatchState.app.canUse(activeModel, interactively: true) else {
            throw StorageError("The pinned model is unavailable.")
        }
        let provider: ModelProvider = switch activeModel.kind {
        case .mock: .stub
        case .mlx: .mlx
        case .openAI: .openAI
        case .chatGPT: .chatGPT
        case .claude: .anthropic
        case .xAI: .xAI
        case .gemini: .gemini
        case .deepSeek: .deepSeek
        case .qwen: .qwen
        case .miniMax: .miniMax
        case .ollama, .codex, .claudeCode: throw ModelExecutionError.invalidConfiguration
        }
        let connection = dispatchState.app.cloudConnection(for: activeModel)
        let reviewedConnection = snapshot.app.cloudConnection(for: model)
        guard reviewedConnection?.credentialRevision == connection?.credentialRevision,
              work.cloudCredentialRevision == connection?.credentialRevision else {
            throw StorageError("The provider credential changed. Send a new message to use the updated connection.")
        }
        let endpointString = connection?.method == .chatGPTSubscription ? activeModel.endpoint
            : connection?.method.endpoint ?? activeModel.endpoint
        let endpoint = URL(string: endpointString) ?? URL(fileURLWithPath: "/")
        let key: String?
        if activeModel.kind == .chatGPT {
            guard let connection else { throw ModelExecutionError.unauthorized }
            key = try await chatGPT.accessToken(for: connection.id)
            try Task.checkCancellation()
            let current = await store.snapshot()
            try Self.checkCloudDispatch(work, reviewedState: snapshot, current: current)
            guard current.app.models.contains(where: { $0.id == activeModel.id }),
                  current.app.canUse(activeModel, interactively: true),
                  current.app.cloudConnection(for: activeModel)?.credentialRevision == connection.credentialRevision else {
                throw StorageError("The pinned model is unavailable.")
            }
        } else if activeModel.kind.needsAPIKey {
            guard let connection else { throw ModelExecutionError.unauthorized }
            key = try host.apiKey(for: dispatchState.cloudCredentialIDs?[connection.id] ?? activeModel.id)
        } else {
            key = nil
        }

        try Task.checkCancellation()
        let request = ModelRequest(
            provider: provider, endpoint: endpoint, model: activeModel.model, apiKey: key,
            context: context, maxOutputTokens: 2_048, cloudMethod: connection?.method
        )
        guard let chatID = work.chatID, let origin = snapshot.replyMessages[work.id] else {
            throw StorageError("The original chat message is unavailable.")
        }
        replyDraft = ReplyDraft(id: work.id, chatID: chatID, originMessageID: origin)
        if provider == .mlx {
            let client = self.client
            return try await localModels.withModel(activeModel) { [weak self] location in
                try await client.generateStreaming(request.usingLocalModel(location)) { [weak self] delta in
                    await self?.appendReplyDelta(delta, id: work.id)
                }
            }
        }
        return try await client.generateStreaming(request) { [weak self] delta in
            await self?.appendReplyDelta(delta, id: work.id)
        }
    }

    private static func checkCloudDispatch(
        _ work: WorkItem, reviewedState: ServerState, current: ServerState
    ) throws {
        guard current.app.settings.reviewModelID == reviewedState.app.settings.reviewModelID,
              current.app.tasks.contains(where: {
                  $0.id == work.id && $0.approvedCloud && $0.status == .running &&
                      $0.cloudPreferenceRevision == work.cloudPreferenceRevision
              }),
              work.cloudPreferenceRevision == nil ||
                  current.app.settings.preferenceRevision == work.cloudPreferenceRevision else {
            throw StorageError("The approval or review policy changed before dispatch.")
        }
    }

    private func appendReplyDelta(_ delta: String, id: UUID) {
        guard !Task.isCancelled, replyDraft?.id == id else { return }
        replyDraft?.text += delta
    }

    private func finish(
        _ work: WorkItem, status: WorkStatus, output: ModelOutput? = nil, error: String? = nil
    ) async throws {
        try await store.update { state in
            guard let index = state.app.tasks.firstIndex(where: { $0.id == work.id && $0.status == .running }) else { return }
            state.app.tasks[index].status = status
            state.app.tasks[index].updatedAt = .now
            state.app.tasks[index].result = output?.text
            state.app.tasks[index].error = error
            if let output {
                state.app.metrics.requests += 1
                state.app.metrics.inputTokens += output.inputTokens ?? 0
                state.app.metrics.outputTokens += output.outputTokens ?? 0
                state.app.metrics.networkBytes += output.networkBytes
                if let chat = state.app.chats.firstIndex(where: { $0.id == work.chatID }),
                   let origin = state.replyMessages[work.id],
                   let message = state.app.chats[chat].messages.firstIndex(where: { $0.id == origin }) {
                    state.app.chats[chat].messages.insert(
                        Message(output.text, role: .assistant, id: work.id), at: message + 1
                    )
                }
            }
            if status.isTerminal { state.discardChatAttachments(for: work.id) }
            state.revise()
        }
    }
}
