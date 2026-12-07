import AidesCore
import AidesExecution
import Darwin
import Foundation
import Vapor

struct AidesService: Sendable {
    let host: Host
    let store: StateStore<ServerState>
    let jobs: JobRunner
    let chatGPT: ChatGPTConnection
    let computer: ComputerRuns
    let commands: ToolkitCommandJobs
    let feeds: ToolkitFeedMonitor
    let localModels: LocalModelLibrary
    let cloudCatalog: @Sendable (CloudConnectionMethod, String) async throws -> [CloudModel]

    init(
        host: Host,
        chatGPTProvider: ChatGPTConnection.Provider = .init(),
        cloudCatalog: @escaping @Sendable (CloudConnectionMethod, String) async throws -> [CloudModel] = {
            try await ModelClient().discoverModels(for: $0, apiKey: $1)
        }
    ) async throws {
        self.host = host
        self.cloudCatalog = cloudCatalog
        let store = try StateStore(directory: host.directory, defaultState: ServerState())
        self.store = store
        let localModels = LocalModelLibrary(directory: host.modelCacheDirectory, store: store)
        self.localModels = localModels
        let chatGPT = ChatGPTConnection(host: host, store: store, provider: chatGPTProvider)
        self.chatGPT = chatGPT
        jobs = JobRunner(host: host, store: store, chatGPT: chatGPT, localModels: localModels)
        computer = ComputerRuns(store: store, localModels: localModels)
        commands = ToolkitCommandJobs(store: store)
        feeds = ToolkitFeedMonitor(store: store)
        if await store.snapshot().app.cloudConnections == nil {
            let chatGPTID = await chatGPT.migrationID()
            try await store.update { state in
                state.app.migrateCloudConnections(chatGPTID: chatGPTID)
                state.revise()
            }
        }
        if LocalModelMigration.needsMigration(await store.snapshot()) {
            try await store.update { state in
                LocalModelMigration.apply(to: &state)
                state.revise()
            }
        }
        try await localModels.restoreProfiles()
        let snapshot = await store.snapshot()
        let recoveringTasks = snapshot.app.tasks.contains { work in
            work.status == .running || (work.kind == .retiredMail && !work.status.isTerminal)
        }
        let recoveringFileJobs = snapshot.deviceFiles?.jobs.contains { $0.status == .running } == true
        let recoveringCommands = snapshot.toolkitCommandRuns?.values.contains { $0.status.isActive } == true
        let recoveringMail = snapshot.toolkitMailDrafts?.values.contains { $0.status == .sending } == true
        let recoveringArchives = snapshot.toolkitMailArchives?.values.contains { $0.status == .archiving } == true
        let recoveringGitHub = snapshot.toolkitGitHubWrites?.values.contains { $0.status == .submitting } == true
        let recoveringComputer = snapshot.computerRuns?.values.contains { $0.run.status.isActive } == true
        if recoveringTasks || recoveringFileJobs || recoveringCommands || recoveringMail || recoveringArchives || recoveringGitHub || recoveringComputer {
            try await store.update { state in
                ComputerRuns.recover(in: &state)
                Self.interruptToolkitMailDispatches(in: &state)
                Self.interruptToolkitMailArchives(in: &state)
                Self.interruptToolkitGitHubWrites(in: &state)
                state.deviceFiles?.interruptClaims(at: .now)
                state.deviceFiles?.trimHistory()
                if var runs = state.toolkitCommandRuns {
                    for id in runs.keys where runs[id]?.status.isActive == true {
                        runs[id]?.status = .interrupted
                        runs[id]?.message = "Server restarted. Check the project before running this command again."
                    }
                    state.toolkitCommandRuns = runs
                }
                for index in state.app.tasks.indices {
                    let work = state.app.tasks[index]
                    if work.kind == .retiredMail && !work.status.isTerminal {
                        state.app.tasks[index].status = .cancelled
                        state.app.tasks[index].updatedAt = .now
                        state.app.tasks[index].error = "Local mail transport was removed. Check any prior delivery receipts before sending again."
                    } else if work.status == .running {
                        state.app.tasks[index].status = .waiting
                        state.app.tasks[index].error = "The server stopped during this attempt. Review its outcome before resuming."
                    }
                }
                state.revise()
            }
        }
    }

