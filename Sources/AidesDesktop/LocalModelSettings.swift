import AidesCore
import SwiftUI

struct LocalModelsSettings: View {
    let workspace: Workspace
    let library: LocalModelLibrary
    let openCatalog: () -> Void
    @ViewState private var removal: LocalModelInstallation?

    private var legacyModels: [ModelProfile] {
        workspace.state.models.filter(\.needsMLXReplacement)
    }

    var body: some View {
        Section {
            if library.isLoading {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(L10n.text("Loading local models…"))
            } else if library.installations.isEmpty && library.refreshError == nil {
                Text(L10n.text("Add a model to download it on the Mac running App Server."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = library.refreshError {
                SettingsActions {
                    Button(L10n.text("Retry")) { Task { await library.refresh(workspace) } }
                }
                ModelSettingsError(message: error)
            }
            if let error = library.actionError {
                ModelSettingsError(message: error)
            }
            ForEach(library.installations) { installation in
                installationRow(installation)
            }
            ForEach(legacyModels) { model in
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.name).desktopUIFont(.body, weight: .medium)
                        Text(L10n.text("Needs an MLX model"))
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                }
                .padding(.vertical, 3)
            }
        } header: {
            ModelsSectionHeading(title: L10n.text("Local Models"), accessibilityID: "local-add-models") {
                library.clearActionError()
                openCatalog()
            }
        }
        .task(id: workspace.isConnected ? workspace.deviceID?.uuidString ?? workspace.address : nil) {
            await library.watch(workspace)
        }
        .confirmationDialog(
            L10n.text("Delete model weights?"),
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible,
            presenting: removal
        ) { item in
            Button(L10n.text("Delete"), role: .destructive) {
                Task { await library.remove(item.id, from: workspace) }
            }
            Button(L10n.text("Cancel"), role: .cancel) {}
        } message: { item in
            Text(L10n.text("Delete \(item.modelName) (\(item.variant.name)) from the Mac running App Server? Existing conversations and task history are kept."))
        }
    }

    private func installationRow(_ item: LocalModelInstallation) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    installationDetail(item)
                    Spacer(minLength: 8)
                    installationActions(item)
                }
                VStack(alignment: .leading, spacing: 8) {
                    installationDetail(item)
                    installationActions(item)
                }
            }
            if item.status == .downloading {
                ProgressView(value: Double(min(item.downloadedBytes, item.variant.sizeBytes)),
                             total: Double(max(1, item.variant.sizeBytes)))
                    .accessibilityLabel(L10n.text("Download progress"))
            }
            if let error = item.error {
                ModelSettingsError(message: error)
            }
            if !item.references.isEmpty {
                DisclosureGroup(L10n.text("In use by")) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(item.references.enumerated()), id: \.offset) { _, reference in
                            Text(reference.displayLabel).desktopUIFont(.callout)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                }
            }
            if item.status == .downloaded,
               let profile = workspace.state.models.first(where: { $0.kind == .mlx && $0.model == item.id && $0.canRun }),
               !workspace.isPreview {
                MLXProfileControls(workspace: workspace, model: profile, maximumContext: item.variant.contextLength)
            }
        }
        .padding(.vertical, 5)
        .accessibilityIdentifier("local-installation-\(item.id)")
    }

    private func installationDetail(_ item: LocalModelInstallation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.modelName).desktopUIFont(.body, weight: .medium)
            Text("\(item.variant.name) · \(item.variant.inputLabel)")
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 9) {
                if item.status == .downloaded {
                    Label(L10n.text("Downloaded"), systemImage: "checkmark.circle")
                    if item.loaded {
                        Label(L10n.text("Loaded"), systemImage: "memorychip")
                    }
                } else if item.status == .downloading {
                    let received = modelBytes(item.downloadedBytes)
                    let total = modelBytes(item.variant.sizeBytes)
                    Text(L10n.text("Downloading · \(received) of \(total)"))
                } else if item.status == .failed {
                    Text(L10n.text("Download failed"))
                } else {
                    Text(L10n.text("Download cancelled"))
                }
            }
            .desktopUIFont(.caption)
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func installationActions(_ item: LocalModelInstallation) -> some View {
        HStack(spacing: 8) {
            if item.status == .downloading {
                Button(L10n.text("Cancel download")) {
                    Task { await library.cancel(item.id, on: workspace) }
                }
            } else {
                if item.status != .downloaded {
                    Button(L10n.text("Retry")) {
                        Task { await library.download(item.variant, on: workspace) }
                    }
                }
                if item.status == .downloaded {
                    Button(L10n.text("Delete"), role: .destructive) { removal = item }
                        .disabled(!item.references.isEmpty)
                } else {
                    Button(L10n.text("Delete"), role: .destructive) {
                        Task { await library.remove(item.id, from: workspace) }
                    }
                }
            }
        }
        .buttonStyle(.bordered)
        .disabled(library.isUpdating || workspace.isPreview)
        .fixedSize()
    }
}

