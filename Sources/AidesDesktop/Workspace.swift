import AidesCore
import Foundation
import Observation

@MainActor
@Observable
final class Workspace {
    let fileRelay = DeviceFileRelay()
    let computerRelay = ComputerUseRelay()
    let appshots = ComputerAppshotCapture()
    let toolkitNotifications = ToolkitDesktopNotifications()
    var state = AppState()
    var memories: [MemoryRecord] = []
    var address = ServerEndpoint.localAddress
    var deviceName = Host.current().localizedName ?? "Mac"
    var inviteCode = ""
    var newInvite: String?
    var error: String?
    var connectionError: String?
    var isWorking = false
    var isConnected = false
    var deviceID: UUID?

    private var activeReplyPreview: ReplyPreview?
    @ObservationIgnored private var replyTask: Task<Void, Never>?
    @ObservationIgnored private var client: ServerClient?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var hasRestored = false

    func restore() async {
        guard !hasRestored else { return }
        hasRestored = true
        address = UserDefaults.standard.string(forKey: "aides.serverAddress") ?? ServerEndpoint.localAddress
        await perform {
            let endpoint = try ServerEndpoint(address)
            guard let credential = try CredentialStore.read(for: endpoint) else { return }
            try await connect(endpoint, credential: credential)
        }
    }

    func pair() async {
        await perform {
            let endpoint = try ServerEndpoint(address)
            try await redeem(inviteCode.trimmingCharacters(in: .whitespacesAndNewlines), endpoint: endpoint)
        }
    }

    func reconnect() async {
        await perform {
            let endpoint = try ServerEndpoint(address)
            guard let credential = try CredentialStore.read(for: endpoint) else {
                throw ServerError.response(status: 401, message: "Pair this Mac first.")
            }
            try await connect(endpoint, credential: credential)
        }
    }

    func startLocalService() async {
        await perform {
            let endpoint = try ServerEndpoint(ServerEndpoint.localAddress)
            _ = try await LocalService.run("start")
            let service = ServerClient(endpoint: endpoint)
            try await waitForLocalService(service)
            if let credential = try CredentialStore.read(for: endpoint) {
                do {
                    try await connect(endpoint, credential: credential)
                    return
                } catch let failure as ServerError where failure.isUnauthorized {
                    try CredentialStore.delete(for: endpoint)
                }
            }
            let code = try await LocalService.run("invite")
            try await redeem(code, endpoint: endpoint)
        }
    }

    private func waitForLocalService(_ client: ServerClient) async throws {
        var lastError: Error?
        for _ in 0..<12 {
            try Task.checkCancellation()
            do {
                let _: HealthResponse = try await client.get(["health"])
                return
            } catch {
                lastError = error
                try await Task.sleep(for: .milliseconds(300))
            }
        }
        if let lastError { throw lastError }
    }

    private func redeem(_ code: String, endpoint: ServerEndpoint) async throws {
        let service = ServerClient(endpoint: endpoint)
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let credential: AccountCredential = try await service.post(
            ["pair"], body: PairRequest(code: code, name: name.isEmpty ? "Mac" : name)
        )
        do {
            try CredentialStore.save(credential, for: endpoint)
        } catch {
            let authenticated = ServerClient(endpoint: endpoint, credential: credential)
            let _: AppState? = try? await authenticated.delete(["devices", credential.deviceID.uuidString])
            throw error
        }
        try await connect(endpoint, credential: credential)
        inviteCode = ""
    }

    private func connect(_ endpoint: ServerEndpoint, credential: AccountCredential) async throws {
        let service = ServerClient(endpoint: endpoint, credential: credential)
        let initial: AppState = try await service.get(["state"])
        eventTask?.cancel()
        replyTask?.cancel()
        activeReplyPreview = nil
        toolkitNotifications.stop()
        appshots.stop()
        state = initial
        memories = []
        client = service
        deviceID = credential.deviceID
        address = endpoint.url.absoluteString
        UserDefaults.standard.set(address, forKey: "aides.serverAddress")
        isConnected = true
        connectionError = nil
        startEvents(using: service)
        startReplyPreviews(using: service)
        fileRelay.start(service)
        computerRelay.start(service)
    }

