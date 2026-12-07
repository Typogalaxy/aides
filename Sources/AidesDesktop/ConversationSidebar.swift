import AidesCore
import SwiftUI

struct ConversationSidebar: View {
    let conversations: [Conversation]
    let projects: [Project]
    @Binding var selection: UUID?
    let newConversation: () -> Void

    @ViewState private var query = ""
    @ViewState private var isSearching = false
    @ViewState private var collapsedProjects: Set<UUID> = []
    @ViewState private var showsArchived = false
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool

    private var searchText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let active = conversations.filter { $0.archivedAt == nil }
        let archived = conversations.filter { $0.archivedAt != nil }
        let projectThreads = Dictionary(grouping: active.filter { $0.projectID != nil }, by: \.projectID)
        let visibleProjects = projects.filter { projectThreads[$0.id] != nil }

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.text("Conversations"))
                    .desktopUIFont(.headline)
                Spacer()
                Button(action: toggleSearch) {
                    Image(systemName: isSearching ? "xmark" : "magnifyingglass")
                        .desktopUIFont(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 29, height: 29)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(SidebarIconHint(title: isSearching ? L10n.text("Close search") : L10n.text("Search conversations")))
                .accessibilityLabel(isSearching ? L10n.text("Close search") : L10n.text("Search conversations"))
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            .padding(.leading, 17)
            .padding(.trailing, 11)
            .padding(.top, 15)
            .padding(.bottom, 9)

            Button(action: newConversation) {
                Label(L10n.text("New chat"), systemImage: "square.and.pencil")
                    .desktopUIFont(.body, weight: .medium)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.11), in: .rect(cornerRadius: 8))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .padding(.horizontal, 10)
            .padding(.bottom, 12)

            if isSearching {
                TextField(L10n.text("Search conversations"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearchFocused)
                    .onExitCommand(perform: toggleSearch)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if searchText.isEmpty {
                        ForEach(active.filter { $0.role == .secretary }) { conversation in
                            conversationRow(conversation)
                        }
                        if !visibleProjects.isEmpty {
                            sidebarSection(L10n.text("Projects")) {
                                ForEach(visibleProjects) { project in
                                    projectGroup(project, conversations: projectThreads[project.id] ?? [])
                                }
                            }
                        }
                        let projectIDs = Set(visibleProjects.map(\.id))
                        let looseConversations = active.reversed().filter {
                            $0.role != .secretary && !($0.projectID.map(projectIDs.contains) ?? false)
                        }
                        if !looseConversations.isEmpty {
                            sidebarSection(L10n.text("Conversations")) {
                                ForEach(looseConversations) { conversation in
                                    conversationRow(conversation)
                                }
                            }
                        }
                        let recent = recentConversations(in: active)
                        if !recent.isEmpty {
                            sidebarSection(L10n.text("Recent")) {
                                ForEach(recent) { conversation in
                                    conversationRow(conversation)
                                }
                            }
                        }
                        if !archived.isEmpty {
                            DisclosureGroup(isExpanded: $showsArchived) {
                                ForEach(archived.reversed()) { conversation in
                                    conversationRow(conversation, icon: "archivebox")
                                }
                            } label: {
                                Text(L10n.text("Archived")).desktopUIFont(.callout, weight: .medium)
                            }
                            .padding(.horizontal, 6)
                        }
                    } else {
                        let projectNames = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.name) })
                        let matches = conversations.reversed().filter {
                            $0.title.localizedStandardContains(searchText) ||
                                chatTitle($0).localizedStandardContains(searchText) ||
                            $0.projectID.flatMap { projectNames[$0] }?.localizedStandardContains(searchText) == true
                        }
                        if matches.isEmpty {
                            Text(L10n.text("No matching conversations"))
                                .desktopUIFont(.callout)
                                .foregroundStyle(.secondary)
                                .padding(8)
                        } else {
                            ForEach(matches) { conversation in
                                conversationRow(conversation, icon: conversation.archivedAt == nil ? nil : "archivebox")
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

    private func recentConversations(in active: [Conversation]) -> [Conversation] {
        Array(active.filter { $0.role != .secretary && !$0.messages.isEmpty }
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

    private func projectGroup(_ project: Project, conversations: [Conversation]) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { !collapsedProjects.contains(project.id) },
            set: { expanded in
                if expanded {
                    collapsedProjects.remove(project.id)
                } else {
                    collapsedProjects.insert(project.id)
                }
            }
        )) {
            ForEach(conversations.reversed()) { conversation in
                conversationRow(conversation)
            }
            .padding(.leading, 7)
        } label: {
            Label(project.name, systemImage: "folder")
                .desktopUIFont(.body, weight: .medium)
                .lineLimit(1)
                .help(project.name)
        }
        .padding(.horizontal, 6)
    }

    private func conversationRow(_ conversation: Conversation, icon: String? = nil) -> some View {
        let selected = selection == conversation.id
        return Button {
            selection = conversation.id
        } label: {
            Label(chatTitle(conversation), systemImage: icon ?? conversation.icon)
                .desktopUIFont(.body, weight: selected ? .medium : .regular)
                .foregroundStyle(selected ? DesktopSurface.accentLabel(in: colorScheme) : Color.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor : .clear, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(chatTitle(conversation))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

func chatTitle(_ conversation: Conversation) -> String {
    if conversation.role == .secretary, conversation.title == "Secretary" {
        return L10n.text("Secretary")
    }
    return conversation.title
}
