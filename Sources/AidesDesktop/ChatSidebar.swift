import AidesCore
import SwiftUI

struct ChatSidebar: View {
    let chats: [Chat]
    @Binding var selection: UUID?
    let canCreateChat: Bool
    let newChat: () -> Void

    @ViewState private var query = ""
    @ViewState private var isSearching = false
    @ViewState private var showsArchived = false
    @FocusState private var isSearchFocused: Bool

    private var searchText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let active = chats.filter { $0.archivedAt == nil }
        let archived = chats.filter { $0.archivedAt != nil }

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                Button(action: toggleSearch) {
                    Image(systemName: isSearching ? "xmark" : "magnifyingglass")
                        .desktopUIFont(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 29, height: 29)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(SidebarIconHint(title: isSearching ? L10n.text("Close search") : L10n.text("Search chats")))
                .accessibilityLabel(isSearching ? L10n.text("Close search") : L10n.text("Search chats"))
                .keyboardShortcut("f", modifiers: [.command, .shift])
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

            if isSearching {
                TextField(L10n.text("Search chats"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearchFocused)
                    .onExitCommand(perform: toggleSearch)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if searchText.isEmpty {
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
                    } else {
                        let matches = chats.reversed().filter {
                            chatTitle($0).localizedStandardContains(searchText)
                        }
                        if matches.isEmpty {
                            Text(L10n.text("No matching chats"))
                                .desktopUIFont(.callout)
                                .foregroundStyle(.secondary)
                                .padding(8)
                        } else {
                            ForEach(matches) { chat in
                                chatRow(chat, icon: chat.archivedAt == nil ? nil : "archivebox")
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }
        }
    }

    private func toggleSearch() {
        isSearching.toggle()
        if !isSearching { query = "" }
        isSearchFocused = isSearching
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
