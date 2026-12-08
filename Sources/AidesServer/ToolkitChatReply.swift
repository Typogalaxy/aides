import AidesCore
import Foundation

struct ToolkitChatReply: Decodable, Sendable {
    let text: String
    var toolkit: ToolkitSuggestion?
    var mailDraft: ToolkitMailDraftSuggestion?

    static func parse(_ value: String) -> Self {
        guard let reply = try? AppJSON.decoder().decode(Self.self, from: Data(value.utf8)),
              !reply.text.isEmpty else { return Self(text: value) }
        return reply
    }
}
