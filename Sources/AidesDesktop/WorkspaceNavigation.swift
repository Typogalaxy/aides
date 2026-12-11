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

struct DraftChatLocation: Hashable {
    let location: WorkspaceLocation
    let projectID: UUID?

    static let home = Self(location: .home, projectID: nil)

    func makeChat() -> Chat {
        Chat(title: "", role: .task, projectID: projectID, areaID: location.areaID)
    }
}

enum WorkspacePage: Equatable {
    case dashboard
    case chat(UUID)
    case areaSettings
    case compose(DraftChatLocation)

    var chatID: UUID? {
        guard case let .chat(id) = self else { return nil }
        return id
    }
}

struct WorkspaceNavigation {
    private(set) var location = WorkspaceLocation.home
    private(set) var page: WorkspacePage?
    private var homePage: WorkspacePage?

    mutating func navigate(to next: WorkspaceLocation) {
        if next == .home, location == .home { return }
        location = next
        page = next == .home ? homePage : .dashboard
    }

    mutating func show(_ page: WorkspacePage) {
        if case let .compose(destination) = page, destination.location != location { return }
        if location == .home {
            guard page != .dashboard, page != .areaSettings else { return }
            homePage = page
        }
        self.page = page
    }

    mutating func reconcile(areas: [Area], projects: [Project], chats: [Chat]) {
        if let id = location.areaID, !areas.contains(where: { $0.id == id }) {
            navigate(to: .home)
        }

        let projectIDs = Set(projects.map(\.id))
        if let id = homePage?.chatID,
           !chats.contains(where: { $0.id == id && WorkspaceLocation.home.contains($0, projectIDs: projectIDs) }) {
            homePage = nil
        }
        if case let .compose(destination) = page, let projectID = destination.projectID,
           !projects.contains(where: { $0.id == projectID && $0.areaID == location.areaID }) {
            page = .dashboard
        }
        if let id = page?.chatID,
           !chats.contains(where: { $0.id == id && location.contains($0, projectIDs: projectIDs) }) {
            page = location == .home ? nil : .dashboard
        }
    }
}

extension WorkspaceLocation {
    func contains(_ chat: Chat, projectIDs: Set<UUID>) -> Bool {
        guard chat.archivedAt == nil else { return false }
        if case .home = self {
            return chat.areaID == nil && chat.projectID.map(projectIDs.contains) != true
        }
        return chat.areaID == areaID
    }
}
