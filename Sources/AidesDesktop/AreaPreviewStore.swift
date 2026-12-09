import AidesCore
import Foundation

struct AreaPreviewStore {
    private let file: URL

    init?(bundle: Bundle = .main) {
        guard bundle.bundleIdentifier == CloudPreviewData.bundleID else { return nil }
        file = bundle.bundleURL.deletingLastPathComponent().appendingPathComponent("Preview Workspace.json")
    }

    func restore(into state: inout AppState) throws {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return
        }
        state.areas = payload.areas
        state.projects = payload.projects
        state.chats = payload.chats
    }

    func save(_ state: AppState) throws {
        let snapshot = Payload(areas: state.areas, projects: state.projects, chats: state.chats)
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }

    private struct Payload: Codable {
        let areas: [Area]
        let projects: [Project]
        let chats: [Chat]
    }
}