private struct MLXProfileControls: View {
    let workspace: Workspace
    let model: ModelProfile
    let maximumContext: Int
    @ViewState private var customContext: String
    @ViewState private var keepLoaded: Bool

    init(workspace: Workspace, model: ModelProfile, maximumContext: Int) {
        self.workspace = workspace
        self.model = model
        self.maximumContext = maximumContext
        _customContext = ViewState(initialValue: String(model.contextLength ?? min(32_768, maximumContext)))
        _keepLoaded = ViewState(initialValue: model.keepLoaded ?? false)
    }

    private var contextLength: Int? {
        guard let value = Int(customContext.trimmed), value >= 512, value <= maximumContext else { return nil }
        return value
    }

    var body: some View {
        DisclosureGroup(L10n.text("Runtime settings")) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsField(L10n.text("Context length (tokens)")) {
                    TextField("", text: $customContext)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 145)
                        .accessibilityLabel(L10n.text("Context length (tokens)"))
                }
                Text(L10n.text("Context range: 512 to \(maximumContext.formatted(.number.locale(L10n.locale))) tokens"))
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
                Toggle(L10n.text("Keep loaded after use"), isOn: $keepLoaded)
                Button(L10n.text("Save model settings")) {
                    guard let contextLength else { return }
                    Task {
                        _ = await workspace.configureLocalModel(
                            id: model.id, contextLength: contextLength, keepLoaded: keepLoaded
                        )
                    }
                }
                .buttonStyle(.bordered)
                .disabled(contextLength == nil || workspace.isWorking ||
                          (contextLength == model.contextLength && keepLoaded == (model.keepLoaded ?? false)))
            }
            .padding(.top, 8)
        }
        .onChange(of: model.contextLength) { previous, updated in
            let fallback = min(32_768, maximumContext)
            if customContext == String(previous ?? fallback) {
                customContext = String(updated ?? fallback)
            }
        }
        .onChange(of: model.keepLoaded) { previous, updated in
            if keepLoaded == (previous ?? false) {
                keepLoaded = updated ?? false
            }
        }
    }
}

struct ModelSettingsError: View {
    let message: String

    var body: some View {
        Label(L10n.error(message), systemImage: "exclamationmark.circle")
            .desktopUIFont(.callout)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension LocalModelVariant {
    var inputLabel: String { acceptsImages ? L10n.text("Text and images") : L10n.text("Text") }
}

private extension LocalModelReference {
    var displayLabel: String {
        let role: String = switch kind {
        case .secretary: L10n.text("Secretary")
        case .review: L10n.text("Local review model")
        case .conversation: L10n.text("Conversation")
        case .task: L10n.text("Task")
        case .schedule: L10n.text("Scheduled task")
        case .computer: L10n.text("Computer Use")
        }
        guard let title else { return role }
        return L10n.text("\(role) · \(title)")
    }
}

func modelBytes(_ count: Int64) -> String {
    count.formatted(.byteCount(style: .file).locale(L10n.locale))
}
