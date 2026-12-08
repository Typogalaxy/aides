import AidesCore
import AppKit
@preconcurrency import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

struct ComputerUseView: View {
    let workspace: Workspace

    @ViewState private var showsNewRun = false
    @ViewState private var showsDirectControls = false
    @ViewState private var review: ComputerReview?
    @ViewState private var allowRoutineActions = false
    @ViewState private var allowBackground = false
    @ViewState private var rememberPermission = false

    private var relay: ComputerUseRelay { workspace.computerRelay }

    var body: some View {
        Form {
            Section(L10n.text("Computer Use")) {
                ComputerActionRow {
                    Button(L10n.text("Start task…")) { showsNewRun = true }
                        .buttonStyle(.desktopFlatProminent)
                        .disabled(relay.isUnavailable || relay.isSending)
                    Button(L10n.text("Direct controls…")) { showsDirectControls = true }
                }
                Text(L10n.text("An Aides task can inspect and operate approved applications on a paired Mac. The target Mac must remain connected and approve access."))
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
                if relay.isUnavailable {
                    Text(L10n.text("This server build does not support Computer Use.")).foregroundStyle(.secondary)
                }
                if let error = relay.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
            Section(L10n.text("Capture the current app")) {
                Toggle(L10n.text("Enable capture shortcut"), isOn: Binding(
                    get: { workspace.appshots.isEnabled },
                    set: { workspace.appshots.changeEnabled($0) }
                ))
                if workspace.appshots.isEnabled {
                    Toggle(L10n.text("Include a window screenshot"), isOn: Binding(
                        get: { workspace.appshots.includeImages },
                        set: { workspace.appshots.includeImages = $0 }
                    ))
                    Text(L10n.text("Press \(ComputerAppshotCapture.shortcut) in the target app. Review the attached window in Aides before you send it."))
                        .desktopUIFont(.caption)
                        .foregroundStyle(.secondary)
                    ComputerActionRow {
                        Button(L10n.text("Enable Accessibility…")) { promptAccessibility() }
                        if workspace.appshots.includeImages {
                            Button(L10n.text("Enable Screen Recording…")) { _ = CGRequestScreenCaptureAccess() }
                        }
                    }
                    .desktopUIFont(.caption)
                }
                if let error = workspace.appshots.error {
                    Text(error).desktopUIFont(.caption).foregroundStyle(.orange)
                }
            }
            if !relay.rememberedApprovals.isEmpty {
                Section(L10n.text("Remembered on this Mac")) {
                    ForEach(relay.rememberedApprovals) { approval in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(workspace.toolkitDeviceName(approval.requesterID))
                            Text(approval.appIDs.joined(separator: ", "))
                                .desktopUIFont(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Text(approvalSummary(approval)).desktopUIFont(.caption).foregroundStyle(.secondary)
                            Button(L10n.text("Forget"), role: .destructive) { relay.forgetApproval(approval.id) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section(L10n.text("Tasks")) {
                if relay.runs.isEmpty {
                    Text(L10n.text("No Computer Use tasks yet.")).foregroundStyle(.secondary)
                }
                ForEach(relay.runs, id: \.id) { run in
                    taskRow(run)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsNewRun) { NewComputerUseSheet(workspace: workspace) }
        .sheet(isPresented: $showsDirectControls) {
            VStack(alignment: .trailing, spacing: 0) {
                ToolkitComputerView()
                Button(L10n.text("Done")) { showsDirectControls = false }
                    .keyboardShortcut(.cancelAction)
                    .padding()
            }
            .frame(idealWidth: 560, maxWidth: 620, idealHeight: 460, maxHeight: 660)
        }
        .sheet(item: $review) { review in reviewSheet(review) }
    }

    private func taskRow(_ run: ComputerRun) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(run.instruction).lineLimit(3).textSelection(.enabled)
            Text(run.status.displayName).desktopUIFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            Text("\(workspace.toolkitDeviceName(run.deviceID)) · \(run.appIDs.joined(separator: ", "))")
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if let message = run.message {
                Text(L10n.error(message)).desktopUIFont(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let result = run.result {
                DisclosureGroup(L10n.text("Result")) { Text(result).textSelection(.enabled) }
            }
            if !run.steps.isEmpty {
                DisclosureGroup(L10n.text("Activity (\(run.steps.count))")) {
                    ForEach(run.steps, id: \.number) { step in
                        ComputerDetailRow(step.kind.displayName, value: step.appID ?? L10n.text("Desktop"))
                            .desktopUIFont(.caption)
                    }
                }
            }
            controls(run)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func controls(_ run: ComputerRun) -> some View {
        ComputerActionRow {
            if run.deviceID == workspace.deviceID && run.status == .awaitingPermission {
                Button(L10n.text("Review app access…")) {
                    allowRoutineActions = false
                    allowBackground = false
                    rememberPermission = false
                    review = .permission(run)
                }
                .buttonStyle(.desktopFlatProminent)
                .disabled(relay.isSending)
            }
            if run.deviceID == workspace.deviceID && run.status == .awaitingApproval, let action = run.pendingAction {
                Button(L10n.text("Review action…")) { review = .action(run, action) }
                    .buttonStyle(.desktopFlatProminent)
                .disabled(relay.isSending)
            }
            if run.status == .queued || run.status == .running || run.status == .awaitingApproval {
                Button(run.deviceID == workspace.deviceID ? L10n.text("Take over") : L10n.text("Pause")) {
                    Task { await relay.control(run, .pause) }
                }
            }
            if run.status == .paused || run.status == .interrupted {
                Button(L10n.text("Request resume")) { Task { await relay.control(run, .resume) } }
            }
            if run.status.canStop {
                Button(L10n.text("Stop"), role: .destructive) { Task { await relay.control(run, .stop) } }
            }
        }
    }

    private func reviewSheet(_ review: ComputerReview) -> some View {
        ComputerReviewSheet(title: review.title) {
            ComputerDetailRow(L10n.text("Requested from"), value: workspace.toolkitDeviceName(review.run.requestedByDeviceID))
            Text(review.run.instruction).textSelection(.enabled)
            switch review {
            case .permission(let run):
                Text(run.appIDs.joined(separator: "\n")).monospaced().textSelection(.enabled)
                Text(run.includeImages
                     ? L10n.text("The selected app's window and accessible text can be sent to the Mac running your local model.")
                     : L10n.text("Accessible window information can be sent to the Mac running your local model."))
                    .foregroundStyle(.secondary)
                Toggle(L10n.text("Allow routine text entry and navigation in TextEdit for this task"), isOn: $allowRoutineActions)
                    .onChange(of: allowRoutineActions) { _, newValue in
                        if newValue { rememberPermission = false }
                    }
                let readyForBackground = Set(run.appIDs).isSubset(of: Set(ComputerExecutor.runningApps().map(\.id)))
                Toggle(L10n.text("Allow supported controls to run in the background"), isOn: $allowBackground)
                    .disabled(run.includeImages || !readyForBackground)
                if run.includeImages {
                    Text(L10n.text("Background mode is available for tasks that use accessibility information only."))
                        .desktopUIFont(.caption).foregroundStyle(.secondary)
                } else if !readyForBackground {
                    Text(L10n.text("Open the selected apps before enabling background use."))
                        .desktopUIFont(.caption).foregroundStyle(.secondary)
                }
                if allowBackground {
                    Text(L10n.text("Background mode uses accessibility controls and keeps the pointer and keyboard available."))
                        .desktopUIFont(.caption).foregroundStyle(.secondary)
                }
                Toggle(L10n.text("Remember app access for this Mac and requester"), isOn: $rememberPermission)
                    .disabled(allowRoutineActions)
                if rememberPermission {
                    Text(L10n.text("Future tasks with this same requester, app list and capture setting may start while this Mac is unlocked. Desktop actions still require review."))
                        .desktopUIFont(.caption).foregroundStyle(.secondary)
                }
                ComputerActionRow {
                    Button(L10n.text("Enable Accessibility…")) { promptAccessibility() }
                    if run.includeImages {
                        Button(L10n.text("Enable Screen Recording…")) { _ = CGRequestScreenCaptureAccess() }
                    }
                }
                .desktopUIFont(.caption)
            case .action(let run, let action):
                ComputerDetailRow(L10n.text("Action"), value: action.kind.displayName)
                if let app = action.appID { ComputerDetailRow(L10n.text("App"), value: app) }
                if let window = run.pendingReview?.windowTitle, !window.isEmpty {
                    ComputerDetailRow(L10n.text("Window"), value: window)
                }
                if let key = action.key { ComputerDetailRow(L10n.text("Key"), value: key) }
                if let button = action.button { ComputerDetailRow(L10n.text("Pointer button"), value: L10n.lookup(button.rawValue.capitalized)) }
                if let count = action.clickCount { ComputerDetailRow(L10n.text("Clicks"), value: String(count)) }
                if let label = run.pendingReview?.label, !label.isEmpty {
                    ComputerDetailRow(L10n.text("Control"), value: label)
                } else if let role = run.pendingReview?.role {
                    ComputerDetailRow(L10n.text("Control"), value: role)
                }
                if let element = action.elementID { ComputerDetailRow(L10n.text("Element reference"), value: element) }
                if let x = action.x, let y = action.y {
                    ComputerDetailRow(action.kind == .drag ? L10n.text("Start position") : L10n.text("Window position"), value: position(x, y))
                }
                if let x = action.endX, let y = action.endY {
                    ComputerDetailRow(L10n.text("End position"), value: position(x, y))
                }
                if let dx = action.deltaX, let dy = action.deltaY {
                    ComputerDetailRow(
                        L10n.text("Scroll direction and steps"), value: L10n.text("Horizontal \(dx), vertical \(dy)")
                    )
                }
                if let preview = relay.localPreview, preview.runID == run.id, preview.appID == action.appID,
                   let image = NSImage(data: preview.image) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 160, alignment: .leading)
                        .accessibilityLabel(L10n.text("Last observed window"))
                }
                if let text = action.text {
                    Text(text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        } actions: {
            ComputerActionRow(alignment: .trailing) {
                Button(L10n.text("Close")) { self.review = nil }.keyboardShortcut(.cancelAction)
                Button(L10n.text("Decline"), role: .destructive) { decide(review, approved: false) }
                Button(L10n.text("Allow")) { decide(review, approved: true) }
                    .buttonStyle(.desktopFlatProminent)
            }
            .disabled(relay.isSending)
        }
    }

    private func approvalSummary(_ approval: ComputerRememberedApproval) -> String {
        if approval.allowBackground { return L10n.text("Background accessibility access") }
        return approval.includeImages ? L10n.text("Window text and screenshots") : L10n.text("Window text")
    }

    private func position(_ x: Double, _ y: Double) -> String {
        let percent = FloatingPointFormatStyle<Double>.Percent()
            .precision(.fractionLength(0)).locale(L10n.locale)
        return "\(x.formatted(percent)) × \(y.formatted(percent))"
    }

    private func decide(_ item: ComputerReview, approved: Bool) {
        let routine = allowRoutineActions
        let background = allowBackground
        let remember = rememberPermission
        review = nil
        Task {
            switch item {
            case .permission(let run):
                await relay.decidePermission(
                    run, approved: approved, allowRoutineActions: routine, allowBackground: background, remember: remember
                )
            case .action(let run, _):
                await relay.decideAction(run, approved: approved)
            }
        }
    }

    private func promptAccessibility() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }
}

private enum ComputerReview: Identifiable {
    case permission(ComputerRun)
    case action(ComputerRun, ComputerAction)

    var id: UUID { run.id }

    var run: ComputerRun {
        switch self {
        case .permission(let run), .action(let run, _): run
        }
    }

    var title: String {
        switch self {
        case .permission: L10n.text("Allow app access for this task?")
        case .action: L10n.text("Allow this desktop action?")
        }
    }
}

struct NewComputerUseSheet: View {
    let workspace: Workspace
    let threadID: UUID?

    @Environment(\.dismiss) private var dismiss
    @ViewState private var deviceID: UUID?
    @ViewState private var modelID: UUID?
    @ViewState private var localChoices: [ComputerApp] = []
    @ViewState private var installedChoices: [ComputerApp] = []
    @ViewState private var primaryAppID: String?
    @ViewState private var includedApps: Set<String> = []
    @ViewState private var remoteApps = ""
    @ViewState private var instruction: String
    @ViewState private var includeImages = false
    @ViewState private var pendingSubmission: Submission?

    init(workspace: Workspace, instruction: String = "", threadID: UUID? = nil) {
        self.workspace = workspace
        self.threadID = threadID
        _instruction = ViewState(initialValue: instruction)
    }

    private var isLocal: Bool { deviceID != nil && deviceID == workspace.deviceID }
    private var appIDs: [String] {
        if isLocal {
            var ids = localChoices.map(\.id).filter(includedApps.contains)
            if let primaryAppID, let index = ids.firstIndex(of: primaryAppID), index > 0 {
                let first = ids.remove(at: index)
                ids.insert(first, at: 0)
            }
            return ids
        }
        return remoteApps.split { $0 == "," || $0.isWhitespace }.map(String.init)
    }

    private var localModels: [ModelProfile] { workspace.state.models.filter(\.supportsLocalReview) }
    private var selectedProfile: ModelProfile? {
        localModels.first { $0.id == (modelID ?? workspace.state.settings.defaultModelID) }
    }

    private var canStart: Bool {
        let task = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        return deviceID != nil && (1...5).contains(appIDs.count) && Set(appIDs).count == appIDs.count &&
            appIDs.allSatisfy(ComputerApp.isEligible) && (1...2_000).contains(task.count) &&
            selectedProfile != nil && (!includeImages || selectedProfile?.acceptsLocalImages == true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeading(L10n.text("Start a Computer Use task"))
            Form {
                Picker(L10n.text("Run on"), selection: $deviceID) {
                    Text(L10n.text("Choose a paired Mac")).tag(UUID?.none)
                    ForEach(workspace.state.devices) { device in
                        Text(workspace.toolkitDeviceName(device.id)).tag(Optional(device.id))
                    }
                }
                if isLocal {
                    ComputerActionRow {
                        Button(L10n.text("Refresh running apps"), action: refreshApps)
                        Button(L10n.text("Choose installed app…"), action: chooseInstalledApp)
                    }
                    if localChoices.isEmpty {
                        Text(L10n.text("Open or choose an application.")).foregroundStyle(.secondary)
                    }
                    ForEach(localChoices, id: \.id) { app in
                        Toggle(app.name, isOn: Binding(
                            get: { includedApps.contains(app.id) },
                            set: { checked in
                                if checked { includedApps.insert(app.id) } else { includedApps.remove(app.id) }
                            }
                        ))
                    }
                    if includedApps.count > 1 {
                        Picker(L10n.text("First app to inspect"), selection: $primaryAppID) {
                            Text(L10n.text("First selected app")).tag(String?.none)
                            ForEach(localChoices.filter { includedApps.contains($0.id) }) { app in
                                Text(app.name).tag(Optional(app.id))
                            }
                        }
                    }
                } else if deviceID != nil {
                    TextField(L10n.text("App bundle IDs"), text: $remoteApps, prompt: Text("com.apple.TextEdit"))
                    Text(L10n.text("Enter up to five installed app bundle IDs, separated by commas in the order you want them inspected. Review and allow them on the target Mac."))
                        .desktopUIFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker(L10n.text("Local model"), selection: $modelID) {
                    Text(L10n.text("Default")).tag(UUID?.none)
                    ForEach(localModels) { model in Text(model.name).tag(Optional(model.id)) }
                }
                TextField(L10n.text("Task"), text: $instruction, prompt: Text(L10n.text("Describe the result you want")), axis: .vertical)
                    .lineLimit(3...6)
                Toggle(L10n.text("Share window snapshots with the local model"), isOn: $includeImages)
                if includeImages && selectedProfile?.acceptsLocalImages != true {
                    Text(L10n.text("Choose a local model that accepts images."))
                        .desktopUIFont(.caption).foregroundStyle(.secondary)
                }
                if localModels.isEmpty {
                    Text(L10n.text("Download a local model in Settings to run desktop tasks."))
                        .desktopUIFont(.caption).foregroundStyle(.secondary)
                }
                if let error = workspace.computerRelay.error {
                    Text(error).foregroundStyle(.orange).textSelection(.enabled)
                }
            }
            .formStyle(.grouped)
            ComputerActionRow(alignment: .trailing) {
                Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("Request app access")) { submit() }
                    .buttonStyle(.desktopFlatProminent)
                    .disabled(!canStart || workspace.computerRelay.isSending)
            }
        }
        .padding(22)
        .frame(idealWidth: 520, maxWidth: 600, idealHeight: 490, maxHeight: 680)
        .task {
            deviceID = workspace.deviceID
            refreshApps()
        }
    }

    private func refreshApps() {
        let running = ComputerExecutor.runningApps()
        let runningIDs = Set(running.map(\.id))
        localChoices = (running + installedChoices.filter { !runningIDs.contains($0.id) })
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        includedApps.formIntersection(localChoices.map(\.id))
        if let primaryAppID, !includedApps.contains(primaryAppID) { self.primaryAppID = nil }
    }

    private func chooseInstalledApp() {
        let panel = NSOpenPanel()
        panel.title = L10n.text("Choose an installed application")
        panel.prompt = L10n.text("Choose")
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url, let bundle = Bundle(url: url),
                  let id = bundle.bundleIdentifier, ComputerExecutor.isEligible(id),
                  NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.resolvingSymlinksInPath() ==
                    url.resolvingSymlinksInPath() else { return }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            if !installedChoices.contains(where: { $0.id == id }) {
                installedChoices.append(ComputerApp(id: id, name: name))
            }
            includedApps.insert(id)
            refreshApps()
        }
    }

    private func submit() {
        guard let deviceID, canStart else { return }
        let draft = Submission(
            deviceID: deviceID, appIDs: appIDs, instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
            includeImages: includeImages, modelID: modelID
        )
        let request: Submission
        if let pendingSubmission, pendingSubmission.matches(draft) {
            request = pendingSubmission
        } else {
            pendingSubmission = draft
            request = draft
        }
        Task {
            if await workspace.computerRelay.submit(
                id: request.id, deviceID: request.deviceID, appIDs: request.appIDs,
                instruction: request.instruction, includeImages: request.includeImages, threadID: threadID, modelID: request.modelID
            ) { dismiss() }
        }
    }
}

struct ComputerActionRow<Content: View>: View {
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: alignment, spacing: 8) { content }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}

struct ComputerDetailRow: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label)
                valueText
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                valueText
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var valueText: some View {
        Text(value)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ComputerReviewSheet<Content: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageHeading(title)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            actions.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(idealWidth: 510, maxWidth: 620, idealHeight: 470, maxHeight: 660)
    }
}

private struct Submission {
    let id = UUID()
    let deviceID: UUID
    let appIDs: [String]
    let instruction: String
    let includeImages: Bool
    let modelID: UUID?

    func matches(_ other: Submission) -> Bool {
        deviceID == other.deviceID && appIDs == other.appIDs && instruction == other.instruction &&
            includeImages == other.includeImages && modelID == other.modelID
    }
}

extension ComputerRunStatus {
    var displayName: String {
        switch self {
        case .awaitingPermission: L10n.text("Awaiting app access")
        case .queued: L10n.text("Queued")
        case .running: L10n.text("Running")
        case .awaitingApproval: L10n.text("Awaiting action approval")
        case .paused: L10n.text("Paused")
        case .completed: L10n.text("Completed")
        case .stopped: L10n.text("Stopped")
        case .interrupted: L10n.text("Interrupted")
        case .failed: L10n.text("Failed")
        }
    }

    var canStop: Bool {
        switch self {
        case .awaitingPermission, .queued, .running, .awaitingApproval, .paused, .interrupted: true
        case .completed, .stopped, .failed: false
        }
    }
}

private extension ComputerActionKind {
    var displayName: String {
        switch self {
        case .observe: L10n.text("Inspect window")
        case .activate: L10n.text("Activate app")
        case .click: L10n.text("Click")
        case .typeText: L10n.text("Enter text")
        case .key: L10n.text("Press key")
        case .scroll: L10n.text("Scroll")
        case .drag: L10n.text("Drag")
        case .movePointer: L10n.text("Move pointer")
        case .finish: L10n.text("Finish")
        case .handoff: L10n.text("Hand over control")
        }
    }
}
