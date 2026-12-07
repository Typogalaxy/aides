import Foundation

public struct ModelClient: Sendable {
    typealias Exchange = @Sendable (URLRequest) async throws -> HTTPPayload

    typealias LineExchange = @Sendable (URLRequest, @escaping @Sendable (Data) async throws -> Void) async throws -> Int
    typealias LocalGenerate = @Sendable (
        ModelRequest, MLXModelLocation, @escaping @Sendable (String) async -> Void
    ) async throws -> ModelOutput

    let exchange: Exchange
    let exchangeLines: LineExchange
    private let localGenerate: LocalGenerate

    public init() {
        self.init(exchange: ModelTransport.exchange)
    }

    init(exchange: @escaping Exchange) {
        self.init(exchange: exchange, exchangeLines: ModelTransport.exchangeLines)
    }

    init(exchange: @escaping Exchange, exchangeLines: @escaping LineExchange) {
        self.init(exchange: exchange, exchangeLines: exchangeLines) {
            try await MLXRuntime.shared.generate($0, local: $1, onText: $2)
        }
    }

    init(exchange: @escaping Exchange, exchangeLines: @escaping LineExchange, localGenerate: @escaping LocalGenerate) {
        self.exchange = exchange
        self.exchangeLines = exchangeLines
        self.localGenerate = localGenerate
    }

    public func generate(_ request: ModelRequest) async throws -> ModelOutput {
        try Task.checkCancellation()
        try request.validate()
        return switch request.provider {
        case .stub:
            stubResponse(request)
        case .mlx:
            try await generateLocal(request, onText: { _ in })
        case .openAI:
            try await generateOpenAI(request)
        case .chatGPT:
            try await generateChatGPT(request) { _ in }
        case .anthropic:
            try await generateAnthropic(request)
        case .qwen:
            try await generateCompatibleChat(request, onText: { _ in })
        case .xAI, .gemini, .deepSeek, .miniMax:
            try await generateCompatibleChat(request)
        }
    }

    /// Delivers visible text chunks for streaming providers.
    public func generateStreaming(
        _ request: ModelRequest, onText: @escaping @Sendable (String) async -> Void
    ) async throws -> ModelOutput {
        try Task.checkCancellation()
        try request.validate()
        switch request.provider {
        case .mlx:
            return try await generateLocal(request, onText: onText)
        case .chatGPT:
            return try await generateChatGPT(request, onText: onText)
        case .qwen, .xAI, .gemini, .deepSeek, .miniMax:
            return try await generateCompatibleChat(request, onText: onText)
        default:
            return try await generate(request)
        }
    }

    private func generateLocal(
        _ request: ModelRequest, onText: @escaping @Sendable (String) async -> Void
    ) async throws -> ModelOutput {
        guard let location = request.localModel else { throw ModelExecutionError.invalidConfiguration }
        return try await localGenerate(request, location, onText)
    }

    private func stubResponse(_ request: ModelRequest) -> ModelOutput {
        let input = request.messages.last(where: { $0.role == .user })?.text ?? ""
        let text = String("Test model received: \(input)".prefix(request.maxOutputTokens))
        return ModelOutput(text: text, inputTokens: nil, outputTokens: nil)
    }

}
