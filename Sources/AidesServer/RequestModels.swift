import AidesCore
import Foundation

struct PairingRequest: Decodable { let code: String; let name: String }
struct PairingResult: Encodable { let token: String; let deviceID: UUID }
struct InviteResult: Encodable { let code: String }
struct HealthResult: Encodable { let status = "ok" }
struct NewChat: Decodable { let title: String; let role: ChatRole; let projectID: UUID? }
struct NewMessage: Decodable {
    let text: String
    let modelID: UUID?
    let approveCloud: Bool?
    let computerObservation: LegacyWorkspaceValue?
    let attachments: [ChatFileAttachment]?
    let toolkitResourceID: UUID?
    let toolkitMailAccountID: String?
}
struct ChatModelSelection: Decodable { let modelID: UUID }
struct ArchiveChat: Decodable { let report: String }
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
