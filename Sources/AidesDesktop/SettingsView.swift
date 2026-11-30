import AidesCore
import SwiftUI

struct SettingsView: View {
    let workspace: Workspace
    let updates: DesktopUpdates

    @Binding var pane: SettingsPane
    @Binding var toolkitPane: ToolkitPane

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeading("Settings")
                .padding(20)
            Divider()
            ViewThatFits(in: .horizontal) {
                sectionPicker
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize(horizontal: true, vertical: false)
                sectionPicker.pickerStyle(.menu)
            }
            .padding(16)

            switch pane {
            case .models: ModelSettingsView(workspace: workspace)
            case .memory: MemorySettingsView(workspace: workspace)
            case .devices: DeviceSettingsView(workspace: workspace)
            case .toolkit: ToolkitSettingsView(workspace: workspace, pane: $toolkitPane)
            case .appearance: AppearanceSettingsView()
            case .application: ApplicationSettingsView(updates: updates)
            }
        }
    }
    private var sectionPicker: some View {
        Picker("Settings section", selection: $pane) {
            ForEach(SettingsPane.allCases, id: \.self) { pane in
                Text(pane.rawValue).tag(pane)
            }
        }
    }
}

enum SettingsPane: String, CaseIterable {
    case models = "Models"
    case memory = "Memory"
    case devices = "Devices"
    case toolkit = "Toolkit"
    case appearance = "Appearance"
    case application = "Application"
}

private struct ModelSettingsView: View {
    let workspace: Workspace

    @ViewState private var selection: UUID?
    @ViewState private var preference = ""
    @ViewState private var loadedPreference = ""
    @ViewState private var loadedModelID: UUID?
    @ViewState private var reviewModelID: UUID?
    @ViewState private var loadedReviewModelID: UUID?
    @ViewState private var showsModel = false

    var body: some View {
        Form {
            Section("Local models") {
                ForEach(workspace.state.models.filter { $0.kind.isLocal }) { model in
                    modelRow(model)
                }
                Button("Add local model…") { showsModel = true }
            }
            Section("Cloud providers") {
                ChatGPTConnectionSettings(workspace: workspace)
                ForEach(workspace.state.models.filter { !$0.kind.isLocal && $0.kind != .chatGPT }) { model in
                    modelRow(model)
                }
            }
            Section("Background settings") {
                Picker("Local automation model", selection: $selection) {
                    if loadedModelID == nil { Text("Choose a local model").tag(UUID?.none) }
                    ForEach(workspace.state.models.filter { $0.kind.isLocal }) { model in
                        Text(model.name).tag(Optional(model.id))
                    }
                }
                Picker("Local review model", selection: $reviewModelID) {
                    Text("None").tag(UUID?.none)
                    ForEach(workspace.state.models.filter { $0.kind == .ollama }) { model in
                        Text(model.name).tag(Optional(model.id))
                    }
                }
                .help("Review cloud requests and proposed file changes using a local model.")
                TextField("Global reply preference", text: $preference, axis: .vertical)
                    .lineLimit(3...6)
                Button("Save settings") {
                    Task {
                        let reviewerChanged = reviewModelID != loadedReviewModelID
                        await workspace.saveSettings(
                            modelID: selection, preference: preference.trimmed,
                            reviewModelID: reviewerChanged ? reviewModelID : nil,
                            clearReviewModel: reviewerChanged && reviewModelID == nil
                        )
                    }
                }
                .disabled(workspace.isWorking || (
                    preference == loadedPreference && selection == loadedModelID && reviewModelID == loadedReviewModelID
                ))
            }
        }
        .formStyle(.grouped)
        .onChange(of: workspace.state.settings.preference, initial: true) { _, value in
            if preference == loadedPreference { preference = value }
            loadedPreference = value
        }
        .onChange(of: workspace.state.settings.defaultModelID, initial: true) { _, value in
            if selection == loadedModelID { selection = value }
            loadedModelID = value
        }
        .onChange(of: workspace.state.settings.reviewModelID, initial: true) { _, value in
            if reviewModelID == loadedReviewModelID { reviewModelID = value }
            loadedReviewModelID = value
        }
        .sheet(isPresented: $showsModel) {
            AddModelSheet(workspace: workspace)
        }
    }

