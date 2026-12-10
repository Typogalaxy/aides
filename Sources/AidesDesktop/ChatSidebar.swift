import AidesCore
import SwiftUI

struct ChatSidebar: View {
    let chats: [Chat]
    @Binding var selection: UUID?
    let canCreateChat: Bool
    let newChat: () -> Void
    let search: () -> Void

    @ViewState private var showsArchived = false

    var body: some View {
        let active = chats.filter { $0.archivedAt == nil }
        let archived = chats.filter { $0.archivedAt != nil }

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                ChatSearchButton(action: search)
            }
            .padding(.leading, 17)
            .padding(.trailing, 11)
            .padding(.top, 15)
            .padding(.bottom, 9)

            Button(action: newChat) {
                Label(L10n.text("New Chat"), systemImage: "square.and.pencil")
                    .desktopUIFont(.body, weight: .medium)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .disabled(!canCreateChat)
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .padding(.horizontal, 10)
            .padding(.bottom, 12)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    ForEach(active.reversed()) { chat in
                        chatRow(chat)
                    }
                    let recent = recentChats(in: active)
                    if !recent.isEmpty {
                        sidebarSection(L10n.text("Recent")) {
                            ForEach(recent) { chat in
                                chatRow(chat)
                            }
                        }
                    }
                    if !archived.isEmpty {
                        DisclosureGroup(isExpanded: $showsArchived) {
                            ForEach(archived.reversed()) { chat in
                                chatRow(chat, icon: "archivebox")
                            }
                        } label: {
                            Text(L10n.text("Archived")).desktopUIFont(.callout, weight: .medium)
                        }
                        .padding(.horizontal, 6)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }
        }
    }

    private func recentChats(in active: [Chat]) -> [Chat] {
        Array(active.filter { !$0.messages.isEmpty }
            .sorted { ($0.messages.last?.createdAt ?? .distantPast) > ($1.messages.last?.createdAt ?? .distantPast) }
            .prefix(6))
    }

    private func sidebarSection<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .desktopUIFont(.callout, weight: .medium)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 8)
                .padding(.bottom, 3)
            content()
        }
    }

    private func chatRow(_ chat: Chat, icon: String? = nil) -> some View {
        ChatSidebarRow(chat: chat, selected: selection == chat.id, icon: icon) {
            selection = chat.id
        }
    }
}

struct ChatSidebarRow: View {
    let chat: Chat
    let selected: Bool
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(chatTitle(chat), systemImage: icon ?? chat.icon)
                .desktopUIFont(.body, weight: selected ? .medium : .regular)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(selected ? DesktopSurface.selection : .clear, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(chatTitle(chat))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

func chatTitle(_ chat: Chat) -> String {
    chat.hasLegacySecretaryTitle ? L10n.text("Chat") : chat.title
}