    func start() async {
        await updateResidentModel(await store.snapshot().app)
        async let polling: Void = feeds.start()
        async let computerPolling: Void = computer.start()
        async let mailPolling: Void = runToolkitMailWatches()
        await jobs.start()
        await polling
        await mailPolling
        await computerPolling
    }

    func authenticatedDevice(_ request: Request) async throws -> UUID {
        guard let token = request.headers.bearerAuthorization?.token, token.utf8.count == 64,
              let id = await store.snapshot().tokenOwners[Host.digest(token)] else {
            throw Abort(.unauthorized, reason: "Pair this device to continue.")
        }
        return id
    }

    func pair(code: String, name: String) async throws -> PairingResult {
        let name = try Self.required(name, max: 80)
        guard try host.consumeInvite(code) else { throw Abort(.forbidden, reason: "Invalid or expired pairing code.") }
        let token = Host.token()
        let device = PairedDevice(name: name)
        try await store.update { state in
            state.tokenOwners[Host.digest(token)] = device.id
            state.app.devices.append(device)
            state.revise()
        }
        return PairingResult(token: token, deviceID: device.id)
    }

    func revoke(_ id: UUID) async throws -> AppState {
        let (app, running) = try await store.update { state in
            state.app.devices.removeAll { $0.id == id }
            state.tokenOwners = state.tokenOwners.filter { $0.value != id }
            Self.revokeDeviceFileAccess(deviceID: id, in: &state)
            ComputerRuns.revoke(deviceID: id, in: &state)
            let running = state.revokeChatAttachments(from: id)
            state.revise()
            return (state.app, running)
        }
        for taskID in running { await jobs.cancel(taskID) }
        await computer.reconcileRevocation(of: id)
        return app
    }

