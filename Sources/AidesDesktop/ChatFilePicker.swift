import AidesCore
import AppKit
import Foundation

@MainActor
enum ChatFilePicker {
    static func select(keeping existing: [ChatFileAttachment], supportsImages: Bool) async throws -> [ChatFileAttachment]? {
        guard existing.count < ChatFileAttachment.maximumCount else { throw ChatAttachmentError.count }

        let panel = NSOpenPanel()
        panel.title = L10n.text("Attach images or files")
        panel.prompt = L10n.text("Attach")
        panel.message = supportsImages
            ? L10n.text("Select images, UTF-8 text files or folders. A folder shares only its immediate file and folder names.")
            : L10n.text("Select UTF-8 text files or folders. A folder shares only its immediate file and folder names.")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false

        let response = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        guard response == .OK else { return nil }
        let urls = panel.urls
        guard existing.count + urls.count <= ChatFileAttachment.maximumCount else { throw ChatAttachmentError.count }
        let snapshots = try await Task.detached(priority: .userInitiated) {
            try urls.map(ChatFileSnapshot.read)
        }.value
        let result = existing + snapshots
        guard supportsImages || !result.contains(where: { $0.image != nil }) else {
            throw StorageError("Choose a local model with image input to send pictures.")
        }
        try ChatFileAttachment.validate(result)
        return result
    }
}