    private func modelRow(_ model: ModelProfile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.name).desktopUIFont(.body, weight: .medium)
            Text("\(model.kindLabel) · \(model.model)")
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct ChatGPTConnectionSettings: View {
    let workspace: Workspace
    @Environment(\.openURL) private var openURL
    @AppStorage("aides.chatGPTPlanWelcomeShown") private var welcomeShown = false
    @ViewState private var showsWelcome = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ChatGPT subscription").desktopUIFont(.body, weight: .medium)
            if let account = workspace.state.chatGPTAccount {
                let count = workspace.state.models.count { $0.kind == .chatGPT }
                Text("\(account) · \(count) available models")
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { connectionActions }
                    VStack(alignment: .leading) { connectionActions }
                }
            } else {
                Text("Eligible requests can use your ChatGPT plan or credits balance.")
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
                signInButton("Continue with ChatGPT")
            }
            if !workspace.canConnectChatGPTOnThisMac {
                Text("To sign in, open Aides on the Mac running the server.")
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: workspace.state.chatGPTAccount) { _, account in
            guard account != nil, !welcomeShown else { return }
            welcomeShown = true
            showsWelcome = true
        }
        .alert("You’re using your ChatGPT plan", isPresented: $showsWelcome) {
            Button("Got it", role: .cancel) {}
            Button("Manage usage") { openURL(ChatGPTLinks.usage) }
        } message: {
            Text("Eligible requests use your ChatGPT plan when you select one of its models. You can manage usage in ChatGPT settings.")
        }
    }

    @ViewBuilder
    private var connectionActions: some View {
        Button("Refresh models") { Task { await workspace.refreshChatGPTModels() } }
            .disabled(workspace.isWorking)
        Link("Manage usage", destination: ChatGPTLinks.usage)
        signInButton("Reconnect")
        Button("Disconnect", role: .destructive) { Task { await workspace.disconnectChatGPT() } }
            .disabled(workspace.isWorking)
    }

    private func signInButton(_ title: String) -> some View {
        Button(title) {
            Task {
                if let url = await workspace.startChatGPTSignIn() { openURL(url) }
            }
        }
        .disabled(workspace.isWorking || !workspace.canConnectChatGPTOnThisMac)
    }
}

private struct AddModelSheet: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss

    @ViewState private var name = ""
    @ViewState private var kind = ProviderKind.ollama
    @ViewState private var endpoint = ProviderKind.ollama.suggestedEndpoint
    @ViewState private var model = ""

    private var providers: [ProviderKind] {
        [.ollama, .mock]
    }

    var body: some View {
        SettingsFormSheet(title: "Add local model") {
            SettingsField("Display name") {
                TextField("", text: $name)
            }
            SettingsField("Provider") {
                Picker("", selection: $kind) {
                    ForEach(providers, id: \.self) { provider in Text(provider.label).tag(provider) }
                }
                .labelsHidden()
            }
            if kind != .mock {
                SettingsField("Model identifier") {
                    TextField("", text: $model)
                }
                SettingsField("Endpoint") {
                    TextField("", text: $endpoint)
                }
            }
        } actions: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save model") {
                Task {
                    let identifier = model.trimmed
                    let saved = await workspace.addModel(ModelRequest(
                        name: name.trimmed, kind: kind.rawValue, endpoint: endpoint.trimmed,
                        model: kind == .mock ? "mock" : identifier,
                        apiKey: nil
                    ))
                    if saved {
                        dismiss()
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(workspace.isWorking || name.trimmed.isEmpty || !providerIsConfigured)
        }
        .onChange(of: kind) { _, value in
            endpoint = value.suggestedEndpoint
            model = ""
        }
    }

    private var providerIsConfigured: Bool {
        kind == .mock || (!endpoint.trimmed.isEmpty && !model.trimmed.isEmpty)
    }
}

private struct DeviceSettingsView: View {
    let workspace: Workspace
    @ViewState private var revoking: PairedDevice?

