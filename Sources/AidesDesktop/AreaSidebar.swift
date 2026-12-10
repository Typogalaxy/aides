import AidesCore
import SwiftUI

struct AreaSidebar: View {
    let area: Area
    let projects: [Project]
    let legacyProjects: [Project]
    let chats: [Chat]
    let selection: UUID?
    let canEdit: Bool
    let search: () -> Void
    let openSettings: () -> Void
    let newProject: () -> Void
    let adoptProject: (UUID) -> Void
    let newChat: (UUID?) -> Void
    let openChat: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(area.name)
                    .desktopUIFont(.callout, weight: .medium)
                    .lineLimit(1)
                    .help(area.name)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("area-sidebar-heading")
                Spacer(minLength: 4)
                ChatSearchButton(action: search)
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .desktopUIFont(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 25, height: 25)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("Area Settings"))
                .help(L10n.text("Area Settings"))
                .accessibilityIdentifier("open-area-settings")
            }
            .padding(.leading, 15)
            .padding(.trailing, 9)
            .padding(.top, 14)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    section(L10n.text("Projects")) {
                        AreaSidebarAction(title: L10n.text("New Project"), icon: "plus", action: newProject)
                            .disabled(!canEdit)
                        if !legacyProjects.isEmpty {
                            Menu {
                                ForEach(legacyProjects) { project in
                                    Button(project.name) { adoptProject(project.id) }
                                }
                            } label: {
                                Label(L10n.text("Assign to This Area"), systemImage: "folder.badge.plus")
                                    .desktopUIFont(.callout)
                            }
                            .padding(.horizontal, 8)
                            .disabled(!canEdit)
                            .accessibilityIdentifier("adopt-legacy-project")
                        }
                        ForEach(projects) { project in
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
                    section(L10n.text("Chats")) {
                        AreaSidebarAction(title: L10n.text("New Chat"), icon: "square.and.pencil") { newChat(nil) }
                            .disabled(!canEdit)
                            .keyboardShortcut("n", modifiers: [.command, .shift])
                        AreaChatRows(chats: chats.filter { $0.projectID == nil }, selection: selection, openChat: openChat)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .desktopUIFont(.callout, weight: .medium)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 8)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                AreaSidebarAction(title: L10n.text("New Chat in \(project.name)"), icon: "square.and.pencil",
                                  visibleTitle: L10n.text("New Chat"), action: newChat)
                    .disabled(!canEdit)
                AreaChatRows(chats: chats, selection: selection, openChat: openChat)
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

private struct AreaSidebarAction: View {
    let title: String
    let icon: String
    var visibleTitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(visibleTitle ?? title, systemImage: icon)
                .desktopUIFont(.body, weight: .medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct AreaChatRows: View {
    let chats: [Chat]
    let selection: UUID?
    let openChat: (UUID) -> Void

    @ViewState private var showsArchived = false

    var body: some View {
        ForEach(chats.reversed().filter { $0.archivedAt == nil }) { chat in
            ChatSidebarRow(chat: chat, selected: selection == chat.id) { openChat(chat.id) }
        }
        let archived = chats.reversed().filter { $0.archivedAt != nil }
        if !archived.isEmpty {
            DisclosureGroup(isExpanded: $showsArchived) {
                ForEach(archived) { chat in
                    ChatSidebarRow(chat: chat, selected: selection == chat.id, icon: "archivebox") { openChat(chat.id) }
                }
            } label: {
                Text(L10n.text("Archived")).desktopUIFont(.callout, weight: .medium)
            }
            .padding(.horizontal, 8)
        }
    }
}