    func disconnect() {
        fileRelay.stop()
        computerRelay.stop()
        appshots.stop()
        toolkitNotifications.stop()
        eventTask?.cancel()
        eventTask = nil
        client = nil
        replyTask?.cancel()
        replyTask = nil
        activeReplyPreview = nil
        deviceID = nil
        state = AppState()
        memories = []
        newInvite = nil
        isConnected = false
        connectionError = nil
    }

    func forgetConnection() async {
        await perform {
            let endpoint = try ServerEndpoint(address)
            try CredentialStore.delete(for: endpoint)
            disconnect()
        }
    }

    private func startEvents(using service: ServerClient) {
        eventTask = Task { [weak self] in
            var usesEventStream = true
            while !Task.isCancelled {
                guard let revision = self?.state.revision else { return }
                do {
                    let next: AppState
                    if usesEventStream {
                        next = try await service.get(
                            ["events"], query: [URLQueryItem(name: "after", value: String(revision))]
                        )
                    } else {
                        next = try await service.get(["state"])
                    }
                    guard !Task.isCancelled else { return }
                    self?.apply(next)
                    self?.connectionError = nil
                    if next.revision == revision || !usesEventStream {
                        try await Task.sleep(for: .seconds(1))
                    }
                } catch let failure as ServerError where failure.isUnauthorized {
                    guard !Task.isCancelled else { return }
                    self?.disconnect()
                    self?.error = "This device is no longer authorized. Pair it again from your server Mac."
                    return
                } catch ServerError.response(404, _) where usesEventStream {
                    usesEventStream = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.connectionError = "Connection interrupted. Reconnecting to the server…"
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
    }

    func replyPreview(for threadID: UUID) -> ReplyPreview? {
        guard let preview = activeReplyPreview, preview.threadID == threadID,
              state.tasks.contains(where: { $0.id == preview.id && $0.status == .running }) else { return nil }
        return preview
    }

    private func startReplyPreviews(using service: ServerClient) {
        replyTask = Task { [weak self] in
            var received: ReplyPreview?
            while !Task.isCancelled && self != nil {
                let query = received.map { preview in
                    [
                        URLQueryItem(name: "after", value: preview.attemptID.uuidString),
                        URLQueryItem(name: "bytes", value: String(preview.text.utf8.count))
                    ]
                } ?? []
                do {
                    let update: ReplyPreviewUpdate = try await service.get(["reply-preview"], query: query)
                    guard !Task.isCancelled else { return }
                    received = update.preview
                    if let preview = update.preview {
                        self?.activeReplyPreview = preview
                    }
                    // The workspace state replaces the last preview with the saved reply.
                } catch ServerError.response(404, _) {
                    return
                } catch let failure as ServerError where failure.isUnauthorized {
                    return
                } catch {
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    private func apply(_ newState: AppState) {
        guard newState.revision >= state.revision else { return }
        toolkitNotifications.receive(newState, after: state)
        if let id = activeReplyPreview?.id,
           let task = newState.tasks.first(where: { $0.id == id }),
           task.status != .running && task.status != .queued {
            activeReplyPreview = nil
        }
        state = newState
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do { try await operation() }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func authenticated() throws -> ServerClient {
        guard let client else {
            throw ServerError.response(status: 401, message: "Pair this Mac with an aides server first.")
        }
        return client
    }

    private func update<Body: Encodable & Sendable>(_ route: [String], _ body: Body) async throws {
        let newState: AppState = try await authenticated().post(route, body: body)
        apply(newState)
    }

    var canConnectChatGPTOnThisMac: Bool {
        isConnected && client?.endpoint.url.host == "127.0.0.1"
    }

    func startChatGPTSignIn() async -> URL? {
        var address: URL?
        await perform {
            let result: ChatGPTSignIn = try await authenticated().post(["models", "chatgpt", "sign-in"], body: ChatGPTAction())
            guard result.url.scheme == "https", result.url.host == "auth.openai.com",
                  result.url.path == "/api/accounts/authorize" else { throw ServerError.invalidResponse }
            address = result.url
        }
        return address
    }

    func refreshChatGPTModels() async {
        await perform { try await update(["models", "chatgpt", "refresh"], ChatGPTAction()) }
    }

    func disconnectChatGPT() async {
        await perform {
            let result: ChatGPTSignOut = try await authenticated().delete(["models", "chatgpt"])
            apply(result.state)
            if !result.revoked {
                error = "Signed out on this Mac. OpenAI did not confirm revocation. You can disconnect Aides in ChatGPT Settings."
            }
        }
    }

    func createConversation(_ title: String, role: String, projectID: UUID?) async -> UUID? {
        var created: UUID?
        await perform {
            let known = Set(state.threads.map(\.id))
            try await update(["threads"], ThreadRequest(title: title, role: role, projectID: projectID))
            created = state.threads.last { $0.title == title && $0.role.rawValue == role && !known.contains($0.id) }?.id
        }
        return created
    }

    func selectModel(_ modelID: UUID, in conversationID: UUID) async {
        await perform {
            try await update(["threads", conversationID.uuidString, "model"], ChatModelSelection(modelID: modelID))
        }
    }

    func send(
        _ message: String, in conversationID: UUID, modelID: UUID, approveCloud: Bool,
        toolkitResourceID: UUID? = nil, toolkitMailAccountID: String? = nil,
        computerObservation: ComputerObservation? = nil, attachments: [ChatFileAttachment] = []
    ) async -> Bool {
        var sent = false
        await perform {
            try await update(
                ["threads", conversationID.uuidString, attachments.isEmpty ? "messages" : "attachment-messages"],
                MessageRequest(
                    text: message, modelID: modelID, approveCloud: approveCloud,
                    toolkitResourceID: toolkitResourceID, toolkitMailAccountID: toolkitMailAccountID,
                    computerObservation: computerObservation, attachments: attachments.isEmpty ? nil : attachments
                )
            )
            sent = true
        }
        return sent
    }

    func archive(_ id: UUID, report: String) async -> Bool {
        var archived = false
        await perform {
            try await update(["threads", id.uuidString, "archive"], ArchiveRequest(report: report))
            archived = true
        }
        return archived
    }

    func createProject(_ name: String, directory: String?) async -> UUID? {
        var created: UUID?
        await perform {
            let known = Set(state.projects.map(\.id))
            try await update(["projects"], ProjectRequest(name: name, directory: directory))
            created = state.projects.last { $0.name == name && !known.contains($0.id) }?.id
        }
        return created
    }

    func createTask(_ request: TaskRequest) async -> UUID? {
        var created: UUID?
        await perform {
            let known = Set(state.tasks.map(\.id))
            try await update(["tasks"], request)
            created = state.tasks.last { $0.title == request.title && !known.contains($0.id) }?.id
        }
        return created
    }

    func setProjectWatching(_ id: UUID, enabled: Bool) async {
        await perform { try await update(["projects", id.uuidString, "watch"], ProjectWatchRequest(enabled: enabled)) }
    }

    func createCodeProposal(_ request: CodeProposalRequest) async -> UUID? {
        var created: UUID?
        await perform {
            let known = Set(state.tasks.map(\.id))
            try await update(["code-proposals"], request)
            created = state.tasks.last { $0.kind == .codeProposal && $0.title == request.title && !known.contains($0.id) }?.id
        }
        return created
    }

    func codeProposal(_ id: UUID) async throws -> CodeProposalDetail {
        try await authenticated().get(["code-proposals", id.uuidString])
    }

    func applyCodeProposal(_ id: UUID, path: String) async -> Bool {
        var applied = false
        await perform {
            try await update(["code-proposals", id.uuidString, "apply"], ApplyCodeProposalRequest(path: path))
            applied = true
        }
        return applied
    }

    func createReview(_ request: ReviewRequest) async -> UUID? {
        var created: UUID?
        await perform {
            let known = Set(state.tasks.map(\.id))
            try await update(["reviews"], request)
            created = state.tasks.last { $0.kind == .review && $0.title == request.title && !known.contains($0.id) }?.id
        }
        return created
    }

    func clarifyReview(_ id: UUID, clarification: String) async -> Bool {
        var sent = false
        await perform {
            try await update(["reviews", id.uuidString, "clarify"], ReviewClarification(clarification: clarification))
            sent = true
        }
        return sent
    }

    func finishReview(_ id: UUID) async {
        await perform { try await update(["reviews", id.uuidString, "finish"], EmptyRequest()) }
    }

    func createSchedule(_ request: ScheduleRequest) async -> Bool {
        var created = false
        await perform {
            try await update(["schedules"], request)
            created = true
        }
        return created
    }

    func confirmSchedule(suggestedBy messageID: UUID) async {
        await perform {
            try await update(["schedules", "suggestions", messageID.uuidString, "accept"], EmptyRequest())
        }
    }

    func confirmToolkit(suggestedBy messageID: UUID) async -> ToolkitInvocation? {
        var invocation: ToolkitInvocation?
        await perform {
            invocation = try await toolkitPost(["suggestions", messageID.uuidString, "accept"], body: EmptyRequest())
            await fileRelay.refresh()
        }
        return invocation
    }

    func prepareToolkitMail(suggestedBy id: UUID) async -> ToolkitMailDraft? {
        var draft: ToolkitMailDraft?
        await perform {
            draft = try await toolkitPost(["mail", "suggestions", id.uuidString, "prepare"], body: EmptyRequest())
        }
        return draft
    }

    func toolkitGet<Response: Decodable & Sendable>(_ path: [String]) async throws -> Response {
        try await authenticated().get(["toolkit"] + path)
    }

    func toolkitDelete<Response: Decodable & Sendable>(_ path: [String]) async throws -> Response {
        try await authenticated().delete(["toolkit"] + path)
    }

    func toolkitDeviceName(_ id: UUID) -> String {
        if id == deviceID { return L10n.text("This Mac") }
        return state.devices.first { $0.id == id }?.name ?? L10n.text("Paired Mac")
    }

    func toolkitPost<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ path: [String], body: Body
    ) async throws -> Response {
        try await authenticated().post(["toolkit"] + path, body: body)
    }

    func setSchedulePaused(_ id: UUID, paused: Bool) async {
        await perform { try await update(["schedules", id.uuidString, "pause"], PauseRequest(paused: paused)) }
    }

    func resume(_ id: UUID) async {
        await perform { try await update(["tasks", id.uuidString, "resume"], EmptyRequest()) }
    }

    func cancel(_ taskID: UUID) async {
        await perform { try await update(["tasks", taskID.uuidString, "cancel"], EmptyRequest()) }
    }

    func approve(_ taskID: UUID, approved: Bool) async {
        await perform { try await update(["tasks", taskID.uuidString, "approve"], ApprovalRequest(approved: approved)) }
    }

    func saveSettings(modelID: UUID?, preference: String, reviewModelID: UUID?, clearReviewModel: Bool) async {
        await perform {
            let input = SettingsRequest(
                defaultModelID: modelID, preference: preference,
                reviewModelID: reviewModelID, clearReviewModel: clearReviewModel
            )
            try await update(["settings"], input)
        }
    }

    func saveReplyPreference(_ preference: String) async -> Bool {
        var saved = false
        await perform {
            try await update(["settings"], ReplyPreferenceRequest(preference: preference))
            saved = true
        }
        return saved
    }

    func addModel(_ request: ModelRequest) async -> Bool {
        var saved = false
        await perform {
            try await update(["models"], request)
            saved = true
        }
        return saved
    }

    func createInvite() async {
        await perform {
            let result: InviteResponse = try await authenticated().post(["pair", "invites"], body: EmptyRequest())
            newInvite = result.code
        }
    }

    func revokeDevice(_ id: UUID) async {
        await perform {
            let wasCurrent = id == deviceID
            let currentEndpoint = try ServerEndpoint(address)
            let result: AppState = try await authenticated().delete(["devices", id.uuidString])
            if wasCurrent {
                disconnect()
                try CredentialStore.delete(for: currentEndpoint)
            } else {
                apply(result)
            }
        }
    }

    func refreshMemories() async {
        await perform { memories = try await authenticated().get(["memory"]) }
    }

    func saveMemory(_ request: MemoryRequest) async -> Bool {
        var saved = false
        await perform {
            memories = try await authenticated().post(["memory"], body: request)
            saved = true
        }
        return saved
    }

    func deleteMemory(_ id: UUID) async {
        await perform { memories = try await authenticated().delete(["memory", id.uuidString]) }
    }
}

private struct EmptyRequest: Encodable {}
private struct HealthResponse: Decodable & Sendable { let status: String }
private struct PairRequest: Encodable { let code: String; let name: String }
private struct InviteResponse: Decodable & Sendable { let code: String }
private struct ThreadRequest: Encodable { let title: String; let role: String; let projectID: UUID? }
private struct ArchiveRequest: Encodable { let report: String }
private struct ChatGPTAction: Encodable {}
private struct ChatGPTSignIn: Decodable { let url: URL }
private struct ChatGPTSignOut: Decodable { let state: AppState; let revoked: Bool }
private struct ChatModelSelection: Encodable { let modelID: UUID }

private struct MessageRequest: Encodable {
    let text: String
    let modelID: UUID
    let approveCloud: Bool
    let toolkitResourceID: UUID?
    let toolkitMailAccountID: String?
    let computerObservation: ComputerObservation?
    let attachments: [ChatFileAttachment]?
}
private struct ApplyCodeProposalRequest: Encodable { let path: String }
private struct ProjectWatchRequest: Encodable { let enabled: Bool }
private struct ProjectRequest: Encodable { let name: String; let directory: String? }
private struct PauseRequest: Encodable { let paused: Bool }
private struct ApprovalRequest: Encodable { let approved: Bool }
private struct ReplyPreferenceRequest: Encodable { let preference: String }

private struct SettingsRequest: Encodable {
    let defaultModelID: UUID?
    let preference: String
    let reviewModelID: UUID?
    let clearReviewModel: Bool
}

struct TaskRequest: Encodable {
    let title: String
    let instruction: String?
    let threadID: UUID?
    let projectID: UUID?
    let modelID: UUID?
    let scheduledAt: Date?
    let sharedMemoryIDs: [UUID]?
    var toolkitResourceID: UUID? = nil
    var toolkitInvocationID: UUID? = nil
    var toolkitLocalSelection: ToolkitWorkerSelection? = nil
    var toolkitMailAccountID: String? = nil
}

struct ToolkitWorkerSelection: Encodable {
    let action: String
    let query: String?
    let path: String?
}

struct ReviewRequest: Encodable {
    let title: String
    let instruction: String
    let modelIDs: [UUID]
    let threadID: UUID?
    let projectID: UUID?
}

private struct ReviewClarification: Encodable { let clarification: String }

struct ScheduleRequest: Encodable {
    let title: String
    let threadID: UUID?
    let projectID: UUID?
    let modelID: UUID?
    let kind: String
    let repeatRule: String
    let timeZone: String
    let firstRun: Date
}

struct ModelRequest: Encodable {
    let name: String
    let kind: String
    let endpoint: String
    let model: String
    let apiKey: String?
}

struct MemoryRequest: Encodable {
    let key: String
    let value: String
    let scope: String
    let sensitivity: String
    let sourceMessageID: UUID?
}

enum LocalService {
    static var isBundled: Bool { Bundle.main.url(forResource: "aides-service", withExtension: nil) != nil }

    static func run(_ command: String) async throws -> String {
        guard let executable = Bundle.main.url(forResource: "aides-service", withExtension: nil) else {
            throw ServerError.response(status: 404, message: "Use the packaged aides app to start a local server, or start AidesServer manually.")
        }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = [command]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw ServerError.response(
                    status: 500, message: "The background service could not complete “\(command)”."
                )
            }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}
