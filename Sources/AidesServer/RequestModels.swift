import AidesCore
import Foundation

struct PairingRequest: Decodable { let code: String; let name: String }
struct PairingResult: Encodable { let token: String; let deviceID: UUID }
struct InviteResult: Encodable { let code: String }
struct HealthResult: Encodable { let status = "ok" }
struct NewThread: Decodable { let title: String; let role: ConversationRole; let projectID: UUID? }
struct NewMessage: Decodable {
    let text: String
    let modelID: UUID?
    let approveCloud: Bool?
    let computerObservation: LegacyWorkspaceValue?
    let attachments: [ChatFileAttachment]?
    let toolkitResourceID: UUID?
    let toolkitMailAccountID: String?
}
struct ConversationModelSelection: Decodable { let modelID: UUID }
struct ArchiveThread: Decodable { let report: String }
struct SettingsChange: Decodable {
    let defaultModelID: UUID?
    let reviewModelID: UUID?
    let clearReviewModel: Bool?
    let preference: String?
}
struct NewModel: Decodable {
    let name: String
    let kind: ProviderKind
    let endpoint: String
    let model: String
    let apiKey: String?
}