    func state(after revision: Int? = nil, deviceID: UUID) async throws -> AppState {
        var snapshot = await store.snapshot()
        for _ in 0..<100 {
            guard revision == snapshot.app.revision else { break }
            try await Task.sleep(for: .milliseconds(150))
            snapshot = await store.snapshot()
        }
        guard snapshot.app.devices.contains(where: { $0.id == deviceID }) else { throw Abort(.unauthorized) }
        var app = snapshot.app
        let storageFiles = ["aides.sqlite3", "aides.sqlite3-wal", "aides.sqlite3-shm"]
        app.metrics.storageBytes = storageFiles.reduce(0) { total, name in
            let file = host.directory.appending(path: name)
            return total + ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS { app.metrics.processMemoryBytes = Int(clamping: info.resident_size) }
        return app
    }

    func createThread(_ input: NewThread) async throws -> AppState {
        let title = try Self.required(input.title, max: 120)
        return try await change { state in
            try Self.requireProject(input.projectID, in: state)
            guard input.role != .secretary else { throw Abort(.badRequest, reason: "There is already one secretary.") }
            state.app.threads.append(Conversation(title: title, role: input.role, projectID: input.projectID))
        }
    }

    func archive(id: UUID, report: String) async throws -> AppState {
        let report = try Self.required(report, max: 3_000)
        return try await change { state in
            guard let index = state.app.threads.firstIndex(where: { $0.id == id }), state.app.threads[index].role != .secretary else {
                throw Abort(.notFound)
            }
            guard !state.app.tasks.contains(where: { $0.threadID == id && !$0.status.isTerminal }),
                  !(state.computerRuns ?? [:]).values.contains(where: { $0.run.threadID == id && !$0.run.status.isTerminal }),
                  !state.app.schedules.contains(where: { $0.threadID == id && !$0.paused && $0.nextRun != nil }) else {
                throw Abort(.conflict, reason: "Finish or cancel the conversation’s work before archiving.")
            }
            state.app.threads[index].archivedAt = .now
            state.app.threads[index].report = report
        }
    }

    func selectConversationModel(_ modelID: UUID, in threadID: UUID, deviceID: UUID) async throws -> AppState {
        try await change { state in
            guard state.app.devices.contains(where: { $0.id == deviceID }) else { throw Abort(.unauthorized) }
            guard let index = state.app.threads.firstIndex(where: { $0.id == threadID && $0.archivedAt == nil }) else {
                throw Abort(.notFound)
            }
            guard state.app.models.contains(where: { $0.id == modelID && state.app.canUse($0, interactively: true) }) else {
                throw Abort(.badRequest, reason: "Choose an available conversation model.")
            }
            state.app.threads[index].modelID = modelID
        }
    }

    func message(in id: UUID, input: NewMessage, deviceID: UUID) async throws -> AppState {
        let text = try Self.required(input.text, max: 200_000)
        let attachments = input.attachments ?? []
        if !attachments.isEmpty {
            do { try ChatFileAttachment.validate(attachments) } catch {
                throw Abort(.badRequest, reason: error.localizedDescription)
            }
            guard input.toolkitResourceID == nil, input.toolkitMailAccountID == nil, input.computerObservation == nil else {
                throw Abort(.badRequest, reason: "Send files and folders separately from Toolkit resources and window snapshots.")
            }
        }
        let mailGrant = try await toolkitMailGrant(
            input.toolkitMailAccountID, folder: input.toolkitResourceID, deviceID: deviceID
        )
        let labels = attachments.map(\.label)
        let message = Message(
            text, role: .user, hasComputerObservation: input.computerObservation == nil ? nil : true,
            attachments: labels.isEmpty ? nil : labels
        )
        if let observation = input.computerObservation {
            guard input.toolkitResourceID == nil, mailGrant == nil,
                  observation.isValid(allowImages: true, expectedAppID: observation.appID) else {
                throw Abort(.badRequest, reason: "Attach one supported window within its observation limits.")
            }
            try await jobs.attachComputerObservation(observation, id: message.id, deviceID: deviceID)
        }
        do {
            return try await change { state in
                guard let index = state.app.threads.firstIndex(where: { $0.id == id }), state.app.threads[index].archivedAt == nil else {
                    throw Abort(.notFound)
                }
                guard state.app.devices.contains(where: { $0.id == deviceID }) else { throw Abort(.unauthorized) }
                // Older desktop clients send no model ID. Their requests may only use the local automation model.
                let selectedID = input.modelID ?? state.app.threads[index].modelID ?? state.app.settings.defaultModelID
                if state.app.models.contains(where: { $0.id == selectedID && $0.needsMLXReplacement }) {
                    throw Abort(.conflict, reason: LocalModelMigration.required)
                }
                guard let model = state.app.models.first(where: { $0.id == selectedID && state.app.canUse($0, interactively: true) }),
                      input.modelID != nil || model.kind.isLocal else {
                    throw Abort(.badRequest, reason: "Choose a conversation model before sending.")
                }
                if !model.kind.isLocal {
                    _ = try Self.required(text, max: 20_000)
                    guard input.approveCloud == true else {
                        throw Abort(.forbidden, reason: "Authorize sending this message to the selected cloud provider.")
                    }
                    guard input.toolkitResourceID == nil, mailGrant == nil else {
                        throw Abort(.badRequest, reason: "Select a local model before using Toolkit resources in chat.")
                    }
                    do { try CloudBoundary.validate(text) } catch {
                        throw Abort(.badRequest, reason: error.localizedDescription)
                    }
                }
                let toolkitGrant = try Self.makeToolkitGrant(input.toolkitResourceID, deviceID: deviceID, in: state)
                if input.computerObservation != nil {
                    guard model.acceptsLocalImages else {
                        throw Abort(.badRequest, reason: "Select a local model with image input before attaching a window.")
                    }
                }
                if !attachments.isEmpty {
                    let ids = Set(labels.map(\.id))
                    if let existing = state.app.threads[index].messages.first(where: { previous in
                        previous.attachments?.contains(where: { ids.contains($0.id) }) == true
                    }) {
                        guard existing.text == text, existing.attachments == labels else {
                            throw Abort(.conflict, reason: "Select the files and folders again before sending another message.")
                        }
                        return
                    }
                    guard model.supportsLocalFiles else {
                        throw Abort(.badRequest, reason: "Select an available local model before attaching files or folders.")
                    }
                    guard (state.pendingChatAttachments?.count ?? 0) < PendingChatAttachments.maximumPendingMessages else {
                        throw Abort(.conflict, reason: "Finish or cancel some existing messages with attachments and try again.")
                    }
                }
                state.app.threads[index].messages.append(message)
                if input.modelID != nil { state.app.threads[index].modelID = model.id }
                var task = WorkItem(
                    title: "Reply to \(state.app.threads[index].title)", instruction: text,
                    threadID: id, projectID: state.app.threads[index].projectID, modelID: model.id,
                    kind: .conversation, approvedCloud: !model.kind.isLocal && input.approveCloud == true
                )
                task.cloudCredentialRevision = state.app.cloudConnection(for: model)?.credentialRevision
                task.computerObservationID = input.computerObservation == nil ? nil : message.id
                task.toolkitGrant = toolkitGrant
                task.toolkitMailGrant = mailGrant
                state.app.tasks.append(task)
                state.replyMessages[task.id] = message.id
                if !attachments.isEmpty {
                    if state.pendingChatAttachments == nil { state.pendingChatAttachments = [:] }
                    state.pendingChatAttachments?[task.id] = PendingChatAttachments(deviceID: deviceID, files: attachments)
                }
            }
        } catch {
            if input.computerObservation != nil { await jobs.discardComputerObservation(message.id) }
            throw error
        }
    }

    func createProject(_ input: NewProject) async throws -> AppState {
        let name = try Self.required(input.name, max: 120)
        let projectID = UUID()
        let directory: URL
        if let path = input.directory, !path.isEmpty {
            guard path.hasPrefix("/") else { throw Abort(.badRequest, reason: "Use an absolute path on the server.") }
            directory = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
            let privateData = host.directory.path.precomposedStringWithCanonicalMapping.lowercased()
            let selected = directory.path.precomposedStringWithCanonicalMapping.lowercased()
            guard selected != "/", selected != privateData,
                  !privateData.hasPrefix(selected + "/"), !selected.hasPrefix(privateData + "/"),
                  !directory.pathComponents.contains(where: ProjectFiles.isProtectedComponent) else {
                throw Abort(.badRequest, reason: "Choose a working directory separate from Aides data.")
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw Abort(.badRequest, reason: "The server cannot find that directory.")
            }
        } else {
            directory = host.directory.appending(path: "Projects/\(projectID.uuidString)", directoryHint: .isDirectory)
        }
        let createsDirectory = input.directory?.isEmpty != false
        if createsDirectory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        do {
            return try await change { state in
                let project = Project(name: name, directory: directory.path)
                state.app.projects.append(project)
                state.app.threads.append(Conversation(title: name, role: .project, projectID: project.id))
            }
        } catch {
            if createsDirectory { try? FileManager.default.removeItem(at: directory) }
            throw error
        }
    }

    func watchProject(_ id: UUID, enabled: Bool) async throws -> AppState {
        try await change { state in
            guard let index = state.app.projects.firstIndex(where: { $0.id == id }) else { throw Abort(.notFound) }
            state.app.projects[index].watching = enabled
            if !enabled { state.watchedProjects?.removeValue(forKey: id) }
        }
    }

    func addModel(_ input: NewModel) async throws -> AppState {
        #if DEBUG
        guard input.kind == .mock else {
            throw Abort(.badRequest, reason: "Add or download models in Settings → Models.")
        }
        let name = try Self.required(input.name, max: 80)
        let model = try Self.required(input.model, max: 200)
        let profile = ModelProfile(name: name, kind: .mock, endpoint: "", model: model)
        return try await change { state in
            state.app.models.append(profile)
            if input.kind.isLocal && state.app.settings.defaultModelID == nil {
                state.app.settings.defaultModelID = profile.id
            }
        }
        #else
        throw Abort(.badRequest, reason: "Add or download models in Settings → Models.")
        #endif
    }

    func updateSettings(_ input: SettingsChange) async throws -> AppState {
        let preference = try input.preference.map { try Self.optional($0, max: 2_000) }
        let current = await store.snapshot()
        let newDefault = current.app.models.first { $0.id == input.defaultModelID }
        let contextMaximum = if let newDefault, newDefault.kind == .mlx {
            await localModels.variant(for: newDefault.model)?.contextLength
        } else {
            nil as Int?
        }
        let result = try await change { state in
            if let id = input.defaultModelID, id != state.app.settings.defaultModelID {
                guard let index = state.app.models.firstIndex(where: { $0.id == id && $0.kind.isLocal && $0.canRun }) else {
                    throw Abort(.badRequest, reason: "The secretary’s default model must be local.")
                }
                if let previous = state.app.models.first(where: {
                    $0.id == state.app.settings.defaultModelID && $0.needsMLXReplacement
                }), let contextMaximum, state.app.models[index].kind == .mlx {
                    if let context = previous.contextLength, context <= contextMaximum, state.app.models[index].contextLength == nil {
                        state.app.models[index].contextLength = context
                    }
                    if state.app.models[index].keepLoaded == nil,
                       !state.app.models.contains(where: { $0.supportsLocalFiles && $0.keepLoaded == true }) {
                        state.app.models[index].keepLoaded = previous.keepLoaded
                    }
                }
                state.app.settings.defaultModelID = id
            }
            if let review = input.reviewModelID {
                guard review == state.app.settings.reviewModelID ||
                      state.app.models.contains(where: { $0.id == review && $0.supportsLocalReview }) else {
                    throw Abort(.badRequest, reason: "Select an available local review model.")
                }
                state.app.settings.reviewModelID = review
            } else if input.clearReviewModel == true {
                state.app.settings.reviewModelID = nil
            }
            if let preference, preference != state.app.settings.preference {
                state.app.settings.preference = preference
                state.app.settings.preferenceRevision += 1
            }
        }
        if input.defaultModelID != nil { await updateResidentModel(result) }
        return result
    }

    func memories() async -> [MemoryRecord] { await store.snapshot().memory }

    func saveMemory(_ input: NewMemory) async throws -> [MemoryRecord] {
        let key = try Self.required(input.key, max: 100)
        let value = try Self.required(input.value, max: 6_000)
        let scope = input.scope.lowercased()
        return try await store.update { state in
            let scopes = state.app.projects.map { "project:\($0.id.uuidString.lowercased())" } +
                state.app.threads.filter { $0.role == .area }.map { "area:\($0.id.uuidString.lowercased())" }
            guard scope == "global" || scopes.contains(scope) else { throw Abort(.badRequest, reason: "Unknown memory scope.") }
            let source: String
            if let id = input.sourceMessageID {
                guard state.app.threads.contains(where: { thread in
                    thread.messages.contains(where: { $0.id == id && $0.role == .user })
                }) else { throw Abort(.notFound, reason: "The original user message is unavailable.") }
                source = "User message \(id.uuidString)"
            } else {
                source = "User entry"
            }
            if let index = state.memory.firstIndex(where: { $0.scope == scope && $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
                state.memory[index].value = value
                state.memory[index].sensitivity = input.sensitivity
                state.memory[index].source = source
                state.memory[index].updatedAt = .now
            } else {
                state.memory.append(MemoryRecord(key: key, value: value, scope: scope, source: source, sensitivity: input.sensitivity))
            }
            state.revise()
            return state.memory
        }
    }

    func deleteMemory(_ id: UUID) async throws -> [MemoryRecord] {
        try await store.update { state in
            state.memory.removeAll { $0.id == id }
            state.revise()
            return state.memory
        }
    }

    func change(_ body: @Sendable (inout ServerState) throws -> Void) async throws -> AppState {
        try await store.update { state in
            try body(&state)
            state.revise()
            return state.app
        }
    }

    static func requireProject(_ id: UUID?, in state: ServerState) throws {
        if let id, !state.app.projects.contains(where: { $0.id == id }) { throw Abort(.notFound, reason: "Project not found.") }
    }

    static func optional(_ value: String, max: Int) throws -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= max * 4, value.count <= max else { throw Abort(.badRequest, reason: "Text is too long.") }
        return value
    }

    static func required(_ value: String, max: Int) throws -> String {
        let value = try optional(value, max: max)
        guard !value.isEmpty else { throw Abort(.badRequest, reason: "Enter a value.") }
        return value
    }
}
