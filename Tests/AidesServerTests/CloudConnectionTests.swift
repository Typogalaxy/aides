import AidesCore
import AidesExecution
import Foundation
import Testing
import Vapor
@testable import AidesServer

@Suite struct CloudConnectionTests {
    @Test(arguments: CloudConnectionMethod.allCases.filter { $0 != .chatGPTSubscription })
    func storesAndEnablesKeyConnections(_ method: CloudConnectionMethod) async throws {
        try await fixture { service, device in
            let saved = try await service.saveCloudKey(.init(apiKey: "valid-key", replace: false), method: method, deviceID: device)
            let connection = try #require(saved.cloudConnections?.first)
            #expect(connection.method == method)
            #expect(!connection.isEnabled)
            #expect(saved.conversationModels.isEmpty)
            #expect(!String(decoding: try AppJSON.encoder().encode(saved), as: UTF8.self).contains("valid-key"))
            let enabled = try await service.enableCloudConnection(connection.id, deviceID: device)
            let model = try #require(enabled.conversationModels.first)
            #expect(model.endpoint == method.endpoint)
            #expect(enabled.cloudConnection(for: model)?.method == method)
            #expect(enabled.workerModels.isEmpty == method.isInteractiveOnly)
            if method.isInteractiveOnly {
                let persisted = await service.store.snapshot()
                #expect(throws: (any Error).self) { try AidesService.workModel(model.id, kind: .analysis, in: persisted) }
            }
        }
    }

    @Test func replaceAndSwitchAreAtomicAndNeverChangeTheBillingMethodOfAnExistingModel() async throws {
        try await fixture { service, first in
            let second = try await service.pair(code: service.host.createInvite(), name: "Second").deviceID
            let standard = try await add(.qwenKey, service: service, device: first)
            let plan = try await add(.qwenTokenPlan, service: service, device: second)
            let other = try await add(.miniMaxKey, service: service, device: first)
            _ = try await service.enableCloudConnection(other.id, deviceID: first)
            let current = try await service.enableCloudConnection(standard.id, deviceID: first)
            let standardModel = try #require(current.conversationModels.first { $0.connectionID == standard.id })
            let created = try await service.createThread(.init(title: "Fixture chat", role: .task, projectID: nil))
            let dialog = try #require(created.threads.first)
            _ = try await service.selectConversationModel(standardModel.id, in: dialog.id, deviceID: first)
            let rejectedMessages: [(String, Bool, HTTPResponseStatus)] = [
                ("Unapproved cloud message", false, .forbidden),
                ("sk-proj-" + String(repeating: "A", count: 24), true, .badRequest),
            ]
            for (text, approveCloud, expected) in rejectedMessages {
                let input = NewMessage(text: text, modelID: standardModel.id, approveCloud: approveCloud,
                                       computerObservation: nil, attachments: nil, toolkitResourceID: nil, toolkitMailAccountID: nil)
                do {
                    _ = try await service.message(in: dialog.id, input: input, deviceID: first)
                    Issue.record("An unapproved or sensitive cloud message was queued.")
                } catch let error as Abort {
                    #expect(error.status == expected)
                }
            }
            let guarded = await service.store.snapshot().app
            #expect(guarded.threads.first?.messages.isEmpty == true)
            #expect(guarded.tasks.isEmpty)

            await #expect(throws: (any Error).self) {
                try await service.saveCloudKey(.init(apiKey: "valid-key", replace: false), method: .qwenKey, deviceID: second)
            }
            for failure in ["invalid-key", "network-error"] {
                await #expect(throws: (any Error).self) {
                    try await service.saveCloudKey(.init(apiKey: failure, replace: true), method: .qwenKey, deviceID: second)
                }
                let unchanged = await service.store.snapshot().app
                #expect(unchanged.canUse(standardModel, interactively: true))
            }

            let switched = try await service.enableCloudConnection(plan.id, deviceID: second)
            #expect(switched.threads.first?.modelID == standardModel.id)
            #expect(!switched.canUse(standardModel, interactively: true))
            #expect(switched.conversationModels.first { $0.connectionID == plan.id }?.id != standardModel.id)

