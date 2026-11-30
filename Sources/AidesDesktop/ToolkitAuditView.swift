import AidesCore
import SwiftUI

struct ToolkitAuditView: View {
    let workspace: Workspace

    @ViewState private var entries: [ToolkitAuditEntry] = []
    @ViewState private var isLoading = false
    @ViewState private var error: String?

    var body: some View {
        Form {
            Section(L10n.text("Recent Toolkit requests")) {
                Button(L10n.text("Refresh activity")) { Task { await refresh() } }
                    .disabled(isLoading)
                if entries.isEmpty && !isLoading && error == nil {
                    Text(L10n.text("No Toolkit requests recorded.")).foregroundStyle(.secondary)
                }
                if let error {
                    Label(L10n.error(error), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(entry.action, value: "HTTP \(entry.status)")
                            .desktopUIFont(.callout, design: .monospaced)
                        Text("\(workspace.toolkitDeviceName(entry.deviceID)) · \(entry.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale)))")
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
    }

    private func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let records: [ToolkitAuditEntry] = try await workspace.toolkitGet(["audit"])
            entries = records.sorted { $0.date > $1.date }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
