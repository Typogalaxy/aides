import AidesCore
import Foundation

enum ChatGPTLinks {
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
}

extension Conversation {
    var icon: String {
        switch role {
        case .secretary: "sparkles"
        case .area: "square.grid.2x2"
        case .project: "folder"
        case .task: "bubble.left"
        }
    }
}

extension Message {
    var isUser: Bool { role == .user }
}

extension WorkItem {
    var isFinished: Bool { status.isTerminal }

    var statusLabel: String {
        switch status {
        case .waitingApproval: L10n.text("Awaiting approval")
        default: L10n.lookup(status.rawValue.capitalized)
        }
    }
}

extension ModelProfile {
    var kindLabel: String { kind.label }
}

extension ProviderKind {
    var label: String {
        switch self {
        case .ollama: L10n.text("Ollama (local)")
        case .openAI: "OpenAI API"
        case .chatGPT: L10n.text("ChatGPT subscription")
        case .claude: "Claude API"
        case .xAI: "xAI API"
        case .gemini: "Gemini API"
        case .deepSeek: "DeepSeek API"
        case .qwen: "Qwen"
        case .miniMax: "MiniMax"
        case .codex: "Codex CLI"
        case .claudeCode: "Claude Code CLI"
        case .mock: L10n.text("Mock (development)")
        }
    }

    var suggestedEndpoint: String {
        switch self {
        case .ollama: "http://127.0.0.1:11434"
        case .openAI: "https://api.openai.com/v1"
        case .claude: "https://api.anthropic.com/v1"
        default: ""
        }
    }
}

extension AppState {
    func billingLabel(for model: ModelProfile) -> String {
        guard let connection = cloudConnection(for: model) else { return model.kindLabel }
        return "\(connection.method.provider.displayLabel) · \(connection.method.displayLabel)"
    }
}
