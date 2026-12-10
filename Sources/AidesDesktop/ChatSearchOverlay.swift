import AidesCore
import SwiftUI

struct ChatSearchButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "magnifyingglass")
                .desktopUIFont(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 29, height: 29)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(L10n.text("Search chats"))
        .accessibilityLabel(L10n.text("Search chats"))
        .accessibilityIdentifier("open-chat-search")
        .keyboardShortcut("f", modifiers: [.command, .shift])
    }
}

struct ChatSearchOverlay: View {
    let chats: [Chat]
    let close: () -> Void
    let openChat: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        let results = matchingChats(chats, query: query)
        GeometryReader { geometry in
            ZStack {
                DesktopSurface.modalBackdrop(in: colorScheme)
                    .contentShape(.rect)
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField(L10n.text("Search chats"), text: $query)
                            .textFieldStyle(.plain)
                            .focused($searchFocused)
                            .accessibilityIdentifier("chat-search-input")
                            .onSubmit { if let first = results.first { openChat(first.id) } }
                        Button(action: close) {
                            Image(systemName: "xmark")
                                .foregroundStyle(.secondary)
                                .frame(width: 25, height: 25)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.text("Close search"))
                        .keyboardShortcut(.cancelAction)
                    }
                    .desktopUIFont(.title3)
                    .padding(16)

                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            if results.isEmpty {
                                Text(L10n.text(query.trimmed.isEmpty ? "No chats yet." : "No matching chats"))
                                    .desktopUIFont(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            ForEach(results) { chat in
                                ChatSidebarRow(chat: chat, selected: false,
                                               icon: chat.archivedAt == nil ? nil : "archivebox") {
                                    openChat(chat.id)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .defaultScrollAnchor(.top)
                    .id(query)
                }
                .defaultFocus($searchFocused, true)
                .frame(width: min(620, max(0, geometry.size.width - 48)),
                       height: min(420, max(0, geometry.size.height - 80)))
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
                .clipShape(.rect(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(.primary.opacity(0.12))
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.17), radius: 22, y: 10)
                .offset(y: -min(36, geometry.size.height * 0.05))
                .accessibilityIdentifier("chat-search-overlay")
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .task {
            await Task.yield()
            searchFocused = true
        }
        .onExitCommand(perform: close)
    }
}

func matchingChats(_ chats: [Chat], query: String) -> [Chat] {
    let text = query.trimmed
    return chats.reversed().filter { chat in
        text.isEmpty || chatTitle(chat).localizedStandardContains(text) ||
            chat.messages.contains { $0.text.localizedStandardContains(text) }
    }
}
