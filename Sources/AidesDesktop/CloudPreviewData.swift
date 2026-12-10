import AidesCore
import Foundation

enum CloudPreviewData {
    static let bundleID = "org.typogalaxy.aides.preview"
    static var isPreview: Bool {
#if AIDES_CANVAS_HOST
        true
#else
        Bundle.main.bundleIdentifier == bundleID
#endif
    }

    static func initialState() -> AppState {
        var state = AppState()
        let local = ModelProfile(
            name: LocalModelLibraryPreview.installation.modelName, kind: .mlx, endpoint: "",
            model: LocalModelLibraryPreview.variant.id, supportsVision: false, downloadAvailable: true,
            contextLength: 32_768
        )
        state.models.append(local)
        state.settings.defaultModelID = local.id
        for method in [CloudConnectionMethod.openAIKey, .chatGPTSubscription, .xAIKey, .qwenKey, .miniMaxMPlan] {
            let id = save(method, to: &state)
            if method == .openAIKey || method == .qwenKey {
                _ = state.enableCloudConnection(id)
            }
        }
        return state
    }

    @discardableResult
    static func save(_ method: CloudConnectionMethod, to state: inout AppState) -> UUID {
        var connections = state.cloudConnections ?? []
        let index = connections.firstIndex { $0.method == method }
        let models: [String] = switch method {
        case .openAIKey: ["gpt-example-standard", "gpt-example-mini"]
        case .chatGPTSubscription: ["chatgpt-example", "chatgpt-example-reasoning"]
        case .xAIKey: ["grok-example"]
        case .anthropicKey: ["claude-example-sonnet"]
        case .geminiKey: ["gemini-example-pro"]
        case .deepSeekKey: ["deepseek-example-reasoner"]
        case .qwenKey: ["qwen-example-plus"]
        case .qwenTokenPlan: ["qwen-example-token-plan"]
        case .miniMaxKey: ["MiniMax-Example"]
        case .miniMaxMPlan: ["MiniMax-Example-M-Plan"]
        }
        var connection = index.map { connections[$0] } ?? CloudConnection(
            method: method, account: method == .chatGPTSubscription ? "preview@example.test" : nil
        )
        connection.modelCount = models.count
        connection.credentialRevision = (connection.credentialRevision ?? 0) + 1
        if let index { connections[index] = connection } else { connections.append(connection) }
        let previous = state.models.filter { $0.connectionID == connection.id }
        state.models.removeAll { $0.connectionID == connection.id }
        for model in models {
            state.models.append(ModelProfile(
                id: previous.first { $0.model == model }?.id ?? UUID(), name: model,
                kind: method.kind, endpoint: "", model: model, hasCredential: true, connectionID: connection.id
            ))
        }
        state.cloudConnections = connections
        return connection.id
    }
}
