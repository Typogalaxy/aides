import AidesCore
import SwiftUI

struct SettingsOverlay: View {
    let workspace: Workspace
    let updates: DesktopUpdates
    @Binding var pane: SettingsPane
    @Binding var toolkitPane: ToolkitPane
    @Binding var cloudDialog: CloudProviderDialog?
    let onBack: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let width = min(1_060, max(1, geometry.size.width - 36))
            let height = min(748, max(1, geometry.size.height - 48))
            ZStack {
                DesktopSurface.modalBackdrop(in: colorScheme)
                    .accessibilityHidden(true)

                HStack(spacing: 0) {
                    navigation.frame(width: min(208, max(142, width * 0.23)))
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        PageHeading(pane.title)
                            .padding(DesktopSurface.pageInset)
                        Divider()
                        content
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    .scrollContentBackground(.hidden)
                }
                .frame(width: width, height: height)
                .clipShape(.rect(cornerRadius: 16))
                .desktopModalCard(in: colorScheme)
                .accessibilityIdentifier("settings-overlay")
            }
        }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onBack) {
                Label(L10n.text("Back to app"), systemImage: "arrow.left")
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("settings-back-to-app")
            .padding(.horizontal, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SettingsPane.allCases, id: \.self) { category in
                        Button {
                            pane = category
                        } label: {
                            Label(category.title, systemImage: category.icon)
                                .desktopUIFont(.body, weight: pane == category ? .semibold : .regular)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 10)
                                .padding(.trailing, 6)
                                .padding(.vertical, 8)
                                .foregroundStyle(pane == category ? DesktopSurface.accentLabel(in: colorScheme) : Color.primary)
                                .background(pane == category ? Color.accentColor : .clear, in: .rect(cornerRadius: 8))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(pane == category ? .isSelected : [])
                        .disabled(workspace.isPreview && !category.supportsPreview)
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.vertical, 14)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(colorScheme == .dark ? 0.05 : 0.055))
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .models: ModelSettingsView(workspace: workspace, cloudDialog: $cloudDialog)
        case .memory: MemorySettingsView(workspace: workspace)
        case .devices: DeviceSettingsView(workspace: workspace)
        case .toolkit: ToolkitSettingsView(workspace: workspace, pane: $toolkitPane)
        case .appearance: AppearanceSettingsView()
        case .application: ApplicationSettingsView(updates: updates)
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

    var title: String { L10n.lookup(rawValue) }

    var icon: String {
        switch self {
        case .models: "cpu"
        case .memory: "brain"
        case .devices: "desktopcomputer"
        case .toolkit: "wrench.and.screwdriver"
        case .appearance: "paintbrush"
        case .application: "gearshape"
        }
    }

    var supportsPreview: Bool { self == .models || self == .appearance || self == .application }
}

private struct ModelSettingsView: View {
    let workspace: Workspace
    @Binding var cloudDialog: CloudProviderDialog?

    @ViewState private var selection: UUID?
    @ViewState private var preference = ""
    @ViewState private var loadedPreference = ""
    @ViewState private var loadedModelID: UUID?
    @ViewState private var reviewModelID: UUID?
    @ViewState private var loadedReviewModelID: UUID?
    @ViewState private var showsModel = false

