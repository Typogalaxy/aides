import AidesCore
import SwiftUI

struct WorkspaceView: View {
    private let windowControlsInset: CGFloat = 39
    @Bindable var workspace: Workspace
    let updates: DesktopUpdates
    @Environment(\.colorScheme) private var colorScheme

    @ViewState private var showsSettings: Bool
    @ViewState private var settingsPane = SettingsPane.models
    @ViewState private var conversationID: UUID?
    @ViewState private var drafts: [UUID: String] = [:]
    @ViewState private var draftAttachments: [UUID: [ChatFileAttachment]] = [:]
    @ViewState private var unconnectedDraft = ""
    @ViewState private var showsNewConversation = false
    @ViewState private var showsConversationSidebar = true
    @ViewState private var cloudDialog: CloudProviderDialog?
    @ViewState private var showsLocalCatalog = false
    @ViewState private var localModels = LocalModelLibrary()

    private var showsModelDialog: Bool { cloudDialog != nil || showsLocalCatalog }

    init(workspace: Workspace, updates: DesktopUpdates) {
        self.workspace = workspace
        self.updates = updates
        _showsSettings = ViewState(initialValue: workspace.isPreview)
    }

    var body: some View {
        workspaceShell
        .disabled(showsSettings)
        .allowsHitTesting(!showsSettings)
        .accessibilityHidden(showsSettings)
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
                    showsLocalCatalog = false
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onChange(of: workspace.workspaceResetRevision) {
            showsLocalCatalog = false
            localModels.reset()
        }
        .alert("Aides", isPresented: Binding(
            get: { !showsModelDialog && workspace.error != nil },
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
        .sheet(isPresented: $showsNewConversation) {
            NewConversationSheet(workspace: workspace) { id in
                conversationID = id
            }
        }
    }

    private var workspaceShell: some View {
        GeometryReader { geometry in
            let hasSidebar = showsConversationSidebar
            let sidebarWidth = hasSidebar ? min(244, max(188, geometry.size.width * 0.24)) : 0
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: windowControlsInset)
                    HStack(spacing: 0) {
                        navigationRail.zIndex(1)
                        if hasSidebar {
                            Divider()
                            ConversationSidebar(
                                conversations: workspace.isConnected ? workspace.state.threads : [],
                                selection: $conversationID,
                                canCreateConversation: workspace.isConnected && !workspace.isConnectionBusy,
                                newConversation: { showsNewConversation = true }
                            )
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
                    conversationsView
                        .id(workspace.workspaceResetRevision)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.top, hasSidebar ? 0 : windowControlsInset)
                .scrollContentBackground(.hidden)
                .background(DesktopSurface.content(in: colorScheme))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: workspace.state.threads.map(\.id), initial: true) { _, ids in
            selectConversation(from: ids)
        }
        .onChange(of: workspace.isConnected) {
            selectConversation(from: workspace.state.threads.map(\.id))
        }
        .onChange(of: workspace.workspaceResetRevision) {
            drafts.removeAll()
            draftAttachments.removeAll()
            unconnectedDraft = ""
            showsNewConversation = false
            conversationID = nil
            selectConversation(from: workspace.state.threads.map(\.id))
        }
    }

    private func selectConversation(from ids: [UUID]) {
        guard workspace.isConnected else { return }
        if conversationID.map(ids.contains) != true {
            conversationID = workspace.state.threads.last { $0.archivedAt == nil }?.id
        }
        if let conversationID, !unconnectedDraft.isEmpty {
            if drafts[conversationID, default: ""].isEmpty { drafts[conversationID] = unconnectedDraft }
            unconnectedDraft = ""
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
            sidebarToggle
            Spacer(minLength: 8)

            if updates.hasUpdate {
                railButton(L10n.text("Update available"), icon: "arrow.down.circle", highlighted: true, action: updates.openUpdate)
            }

            railButton(L10n.text("Settings"), icon: "gearshape", highlighted: showsSettings) {
                if !workspace.isConnected || workspace.connectionError != nil { settingsPane = .devices }
                showsSettings = true
            }
            .keyboardShortcut(",", modifiers: .command)
            .accessibilityIdentifier("workspace-settings")

        }
        .padding(.horizontal, 7)
        .padding(.vertical, 12)
        .frame(width: 52)
    }

    private var sidebarToggle: some View {
        railButton(
            L10n.text("Toggle sidebar"),
            icon: "sidebar.left",
            iconStyle: .callout
        ) {
            showsConversationSidebar.toggle()
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
        .accessibilityIdentifier("conversation-sidebar-toggle")
    }

    private func railButton(
        _ title: String,
        icon: String,
        highlighted: Bool = false,
        iconStyle: DesktopTypography.UIStyle = .title3,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .desktopUIFont(iconStyle, weight: .medium)
                .foregroundStyle(.primary)
                .frame(width: 36, height: 35)
                .background(highlighted ? DesktopSurface.selection : .clear, in: .rect(cornerRadius: 9))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(SidebarIconHint(title: title))
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var conversationsView: some View {
        if workspace.isConnected, let current = workspace.state.threads.first(where: { $0.id == conversationID }) {
            ChatView(
                workspace: workspace,
                conversation: current,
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
        } else {
            VStack(spacing: 0) {
                PageHeading(L10n.text("Conversations"))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                Divider()
                Spacer()
                EmptyWorkspaceComposer(draft: $unconnectedDraft)
                if workspace.isConnected && !workspace.isConnectionBusy {
                    Button(L10n.text("New conversation")) { showsNewConversation = true }
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct SidebarIconHint: ViewModifier {
    let title: String
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { isHovering = $0 }
            .overlay {
                if isEnabled && isHovering {
                    GeometryReader { button in
                        Text(title)
                            .desktopUIFont(.callout, weight: .medium)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.92), in: .capsule)
                            .fixedSize()
                            .frame(height: button.size.height)
                            .offset(x: button.size.width + 6)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .zIndex(isHovering ? 1 : 0)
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
