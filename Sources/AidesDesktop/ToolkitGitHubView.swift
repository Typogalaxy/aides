import AidesCore
import SwiftUI

struct ToolkitGitHubView: View {
    let workspace: Workspace

    @ViewState private var repositories: [ToolkitGitHubRepository] = []
    @ViewState private var repositoryID: String?
    @ViewState private var kind = ToolkitGitHubItemKind.issues
    @ViewState private var items: [ToolkitGitHubItem]?
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        Form {
            Section(L10n.text("GitHub repositories")) {
                Button(L10n.text("Refresh repositories")) { Task { await refresh() } }
                if repositories.isEmpty {
                    Text(L10n.text("Configure repositories on the Aides server to view issues, pull requests, or workflow runs."))
                        .foregroundStyle(.secondary)
                }
                if !repositories.isEmpty {
                    Picker(L10n.text("Repository"), selection: $repositoryID) {
                        Text(L10n.text("Choose a repository")).tag(String?.none)
                        ForEach(repositories) { repository in
                            Text("\(repository.label) · \(repository.owner)/\(repository.name)")
                                .tag(Optional(repository.id))
                        }
                    }
                    if let repository = repositories.first(where: { $0.id == repositoryID }) {
                        if repository.available {
                            Picker(L10n.text("Type"), selection: $kind) {
                                ForEach(ToolkitGitHubItemKind.allCases, id: \.self) { kind in
                                    Text(L10n.lookup(kind.title)).tag(kind)
                                }
                            }
                            Button(L10n.text("Load \(L10n.lookup(kind.title).lowercased())")) { Task { await load(repository) } }
                        } else {
                            Text(L10n.text("The repository credential is unavailable.")).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            ToolkitGitHubWritesSection(
                workspace: workspace, repository: repositories.first { $0.id == repositoryID && $0.available }
            )
            if let error {
                Section {
                    Label(L10n.error(error), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
            if let items {
                Section(L10n.text("Results")) {
                    if items.isEmpty { Text(L10n.text("No results.")).foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            SettingsDetail(item.title, value: L10n.lookup(item.state))
                            if let date = item.updatedAt {
                                Text(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale)))
                                    .desktopUIFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let summary = item.summary, !summary.isEmpty {
                                Text(summary).lineLimit(3).foregroundStyle(.secondary)
                            }
                            if let url = githubURL(for: item) {
                                Link(L10n.text("Open on GitHub"), destination: url)
                            }
                        }
                        .padding(.vertical, 4)
                        .textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(busy)
        .task { await refresh() }
        .onChange(of: repositoryID) { _, _ in items = nil }
        .onChange(of: kind) { _, _ in items = nil }
    }

    private func githubURL(for item: ToolkitGitHubItem) -> URL? {
        let url = item.url
        guard url.scheme == "https",
              url.host?.lowercased() == "github.com", url.user == nil, url.password == nil else { return nil }
        return url
    }

    private func refresh() async {
        await perform {
            repositories = try await workspace.toolkitGet(["github", "repositories"])
            if !repositories.contains(where: { $0.id == repositoryID }) {
                repositoryID = repositories.first(where: \.available)?.id
            }
        }
    }

    private func load(_ repository: ToolkitGitHubRepository) async {
        await perform {
            items = try await workspace.toolkitPost(
                ["github", "repositories", repository.id, "items"],
                body: ToolkitGitHubItemsRequest(kind: kind, limit: 15)
            )
        }
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }
}
