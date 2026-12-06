import AidesCore
@testable import AidesExecution
import Foundation
import Testing

struct CloudModelTests {
    private static let methods = CloudConnectionMethod.allCases.filter { $0 != .chatGPTSubscription }
    private static let compatibleMethods: [CloudConnectionMethod] = [
        .xAIKey, .geminiKey, .deepSeekKey, .qwenKey, .qwenTokenPlan, .miniMaxKey, .miniMaxMPlan
    ]

    @Test(arguments: methods)
    func discoversOnlyTextModelsForTheSelectedCredential(method: CloudConnectionMethod) async throws {
        let key = Self.key(for: method)
        let expected = Self.model(for: method)
        let client = ModelClient(exchange: { request in
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            let url = try #require(request.url)
            if url.host == "www.minimax.io" {
                #expect(method == .miniMaxMPlan)
                #expect(url.path == "/v1/token_plan/remains")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
                return Self.payload(#"{"base_resp":{"status_code":0}}"#)
            }
            let expectedURL = try #require(URL(string: Self.endpoint(for: method) + "/models"))
            #expect(url.host == expectedURL.host)
            #expect(url.path == expectedURL.path)
            if method == .anthropicKey {
                #expect(request.value(forHTTPHeaderField: "x-api-key") == key)
                #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            } else {
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
            }
            let id = method == .geminiKey ? "models/" + expected : expected
            return Self.payload("""
                {"data":[{"id":"\(id)","display_name":"Test model"},{"id":"\(id)"},
                    {"id":"text-embedding-3-small"},{"id":"qwen-image-3.0-pro"},
                    {"id":"grok-imagine-video"},{"id":"gemini-embedding-2"},
                    {"id":"MiniMax-M3","lifecycle":"\(method == .miniMaxKey ? "retired" : "active")"}]}
                """)
        })
        let models = try await client.discoverModels(for: method, apiKey: key)
        #expect(models == [CloudModel(id: expected, name: "Test model")])
    }

    @Test func followsAnthropicCursorsAndRejectsRetiredModels() async throws {
        let client = ModelClient(exchange: { request in
            let url = try #require(request.url)
            let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let cursor = components.queryItems?.first(where: { $0.name == "after_id" })?.value
            if cursor == nil {
                return Self.payload(#"{"data":[{"id":"claude-retired","lifecycle":"retired"}],"has_more":true,"last_id":"opaque&cursor"}"#)
            }
            #expect(cursor == "opaque&cursor")
            return Self.payload(#"{"data":[{"id":"claude-sonnet-4-6"}],"has_more":false}"#)
        })
        let models = try await client.discoverModels(for: .anthropicKey, apiKey: "test-key")
        #expect(models.map(\.id) == ["claude-sonnet-4-6"])
    }

    @Test(arguments: compatibleMethods)
    func streamsOnlySelectedTextAndKeepsTheCredentialBoundToItsRoute(method: CloudConnectionMethod) async throws {
        let key = Self.key(for: method)
        let model = Self.model(for: method)
        let client = ModelClient(exchange: { _ in
            Issue.record("Expected a streaming request")
            throw ModelExecutionError.invalidConfiguration
        }, exchangeLines: { request, receive in
            #expect(request.url?.absoluteString == Self.endpoint(for: method) + "/chat/completions")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
            let payload = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
            let permitted: Set<String> = ["model", "messages", "stream", "stream_options", "max_tokens",
                                          "max_completion_tokens", "reasoning_split"]
            #expect(Set(body.keys).isSubset(of: permitted))
            #expect(body["model"] as? String == model)
            #expect(body["stream"] as? Bool == true)
            let usesCompletionLimit = method.provider == .xAI || method.provider == .miniMax
            #expect(body[usesCompletionLimit ? "max_completion_tokens" : "max_tokens"] as? Int == 2_048)
            #expect(body[usesCompletionLimit ? "max_tokens" : "max_completion_tokens"] == nil)
            #expect(body["messages"] as? [[String: String]] == [
                ["role": "system", "content": "Approved instruction"],
                ["role": "user", "content": "Approved text"]
            ])
            let lines = [
                #"data: {"choices":[{"delta":{"reasoning_content":"hidden"}}]}"#,
                #"data: {"choices":[{"delta":{"content":"Hello"}}]}"#,
                #"data: {"choices":[{"delta":{"content":"!"},"finish_reason":"stop"}]}"#,
                #"data: {"choices":[],"usage":{"prompt_tokens":8,"completion_tokens":2}}"#,
                "data: [DONE]"
            ]
            for line in lines { try await receive(Data(line.utf8)) }
            return 323
        })
        let result = try await client.generateStreaming(Self.request(for: method)) { _ in }
        #expect(result.text == "Hello!")
        #expect(result.inputTokens == 8)
        #expect(result.outputTokens == 2)
    }

    @Test func miniMaxReportsEmbeddedAuthenticationFailureBeforeListingModels() async {
        let client = ModelClient(exchange: { request in
            #expect(request.url?.absoluteString == "https://www.minimax.io/v1/token_plan/remains")
            return Self.payload(#"{"base_resp":{"status_code":1004,"status_msg":"untrusted original detail"}}"#)
        })
        await #expect(throws: ModelExecutionError.unauthorized) {
            try await client.discoverModels(for: .miniMaxMPlan, apiKey: "sk-cp-test")
        }
    }

    @Test func planAndMeteredKeysCannotBeSentToTheWrongBillingRoute() async {
        let client = ModelClient(exchange: { _ in
            Issue.record("A mismatched credential must never be sent")
            throw ModelExecutionError.rejected
        }, exchangeLines: { _, _ in
            Issue.record("A mismatched credential must never be sent")
            throw ModelExecutionError.rejected
        })
        for (method, key): (CloudConnectionMethod, String) in [
            (.miniMaxMPlan, "sk-api-test"), (.miniMaxKey, "sk-cp-test"),
            (.qwenTokenPlan, "sk-test"), (.qwenKey, "sk-sp-test")
        ] {
            await #expect(throws: ModelExecutionError.unauthorized) {
                try await client.discoverModels(for: method, apiKey: key)
            }
            await #expect(throws: ModelExecutionError.unauthorized) {
                try await client.generateStreaming(Self.request(for: method, apiKey: key)) { _ in }
            }
        }
        await #expect(throws: ModelExecutionError.invalidConfiguration) {
            try await client.generateStreaming(Self.request(for: .qwenTokenPlan, endpoint: Self.endpoint(for: .qwenKey))) { _ in }
        }
    }

    @Test func surfacesNetworkErrorsAndSanitizesInvalidCredentials() async {
        let unavailable = ModelClient(exchange: { _ in throw ModelExecutionError.unavailable })
        await #expect(throws: ModelExecutionError.unavailable) {
            try await unavailable.discoverModels(for: .geminiKey, apiKey: "test-key")
        }
        let denied = ModelClient(exchange: { _ in
            Self.payload(#"{"error":"secret-key test-key"}"#, status: 401)
        })
        await #expect(throws: ModelExecutionError.unauthorized) {
            try await denied.discoverModels(for: .xAIKey, apiKey: "test-key")
        }
    }

    private static func request(
        for method: CloudConnectionMethod, apiKey: String? = nil, endpoint: String? = nil
    ) -> ModelRequest {
        ModelRequest(provider: method.executionProvider, endpoint: URL(string: endpoint ?? Self.endpoint(for: method))!,
                     model: Self.model(for: method), apiKey: apiKey ?? key(for: method), system: "Approved instruction",
                     messages: [.init(role: .user, text: "Approved text")], cloudMethod: method)
    }

    private static func payload(_ json: String, status: Int = 200) -> HTTPPayload {
        .init(statusCode: status, body: Data(json.utf8))
    }

    private static func key(for method: CloudConnectionMethod) -> String {
        switch method {
        case .miniMaxKey: "sk-api-test"
        case .miniMaxMPlan: "sk-cp-test"
        case .qwenKey: "sk-test"
        case .qwenTokenPlan: "sk-sp-test"
        default: "test-key"
        }
    }

    private static func model(for method: CloudConnectionMethod) -> String {
        switch method {
        case .openAIKey: "gpt-6.2-sol"
        case .chatGPTSubscription: "gpt-5.4"
        case .anthropicKey: "claude-sonnet-4-6"
        case .xAIKey: "grok-4"
        case .geminiKey: "gemini-3.7-flash"
        case .deepSeekKey: "deepseek-v4-pro"
        case .qwenKey, .qwenTokenPlan: "qwen4-max"
        case .miniMaxKey, .miniMaxMPlan: "MiniMax-M4"
        }
    }

    private static func endpoint(for method: CloudConnectionMethod) -> String {
        switch method {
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
}
