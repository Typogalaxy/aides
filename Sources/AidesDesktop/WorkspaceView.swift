import AidesCore
import SwiftUI

enum WorkspacePage: String, CaseIterable, Identifiable {
    case conversations, projects, workers, activity

    var id: Self { self }
    var title: String { L10n.lookup(rawValue.capitalized) }
    var icon: String {
        switch self {
        case .conversations: "bubble.left.and.bubble.right"
        case .projects: "folder"
        case .workers: "gearshape.2"
        case .activity: "chart.bar.xaxis"
        }
    }
}

struct WorkspaceView: View {
    private let windowControlsInset: CGFloat = 39
    @Bindable var workspace: Workspace
    let updates: DesktopUpdates
    @Environment(\.colorScheme) private var colorScheme

    @ViewState private var page = WorkspacePage.conversations
    @ViewState private var showsSettings: Bool
    @ViewState private var settingsPane = SettingsPane.models
    @ViewState private var toolkitPane = ToolkitPane.files
    @ViewState private var conversationID: UUID?
    @ViewState private var projectID: UUID?
    @ViewState private var inspectorTaskID: UUID?
    @ViewState private var drafts: [UUID: String] = [:]
    @ViewState private var draftAttachments: [UUID: [ChatFileAttachment]] = [:]
    @ViewState private var showsNewConversation = false
    @ViewState private var showsConversationSidebar = true
    @ViewState private var cloudDialog: CloudProviderDialog?

    init(workspace: Workspace, updates: DesktopUpdates) {
        self.workspace = workspace
        self.updates = updates
        _showsSettings = ViewState(initialValue: workspace.isPreview)
    }