    var body: some View {
        Form {
            Section("Server") {
                SettingsDetail("Address", value: workspace.address)
                Button("Forget this connection") {
                    Task { await workspace.forgetConnection() }
                }
            }
            Section("Paired devices") {
                ForEach(workspace.state.devices) { device in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name).desktopUIFont(.body, weight: .medium)
                            Text(device.id == workspace.deviceID ? "This Mac" : device.createdAt.formatted(date: .abbreviated, time: .omitted))
                                .desktopUIFont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Revoke", role: .destructive) { revoking = device }
                    }
                    .padding(.vertical, 3)
                }
                Button("Create pairing code") { Task { await workspace.createInvite() } }
                if let code = workspace.newInvite {
                    SettingsField("One-time code") {
                        Text(code)
                            .desktopUIFont(.body, design: .monospaced)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .accessibilityValue(code)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(workspace.isWorking)
        .confirmationDialog("Revoke this device?", isPresented: Binding(
            get: { revoking != nil },
            set: { if !$0 { revoking = nil } }
        ), presenting: revoking) { device in
            Button("Revoke \(device.name)", role: .destructive) {
                Task { await workspace.revokeDevice(device.id) }
            }
        } message: { device in
            Text("\(device.name) will need a new pairing code to reconnect.")
        }
    }
}

private struct MemorySettingsView: View {
    let workspace: Workspace

    @ViewState private var editor: MemoryEditorEntry?
    @ViewState private var deleting: MemoryRecord?

    var body: some View {
        Form {
            Section("Saved memory") {
                SettingsActions {
                    Button("Add memory…") { editor = MemoryEditorEntry(record: nil) }
                    Button("Refresh") { Task { await workspace.refreshMemories() } }
                }
                if workspace.memories.isEmpty {
                    Text("No saved memory.").foregroundStyle(.secondary)
                }
                ForEach(workspace.memories) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.key).desktopUIFont(.body, weight: .medium)
                        SettingsActions {
                            Button("Edit") { editor = MemoryEditorEntry(record: record) }
                            Button("Delete", role: .destructive) { deleting = record }
                        }
                        Text(record.value).textSelection(.enabled)
                        Text(record.source).desktopUIFont(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("\(scopeName(record.scope)) · \(record.sensitivity == .localOnly ? "Local only" : "Cloud eligible") · \(record.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .formStyle(.grouped)
        .task { await workspace.refreshMemories() }
        .disabled(workspace.isWorking)
        .sheet(item: $editor) { entry in
            MemoryEditor(workspace: workspace, existing: entry.record)
        }
        .confirmationDialog("Delete this memory?", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { record in
            Button("Delete", role: .destructive) { Task { await workspace.deleteMemory(record.id) } }
        } message: { record in
            Text(record.key)
        }
    }

    private func scopeName(_ scope: String) -> String {
        if scope == "global" { return "Global" }
        let components = scope.split(separator: ":", maxSplits: 1)
        guard components.count == 2, let id = UUID(uuidString: String(components[1])) else { return scope }
        if components[0] == "project" {
            return workspace.state.projects.first { $0.id == id }?.name ?? "Project"
        }
        return workspace.state.threads.first { $0.id == id }?.title ?? "Area"
    }
}

private struct MemoryEditorEntry: Identifiable {
    let id = UUID()
    let record: MemoryRecord?
}

struct MemoryEditor: View {
    let workspace: Workspace
    var existing: MemoryRecord? = nil
    var sourceMessage: Message? = nil
    var suggestedScope = "global"

    @Environment(\.dismiss) private var dismiss
    @ViewState private var key = ""
    @ViewState private var value = ""
    @ViewState private var scope = "global"
    @ViewState private var sensitivity = "localOnly"

    var body: some View {
        SettingsFormSheet(title: existing == nil ? "Add memory" : "Edit memory", idealWidth: 470) {
            SettingsField("Name") {
                TextField("", text: $key).disabled(existing != nil)
            }
            SettingsField("Value") {
                TextField("", text: $value, axis: .vertical).lineLimit(3...7)
            }
            SettingsField("Scope") {
                Picker("", selection: $scope) {
                    Text("Global").tag("global")
                    ForEach(workspace.state.projects) { project in
                        Text(project.name).tag("project:\(project.id.uuidString.lowercased())")
                    }
                    ForEach(workspace.state.threads.filter { $0.role == .area }) { area in
                        Text(area.title).tag("area:\(area.id.uuidString.lowercased())")
                    }
                }
                .labelsHidden()
                .disabled(existing != nil)
            }
            SettingsField("Sharing") {
                Picker("", selection: $sensitivity) {
                    Text("Local only").tag("localOnly")
                    Text("Eligible for approved cloud use").tag("cloudAllowed")
                }
                .labelsHidden()
            }
        } actions: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save memory") {
                Task {
                    if await workspace.saveMemory(MemoryRequest(
                        key: key.trimmed, value: value.trimmed, scope: scope, sensitivity: sensitivity,
                        sourceMessageID: sourceMessage?.id
                    )) { dismiss() }
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(key.trimmed.isEmpty || value.trimmed.isEmpty || workspace.isWorking)
        }
        .onAppear {
            if let existing {
                key = existing.key
                value = existing.value
                scope = existing.scope
                sensitivity = existing.sensitivity.rawValue
            } else {
                value = sourceMessage?.text ?? ""
                scope = suggestedScope
            }
        }
    }
}

private struct AppearanceSettingsView: View {
    @AppStorage("aides.appearance") private var appearance = DesktopAppearance.system
    @AppStorage(DesktopTypography.uiKey) private var uiSize = DesktopTypography.defaultUISize
    @AppStorage(DesktopTypography.codeKey) private var codeSize = DesktopTypography.defaultCodeSize
    @AppStorage(DesktopTypography.contentKey) private var contentSize = DesktopTypography.defaultContentSize

    var body: some View {
        Form {
            Picker("Theme", selection: $appearance) {
                ForEach(DesktopAppearance.allCases) { appearance in
                    Text(appearance.rawValue.capitalized).tag(appearance)
                }
            }

            Section("Font sizes") {
                fontSize("Interface", value: $uiSize, in: DesktopTypography.uiRange)
                fontSize("Code", value: $codeSize, in: DesktopTypography.codeRange)
                fontSize("Content", value: $contentSize, in: DesktopTypography.contentRange)

                Button("Reset font sizes") {
                    uiSize = DesktopTypography.defaultUISize
                    codeSize = DesktopTypography.defaultCodeSize
                    contentSize = DesktopTypography.defaultContentSize
                }
                .disabled(
                    uiSize == DesktopTypography.defaultUISize &&
                    codeSize == DesktopTypography.defaultCodeSize &&
                    contentSize == DesktopTypography.defaultContentSize
                )
            }
        }
        .formStyle(.grouped)
    }

    private func fontSize(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range) {
            LabeledContent(title) {
                Text("\(value.wrappedValue) pt").monospacedDigit()
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue("\(value.wrappedValue) points")
    }
}

private struct ApplicationSettingsView: View {
    let updates: DesktopUpdates

    var body: some View {
        Form {
            Section("Version") {
                LabeledContent("Aides", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")
                if updates.isAvailable {
                    Button("Check for updates…") { updates.check() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ActivityView: View {
    let state: AppState

    var body: some View {
        let workerRuns = state.workerRuns
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeading("Activity", description: "Usage recorded by the server.")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 177), spacing: 12)], spacing: 12) {
                    metric("Requests", value: state.metrics.requests.formatted(), icon: "arrow.left.arrow.right")
                    metric("Input tokens", value: state.metrics.inputTokens.formatted(), icon: "text.word.spacing")
                    metric("Output tokens", value: state.metrics.outputTokens.formatted(), icon: "text.alignleft")
                    metric("Storage", value: bytes(state.metrics.storageBytes), icon: "internaldrive")
                    metric("Network", value: bytes(state.metrics.networkBytes), icon: "network")
                    metric("Server memory", value: bytes(state.metrics.processMemoryBytes), icon: "memorychip")
                }
                Divider()
                Text("Worker runs").desktopUIFont(.headline)
                LabeledContent("Active", value: workerRuns.filter { !$0.isFinished }.count.formatted())
                LabeledContent("Completed", value: workerRuns.filter { $0.status == .completed }.count.formatted())
                LabeledContent("Failed", value: workerRuns.filter { $0.status == .failed }.count.formatted())
                if state.chatGPTAccount != nil {
                    Link("Manage ChatGPT plan usage", destination: ChatGPTLinks.usage)
                        .desktopUIFont(.callout)
                }
            }
            .padding(24)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func metric(_ name: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(name, systemImage: icon).desktopUIFont(.callout).foregroundStyle(.secondary)
            Text(value).desktopUIFont(.title2, weight: .semibold, monospacedDigit: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.28), in: .rect(cornerRadius: 10))
    }

    private func bytes(_ amount: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(amount), countStyle: .file)
    }
}
