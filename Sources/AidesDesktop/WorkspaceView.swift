import AidesCore
import SwiftUI

struct WorkspaceView: View {
    private let windowControlsInset: CGFloat = 39
    @Bindable var workspace: Workspace
    let updates: DesktopUpdates
    @Environment(\.colorScheme) private var colorScheme

    @ViewState private var showsSettings: Bool
    @ViewState private var settingsPane = SettingsPane.models
    @ViewState private var navigation = WorkspaceNavigation()
    @ViewState private var drafts: [UUID: String] = [:]
    @ViewState private var draftAttachments: [UUID: [ChatFileAttachment]] = [:]
    @ViewState private var unconnectedDraft = ""
    @ViewState private var creationSheet: CreationSheet?
    @ViewState private var showsChatSidebar = true
    @ViewState private var showsChatSearch = false
    @ViewState private var cloudDialog: CloudProviderDialog?
    @ViewState private var showsLocalCatalog = false
    @ViewState private var localModels = LocalModelLibrary()

    private var showsModelDialog: Bool { cloudDialog != nil || showsLocalCatalog }
    private var canCreate: Bool { workspace.isConnected && !workspace.isConnectionBusy && !workspace.isWorking }
    private var currentArea: Area? { workspace.state.areas.first { $0.id == navigation.location.areaID } }
    private var scopedChats: [Chat] {
        let projectIDs = Set(workspace.state.projects.map(\.id))
        return workspace.state.chats.filter { navigation.location.contains($0, projectIDs: projectIDs) }
    }

    init(workspace: Workspace, updates: DesktopUpdates) {
        self.workspace = workspace
        self.updates = updates
        let startsInWorkspace = Bundle.main.object(forInfoDictionaryKey: "AidesPreviewStartsInWorkspace") as? Bool ?? false
        _showsSettings = ViewState(initialValue: workspace.isPreview && !startsInWorkspace)
    }

    var body: some View {
        layeredWorkspace
            .alert("Aides", isPresented: Binding(
                get: { !showsModelDialog && creationSheet == nil && workspace.error != nil },
                set: { if !$0 { workspace.error = nil } }
            )) {
                Button(L10n.text("OK")) { workspace.error = nil }
            } message: {
                Text(L10n.error(workspace.error ?? ""))
            }
            .alert(L10n.text("Software Update"), isPresented: Binding(
                get: { updates.manualMessage != nil },
                set: { if !$0 { updates.dismissManualMessage() } }
            )) {
                if updates.hasUpdate {
                    Button(L10n.text("Open Release")) { updates.openUpdate() }
                }
                Button(L10n.text("OK"), role: .cancel) { updates.dismissManualMessage() }
            } message: {
                Text(updates.manualMessage ?? "")
            }
            .sheet(item: $creationSheet, onDismiss: { workspace.error = nil }, content: creationForm)
    }

