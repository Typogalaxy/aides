import Foundation

public enum CloudProvider: String, Codable, CaseIterable, Sendable {
    case openAI, xAI, anthropic, google, deepSeek, qwen, miniMax

    public var name: String {
        switch self {
        case .openAI: "OpenAI"
        case .xAI: "xAI"
        case .anthropic: "Anthropic"
        case .google: "Google"
        case .deepSeek: "DeepSeek"
        case .qwen: "Qwen"
        case .miniMax: "MiniMax"
        }
    }
}

public enum CloudConnectionMethod: String, Codable, CaseIterable, Sendable {
    case openAIKey, chatGPTSubscription, xAIKey, anthropicKey, geminiKey, deepSeekKey
    case qwenKey, qwenTokenPlan, miniMaxKey, miniMaxMPlan

    public var provider: CloudProvider {
        switch self {
        case .openAIKey, .chatGPTSubscription: .openAI
        case .xAIKey: .xAI
        case .anthropicKey: .anthropic
        case .geminiKey: .google
        case .deepSeekKey: .deepSeek
        case .qwenKey, .qwenTokenPlan: .qwen
        case .miniMaxKey, .miniMaxMPlan: .miniMax
        }
    }

    public var kind: ProviderKind {
        switch self {
        case .openAIKey: .openAI
        case .chatGPTSubscription: .chatGPT
        case .xAIKey: .xAI
        case .anthropicKey: .claude
        case .geminiKey: .gemini
        case .deepSeekKey: .deepSeek
        case .qwenKey, .qwenTokenPlan: .qwen
        case .miniMaxKey, .miniMaxMPlan: .miniMax
        }
    }

    public var endpoint: String {
        switch self {
        case .openAIKey: "https://api.openai.com/v1"
        case .chatGPTSubscription: ""
        case .xAIKey: "https://api.x.ai/v1"
        case .anthropicKey: "https://api.anthropic.com/v1"
        case .geminiKey: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .deepSeekKey: "https://api.deepseek.com"
        case .qwenKey: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
        case .qwenTokenPlan: "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1"
        case .miniMaxKey, .miniMaxMPlan: "https://api.minimax.io/v1"
        }
    }

    public var isInteractiveOnly: Bool { self == .qwenTokenPlan }
}

public struct CloudModel: Codable, Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct CloudConnection: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let method: CloudConnectionMethod
    public var isEnabled: Bool
    public var modelCount: Int
    public var account: String?
    public var credentialRevision: Int?

    public init(
        id: UUID = UUID(), method: CloudConnectionMethod, isEnabled: Bool = false,
        modelCount: Int = 0, account: String? = nil, credentialRevision: Int? = nil
    ) {
        self.id = id
        self.method = method
        self.isEnabled = isEnabled
        self.modelCount = modelCount
        self.account = account
        self.credentialRevision = credentialRevision
    }
}

extension AppState {
    /// Keep the IDs referenced by conversations and already-recorded work.
    public mutating func migrateCloudConnections(chatGPTID: UUID? = nil) {
        guard cloudConnections == nil else { return }
        var connections: [CloudConnection] = []
        var providersEnabled: Set<CloudProvider> = []
        let selected = threads.reversed().first { thread in
            models.contains { $0.id == thread.modelID && ($0.kind == .chatGPT || $0.kind == .openAI) }
        }?.modelID
        let preferAPI = models.contains { $0.id == selected && $0.kind == .openAI }
        let methods: [CloudConnectionMethod] = preferAPI
            ? [.openAIKey, .chatGPTSubscription, .anthropicKey]
            : [.chatGPTSubscription, .openAIKey, .anthropicKey]
        for method in methods {
            let indices = models.indices.filter { models[$0].kind == method.kind }
            let chatGPT = method == .chatGPTSubscription
            let accountID = chatGPT ? (chatGPTID ?? indices.first.flatMap { models[$0].connectionID }) : nil
            guard let id = accountID ?? indices.first.map({ models[$0].id }) else { continue }
            let usable = chatGPT ? chatGPTAccount != nil : indices.contains { models[$0].hasCredential }
            let enabled = usable && providersEnabled.insert(method.provider).inserted
            connections.append(CloudConnection(
                id: id, method: method, isEnabled: enabled, modelCount: indices.count,
                account: chatGPT ? chatGPTAccount : nil
            ))
            for index in indices {
                let model = models[index]
                models[index] = ModelProfile(
                    id: model.id, name: model.name, kind: model.kind, endpoint: model.endpoint,
                    model: model.model, hasCredential: model.hasCredential, connectionID: id
                )
            }
        }
        cloudConnections = connections
    }

    public func cloudConnection(for model: ModelProfile) -> CloudConnection? {
        cloudConnections?.first { $0.id == model.connectionID && $0.method.kind == model.kind }
    }

    public func canUse(_ model: ModelProfile, interactively: Bool) -> Bool {
        guard model.canRun else { return false }
        if model.kind.isLocal { return true }
        guard model.hasCredential, let connection = cloudConnection(for: model), connection.isEnabled else { return false }
        return interactively || !connection.method.isInteractiveOnly
    }

    public var conversationModels: [ModelProfile] {
        models.filter { canUse($0, interactively: true) }
    }

    public var workerModels: [ModelProfile] {
        models.filter { canUse($0, interactively: false) }
    }

    // Call inside the state store transaction that validates the connection.
    public mutating func enableCloudConnection(_ id: UUID) -> Bool {
        guard var connections = cloudConnections, let selected = connections.first(where: { $0.id == id }) else {
            return false
        }
        for index in connections.indices where connections[index].method.provider == selected.method.provider {
            connections[index].isEnabled = connections[index].id == id
        }
        cloudConnections = connections
        return true
    }
}
