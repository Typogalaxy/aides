import AidesCore
import SwiftUI

struct ChatSidebarArea {
    let name: String
    let projects: [Project]
    let legacyProjects: [Project]
    let openSettings: () -> Void
    let newProject: () -> Void
    let adoptProject: (UUID) -> Void
}

struct AreaSidebar: View {
    let area: ChatSidebarArea
    let chats: [Chat]
    let selection: UUID?
    let canEdit: Bool
    let newChat: (UUID?) -> Void
    let openChat: (UUID) -> Void

    var body: some View {
        ChatSidebarSection(title: L10n.text("Projects")) {
            ChatSidebarAction(title: L10n.text("New Project"), icon: "plus", action: area.newProject)
                .disabled(!canEdit)
            if !area.legacyProjects.isEmpty {
                Menu {
                    ForEach(area.legacyProjects) { project in
                        Button(project.name) { area.adoptProject(project.id) }
                    }
                } label: {
                    Label(L10n.text("Assign to This Area"), systemImage: "folder.badge.plus")
                        .desktopUIFont(.callout)
                }
                .padding(.horizontal, 8)
                .disabled(!canEdit)
                .accessibilityIdentifier("adopt-legacy-project")
            }
            ForEach(area.projects) { project in
                ProjectSidebarRow(
                    project: project,
                    chats: chats.filter { $0.projectID == project.id },
                    selection: selection,
                    canEdit: canEdit,
                    newChat: { newChat(project.id) },
                    openChat: openChat
                )
            }
        }
    }
}

private struct ProjectSidebarRow: View {
    let project: Project
    let chats: [Chat]
    let selection: UUID?
    let canEdit: Bool
    let newChat: () -> Void
    let openChat: (UUID) -> Void

    @ViewState private var isExpanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 3) {
                ChatSidebarAction(title: L10n.text("New Chat in \(project.name)"), icon: "square.and.pencil",
                                  visibleTitle: L10n.text("New Chat"), action: newChat)
                    .disabled(!canEdit)
                ChatSidebarRows(chats: chats, selection: selection, openChat: openChat)
            }
            .padding(.leading, 5)
            .padding(.top, 2)
        } label: {
            Label(project.name, systemImage: "folder")
                .desktopUIFont(.body)
                .lineLimit(1)
                .help(project.name)
        }
        .padding(.leading, 8)
        .padding(.vertical, 2)
    }
}
