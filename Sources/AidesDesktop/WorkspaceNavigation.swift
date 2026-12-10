import AidesCore
import Foundation

enum WorkspaceLocation: Hashable {
    case home
    case area(UUID)

    var areaID: UUID? {
        guard case let .area(id) = self else { return nil }
        return id
    }
}

enum WorkspacePage: Equatable {
    case dashboard
    case chat(UUID)
    case areaSettings

    var chatID: UUID? {
        guard case let .chat(id) = self else { return nil }
        return id
    }
}

struct WorkspaceNavigation {
    private(set) var location = WorkspaceLocation.home
    private(set) var page: WorkspacePage?
    private var homeChatID: UUID?

    mutating func navigate(to next: WorkspaceLocation) {
        if next == .home, location == .home { return }
        location = next
        page = next == .home ? homeChatID.map(WorkspacePage.chat) : .dashboard
    }

    mutating func show(_ page: WorkspacePage) {
        if location == .home {
            guard let id = page.chatID else { return }
            homeChatID = id
        }
        self.page = page
    }

    mutating func reconcile(areas: [Area], projects: [Project], chats: [Chat]) {
        if let id = location.areaID, !areas.contains(where: { $0.id == id }) {
            navigate(to: .home)
        }

        let projectIDs = Set(projects.map(\.id))
        if let id = homeChatID,
           !chats.contains(where: { $0.id == id && WorkspaceLocation.home.contains($0, projectIDs: projectIDs) }) {
            homeChatID = nil
        }
        if let id = page?.chatID,
           !chats.contains(where: { $0.id == id && location.contains($0, projectIDs: projectIDs) }) {
            page = location == .home ? nil : .dashboard
        }
    }
}

extension WorkspaceLocation {
    func contains(_ chat: Chat, projectIDs: Set<UUID>) -> Bool {
        if case .home = self {
            return chat.areaID == nil && chat.projectID.map(projectIDs.contains) != true
        }
        return chat.areaID == areaID
    }
}
