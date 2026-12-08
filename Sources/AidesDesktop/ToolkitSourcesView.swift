import SwiftUI

struct ToolkitSourcesView: View {
    let workspace: Workspace

    @ViewState private var sources: [ResourceSource] = []
    @ViewState private var deleting: ResourceSource?
    @ViewState private var showsAdd = false
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        Form {
            Section(L10n.text("Web sources")) {
                SettingsActions {
                    Button(L10n.text("Add source…")) { showsAdd = true }
                        .disabled(sources.count >= 10)
                    Button(L10n.text("Refresh")) { Task { await refresh() } }
                }
                if sources.isEmpty {
                    Text(L10n.text("Add an RSS feed or web page to receive a notice when it changes."))
                        .foregroundStyle(.secondary)
                }
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(source.name).desktopUIFont(.body, weight: .medium)
                        SettingsActions {
                            Button(source.paused ? L10n.text("Resume") : L10n.text("Pause")) {
                                Task { await pause(source) }
                            }
                            Button(L10n.text("Remove"), role: .destructive) { deleting = source }
                        }
                        if let url = URL(string: source.url), url.scheme?.lowercased() == "https" {
                            Link(L10n.text("Open configured page"), destination: url)
                        }
                        Text(source.url).desktopUIFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        if source.paused {
                            Text(L10n.text("Paused")).desktopUIFont(.caption).foregroundStyle(.secondary)
                        } else {
                            LabeledContent(L10n.text("Next check"), value: source.nextCheckAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale)))
                                .desktopUIFont(.caption)
                        }
                        if let lastCheckedAt = source.lastCheckedAt {
                            LabeledContent(L10n.text("Last checked"), value: lastCheckedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale)))
                                .desktopUIFont(.caption)
                        }
                        if let error = source.lastError {
                            Text(L10n.error(error)).desktopUIFont(.callout).foregroundStyle(.orange).textSelection(.enabled)
                        }
                        if !source.entries.isEmpty {
                            DisclosureGroup(L10n.text("Recent entries")) {
                                ForEach(source.entries) { entry in
                                    Text(entry.title)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
            if let error {
                Section {
                    Label(L10n.error(error), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(busy)
        .task { await refresh() }
        .sheet(isPresented: $showsAdd) {
            AddToolkitSourceSheet(workspace: workspace) { sources = $0 }
        }
        .confirmationDialog(L10n.text("Remove this source?"), isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { source in
            Button(L10n.text("Remove"), role: .destructive) { Task { await remove(source) } }
        } message: { source in
            Text(source.name)
        }
    }

    private func refresh() async {
        await update { try await workspace.toolkitGet(["sources"]) }
    }

    private func pause(_ source: ResourceSource) async {
        await update {
            try await workspace.toolkitPost(
                ["sources", source.id.uuidString, "pause"], body: SourcePauseRequest(paused: !source.paused)
            )
        }
    }

    private func remove(_ source: ResourceSource) async {
        await update { try await workspace.toolkitDelete(["sources", source.id.uuidString]) }
    }

    private func update(_ operation: () async throws -> SourcesResponse) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { sources = try await operation().sources }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }
}

private struct AddToolkitSourceSheet: View {
    let workspace: Workspace
    let onAdded: ([ResourceSource]) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var name = ""
    @ViewState private var url = ""
    @ViewState private var kind = SourceKind.feed
    @ViewState private var intervalMinutes = 30
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        SettingsFormSheet(title: L10n.text("Add source"), idealWidth: 470) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsField(L10n.text("Name")) {
                    TextField("", text: $name)
                }
                SettingsField(L10n.text("Public HTTPS URL")) {
                    TextField("", text: $url)
                }
                Picker(L10n.text("Type"), selection: $kind) {
                    Text(L10n.text("RSS or Atom")).tag(SourceKind.feed)
                    Text(L10n.text("Web page")).tag(SourceKind.page)
                }
                Stepper(L10n.text("Check every \(intervalMinutes) minutes"), value: $intervalMinutes, in: 5...1440, step: 5)
            }
            .disabled(busy)
            if let error { Text(L10n.error(error)).foregroundStyle(.orange).textSelection(.enabled) }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            Button(L10n.text("Add source")) { Task { await add() } }
                .buttonStyle(.desktopFlatProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || name.trimmed.isEmpty || URL(string: url.trimmed)?.scheme != "https")
        }
    }

    private func add() async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let response: SourcesResponse = try await workspace.toolkitPost(
                ["sources"], body: NewSourceRequest(name: name.trimmed, url: url.trimmed, kind: kind, intervalMinutes: intervalMinutes)
            )
            onAdded(response.sources)
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private enum SourceKind: String, Codable, Sendable { case feed, page }

private struct SourceEntry: Decodable, Identifiable, Sendable {
    let id: String
    let title: String
}

private struct ResourceSource: Decodable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let url: String
    let paused: Bool
    let nextCheckAt: Date
    let lastCheckedAt: Date?
    let lastError: String?
    let entries: [SourceEntry]
}

private struct SourcesResponse: Decodable, Sendable {
    let sources: [ResourceSource]
}

private struct NewSourceRequest: Encodable, Sendable {
    let name: String
    let url: String
    let kind: SourceKind
    let intervalMinutes: Int
}

private struct SourcePauseRequest: Encodable, Sendable {
    let paused: Bool
}
