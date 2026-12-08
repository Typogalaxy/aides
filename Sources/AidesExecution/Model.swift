import AidesCore
import Foundation

public enum ModelProvider: String, Codable, Sendable {
    case stub
    case mlx
    case openAI
    case chatGPT
    case anthropic
    case xAI, gemini, deepSeek, qwen, miniMax

    public var isLocal: Bool {
        self == .stub || self == .mlx
    }
}

public struct ModelMessage: Codable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    public let role: Role
    public let text: String
    public let images: [Data]?
    public let localOnly: Bool?

    static let maximumImageBytes = 512 * 1_024

    public init(role: Role, text: String, images: [Data]? = nil, localOnly: Bool? = nil) {
        self.role = role
        self.text = text
        self.images = images
        self.localOnly = localOnly
    }
}

public struct ModelRequest: Sendable {
    public let provider: ModelProvider
    public let endpoint: URL
    public let model: String
    public let apiKey: String?
    public let system: String?
    public let messages: [ModelMessage]
    public let maxOutputTokens: Int
    public let cloudMethod: CloudConnectionMethod?
    public let localModel: MLXModelLocation?
    public let requiresCompleteOutput: Bool
    public let discardableHistoryCount: Int

    public init(
        provider: ModelProvider,
        endpoint: URL,
        model: String,
        apiKey: String? = nil,
        system: String? = nil,
        messages: [ModelMessage],
        maxOutputTokens: Int = 2_048,
        cloudMethod: CloudConnectionMethod? = nil,
        localModel: MLXModelLocation? = nil,
        requiresCompleteOutput: Bool = false,
        discardableHistoryCount: Int = 0
    ) {
        self.provider = provider
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.system = system
        self.messages = messages
        self.maxOutputTokens = maxOutputTokens
        self.cloudMethod = cloudMethod
        self.localModel = localModel
        self.requiresCompleteOutput = requiresCompleteOutput
        self.discardableHistoryCount = discardableHistoryCount
    }

    func validate() throws {
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              model.utf8.count <= 256,
              !messages.isEmpty,
              (1...131_072).contains(maxOutputTokens) else {
            throw ModelExecutionError.invalidConfiguration
        }
        if let cloudMethod, cloudMethod.executionProvider != provider {
            throw ModelExecutionError.invalidConfiguration
        }
        guard provider == .mlx
            ? localModel?.modelID == model && localModel?.directory.isFileURL == true && endpoint.isFileURL && apiKey == nil
            : localModel == nil else {
            throw ModelExecutionError.invalidConfiguration
        }

        // Bound allocation before encoding, including transcripts loaded from disk.
        var remaining = 1_048_576 - (system?.utf8.count ?? 0)
        guard remaining >= 0, messages.count <= 1_024 else {
            throw ModelExecutionError.inputLimit
        }
        for message in messages {
            guard message.localOnly != true || provider.isLocal else {
                throw ModelExecutionError.invalidConfiguration
            }
            remaining -= message.text.utf8.count
            if let images = message.images, !images.isEmpty {
                guard provider == .mlx, localModel?.supportsImages == true, message.role == .user else {
                    throw ModelExecutionError.invalidConfiguration
                }
                guard images.count == 1, let image = images.first, !image.isEmpty,
                      image.count <= ModelMessage.maximumImageBytes else {
                    throw ModelExecutionError.inputLimit
                }
                // Count the base64 expansion against the input budget.
                remaining -= ((image.count + 2) / 3) * 4
            }
            guard remaining >= 0 else { throw ModelExecutionError.inputLimit }
        }
    }

    func checkedAPIKey() throws -> String {
        guard let apiKey else { throw ModelExecutionError.invalidConfiguration }
        return try CloudCredential.checked(apiKey, for: cloudMethod)
    }

    public func usingLocalModel(_ location: MLXModelLocation) -> Self {
        Self(provider: provider, endpoint: endpoint, model: model, apiKey: apiKey, system: system,
             messages: messages, maxOutputTokens: maxOutputTokens, cloudMethod: cloudMethod, localModel: location,
             requiresCompleteOutput: requiresCompleteOutput, discardableHistoryCount: discardableHistoryCount)
    }
}

public struct ModelOutput: Sendable {
    public let text: String
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let networkBytes: Int

    public init(text: String, inputTokens: Int?, outputTokens: Int?, networkBytes: Int = 0) {
        self.text = text
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.networkBytes = networkBytes
    }
}

public enum ModelExecutionError: Error, Sendable, LocalizedError, Equatable {
    case invalidConfiguration
    case unauthorized
    case rateLimited
    case unavailable
    case unexpectedResponse
    case rejected
    case inputLimit
    case outputLimit

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            "The model configuration is invalid."
        case .unauthorized:
            "The model provider rejected authentication."
        case .rateLimited:
            "The model provider's usage limit was reached."
        case .unavailable:
            "The model provider is unavailable. Try again later."
        case .unexpectedResponse:
            "The model provider returned an unexpected response."
        case .rejected:
            "The model provider rejected the request."
        case .inputLimit:
            "The model input exceeds the request size limit."
        case .outputLimit:
            "The model output exceeds the response size limit."
        }
    }
}