    var body: some View {
        Form {
            CloudProviderSettings(workspace: workspace, dialog: $cloudDialog)
            Section(L10n.text("Local models")) {
                ForEach(workspace.state.models.filter { $0.kind.isLocal }) { model in
                    modelRow(model)
                }
                Button(L10n.text("Add local model…")) { showsModel = true }
                    .disabled(workspace.isPreview)
            }
            Section(L10n.text("Background settings")) {
                Picker(L10n.text("Local automation model"), selection: $selection) {
                    if loadedModelID == nil { Text(L10n.text("Choose a local model")).tag(UUID?.none) }
                    ForEach(workspace.state.models.filter { $0.kind.isLocal }) { model in
                        Text(model.name).tag(Optional(model.id))
                    }
                }
                Picker(L10n.text("Local review model"), selection: $reviewModelID) {
                    Text(L10n.text("None")).tag(UUID?.none)
                    ForEach(workspace.state.models.filter { $0.kind == .ollama }) { model in
                        Text(model.name).tag(Optional(model.id))
                    }
                }
                .help(L10n.text("Review cloud requests and proposed file changes using a local model."))
                TextField(L10n.text("Global reply preference"), text: $preference, axis: .vertical)
                    .lineLimit(3...6)
                Button(L10n.text("Save settings")) {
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
            .disabled(workspace.isPreview)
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
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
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
        SettingsFormSheet(title: L10n.text("Add local model")) {
            SettingsField(L10n.text("Display name")) {
                TextField("", text: $name)
            }
            SettingsField(L10n.text("Provider")) {
                Picker("", selection: $kind) {
                    ForEach(providers, id: \.self) { provider in Text(provider.label).tag(provider) }
                }
                .labelsHidden()
            }
            if kind != .mock {
                SettingsField(L10n.text("Model identifier")) {
                    TextField("", text: $model)
                }
                SettingsField(L10n.text("Endpoint")) {
                    TextField("", text: $endpoint)
                }
            }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Save model")) {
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
            Section(L10n.text("Server")) {
                SettingsDetail(L10n.text("Address"), value: workspace.address)
                Button(L10n.text("Forget this connection")) {
                    Task { await workspace.forgetConnection() }
                }
            }
            Section(L10n.text("Paired devices")) {
                ForEach(workspace.state.devices) { device in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.name).desktopUIFont(.body, weight: .medium)
                            Text(device.id == workspace.deviceID ? L10n.text("This Mac") :
                                device.createdAt.formatted(.dateTime.year().month(.abbreviated).day().locale(L10n.locale)))
                                .desktopUIFont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.text("Revoke"), role: .destructive) { revoking = device }
                    }
                    .padding(.vertical, 3)
                }
                Button(L10n.text("Create pairing code")) { Task { await workspace.createInvite() } }
                if let code = workspace.newInvite {
                    SettingsField(L10n.text("One-time code")) {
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
        .confirmationDialog(L10n.text("Revoke this device?"), isPresented: Binding(
            get: { revoking != nil },
            set: { if !$0 { revoking = nil } }
        ), presenting: revoking) { device in
            Button(L10n.text("Revoke \(device.name)"), role: .destructive) {
                Task { await workspace.revokeDevice(device.id) }
            }
        } message: { device in
            Text(L10n.text("\(device.name) will need a new pairing code to reconnect."))
        }
    }
}

private struct MemorySettingsView: View {
    let workspace: Workspace

    @ViewState private var editor: MemoryEditorEntry?
    @ViewState private var deleting: MemoryRecord?

    var body: some View {
        Form {
            Section(L10n.text("Saved memory")) {
                SettingsActions {
                    Button(L10n.text("Add memory…")) { editor = MemoryEditorEntry(record: nil) }
                    Button(L10n.text("Refresh")) { Task { await workspace.refreshMemories() } }
                }
                if workspace.memories.isEmpty {
                    Text(L10n.text("No saved memory.")).foregroundStyle(.secondary)
                }
                ForEach(workspace.memories) { record in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.key).desktopUIFont(.body, weight: .medium)
                        SettingsActions {
                            Button(L10n.text("Edit")) { editor = MemoryEditorEntry(record: record) }
                            Button(L10n.text("Delete"), role: .destructive) { deleting = record }
                        }
                        Text(record.value).textSelection(.enabled)
                        Text(record.source).desktopUIFont(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                        let date = record.updatedAt.formatted(.dateTime.year().month(.abbreviated).day().locale(L10n.locale))
                        Text("\(scopeName(record.scope)) · \(record.sensitivity == .localOnly ? L10n.text("Local only") : L10n.text("Cloud eligible")) · \(date)")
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
        .confirmationDialog(L10n.text("Delete this memory?"), isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { record in
            Button(L10n.text("Delete"), role: .destructive) { Task { await workspace.deleteMemory(record.id) } }
        } message: { record in
            Text(record.key)
        }
    }

    private func scopeName(_ scope: String) -> String {
        if scope == "global" { return L10n.text("Global") }
        let components = scope.split(separator: ":", maxSplits: 1)
        guard components.count == 2, let id = UUID(uuidString: String(components[1])) else { return scope }
        if components[0] == "project" {
            return workspace.state.projects.first { $0.id == id }?.name ?? L10n.text("Project")
        }
        return workspace.state.threads.first { $0.id == id }?.title ?? L10n.text("Area")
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
        SettingsFormSheet(title: existing == nil ? L10n.text("Add memory") : L10n.text("Edit memory"), idealWidth: 470) {
            SettingsField(L10n.text("Name")) {
                TextField("", text: $key).disabled(existing != nil)
            }
            SettingsField(L10n.text("Value")) {
                TextField("", text: $value, axis: .vertical).lineLimit(3...7)
            }
            SettingsField(L10n.text("Scope")) {
                Picker("", selection: $scope) {
                    Text(L10n.text("Global")).tag("global")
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
            SettingsField(L10n.text("Sharing")) {
                Picker("", selection: $sensitivity) {
                    Text(L10n.text("Local only")).tag("localOnly")
                    Text(L10n.text("Eligible for approved cloud use")).tag("cloudAllowed")
                }
                .labelsHidden()
            }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Save memory")) {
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
            Picker(L10n.text("Theme"), selection: $appearance) {
                ForEach(DesktopAppearance.allCases) { appearance in
                    Text(L10n.lookup(appearance.rawValue.capitalized)).tag(appearance)
                }
            }

            Section(L10n.text("Font sizes")) {
                fontSize(L10n.text("Interface"), value: $uiSize, in: DesktopTypography.uiRange)
                fontSize(L10n.text("Code"), value: $codeSize, in: DesktopTypography.codeRange)
                fontSize(L10n.text("Content"), value: $contentSize, in: DesktopTypography.contentRange)

                Button(L10n.text("Reset font sizes")) {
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
                Text(L10n.text("\(value.wrappedValue) pt")).monospacedDigit()
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(L10n.text("\(value.wrappedValue) points"))
    }
}

private struct ApplicationSettingsView: View {
    let updates: DesktopUpdates

    var body: some View {
        Form {
            Section {
                LanguagePicker()
            }
            Section(L10n.text("Version")) {
                LabeledContent("Aides", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? L10n.text("Development"))
                if updates.isAvailable {
                    Button(L10n.text("Check for updates…")) { updates.check() }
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
                PageHeading(L10n.text("Activity"), description: L10n.text("Usage recorded by the server."))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 177), spacing: 12)], spacing: 12) {
                    metric(L10n.text("Requests"), value: state.metrics.requests.formatted(), icon: "arrow.left.arrow.right")
                    metric(L10n.text("Input tokens"), value: state.metrics.inputTokens.formatted(), icon: "text.word.spacing")
                    metric(L10n.text("Output tokens"), value: state.metrics.outputTokens.formatted(), icon: "text.alignleft")
                    metric(L10n.text("Storage"), value: bytes(state.metrics.storageBytes), icon: "internaldrive")
                    metric(L10n.text("Network"), value: bytes(state.metrics.networkBytes), icon: "network")
                    metric(L10n.text("Server memory"), value: bytes(state.metrics.processMemoryBytes), icon: "memorychip")
                }
                Divider()
                Text(L10n.text("Worker runs")).desktopUIFont(.headline)
                LabeledContent(L10n.text("Active"), value: workerRuns.filter { !$0.isFinished }.count.formatted())
                LabeledContent(L10n.text("Completed"), value: workerRuns.filter { $0.status == .completed }.count.formatted())
                LabeledContent(L10n.text("Failed"), value: workerRuns.filter { $0.status == .failed }.count.formatted())
                if state.chatGPTAccount != nil {
                    Link(L10n.text("Manage ChatGPT plan usage"), destination: ChatGPTLinks.usage)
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
