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
    private(set) var address = ServerEndpoint.localAddress
    let deviceName = Host.current().localizedName ?? "Mac"
    var newInvite: String?
    let isPreview: Bool
    var cloudError: String?
    var error: String?
    var connectionError: String?
    private(set) var connectionActionError: String?
    var isWorking = false
    var isConnected = false
    var deviceID: UUID?
    private(set) var isConnectionBusy = true
    private(set) var workspaceResetRevision = 0
    private(set) var localServerStatus = "Starting local App Server…"
    private var connection = WorkspaceConnection(mode: .local)
    private var hasLoadedConnection = false
    private let connectionStore = WorkspaceConnectionStore.application

    var isLocalMode: Bool { connection.mode.isLocal }
    var hasPendingTransition: Bool { connection.transition != nil }

    private var activeReplyPreview: ReplyPreview?
    @ObservationIgnored private var replyTask: Task<Void, Never>?
    @ObservationIgnored private var client: ServerClient?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var hasRestored = false
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?

    @ObservationIgnored private var chatGPTStatusTask: Task<Void, Never>?

    init(preview: Bool = false) {
        isPreview = preview
        if preview {
            state = CloudPreviewData.initialState()
            isConnected = true
            isConnectionBusy = false
            localServerStatus = "Local App Server is running."
        }
    }

    func restore() async {
        guard !isPreview, !hasRestored else { return }
        hasRestored = true
        isConnectionBusy = false
        await Task { await retryConnection() }.value
    }

    func retryConnection() async {
        await connectionOperation {
            try await loadConnection()
            let rolledBackLocal = connection.transition?.step == .checkingRemote
            if hasPendingTransition {
                try await transition().resume(connection)
            }
            if !rolledBackLocal {
                try await openConfiguredConnection()
            }
        }
    }

    func localWorkspaceRequiresConfirmation() async -> Bool? {
        guard !isPreview, isLocalMode, !hasPendingTransition, !isConnectionBusy, !isWorking else { return nil }
        var required: Bool?
        await connectionOperation(reportWhileConnected: true) {
            try await loadConnection()
            if isLocalMode {
                required = try await localWorkspaceHasData(automaticDevice: deviceID)
            }
        }
        return required
    }

    func switchToLocal() async {
        guard !hasPendingTransition else { return }
        await connectionOperation {
            try await loadConnection()
            guard case .remote(let oldAddress) = connection.mode else { return }
            try await transition().leaveRemote(oldAddress, for: .local)
            try await openConfiguredConnection()
        }
    }

    func switchToRemote(address requestedAddress: String, code: String, name: String, confirmed: Bool) async {
        guard !hasPendingTransition else { return }
        await connectionOperation(reportWhileConnected: true) {
            try await loadConnection()
            let endpoint = try ServerEndpoint(requestedAddress)
            guard !endpoint.isLoopback else { throw ConnectionChangeError.enterRemoteAddress }
            let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { throw ConnectionChangeError.enterPairingCode }
            let target = endpoint.url.absoluteString
            switch connection.mode {
            case .local:
                let localEndpoint = try await configuredLocalEndpoint()
                let automaticDevice = try CredentialStore.read(for: localEndpoint)?.deviceID
                let location = try await LocalService.run("workspace-location")
                try await transition(pairCode: code, name: name, automaticDevice: automaticDevice)
                    .switchToRemote(fromLocalAt: localEndpoint.url.absoluteString, location: location,
                                    to: target, confirmed: confirmed)
                try await connectSavedRemote(endpoint)
            case .remote(let current):
                if current != target {
                    try await transition().leaveRemote(current, for: .remote(target))
                }
                let (credential, initial) = try await verifyPairing(code, name: name, endpoint: endpoint) {
                    try CredentialStore.save($0, for: endpoint)
                }
                activate(endpoint, credential: credential, state: initial)
            }
        }
    }

    private func loadConnection() async throws {
        guard !hasLoadedConnection else { return }
        if let saved = try connectionStore.load() {
            connection = saved
        } else {
            let legacy = UserDefaults.standard.string(forKey: "aides.serverAddress")
            let endpoint = legacy.flatMap { try? ServerEndpoint($0) }
            let mode: WorkspaceServerMode
            if let endpoint, endpoint.url.absoluteString != ServerEndpoint.localAddress {
                let local = endpoint.isLoopback ? try? await configuredLocalEndpoint() : nil
                mode = endpoint.url == local?.url ? .local : .remote(endpoint.url.absoluteString)
            } else {
                mode = .local
            }
            try persistConnection(WorkspaceConnection(mode: mode))
        }
        hasLoadedConnection = true
        if case .remote(let remote) = connection.mode { address = remote }
    }

    private func persistConnection(_ next: WorkspaceConnection) throws {
        try connectionStore.save(next)
        connection = next
        if case .remote(let remote) = next.mode { address = remote }
        UserDefaults.standard.removeObject(forKey: "aides.serverAddress")
    }

    private func connectionOperation(reportWhileConnected: Bool = false, _ action: () async throws -> Void) async {
        guard !isPreview, !isConnectionBusy, !isWorking else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        isConnectionBusy = true
        connectionActionError = nil
        let previousConnectionError = connectionError
        connectionError = nil
        defer { isConnectionBusy = false }
        do {
            try await action()
        } catch is CancellationError {
            connectionError = "Connection setup was interrupted. Try again."
        } catch {
            if reportWhileConnected && isConnected {
                connectionActionError = error.localizedDescription
                connectionError = previousConnectionError
            } else {
                connectionError = error.localizedDescription
            }
            if (error as? ServerError)?.isUnauthorized != true {
                scheduleRemoteReconnect()
            }
        }
    }

    private func transition(
        pairCode: String = "", name: String = "", automaticDevice: UUID? = nil
    ) -> WorkspaceTransition {
        WorkspaceTransition(
            save: { try self.persistConnection($0) },
            hasLocalData: { try await self.localWorkspaceHasData(automaticDevice: automaticDevice) },
            stopLocal: { location in
                self.disconnect()
                try await self.disableLocalServer(location: location)
            },
            startLocal: { try await self.openLocal() },
            verifyRemote: { address, id in
                let endpoint = try ServerEndpoint(address)
                _ = try await self.verifyPairing(pairCode, name: name, endpoint: endpoint) {
                    try CredentialStore.stage($0, transitionID: id)
                }
            },
            finalizeRemoteCredential: { remote, id in
                let endpoint = try ServerEndpoint(remote)
                try CredentialStore.finalize(transitionID: id, for: endpoint)
            },
            eraseLocal: { location in
                _ = try await LocalService.run("erase-workspace", arguments: [location])
            },
            clearClient: { try self.clearClientWorkspace(at: $0) },
            clearSavedRemoteCredential: { try CredentialStore.delete(for: ServerEndpoint($0)) },
            prepareFreshLocal: { id in
                _ = try await LocalService.run("prepare-fresh", arguments: [id.uuidString])
            },
            discardRemoteCredential: { try CredentialStore.discard(transitionID: $0) }
        )
    }

    private func clearClientWorkspace(at oldAddress: String) throws {
        disconnect()
        toolkitNotifications.clearWorkspace()
        workspaceResetRevision += 1
        try WorkspaceClientData.clear(for: ServerEndpoint(oldAddress))
    }

    private func localWorkspaceHasData(automaticDevice: UUID?) async throws -> Bool {
        let arguments = automaticDevice.map { [$0.uuidString] } ?? []
        return try await LocalService.run("workspace-data", arguments: arguments) != "no"
    }

    private func configuredLocalEndpoint() async throws -> ServerEndpoint {
        try await ServerEndpoint(LocalService.run("address"))
    }

    private func openConfiguredConnection() async throws {
        switch connection.mode {
        case .local:
            try await openLocal()
        case .remote(let address):
            try await disableLocalServer()
            try await connectSavedRemote(ServerEndpoint(address))
        }
    }

    private func disableLocalServer(location: String? = nil) async throws {
        do {
            _ = try await LocalService.run("stop", arguments: location.map { [$0] } ?? [])
            localServerStatus = "Local App Server is disabled."
        } catch {
            localServerStatus = "Could not disable the local App Server."
            throw error
        }
    }

    private func openLocal() async throws {
        localServerStatus = "Starting local App Server…"
        do {
            let endpoint = try await configuredLocalEndpoint()
            address = endpoint.url.absoluteString
            _ = try await LocalService.run("start")
            try await waitForLocalService(ServerClient(endpoint: endpoint))
            localServerStatus = "Local App Server is running."
            if let credential = try CredentialStore.read(for: endpoint) {
                do {
                    try await connect(endpoint, credential: credential)
                    return
                } catch let failure as ServerError where failure.isUnauthorized {
                    try CredentialStore.delete(for: endpoint)
                }
            }
            let code = try await LocalService.run("invite")
            let (credential, initial) = try await verifyPairing(code, name: deviceName, endpoint: endpoint) {
                try CredentialStore.save($0, for: endpoint)
            }
            activate(endpoint, credential: credential, state: initial)
        } catch {
            if localServerStatus == "Starting local App Server…" {
                localServerStatus = "Could not connect to the local App Server."
            }
            throw error
        }
    }

    private func connectSavedRemote(_ endpoint: ServerEndpoint) async throws {
        guard let credential = try CredentialStore.read(for: endpoint) else {
            throw ConnectionChangeError.enterPairingCode
        }
        try await connect(endpoint, credential: credential)
    }

    private func scheduleRemoteReconnect() {
        guard !isConnected, !hasPendingTransition, case .remote(let address) = connection.mode,
              let endpoint = try? ServerEndpoint(address),
              (try? CredentialStore.read(for: endpoint)) != nil else { return }
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            await self.retryConnection()
        }
    }

    private func waitForLocalService(_ client: ServerClient) async throws {
        for _ in 0..<30 {
            try Task.checkCancellation()
            do {
                let _: HealthResponse = try await client.get(["health"])
                return
            } catch {
                try await Task.sleep(for: .milliseconds(300))
            }
        }
        throw ConnectionChangeError.localServiceStillStarting
    }

    private func verifyPairing(
        _ code: String, name: String, endpoint: ServerEndpoint,
        save: (AccountCredential) throws -> Void
    ) async throws -> (AccountCredential, AppState) {
        let service = ServerClient(endpoint: endpoint)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let credential: AccountCredential = try await service.post(
            ["pair"], body: PairRequest(code: code, name: name.isEmpty ? "Mac" : name)
        )
        let authenticated = ServerClient(endpoint: endpoint, credential: credential)
        do {
            let initial: AppState = try await authenticated.get(["state"])
            try save(credential)
            return (credential, initial)
        } catch {
            let _: AppState? = try? await authenticated.delete(["devices", credential.deviceID.uuidString])
            throw error
        }
    }

    private func connect(_ endpoint: ServerEndpoint, credential: AccountCredential) async throws {
        let service = ServerClient(endpoint: endpoint, credential: credential)
        let initial: AppState = try await service.get(["state"])
        activate(endpoint, credential: credential, state: initial)
    }

    private func activate(_ endpoint: ServerEndpoint, credential: AccountCredential, state initial: AppState) {
        let service = ServerClient(endpoint: endpoint, credential: credential)
        eventTask?.cancel()
        replyTask?.cancel()
        chatGPTStatusTask?.cancel()
        activeReplyPreview = nil
        toolkitNotifications.stop()
        appshots.stop()
        state = initial
        memories = []
        client = service
        deviceID = credential.deviceID
        address = endpoint.url.absoluteString
        isConnected = true
        connectionError = nil
        startEvents(using: service)
        startReplyPreviews(using: service)
        fileRelay.start(service)
        computerRelay.start(service)
    }

    private func disconnect() {
        chatGPTStatusTask?.cancel()
        chatGPTStatusTask = nil
        cloudError = nil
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
        guard !isWorking, !isConnectionBusy else { return }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do { try await operation() }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    func authenticated() throws -> ServerClient {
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
        isPreview || (isConnected && client?.endpoint.url.host == "127.0.0.1")
    }

    func startChatGPTSignIn(replacing: Bool) async -> URL? {
        guard !isPreview else { return nil }
        var address: URL?
        let started = await cloudAction {
            let result: ChatGPTSignIn = try await authenticated().post(["models", "chatgpt", "sign-in"], body: CloudSignInForm(replace: replacing))
            address = result.url
        }
        if started { monitorChatGPTSignIn() }
        return address
    }

    private func monitorChatGPTSignIn() {
        chatGPTStatusTask?.cancel()
        let previous = state.cloudConnections?.first { $0.method == .chatGPTSubscription }
        chatGPTStatusTask = Task { [weak self] in
            for _ in 0..<123 {
                do {
                    try await Task.sleep(for: .seconds(5))
                    guard let self else { return }
                    let current = state.cloudConnections?.first { $0.method == .chatGPTSubscription }
                    if current?.id != previous?.id || current?.credentialRevision != previous?.credentialRevision { return }
                    let status: CloudSignInStatus = try await authenticated().get(["models", "chatgpt", "sign-in"])
                    if let message = status.error {
                        cloudError = message
                        return
                    }
                } catch is CancellationError {
                    return
                } catch {
                    // The existing state poll remains responsible for reconnection.
                    continue
                }
            }
        }
    }

    func refreshChatGPTModels() async {
        _ = await cloudAction {
            guard !isPreview else { return }
            try await update(["models", "chatgpt", "refresh"], ChatGPTAction())
        }
    }

    func completePreviewChatGPTSignIn(replacing: Bool) async -> Bool {
        guard isPreview else { return false }
        return await cloudAction {
            try savePreviewCloudConnection(.chatGPTSubscription, replacing: replacing)
        }
    }

    func saveCloudKey(method: CloudConnectionMethod, key: String, replacing: Bool) async -> Bool {
        await cloudAction {
            if isPreview {
                guard key.count >= 4 else {
                    throw StorageError("Use at least four characters for a preview key.")
                }
                try savePreviewCloudConnection(method, replacing: replacing)
            } else {
                try await update(["models", "cloud", method.rawValue, "key"], CloudKeyForm(apiKey: key, replace: replacing))
            }
        }
    }

    private func savePreviewCloudConnection(_ method: CloudConnectionMethod, replacing: Bool) throws {
        let exists = state.cloudConnections?.contains(where: { $0.method == method }) == true
        guard exists == replacing else { throw StorageError("The connection changed. Refresh the list and try again.") }
        CloudPreviewData.save(method, to: &state)
    }

    func enableCloudConnection(_ id: UUID) async -> Bool {
        await cloudAction {
            if isPreview {
                guard state.enableCloudConnection(id) else { throw StorageError("The connection is no longer available.") }
            } else {
                try await update(["models", "cloud", id.uuidString, "enable"], ChatGPTAction())
            }
        }
    }

    func removeCloudConnection(_ id: UUID) async -> Bool {
        await cloudAction {
            if isPreview {
                state.cloudConnections?.removeAll { $0.id == id }
                state.models.removeAll { $0.connectionID == id }
            } else if state.cloudConnections?.contains(where: { $0.id == id && $0.method == .chatGPTSubscription }) == true {
                let result: ChatGPTSignOut = try await authenticated().delete(["models", "chatgpt"])
                apply(result.state)
                if !result.revoked {
                    cloudError = "Signed out on this Mac. OpenAI did not confirm revocation. You can disconnect Aides in ChatGPT Settings."
                }
            } else {
                let result: AppState = try await authenticated().delete(["models", "cloud", id.uuidString])
                apply(result)
            }
        }
    }

    private func cloudAction(_ operation: () async throws -> Void) async -> Bool {
        guard !isWorking, !isConnectionBusy else { return false }
        isWorking = true
        cloudError = nil
        defer { isWorking = false }
        do {
            try await operation()
            return true
        } catch is CancellationError {
            return false
        } catch {
            cloudError = error.localizedDescription
            return false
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

    func rebindLegacyModel(section: String, id: UUID, modelID: UUID) async {
        await perform {
            try await update([section, id.uuidString, "model"], ChatModelSelection(modelID: modelID))
        }
    }

    func configureLocalModel(id: UUID, contextLength: Int?, useDefaultContext: Bool) async -> Bool {
        var saved = false
        await perform {
            try await update(["local-models", "profile"], LocalModelProfileForm(
                id: id, contextLength: contextLength, useDefaultContext: useDefaultContext
            ))
            saved = true
        }
        return saved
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

private struct LocalModelProfileForm: Encodable {
    let id: UUID
    let contextLength: Int?
    let useDefaultContext: Bool
}

struct MemoryRequest: Encodable {
    let key: String
    let value: String
    let scope: String
    let sensitivity: String
    let sourceMessageID: UUID?
}

enum LocalService {
    static func run(_ command: String, arguments: [String] = []) async throws -> String {
        guard let executable = Bundle.main.url(forResource: "aides-service", withExtension: nil) else {
            throw ServerError.response(status: 404, message: "Use the packaged aides app to start a local server, or start AidesServer manually.")
        }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = [command] + arguments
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

private struct CloudKeyForm: Encodable {
    let apiKey: String
    let replace: Bool
}

private struct CloudSignInStatus: Decodable {
    let error: String?
}

private struct CloudSignInForm: Encodable { let replace: Bool }
