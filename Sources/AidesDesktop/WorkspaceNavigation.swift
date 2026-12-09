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

enum WorkspaceTab: Hashable, Identifiable {
    case dashboard
    case chat(UUID)
    case areaSettings

    var id: Self { self }

    var chatID: UUID? {
        guard case let .chat(id) = self else { return nil }
        return id
    }
}

struct WorkspaceNavigation {
    private(set) var location = WorkspaceLocation.home
    private var openTabs: [WorkspaceLocation: [WorkspaceTab]] = [:]
    private var selections: [WorkspaceLocation: WorkspaceTab] = [:]

    var tabs: [WorkspaceTab] {
        openTabs[location] ?? (location.areaID == nil ? [] : [.dashboard])
    }

    var selection: WorkspaceTab? {
        selections[location] ?? (location.areaID == nil ? nil : .dashboard)
    }

    mutating func navigate(to next: WorkspaceLocation) {
        guard next != location else { return }
        location = next
        if next.areaID != nil {
            select(.dashboard)
        }
    }

    mutating func select(_ tab: WorkspaceTab) {
        if case .home = location, tab.chatID == nil { return }
        if !tabs.contains(tab) {
            openTabs[location] = location == .home ? [tab] : tabs + [tab]
        }
        selections[location] = tab
    }

    mutating func close(_ tab: WorkspaceTab) {
        guard tab != .dashboard, let index = tabs.firstIndex(of: tab) else { return }
        var remaining = tabs
        remaining.remove(at: index)
        if selection == tab {
            selections[location] = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)]
        }
        openTabs[location] = remaining
    }

    mutating func reconcile(areas: [Area], projects: [Project], chats: [Chat]) {
        let validAreas = Set(areas.map(\.id))
        for savedLocation in Array(openTabs.keys) {
            if let id = savedLocation.areaID, !validAreas.contains(id) {
                openTabs.removeValue(forKey: savedLocation)
                selections.removeValue(forKey: savedLocation)
            }
        }
        if let id = location.areaID, !validAreas.contains(id) {
            location = .home
        }

        let projectIDs = Set(projects.map(\.id))
        let chatRecords = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for savedLocation in Array(openTabs.keys) {
            openTabs[savedLocation]?.removeAll { tab in
                guard let id = tab.chatID else { return false }
                guard let chat = chatRecords[id] else { return true }
                return !savedLocation.contains(chat, projectIDs: projectIDs)
            }
            if let selection = selections[savedLocation],
               openTabs[savedLocation]?.contains(selection) != true {
                selections[savedLocation] = openTabs[savedLocation]?.first
            }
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