            // The catalog mock above gives both Qwen methods the exact same
            // upstream slug. Stable local IDs still keep the billing route distinct.
            async let usePlan = service.enableCloudConnection(plan.id, deviceID: first)
            async let usePayGo = service.enableCloudConnection(standard.id, deviceID: second)
            _ = try await (usePlan, usePayGo)
            let final = await service.store.snapshot().app
            #expect(final.cloudConnections?.filter { $0.method.provider == .qwen && $0.isEnabled }.count == 1)
            #expect(final.cloudConnections?.contains { $0.id == other.id && $0.isEnabled } == true)

            let replaced = try await service.saveCloudKey(
                .init(apiKey: "another-key", replace: true), method: .qwenKey, deviceID: first
            )
            #expect(replaced.models.contains { $0.id == standardModel.id })
            let removed = try await service.removeCloudConnection(standard.id, deviceID: first)
            #expect(removed.threads.first?.modelID == standardModel.id)
            #expect(!removed.models.contains { $0.id == standardModel.id })
        }
    }

    @Test func failedEnableLeavesThePreviousConnectionActive() async throws {
        let outages = ProviderOutages()
        try await fixture(catalog: { method, key in
            try await outages.check(method)
            return try Self.models(method, key)
        }) { service, device in
            let standard = try await add(.qwenKey, service: service, device: device)
            let plan = try await add(.qwenTokenPlan, service: service, device: device)
            _ = try await service.enableCloudConnection(standard.id, deviceID: device)
            await outages.breakPlan()
            await #expect(throws: (any Error).self) { try await service.enableCloudConnection(plan.id, deviceID: device) }
            let state = await service.store.snapshot().app
            #expect(state.cloudConnections?.first { $0.id == standard.id }?.isEnabled == true)
            #expect(state.cloudConnections?.first { $0.id == plan.id }?.isEnabled == false)
        }
    }

    @Test func chatGPTSignInUsesExistingFlowButNewConnectionsRemainDisabled() async throws {
        let oauth = ChatGPTConnection.Provider(
            exchange: { code, _, _, _ in
                if code == "denied" { throw ModelExecutionError.unauthorized }
                return try JSONDecoder().decode(ChatGPTPlan.Tokens.self, from: Data(
                    #"{"access_token":"preview-access","refresh_token":"preview-refresh","id_token":"test","expires_in":3600,"scope":"test","token_type":"Bearer"}"#.utf8
                ))
            },
            identity: { _, _, _ in
                try JSONDecoder().decode(ChatGPTPlan.Identity.self, from: Data(
                    #"{"sub":"test-person","email":"user@example.test","iss":"test","aud":"test","exp":4102411234,"nonce":"test"}"#.utf8
                ))
            },
            models: { _ in
                try JSONDecoder().decode([ChatGPTPlan.CatalogModel].self, from: Data(
                    #"[{"slug":"example-chat","display_name":"Example Chat","visibility":"list"}]"#.utf8
                ))
            },
            revoke: { _, _ in }
        )
        try await fixture(oauth: oauth) { service, device in
            let api = try await add(.openAIKey, service: service, device: device)
            _ = try await service.enableCloudConnection(api.id, deviceID: device)
            let url = try await service.chatGPT.start(deviceID: device, replace: false)
            let token = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value)
            try await service.chatGPT.finish(state: token, code: "approved", issuedClient: "preview-id", denied: false)
            let saved = await service.store.snapshot().app
            let chat = try #require(saved.cloudConnections?.first { $0.method == .chatGPTSubscription })
            #expect(!chat.isEnabled)
            #expect(saved.cloudConnections?.first { $0.id == api.id }?.isEnabled == true)
            let enabled = try await service.enableCloudConnection(chat.id, deviceID: device)
            #expect(enabled.conversationModels.map(\.model) == ["example-chat"])

            let reconnect = try await service.chatGPT.start(deviceID: device, replace: true)
            let reconnectToken = try #require(URLComponents(url: reconnect, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value)
            await #expect(throws: ModelExecutionError.unauthorized) {
                try await service.chatGPT.finish(state: reconnectToken, code: "denied", issuedClient: nil, denied: false)
            }
            let stillActive = await service.store.snapshot().app
            #expect(stillActive.conversationModels.first?.id == enabled.conversationModels.first?.id)
            let failure = await service.chatGPT.signInFailure(deviceID: device)
            #expect(failure != nil)
            let cleared = try await service.removeCloudConnection(chat.id, deviceID: device)
            #expect(cleared.conversationModels.isEmpty)
            let next = try await service.chatGPT.start(deviceID: device, replace: false)
            let newToken = try #require(URLComponents(url: next, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value)
            try await service.chatGPT.finish(state: newToken, code: "approved", issuedClient: nil, denied: false)
            let addedAgain = await service.store.snapshot().app
            #expect(addedAgain.cloudConnections?.first { $0.method == .chatGPTSubscription }?.id != chat.id)
            #expect(addedAgain.conversationModels.isEmpty)
        }
    }

    @Test func migrationKeepsOldHistoryPinnedIDsAndPerModelCredentials() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "aides-migration-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try Host(environment: ["AIDES_DATA_DIR": directory.path])
        let model = ModelProfile(name: "Previous API", kind: .openAI, endpoint: CloudConnectionMethod.openAIKey.endpoint,
                                 model: "shared-test-model", hasCredential: true)
        let oldCLI = ModelProfile(name: "Historical Claude CLI", kind: .claudeCode, endpoint: "", model: "old")
        let oldStore = try StateStore(directory: host.directory, defaultState: ServerState())
        try host.saveAPIKey("legacy-key", for: model.id)
        try await oldStore.update { state in
            state.app.threads = [Conversation(title: "Saved chat", role: .task)]
            state.app.threads[0].modelID = model.id
            state.app.threads[0].messages.append(Message("Saved conversation", role: .user))
            state.app.models = [model, oldCLI]
        }
        let service = try await AidesService(host: host, cloudCatalog: Self.models)
        let migrated = await service.store.snapshot()
        #expect(migrated.app.threads.first?.messages.first?.text == "Saved conversation")
        #expect(migrated.app.threads.first?.modelID == model.id)
        #expect(migrated.app.conversationModels.map(\.id) == [model.id])
        #expect(migrated.app.models.contains { $0.id == oldCLI.id })
        #expect(!migrated.app.workerModels.contains { $0.id == oldCLI.id })
        #expect(try host.apiKey(for: model.id) == "legacy-key")
    }

    private func fixture(
        oauth: ChatGPTConnection.Provider = .init(),
        catalog: @escaping @Sendable (CloudConnectionMethod, String) async throws -> [CloudModel] = Self.models,
        run: (AidesService, UUID) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "aides-cloud-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = try Host(environment: ["AIDES_DATA_DIR": directory.path])
        let service = try await AidesService(host: host, chatGPTProvider: oauth, cloudCatalog: catalog)
        let device = try await service.pair(code: host.createInvite(), name: "Test Mac")
        try await run(service, device.deviceID)
    }

    private func add(_ method: CloudConnectionMethod, service: AidesService, device: UUID) async throws -> CloudConnection {
        let state = try await service.saveCloudKey(.init(apiKey: "valid-key", replace: false), method: method, deviceID: device)
        return try #require(state.cloudConnections?.first { $0.method == method })
    }

    private static func models(_ method: CloudConnectionMethod, _ key: String) throws -> [CloudModel] {
        if key == "invalid-key" { throw ModelExecutionError.unauthorized }
        if key == "network-error" { throw URLError(.notConnectedToInternet) }
        return [CloudModel(id: "shared-test-model", name: method.provider.name + " test")]
    }
}

private actor ProviderOutages {
    private var broken = false
    func breakPlan() { broken = true }
    func check(_ method: CloudConnectionMethod) throws {
        if broken && method == .qwenTokenPlan { throw URLError(.notConnectedToInternet) }
    }
}
