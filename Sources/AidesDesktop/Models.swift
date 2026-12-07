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
        case .mlx: "MLX"
        case .ollama: L10n.text("Ollama (legacy)")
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

}

extension AppState {
    func billingLabel(for model: ModelProfile) -> String {
        guard let connection = cloudConnection(for: model) else { return model.kindLabel }
        return "\(connection.method.provider.displayLabel) · \(connection.method.displayLabel)"
    }
}
