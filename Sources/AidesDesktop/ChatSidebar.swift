import AidesCore
import SwiftUI

struct ChatSidebar: View {
    @Environment(\.desktopTypography) private var typography

    let chats: [Chat]
    let selection: UUID?
    let canEdit: Bool
    let search: () -> Void
    var area: ChatSidebarArea? = nil
    let newChat: (UUID?) -> Void
    let archiveChat: (UUID) -> Void
    let openChat: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    if let area {
                        AreaSidebar(
                            area: area, chats: chats, selection: selection, canEdit: canEdit,
                            newChat: newChat, archiveChat: archiveChat, openChat: openChat
                        )
                    }
                    ChatSidebarSection(title: L10n.text("Chats")) {
                        ChatSidebarAction(title: L10n.text("New Chat"), icon: "square.and.pencil") { newChat(nil) }
                            .disabled(!canEdit)
                            .keyboardShortcut("n", modifiers: [.command, .shift])
                        ChatSidebarRows(
                            chats: area == nil ? chats : chats.filter { $0.projectID == nil }, selection: selection,
                            showsRecent: true, canArchive: canEdit, archiveChat: archiveChat, openChat: openChat
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }
        }
    }

    private var header: some View {
        let name = area?.name ?? L10n.text("Home")
        return HStack(spacing: 4) {
            Text(name)
                .font(.system(size: typography.uiSize + 1, weight: .medium))
                .lineLimit(1)
                .help(name)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(area == nil ? "home-sidebar-heading" : "area-sidebar-heading")
            Spacer(minLength: 4)
            ChatSearchButton(action: search)
            if let area {
                Button(action: area.openSettings) {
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
        }
        .padding(.leading, 15)
        .padding(.trailing, 9)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }
}

struct ChatSidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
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

struct ChatSidebarAction: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .desktopUIFont(.body, weight: .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct ChatSidebarRows: View {
    let chats: [Chat]
    let selection: UUID?
    var showsRecent = false
    let canArchive: Bool
    let archiveChat: (UUID) -> Void
    let openChat: (UUID) -> Void

    var body: some View {
        let active = chats.filter { $0.archivedAt == nil }
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(active.reversed(), content: chatRow)
            if showsRecent {
                let recent = recentChats(in: active)
                if !recent.isEmpty {
                    ChatSidebarSection(title: L10n.text("Recent")) {
                        ForEach(recent, content: chatRow)
                    }
                }
            }
        }
    }

    private func recentChats(in active: [Chat]) -> [Chat] {
        Array(active.filter { !$0.messages.isEmpty }
            .sorted { ($0.messages.last?.createdAt ?? .distantPast) > ($1.messages.last?.createdAt ?? .distantPast) }
            .prefix(6))
    }

    private func chatRow(_ chat: Chat) -> some View {
        ChatSidebarRow(
            chat: chat, selected: selection == chat.id,
            rowActions: .archive(enabled: canArchive) { archiveChat(chat.id) }
        ) { openChat(chat.id) }
    }
}

struct ChatSidebarRow: View {
    let chat: Chat
    let selected: Bool
    var icon: String? = nil
    var rowActions: SidebarRowActions? = nil
    let action: () -> Void

    var body: some View {
        SidebarListRow(selected: selected, rowActions: rowActions, action: action) {
            if let icon {
                Label(chatTitle(chat), systemImage: icon)
            } else {
                Text(chatTitle(chat))
            }
        }
        .help(chatTitle(chat))
    }
}

enum SidebarRowActions {
    case project(enabled: Bool, newChat: () -> Void)
    case archive(enabled: Bool, action: () -> Void)
}

struct SidebarListRow<Content: View>: View {
    var selected = false
    let rowActions: SidebarRowActions?
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @ViewState private var isHovering = false
    private enum Control: Hashable { case row, action }
    @FocusState private var focusedControl: Control?

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                content()
                    .desktopUIFont(.body, weight: selected ? .medium : .regular)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focused($focusedControl, equals: .row)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if let rowActions, isHovering || focusedControl != nil {
                HStack(spacing: 1) {
                    switch rowActions {
                    case let .project(enabled, newChat):
                        rowButton("gearshape", title: "Settings", action: {})
                            .disabled(true)
                        rowButton("ellipsis", title: "More actions", action: {})
                            .disabled(true)
                        rowButton("square.and.pencil", title: "New Chat", action: newChat)
                            .focused($focusedControl, equals: .action)
                            .disabled(!enabled)
                    case let .archive(enabled, archive):
                        rowButton("archivebox", title: "Archive chat", action: archive)
                            .focused($focusedControl, equals: .action)
                            .disabled(!enabled)
                            .accessibilityIdentifier("archive-chat-row")
                    }
                }
                .padding(.trailing, 4)
            }
        }
        .background(
            selected ? DesktopSurface.selection : isHovering ? DesktopSurface.selection.opacity(0.88) : .clear,
            in: .rect(cornerRadius: 7)
        )
        .contentShape(.rect)
        .onHover { isHovering = $0 }
    }

    private func rowButton(_ icon: String, title: LocalizedText, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .desktopUIFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
                .frame(width: 21, height: 23)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(L10n.text(title))
        .accessibilityLabel(L10n.text(title))
    }
}

func chatTitle(_ chat: Chat) -> String {
    chat.hasLegacySecretaryTitle ? L10n.text("Chat") : chat.title
}