    private var layeredWorkspace: some View {
        workspaceShell
        .overlay {
            WindowSidebarToggle(isExpanded: $showsChatSidebar)
        }
        .disabled(showsSettings || showsChatSearch)
        .allowsHitTesting(!showsSettings && !showsChatSearch)
        .accessibilityHidden(showsSettings || showsChatSearch)
        .overlay {
            if showsChatSearch {
                ChatSearchOverlay(chats: scopedChats, close: { showsChatSearch = false }) { id in
                    showsChatSearch = false
                    selectChat(id)
                }
            }
        }
        .overlay {
            if showsSettings {
                SettingsOverlay(workspace: workspace, updates: updates, pane: $settingsPane,
                                cloudDialog: $cloudDialog,
                                showsLocalCatalog: $showsLocalCatalog, localModels: localModels) {
                    showsSettings = false
                }
                .disabled(showsModelDialog)
                .allowsHitTesting(!showsModelDialog)
                .accessibilityHidden(showsModelDialog)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .overlay {
            if let cloudDialog {
                CloudProviderModal(workspace: workspace, dialog: cloudDialog) {
                    self.cloudDialog = nil
                }
                .ignoresSafeArea(.container, edges: .top)
            } else if showsLocalCatalog {
                LocalModelCatalogModal(workspace: workspace, library: localModels) {
                    showsChatSearch = false
            showsLocalCatalog = false
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onChange(of: workspace.workspaceResetRevision) {
            showsLocalCatalog = false
            localModels.reset()
        }
    }

    @ViewBuilder
    private func creationForm(_ sheet: CreationSheet) -> some View {
        switch sheet {
        case .area:
            NewAreaSheet(workspace: workspace) { id in
                navigate(to: .area(id))
            }
        case .project(let areaID):
            NewProjectSheet(workspace: workspace, areaID: areaID)
        case .chat(let location, let projectID):
            NewChatSheet(workspace: workspace, areaID: location.areaID, projectID: projectID) { id in
                navigate(to: location)
                selectChat(id)
            }
        }
    }

    private var workspaceShell: some View {
        GeometryReader { geometry in
            let hasSidebar = showsChatSidebar
            let sidebarWidth = hasSidebar ? min(244, max(188, geometry.size.width * 0.24)) : 0
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: windowControlsInset)
                    HStack(spacing: 0) {
                        navigationRail.zIndex(1)
                        if hasSidebar {
                            Divider()
                            listSidebar
                                .id(navigation.location)
                                .id(workspace.workspaceResetRevision)
                                .frame(width: sidebarWidth)
                        }
                    }
                }
                .frame(width: 52 + (hasSidebar ? sidebarWidth + 1 : 0))
                .background {
                    if hasSidebar {
                        DesktopNavigationMaterial()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    } else {
                        DesktopSurface.content(in: colorScheme)
                    }
                }
                .zIndex(1)
                if hasSidebar { Divider() }
                VStack(spacing: 0) {
                    connectionBanner
                    if currentArea != nil {
                        AreaTabBar(
                            tabs: navigation.tabs, selection: navigation.selection, title: title(for:),
                            select: { navigation.select($0) }, close: { navigation.close($0) }
                        )
                    }
                    tabContent
                        .id(workspace.workspaceResetRevision)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.top, hasSidebar ? 0 : windowControlsInset)
                .scrollContentBackground(.hidden)
                .background(DesktopSurface.content(in: colorScheme))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: workspace.state.revision, initial: true) {
            reconcileNavigation()
        }
        .onChange(of: workspace.isConnected) {
            reconcileNavigation()
        }
        .onChange(of: workspace.workspaceResetRevision) {
            drafts.removeAll()
            draftAttachments.removeAll()
            unconnectedDraft = ""
            creationSheet = nil
            navigation = WorkspaceNavigation()
            reconcileNavigation()
        }
    }

    @ViewBuilder
    private var listSidebar: some View {
        if let area = currentArea {
            AreaSidebar(
                area: area,
                projects: workspace.state.projects.filter { $0.areaID == area.id },
                legacyProjects: workspace.state.projects.filter { $0.areaID == nil },
                chats: workspace.isConnected ? scopedChats : [],
                selection: navigation.selection?.chatID,
                canEdit: canCreate,
                search: { showsChatSearch = true },
                openSettings: { navigation.select(.areaSettings) },
                newProject: { creationSheet = .project(area.id) },
                adoptProject: { projectID in Task { await workspace.adoptProject(projectID, into: area.id) } },
                newChat: { projectID in creationSheet = .chat(.area(area.id), projectID) },
                openChat: selectChat(_:)
            )
        } else {
            ChatSidebar(
                chats: workspace.isConnected ? scopedChats : [],
                selection: Binding(
                    get: { navigation.selection?.chatID },
                    set: { if let id = $0 { selectChat(id) } }
                ),
                canCreateChat: canCreate,
                newChat: { creationSheet = .chat(.home, nil) },
                search: { showsChatSearch = true }
            )
        }
    }

    private func navigate(to location: WorkspaceLocation) {
        navigation.navigate(to: location)
        reconcileNavigation()
    }

    private func reconcileNavigation() {
        guard workspace.isConnected else { return }
        navigation.reconcile(areas: workspace.state.areas, projects: workspace.state.projects, chats: workspace.state.chats)
        if navigation.location == .home, navigation.selection == nil,
           let id = scopedChats.last(where: { $0.archivedAt == nil })?.id {
            selectChat(id)
        }
    }

    private func selectChat(_ id: UUID) {
        guard scopedChats.contains(where: { $0.id == id }) else { return }
        navigation.select(.chat(id))
        if navigation.location == .home, !unconnectedDraft.isEmpty {
            if drafts[id, default: ""].isEmpty { drafts[id] = unconnectedDraft }
            unconnectedDraft = ""
        }
    }

    private func title(for tab: WorkspaceTab) -> String {
        switch tab {
        case .dashboard: L10n.text("Dashboard")
        case .areaSettings: L10n.text("Area Settings")
        case .chat(let id): scopedChats.first { $0.id == id }.map(chatTitle) ?? L10n.text("Chat")
        }
    }

    @ViewBuilder
    private var connectionBanner: some View {
        if !workspace.isConnected || workspace.connectionError != nil || workspace.hasPendingTransition {
            HStack(alignment: .center, spacing: 10) {
                if workspace.isConnectionBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "wifi.slash").accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(connectionTitle).fontWeight(.medium)
                    if let message = workspace.connectionError {
                        Text(L10n.error(message)).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if !workspace.isConnectionBusy {
                    SettingsActions(alignment: .trailing) {
                        Button(L10n.text("Retry")) { Task { await workspace.retryConnection() } }
                        if !workspace.isLocalMode && !workspace.hasPendingTransition {
                            Button(L10n.text("Server & Devices")) {
                                settingsPane = .devices
                                showsSettings = true
                            }
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(workspace.isWorking)
                }
            }
            .desktopUIFont(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(workspace.connectionError == nil ? Color.primary.opacity(0.045) : .orange.opacity(0.13))
            .accessibilityIdentifier("workspace-connection-status")
            Divider()
        }
    }

    private var connectionTitle: String {
        if workspace.isConnectionBusy {
            return workspace.isLocalMode && !workspace.hasPendingTransition
                ? L10n.text("Starting the local server…") : L10n.text("Connecting to the workspace…")
        }
        return workspace.isLocalMode ? L10n.text("Local server unavailable") : L10n.text("Remote server disconnected")
    }

    private var navigationRail: some View {
        VStack(spacing: 8) {
            NavigationRailButton(L10n.text("Home"), icon: "house.fill", highlighted: navigation.location == .home) {
                navigate(to: .home)
            }
            .accessibilityAddTraits(navigation.location == .home ? .isSelected : [])
            .accessibilityIdentifier("workspace-home")

            Capsule()
                .fill(.secondary.opacity(0.24))
                .frame(width: 18, height: 1)
                .accessibilityHidden(true)

            if !workspace.state.areas.isEmpty {
                ViewThatFits(in: .vertical) {
                    areaButtons.fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        areaButtons
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .mask(alignment: .leading) {
                        Rectangle().padding(.trailing, -280)
                    }
                }
            }

            AreaRailContextMenu(canCreateArea: canCreate) { creationSheet = .area }
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: .infinity)
                .accessibilityHidden(true)

            if updates.hasUpdate {
                NavigationRailButton(L10n.text("Update available"), icon: "arrow.down.circle", highlighted: true, action: updates.openUpdate)
            }

            NavigationRailButton(L10n.text("Settings"), icon: "gearshape", highlighted: showsSettings) {
                if !workspace.isConnected || workspace.connectionError != nil { settingsPane = .devices }
                showsSettings = true
            }
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityIdentifier("workspace-settings")

        }
        .padding(.vertical, 12)
        .frame(width: 52)
    }

    private var areaButtons: some View {
        VStack(spacing: 8) {
            ForEach(workspace.state.areas.sorted { $0.sortOrder < $1.sortOrder }) { area in
                let selected = navigation.location == .area(area.id)
                NavigationRailButton(area.name, icon: area.icon.rawValue, highlighted: selected) {
                    navigate(to: .area(area.id))
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("workspace-area-\(area.id.uuidString)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var tabContent: some View {
        if workspace.isConnected, let id = navigation.selection?.chatID,
           let current = scopedChats.first(where: { $0.id == id }) {
            ChatView(
                workspace: workspace,
                chat: current,
                draft: Binding(
                    get: { drafts[current.id, default: ""] },
                    set: { drafts[current.id] = $0 }
                ),
                draftAttachments: Binding(
                    get: { draftAttachments[current.id, default: []] },
                    set: { draftAttachments[current.id] = $0 }
                )
            )
            .id(current.id)
        } else if let area = currentArea {
            if navigation.selection == .areaSettings {
                AreaSettingsView(workspace: workspace, area: area)
                    .id(area.id)
            } else {
                AreaDashboard()
            }
        } else {
            VStack(spacing: 0) {
                Spacer()
                EmptyWorkspaceComposer(draft: $unconnectedDraft)
                if canCreate {
                    Button(L10n.text("New Chat")) { creationSheet = .chat(.home, nil) }
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private enum CreationSheet: Hashable, Identifiable {
        case area
        case project(UUID)
        case chat(WorkspaceLocation, UUID?)

        var id: Self { self }
    }
}

private struct EmptyWorkspaceComposer: View {
    @Binding var draft: String
    @Environment(\.desktopTypography) private var typography

    var body: some View {
        ChatComposerCard {
            ChatComposerInput(text: $draft, placeholder: L10n.text("Write a message…"), fontSize: typography.contentSize, send: {})
                .padding(.vertical, 4)
                .padding(.horizontal, 3)
            HStack {
                Spacer()
                Button(L10n.text("Choose model")) {}
                Button {} label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .background(.secondary.opacity(0.12), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("Send"))
            }
            .disabled(true)
        }
        .accessibilityIdentifier("empty-workspace-composer")
    }
}

struct PageHeading: View {
    let title: String
    let description: String?

    init(_ title: String, description: String? = nil) {
        self.title = title
        self.description = description
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).desktopUIFont(.title2, weight: .semibold)
                .fixedSize(horizontal: false, vertical: true)
            if let description {
                Text(description).desktopUIFont(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