    var body: some View {
        Group {
            if workspace.isConnected {
                connectedView
            } else {
                ConnectionView(workspace: workspace)
                    .overlay(alignment: .bottomTrailing) {
                        if updates.hasUpdate {
                            Button(L10n.text("Update available"), action: updates.openUpdate)
                                .buttonStyle(.borderedProminent)
                                .padding()
                        }
                    }
            }
        }
        .disabled(showsSettings)
        .allowsHitTesting(!showsSettings)
        .accessibilityHidden(showsSettings)
        .overlay {
            if showsSettings {
                SettingsOverlay(workspace: workspace, updates: updates, pane: $settingsPane,
                                toolkitPane: $toolkitPane, cloudDialog: $cloudDialog) {
                    showsSettings = false
                }
                .disabled(cloudDialog != nil)
                .allowsHitTesting(cloudDialog == nil)
                .accessibilityHidden(cloudDialog != nil)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .overlay {
            if let cloudDialog {
                CloudProviderModal(workspace: workspace, dialog: cloudDialog) {
                    self.cloudDialog = nil
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .alert("Aides", isPresented: Binding(
            get: { cloudDialog == nil && workspace.error != nil },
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
                page = .conversations
                conversationID = id
            }
        }
    }

    private var connectedView: some View {
        GeometryReader { geometry in
            let hasSidebar = page == .conversations && showsConversationSidebar
            let sidebarWidth = hasSidebar ? min(244, max(188, geometry.size.width * 0.24)) : 0
            let detailWidth = geometry.size.width - 53 - sidebarWidth
            let usesInlineInspector = detailWidth >= 880
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: windowControlsInset)
                    HStack(spacing: 0) {
                        navigationRail.zIndex(1)
                        if hasSidebar {
                            Divider()
                            ConversationSidebar(
                                conversations: workspace.state.threads,
                                projects: workspace.state.projects,
                                selection: $conversationID,
                                newConversation: { showsNewConversation = true }
                            )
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
                    if let message = workspace.connectionError {
                        HStack(spacing: 8) {
                            Image(systemName: "wifi.slash")
                            Text(L10n.error(message)).fixedSize(horizontal: false, vertical: true)
                        }
                        .desktopUIFont(.callout)
                        .frame(maxWidth: .infinity)
                        .padding(9)
                        .background(.orange.opacity(0.13))
                        Divider()
                    }
                    HStack(spacing: 0) {
                        mainContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityHidden(!usesInlineInspector && inspectorTask != nil)
                        if usesInlineInspector, let inspectorTask {
                            Divider()
                            workerInspector(inspectorTask)
                                .frame(width: 326)
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !usesInlineInspector, let inspectorTask {
                            ZStack(alignment: .trailing) {
                                Rectangle()
                                    .fill(.black.opacity(0.18))
                                    .onTapGesture { inspectorTaskID = nil }
                                    .accessibilityHidden(true)
                                workerInspector(inspectorTask)
                                    .frame(width: min(390, max(0, detailWidth - 24)))
                                    .frame(maxHeight: .infinity)
                                    .background(DesktopSurface.content(in: colorScheme))
                                    .shadow(radius: 10)
                            }
                        }
                    }
                }
                .padding(.top, hasSidebar ? 0 : windowControlsInset)
                .scrollContentBackground(.hidden)
                .background(DesktopSurface.content(in: colorScheme))
            }
            .overlay(alignment: .topLeading) {
                if page == .conversations {
                    sidebarToggle
                        .padding(.leading, 80)
                        .padding(.top, 3)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: workspace.state.threads.map(\.id), initial: true) { _, ids in
            if let conversationID, ids.contains(conversationID) { return }
            conversationID = workspace.state.threads.first { $0.role == .secretary }?.id ?? ids.first
        }
        .onChange(of: page) { _, _ in inspectorTaskID = nil }
        .onChange(of: workspace.appshots.draft?.id) { _, id in
            guard id != nil else { return }
            page = .conversations
            if workspace.state.threads.first(where: { $0.id == conversationID })?.archivedAt != nil {
                conversationID = workspace.state.threads.first { $0.role == .secretary }?.id
            }
        }
    }

    private func workerInspector(_ task: WorkItem) -> some View {
        WorkerInspector(workspace: workspace, task: task) { inspectorTaskID = nil }
            .onExitCommand { inspectorTaskID = nil }
    }

    private var inspectorTask: WorkItem? {
        workspace.state.tasks.first { $0.id == inspectorTaskID }
    }

    private var navigationRail: some View {
        VStack(spacing: 8) {
            ForEach(WorkspacePage.allCases) { destination in
                destinationButton(destination)
                    .disabled(workspace.isPreview && destination != .conversations)
            }
            Spacer(minLength: 8)

            if workspace.fileRelay.pendingMove != nil {
                railButton(L10n.text("Review file change"), icon: "doc.badge.ellipsis") {
                    toolkitPane = .files
                    settingsPane = .toolkit
                    showsSettings = true
                }
            }
            if workspace.computerRelay.hasLocalReview {
                railButton(L10n.text("Review desktop task"), icon: "exclamationmark.triangle", highlighted: true,
                           action: showComputerUse)
            }
            if let run = workspace.computerRelay.activeLocalRun {
                railButton(L10n.text("Pause desktop task"), icon: "pause.circle") {
                    Task { await workspace.computerRelay.control(run, .pause) }
                }
            }
            if updates.hasUpdate {
                railButton(L10n.text("Update available"), icon: "arrow.down.circle", highlighted: true, action: updates.openUpdate)
            }

            railButton(L10n.text("Settings"), icon: "gearshape", highlighted: showsSettings) {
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
            showsConversationSidebar ? L10n.text("Hide conversation sidebar") : L10n.text("Show conversation sidebar"),
            icon: "sidebar.left"
        ) {
            showsConversationSidebar.toggle()
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
        .accessibilityIdentifier("conversation-sidebar-toggle")
    }

    private func destinationButton(_ destination: WorkspacePage) -> some View {
        let approvalCount = destination == .workers
            ? workspace.state.workerRuns.count { $0.status == .waitingApproval }
            : 0
        let title = approvalCount > 0 ? L10n.text("\(destination.title), \(approvalCount) awaiting approval") : destination.title
        return railButton(title, icon: destination.icon, highlighted: page == destination) {
            page = destination
        }
        .overlay(alignment: .topTrailing) {
            if approvalCount > 0 {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
                    .padding(4)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(page == destination ? .isSelected : [])
    }

    private func railButton(
        _ title: String,
        icon: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .desktopUIFont(.title3, weight: .medium)
                .foregroundStyle(highlighted ? DesktopSurface.accentLabel(in: colorScheme) : Color.primary)
                .frame(width: 36, height: 35)
                .background(highlighted ? Color.accentColor : .clear, in: .rect(cornerRadius: 9))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(SidebarIconHint(title: title))
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var mainContent: some View {
        switch page {
        case .conversations:
            conversationsView
        case .projects:
            ProjectsView(workspace: workspace, selection: $projectID) { id in
                page = .conversations
                conversationID = id
            } showWorker: { id in
                inspectorTaskID = id
            }
        case .workers:
            WorkersView(workspace: workspace) { inspectorTaskID = $0 }
        case .activity:
            ActivityView(state: workspace.state)
        }
    }

    @ViewBuilder
    private var conversationsView: some View {
        if let current = workspace.state.threads.first(where: { $0.id == conversationID }) {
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
                ),
                showWorker: { inspectorTaskID = $0 },
                showComputerUse: showComputerUse
            )
            .id(current.id)
        } else {
            ContentUnavailableView {
                Label(L10n.text("No conversation selected"), systemImage: "bubble.left")
            } actions: {
                Button(L10n.text("New conversation")) { showsNewConversation = true }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func showComputerUse() {
        toolkitPane = .computer
        settingsPane = .toolkit
        showsSettings = true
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

struct ConnectionView: View {
    @Bindable var workspace: Workspace

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 36, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.text("Connect to Aides")).desktopUIFont(.largeTitle, weight: .semibold)
                        Text(L10n.text("Pair this Mac with the server that holds your conversations and projects."))
                            .foregroundStyle(.secondary)
                        LanguagePicker().fixedSize()
                    }
                    if LocalService.isBundled {
                        Button {
                            Task { await workspace.startLocalService() }
                        } label: {
                            Label(L10n.text("Start local server and pair"), systemImage: "desktopcomputer")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            Text(L10n.text("Server address"))
                            TextField("https://server.example.net", text: $workspace.address)
                                .accessibilityLabel(L10n.text("Server address"))
                        }
                        GridRow {
                            Text(L10n.text("Device name"))
                            TextField("MacBook", text: $workspace.deviceName)
                                .accessibilityLabel(L10n.text("Device name"))
                        }
                        GridRow {
                            Text(L10n.text("Pairing code"))
                            SecureField(L10n.text("Pairing code"), text: $workspace.inviteCode)
                                .accessibilityLabel(L10n.text("Pairing code"))
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    HStack(spacing: 12) {
                        Button(L10n.text("Pair device")) { Task { await workspace.pair() } }
                            .keyboardShortcut(.defaultAction)
                            .disabled(workspace.inviteCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button(L10n.text("Reconnect")) { Task { await workspace.reconnect() } }
                        if workspace.isWorking { ProgressView().controlSize(.small) }
                    }
                    Text(L10n.text("Create a code in Settings on an already paired Mac, or run AidesServer invite on your server."))
                        .desktopUIFont(.callout)
                        .foregroundStyle(.secondary)
                }
                .disabled(workspace.isWorking)
                .frame(maxWidth: 455)
                .padding(36)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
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
