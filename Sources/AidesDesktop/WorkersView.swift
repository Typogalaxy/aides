import AidesCore
import SwiftUI

struct WorkersView: View {
    let workspace: Workspace
    let inspect: (UUID) -> Void

    @ViewState private var showsTask = false
    @ViewState private var showsReview = false
    @ViewState private var showsSchedule = false
    @ViewState private var filter = WorkerFilter.active

    private var shownTasks: [WorkItem] {
        switch filter {
        case .active: workspace.state.workerRuns.reversed().filter { !$0.isFinished }
        case .history: workspace.state.workerRuns.reversed().filter(\.isFinished)
        case .reviews: workspace.state.tasks.reversed().filter { $0.kind == .review }
        case .schedules: []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkRow {
                PageHeading(L10n.text("Workers"), description: L10n.text("Track delegated background work."))
            } actions: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        scheduleButton
                        reviewButton
                        taskButton
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    HStack(spacing: 8) {
                        Menu(L10n.text("More actions")) {
                            scheduleButton
                            reviewButton
                        }
                        taskButton
                    }
                }
            }
            .padding(DesktopSurface.pageInset)
            Divider()
            Picker(L10n.text("Worker filter"), selection: $filter) {
                ForEach(WorkerFilter.allCases, id: \.self) { filter in
                    Text(L10n.lookup(filter.rawValue)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 380)
            .padding(.horizontal, DesktopSurface.pageInset)
            .padding(.vertical, 14)
            if filter == .schedules {
                schedules
            } else if shownTasks.isEmpty {
                ContentUnavailableView(filter.emptyTitle, systemImage: "gearshape.2")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shownTasks) { task in
                    Button {
                        inspect(task.id)
                    } label: {
                        WorkRow {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(workerTitle(task))
                                    .desktopUIFont(.body, weight: .medium)
                                    .lineLimit(3)
                                    .help(workerTitle(task))
                                Text(task.updatedAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(L10n.locale)))
                                    .desktopUIFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } actions: {
                            HStack(spacing: 8) {
                                TaskStatusView(task: task)
                                Image(systemName: "chevron.right")
                                    .desktopUIFont(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sheet(isPresented: $showsTask) {
            NewTaskSheet(workspace: workspace) { id in
                filter = .active
                inspect(id)
            }
        }
        .sheet(isPresented: $showsReview) {
            NewReviewSheet(workspace: workspace) { id in
                filter = .reviews
                inspect(id)
            }
        }
        .sheet(isPresented: $showsSchedule) {
            NewScheduleSheet(workspace: workspace) { filter = .schedules }
        }
    }

    private var scheduleButton: some View {
        Button(L10n.text("New schedule")) { showsSchedule = true }
    }

    private var reviewButton: some View {
        Button(L10n.text("Review task…")) { showsReview = true }
            .disabled(workspace.state.workerModels.count < 2)
    }

    private var taskButton: some View {
        Button {
            showsTask = true
        } label: {
            Label(L10n.text("Assign task"), systemImage: "plus")
        }
        .buttonStyle(.desktopFlatProminent)
    }

    @ViewBuilder
    private var schedules: some View {
        if workspace.state.schedules.isEmpty {
            ContentUnavailableView(L10n.text("No schedules"), systemImage: "calendar")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(workspace.state.schedules) { schedule in
                WorkRow {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(schedule.title)
                            .desktopUIFont(.body, weight: .medium)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(scheduleDetail(schedule))
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } actions: {
                    if schedule.paused || schedule.nextRun != nil {
                        if workspace.state.models.contains(where: { $0.id == schedule.modelID && $0.needsMLXReplacement }) {
                            MLXReplacementMenu(workspace: workspace, section: "schedules", id: schedule.id)
                        } else {
                            Button(schedule.paused ? L10n.text("Resume") : L10n.text("Pause")) {
                                Task { await workspace.setSchedulePaused(schedule.id, paused: !schedule.paused) }
                            }
                            .disabled(workspace.isWorking)
                        }
                    }
                }
                .padding(.vertical, 5)
            }
        }
    }

    private func scheduleDetail(_ schedule: AidesCore.WorkSchedule) -> String {
        let action = schedule.kind == .reminder ? L10n.text("Reminder") : L10n.text("Analysis")
        if schedule.paused { return L10n.text("\(action) · \(L10n.lookup(schedule.repeatRule.rawValue.capitalized)) · Paused") }
        if let date = schedule.nextRun {
            return "\(action) · \(L10n.lookup(schedule.repeatRule.rawValue.capitalized)) · \(date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(L10n.locale)))"
        }
        return L10n.text("\(action) · Complete")
    }
}

private enum WorkerFilter: String, CaseIterable {
    case active = "Active"
    case history = "History"
    case reviews = "Reviews"
    case schedules = "Schedules"

    var emptyTitle: String {
        switch self {
        case .active: L10n.text("No active worker runs")
        case .history: L10n.text("No finished worker runs")
        case .reviews: L10n.text("No reviews")
        case .schedules: L10n.text("No schedules")
        }
    }
}

struct TaskStatusView: View {
    let task: WorkItem
    var showsLabel = true

    private var statusColor: Color {
        switch task.status {
        case .completed: .green
        case .failed: .red
        case .waitingApproval, .waiting: .orange
        case .running: .accentColor
        default: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(statusColor).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            if showsLabel {
                Text(task.statusLabel)
            }
        }
        .desktopUIFont(.caption, weight: .medium)
        .foregroundStyle(statusColor)
        .accessibilityLabel(task.statusLabel)
    }
}

struct WorkerInspector: View {
    let workspace: Workspace
    let task: WorkItem
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(task.kind == .review ? L10n.text("Review") : L10n.text("Worker")).desktopUIFont(.headline)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help(L10n.text("Close inspector"))
                .accessibilityLabel(L10n.text("Close inspector"))
            }
            .padding(DesktopSurface.pageInset)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHeading(workerTitle(task))
                        .fixedSize(horizontal: false, vertical: true)
                    TaskStatusView(task: task)
                    if let model = workspace.state.models.first(where: { $0.id == task.modelID }) {
                        WorkField(label: L10n.text("Model"), value: model.name)
                    }
                    if let scheduledAt = task.scheduledAt {
                        WorkField(label: L10n.text("Scheduled"), value: scheduledAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(L10n.locale)))
                    }
                    WorkField(label: L10n.text("Updated"), value: task.updatedAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(L10n.locale)))
                    if task.kind == .codeProposal {
                        CodeProposalDetails(workspace: workspace, task: task)
                            .id(task.id)
                    } else if task.kind == .review {
                        ReviewDetails(workspace: workspace, review: task)
                    } else if task.status == .waitingApproval {
                        ApprovalDetails(workspace: workspace, task: task)
                    }
                    if let message = task.error {
                        Label(L10n.text("Run details"), systemImage: "exclamationmark.triangle").desktopUIFont(.headline)
                        Text(L10n.error(message))
                            .desktopUIFont(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let result = task.result, !result.isEmpty {
                        Text(L10n.text("Result")).desktopUIFont(.headline)
                        Text(result)
                            .desktopUIFont(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let suggestion = task.toolkitSuggestion {
                        ToolkitSuggestionView(
                            workspace: workspace, requestID: task.id, suggestion: suggestion,
                            unavailable: task.status != .completed
                        )
                        .id(task.id)
                    }
                    if let suggestion = task.toolkitMailSuggestion {
                        ToolkitMailSuggestionView(
                            workspace: workspace, requestID: task.id, suggestion: suggestion,
                            unavailable: task.status != .completed
                        )
                        .id(task.id)
                    }
                    if task.status == .waiting && task.kind != .review && task.kind != .retiredMail {
                        if workspace.state.models.contains(where: { $0.id == task.modelID && $0.needsMLXReplacement }) {
                            MLXReplacementMenu(workspace: workspace, section: "tasks", id: task.id)
                        } else {
                            Button(L10n.text("Resume run")) { Task { await workspace.resume(task.id) } }
                                .disabled(workspace.isWorking)
                        }
                    }
                    if !task.isFinished {
                        Button(L10n.text("Cancel run"), role: .destructive) { Task { await workspace.cancel(task.id) } }
                            .disabled(workspace.isWorking)
                    }
                }
                .padding(DesktopSurface.pageInset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(DesktopSurface.content(in: colorScheme))
    }
}

struct MLXReplacementMenu: View {
    let workspace: Workspace
    let section: String
    let id: UUID

    var body: some View {
        let models = workspace.state.models.filter(\.supportsLocalFiles)
        Menu(L10n.text("Choose MLX model")) {
            if models.isEmpty { Text(L10n.text("Download a local model in Settings first.")) }
            ForEach(models) { model in
                Button(model.name) {
                    Task { await workspace.rebindLegacyModel(section: section, id: id, modelID: model.id) }
                }
            }
        }
        .disabled(workspace.isWorking)
    }
}

func workerTitle(_ task: WorkItem) -> String {
    guard task.parentID != nil, task.kind == .analysis,
          let separator = task.title.range(of: " · ") else { return task.title }
    let stage = task.title[..<separator.lowerBound]
    let model = task.title[separator.upperBound...]
    if stage.hasPrefix("Interpretation "), let index = Int(stage.dropFirst("Interpretation ".count)) {
        return L10n.text("Interpretation \(index) · \(model)")
    }
    if stage.hasPrefix("Follow-up "), let index = Int(stage.dropFirst("Follow-up ".count)) {
        return L10n.text("Follow-up \(index) · \(model)")
    }
    return task.title
}

struct NewTaskSheet: View {
    let workspace: Workspace
    var threadID: UUID? = nil
    var projectID: UUID? = nil
    var inheritedModelID: UUID? = nil
    let onCreated: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var title = ""
    @ViewState private var instruction = ""
    @ViewState private var modelID: UUID?
    @ViewState private var delayed = false
    @ViewState private var scheduledAt = Date.now.addingTimeInterval(3600)
    @ViewState private var sharedMemoryIDs: Set<UUID> = []
    @ViewState private var toolkitResourceID: UUID?
    @ViewState private var toolkitMailAccountID: String?
    @ViewState private var toolkitInvocationID: UUID?
    @ViewState private var localActions: [ToolkitLocalAction] = []
    @ViewState private var localActionID: String?
    @ViewState private var localProjectID: UUID?
    @ViewState private var localQuery = ""
    @ViewState private var localPath = ""

    private var model: ModelProfile? {
        workspace.state.workerModels.first { $0.id == (modelID ?? inheritedModelID ?? workspace.state.settings.defaultModelID) }
    }

    private var usesCloud: Bool { model?.kind.isLocal == false }

    private var localReceipts: [DeviceFileJob] {
        let grants = Set(workspace.fileRelay.manifest.grants.map(\.id))
        return workspace.fileRelay.manifest.jobs.reversed().filter {
            $0.status == "completed" && ($0.operation == .read || $0.operation == .list) && $0.result != nil &&
                grants.contains($0.grantID) && (toolkitResourceID == nil || $0.grantID == toolkitResourceID)
        }
    }

    private var localAction: ToolkitLocalAction? { localActions.first { $0.id == localActionID } }

    private var taskProjectID: UUID? {
        projectID ?? workspace.state.threads.first(where: { $0.id == threadID })?.projectID ??
            (localAction == nil ? nil : localProjectID)
    }

    private var localInputIsValid: Bool {
        guard model?.kind.isLocal == true, let localAction else { return true }
        if localAction.requiresProject || localAction.id == "projects.list" {
            guard let taskProjectID, let project = workspace.state.projects.first(where: { $0.id == taskProjectID }),
                  !localAction.requiresProject || project.directory != nil else { return false }
        }
        return localAction.id != "projects.files.read" || !localPath.trimmed.isEmpty
    }

    private var localInputPicker: some View {
        Group {
            Picker(L10n.text("Aides data for local model"), selection: $localActionID) {
                Text(L10n.text("No Aides data lookup")).tag(String?.none)
                ForEach(localActions) { action in Text(L10n.lookup(action.title)).tag(Optional(action.id)) }
            }
            .help(L10n.text("Run a scoped lookup when the local Worker starts and include the result in its input."))
            if let localAction {
                if projectID == nil && workspace.state.threads.first(where: { $0.id == threadID })?.projectID == nil {
                    Picker(L10n.text("Project scope"), selection: $localProjectID) {
                        Text(L10n.text("Choose a project")).tag(UUID?.none)
                        ForEach(workspace.state.projects) { project in
                            Text(project.name).tag(Optional(project.id))
                        }
                    }
                }
                if localAction.acceptsQuery {
                    TextField(L10n.text("Search terms (optional)"), text: $localQuery)
                }
                if localAction.acceptsPath {
                    TextField(L10n.text("Relative path"), text: $localPath)
                }
            }
        }
        .onChange(of: localActionID) { _, value in
            localPath = ""
            localQuery = ""
            if value != nil { toolkitInvocationID = nil }
        }
    }

    private var shareableMemories: [MemoryRecord] {
        let projectScope = projectID.map { "project:\($0.uuidString.lowercased())" }
        let areaScope = workspace.state.threads.first { $0.id == threadID && $0.role == .area }
            .map { "area:\($0.id.uuidString.lowercased())" }
        return workspace.memories.filter {
            $0.sensitivity == .cloudAllowed &&
                ($0.scope == "global" || $0.scope == projectScope || $0.scope == areaScope)
        }
    }

    var body: some View {
        WorkFormSheet(L10n.text("Assign task")) {
            TextField(L10n.text("Title"), text: $title)
            TextField(L10n.text("Instructions"), text: $instruction, axis: .vertical)
                .lineLimit(3...6)
            ModelPicker(models: workspace.state.workerModels, selection: $modelID,
                        fallbackLabel: inheritedModelID == nil ? L10n.text("Server default") : L10n.text("Use conversation model"))
            if inheritedModelID != nil && model == nil {
                Text(L10n.text("Choose a different model for this Worker. The conversation model cannot run background tasks."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model?.kind.isLocal == true {
                if !workspace.fileRelay.manifest.grants.isEmpty {
                    ToolkitFolderPicker(
                        workspace: workspace, selection: $toolkitResourceID, label: L10n.text("Toolkit folder for this run")
                    )
                    .onChange(of: toolkitResourceID) { _, folder in
                        if folder != nil { toolkitMailAccountID = nil }
                    }
                }
                ToolkitMailAccountPicker(
                    workspace: workspace, selection: $toolkitMailAccountID, label: L10n.text("Mail draft account…")
                )
                .onChange(of: toolkitMailAccountID) { _, account in
                    if account != nil { toolkitResourceID = nil }
                }
                if !localReceipts.isEmpty {
                    Picker(L10n.text("File result for local model"), selection: $toolkitInvocationID) {
                        Text(L10n.text("No file result")).tag(UUID?.none)
                        ForEach(localReceipts) { receipt in
                            let path = receipt.path.isEmpty ? "." : receipt.path
                            Text("\(receipt.grantName) / \(path) · \(receipt.updatedAt.formatted(.dateTime.hour().minute().locale(L10n.locale)))")
                                .tag(Optional(receipt.id))
                        }
                    }
                    .disabled(localAction != nil)
                    .help(L10n.text("Include the selected completed file result in the local model's input for this run."))
                }
                if !localActions.isEmpty { localInputPicker }
            }
            if usesCloud && !shareableMemories.isEmpty {
                Section(L10n.text("Memory to share (up to four)")) {
                    ForEach(shareableMemories) { memory in
                        Toggle(memory.key, isOn: Binding(
                            get: { sharedMemoryIDs.contains(memory.id) },
                            set: { selected in
                                if selected {
                                    sharedMemoryIDs.insert(memory.id)
                                } else {
                                    sharedMemoryIDs.remove(memory.id)
                                }
                            }
                        ))
                        .disabled(sharedMemoryIDs.count >= 4 && !sharedMemoryIDs.contains(memory.id))
                    }
                }
            }
            Toggle(L10n.text("Start later"), isOn: $delayed)
            if delayed { DatePicker(L10n.text("Start"), selection: $scheduledAt, in: Date.now...) }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(delayed ? L10n.text("Schedule run") : L10n.text("Assign")) {
                Task {
                    let request = TaskRequest(
                        title: title.trimmed, instruction: instruction.trimmed.isEmpty ? nil : instruction.trimmed,
                        threadID: threadID, projectID: model?.kind.isLocal == true ? taskProjectID : projectID,
                        modelID: modelID ?? inheritedModelID,
                        scheduledAt: delayed ? scheduledAt : nil,
                        sharedMemoryIDs: usesCloud ? shareableMemories.filter { sharedMemoryIDs.contains($0.id) }.map(\.id) : nil,
                        toolkitResourceID: model?.kind.isLocal == true && toolkitMailAccountID == nil ? toolkitResourceID : nil,
                        toolkitInvocationID: model?.kind.isLocal == true && localAction == nil
                            ? localReceipts.first { $0.id == toolkitInvocationID }?.id : nil,
                        toolkitLocalSelection: model?.kind.isLocal == true ? localAction.map { action in
                            ToolkitWorkerSelection(
                                action: action.id,
                                query: action.acceptsQuery && !localQuery.trimmed.isEmpty ? localQuery.trimmed : nil,
                                path: action.acceptsPath && !localPath.trimmed.isEmpty ? localPath.trimmed : nil
                            )
                        } : nil,
                        toolkitMailAccountID: model?.kind.isLocal == true ? toolkitMailAccountID : nil
                    )
                    if let id = await workspace.createTask(request) {
                        dismiss()
                        onCreated(id)
                    }
                }
            }
            .buttonStyle(.desktopFlatProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(title.trimmed.isEmpty || workspace.isWorking || !localInputIsValid || model == nil)
        }
        .task {
            if let catalog: ToolkitLocalCatalog = try? await workspace.toolkitGet(["local", "actions"]) {
                localActions = catalog.actions
            }
        }
        .task(id: modelID) {
            sharedMemoryIDs = []
            if model?.kind.isLocal != true {
                toolkitResourceID = nil
                toolkitMailAccountID = nil
                toolkitInvocationID = nil
                localActionID = nil
                localProjectID = nil
            }
            if usesCloud { await workspace.refreshMemories() }
        }
        .onChange(of: localReceipts.map(\.id)) { _, ids in
            if let toolkitInvocationID, !ids.contains(toolkitInvocationID) {
                self.toolkitInvocationID = nil
            }
        }
    }
}

struct NewScheduleSheet: View {
    let workspace: Workspace
    let onCreated: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var title = ""
    @ViewState private var kind = "reminder"
    @ViewState private var repeatRule = "once"
    @ViewState private var timeZone = TimeZone.current.identifier
    @ViewState private var firstRun = Date.now.addingTimeInterval(3600)
    @ViewState private var threadID: UUID?
    @ViewState private var modelID: UUID?

    var body: some View {
        WorkFormSheet(L10n.text("New schedule")) {
            TextField(L10n.text("Description"), text: $title)
            Picker(L10n.text("Action"), selection: $kind) {
                Text(L10n.text("Reminder")).tag("reminder")
                Text(L10n.text("Analysis")).tag("analysis")
            }
            Picker(L10n.text("Repeat"), selection: $repeatRule) {
                Text(L10n.text("Once")).tag("once")
                Text(L10n.text("Daily")).tag("daily")
                Text(L10n.text("Weekly")).tag("weekly")
            }
            DatePicker(L10n.text("First run"), selection: $firstRun, in: Date.now...)
            TextField(L10n.text("Repeat time zone"), text: $timeZone, prompt: Text(TimeZone.current.identifier))
            Picker(L10n.text("Conversation"), selection: $threadID) {
                Text(L10n.text(kind == "reminder" ? "Choose a conversation" : "None")).tag(UUID?.none)
                ForEach(workspace.state.threads.filter { $0.archivedAt == nil }) { thread in
                    Text(chatTitle(thread)).tag(Optional(thread.id))
                }
            }
            if kind == "analysis" {
                ModelPicker(models: workspace.state.workerModels, selection: $modelID)
            }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Create schedule")) {
                Task {
                    let thread = workspace.state.threads.first { $0.id == threadID }
                    if await workspace.createSchedule(ScheduleRequest(
                        title: title.trimmed, threadID: threadID, projectID: thread?.projectID,
                        modelID: kind == "analysis" ? modelID : nil, kind: kind,
                        repeatRule: repeatRule, timeZone: timeZone.trimmed, firstRun: firstRun
                    )) {
                        dismiss()
                        onCreated()
                    }
                }
            }
            .buttonStyle(.desktopFlatProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(title.trimmed.isEmpty || TimeZone(identifier: timeZone.trimmed) == nil || workspace.isWorking ||
                      (kind == "reminder" && threadID == nil))
        }
    }
}

struct ModelPicker: View {
    let models: [ModelProfile]
    @Binding var selection: UUID?
    var fallbackLabel: String? = nil

    var body: some View {
        Picker(L10n.text("Model"), selection: $selection) {
            Text(fallbackLabel ?? L10n.text("Server default")).tag(UUID?.none)
            ForEach(models) { model in
                Text(model.name).tag(Optional(model.id))
            }
        }
    }
}

struct WorkRow<Summary: View, Actions: View>: View {
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                summary()
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                actions()
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                summary()
                actions()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkField: View {
    let label: String
    let value: String
    var monospaced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .desktopUIFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
            Text(value)
                .desktopUIFont(.callout, design: monospaced ? .monospaced : .default)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WorkFormSheet<Fields: View, Actions: View>: View {
    let title: String
    var description: String? = nil
    @ViewBuilder let fields: () -> Fields
    @ViewBuilder let actions: () -> Actions

    init(
        _ title: String, description: String? = nil,
        @ViewBuilder fields: @escaping () -> Fields,
        @ViewBuilder actions: @escaping () -> Actions
    ) {
        self.title = title
        self.description = description
        self.fields = fields
        self.actions = actions
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeading(title, description: description)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            Divider()
            Form(content: fields)
                .formStyle(.grouped)
                .frame(minHeight: 125)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    actions()
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .trailing, spacing: 8) {
                    actions()
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 340, idealWidth: 500, maxWidth: 540,
               minHeight: 255, idealHeight: 400, maxHeight: 440)
    }
}
