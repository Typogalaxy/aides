import AidesCore
import SwiftUI

struct ToolkitMailView: View {
    let workspace: Workspace

    @ViewState private var accounts: [ToolkitMailAccount] = []
    @ViewState private var drafts: [ToolkitMailDraft] = []
    @ViewState private var archives: [ToolkitMailArchive] = []
    @ViewState private var accountID: String?
    @ViewState private var query = ""
    @ViewState private var messages: [ToolkitMailMessage] = []
    @ViewState private var selectedMessage: ToolkitMailMessage?
    @ViewState private var reviewing: ToolkitMailDraft?
    @ViewState private var reviewingArchive: ToolkitMailArchive?
    @ViewState private var showsComposer = false
    @ViewState private var busy = false
    @ViewState private var error: String?
    @ViewState private var hasSearched = false

    private var account: ToolkitMailAccount? {
        accounts.first { $0.id == accountID && $0.available }
    }

    var body: some View {
        Form {
            Section(L10n.text("Connected mail accounts")) {
                Button(L10n.text("Refresh mail")) { Task { await refresh() } }
                    .disabled(busy)
                if accounts.isEmpty {
                    Text(L10n.text("Configure a Gmail, Outlook, or Fastmail account on the Aides server."))
                        .foregroundStyle(.secondary)
                }
                ForEach(accounts) { account in
                    VStack(alignment: .leading, spacing: 4) {
                        SettingsDetail("\(account.label) · \(account.provider.title)", value: account.address)
                        Text(account.available ? (account.allowSend ? L10n.text("Read and send") : L10n.text("Read only")) : L10n.text("Credential unavailable"))
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let error {
                Section {
                    Label(L10n.error(error), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
            if accounts.contains(where: \.available) {
                Section(L10n.text("Search mail")) {
                    Picker(L10n.text("Account"), selection: $accountID) {
                        Text(L10n.text("Choose an account")).tag(String?.none)
                        ForEach(accounts.filter(\.available)) { account in
                            Text(account.label).tag(Optional(account.id))
                        }
                    }
                    .disabled(busy)
                    TextField(L10n.text("Search terms"), text: $query)
                        .onSubmit { Task { await search() } }
                    Button(L10n.text("Search")) { Task { await search() } }
                        .disabled(busy || account == nil || query.trimmed.isEmpty)
                    if hasSearched && messages.isEmpty {
                        Text(L10n.text("No messages found.")).foregroundStyle(.secondary)
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 4) {
                            Button(message.subject.isEmpty ? L10n.text("(No subject)") : message.subject) {
                                Task { await read(message) }
                            }
                            .buttonStyle(.link)
                            .disabled(busy)
                            Text(message.from).desktopUIFont(.caption).foregroundStyle(.secondary)
                            if !message.preview.isEmpty {
                                Text(message.preview).lineLimit(2).desktopUIFont(.callout).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            ToolkitMailWatchesSection(workspace: workspace, account: account, query: query)
            Section(L10n.text("Drafts and send receipts")) {
                if account?.allowSend == true {
                    Button(L10n.text("Create draft…")) { showsComposer = true }.disabled(busy)
                }
                if drafts.isEmpty { Text(L10n.text("No recorded drafts.")).foregroundStyle(.secondary) }
                ForEach(drafts) { draft in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(draft.subject.isEmpty ? L10n.text("(No subject)") : draft.subject)
                                .desktopUIFont(.body, weight: .medium)
                            Text("\(draft.accountLabel) · \(draft.to.joined(separator: ", "))")
                                .desktopUIFont(.caption)
                                .foregroundStyle(.secondary)
                            Text(draft.status.title)
                                .desktopUIFont(.caption)
                                .foregroundStyle(draft.status == .interrupted ? .orange : .secondary)
                        }
                        Spacer()
                        Button(draft.status == .awaitingConfirmation ? L10n.text("Review…") : L10n.text("Details…")) { reviewing = draft }
                    }
                    .padding(.vertical, 3)
                }
            }
            if !archives.isEmpty {
                Section(L10n.text("Archive requests")) {
                    ForEach(archives) { archive in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(archive.subject.isEmpty ? L10n.text("(No subject)") : archive.subject)
                                    .desktopUIFont(.body, weight: .medium)
                                Text("\(archive.accountLabel) · \(archive.from)")
                                    .desktopUIFont(.caption)
                                    .foregroundStyle(.secondary)
                                Text(archive.status.title)
                                    .desktopUIFont(.caption)
                                    .foregroundStyle(archive.status == .interrupted ? .orange : .secondary)
                            }
                            Spacer()
                            Button(archive.status == .awaitingConfirmation ? L10n.text("Review…") : L10n.text("Details…")) {
                                reviewingArchive = archive
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
        .onChange(of: accountID) { _, _ in
            messages = []
            hasSearched = false
        }
        .sheet(item: $selectedMessage) { message in
            ToolkitMailMessageSheet(workspace: workspace, account: account, message: message, onPrepared: updateArchive)
        }
        .sheet(item: $reviewing) { draft in
            ToolkitMailReviewSheet(workspace: workspace, draft: draft, onUpdated: update)
        }
        .sheet(item: $reviewingArchive) { archive in
            ToolkitMailArchiveReviewSheet(workspace: workspace, archive: archive, onUpdated: updateArchive)
        }
        .sheet(isPresented: $showsComposer) {
            if let account {
                ToolkitMailComposeSheet(workspace: workspace, account: account, onCreated: update)
            }
        }
    }

    private func update(_ draft: ToolkitMailDraft) {
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) {
            drafts[index] = draft
        } else {
            drafts.insert(draft, at: 0)
        }
    }

    private func updateArchive(_ archive: ToolkitMailArchive) {
        if let index = archives.firstIndex(where: { $0.id == archive.id }) {
            archives[index] = archive
        } else {
            archives.insert(archive, at: 0)
        }
    }

    private func refresh() async {
        await perform {
            async let loadedAccounts: [ToolkitMailAccount] = workspace.toolkitGet(["mail", "accounts"])
            async let loadedDrafts: [ToolkitMailDraft] = workspace.toolkitGet(["mail", "drafts"])
            async let loadedArchives: [ToolkitMailArchive] = workspace.toolkitGet(["mail", "archives"])
            (accounts, drafts, archives) = try await (loadedAccounts, loadedDrafts, loadedArchives)
            if account == nil { accountID = accounts.first(where: \.available)?.id }
        }
    }

    private func search() async {
        let value = query.trimmed
        guard let account, !value.isEmpty else { return }
        await perform {
            messages = try await workspace.toolkitPost(
                ["mail", "accounts", account.id, "search"], body: ToolkitMailSearchRequest(query: value, limit: 15)
            )
            hasSearched = true
        }
    }

    private func read(_ message: ToolkitMailMessage) async {
        guard let account else { return }
        await perform {
            selectedMessage = try await workspace.toolkitGet(["mail", "accounts", account.id, "messages", message.id])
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

private struct ToolkitMailMessageSheet: View {
    let workspace: Workspace
    let account: ToolkitMailAccount?
    let message: ToolkitMailMessage
    let onPrepared: (ToolkitMailArchive) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var archiveID = UUID()
    @ViewState private var attachmentPreview: ToolkitMailAttachmentPreview?
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        SettingsFormSheet(title: L10n.text("Mail message"), idealWidth: 560) {
            Text(message.subject.isEmpty ? L10n.text("(No subject)") : message.subject)
                .desktopUIFont(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            SettingsDetail(L10n.text("From"), value: message.from)
            VStack(alignment: .leading, spacing: 10) {
                Text(message.body ?? message.preview)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !message.attachments.isEmpty {
                    Divider()
                    Text(L10n.text("Attachments")).desktopUIFont(.headline)
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { index, attachment in
                        VStack(alignment: .leading, spacing: 5) {
                            SettingsDetail(attachment.name, value: attachmentDetails(attachment))
                            if let account, let key = attachment.previewKey {
                                Button(L10n.text("Preview text")) { Task { await preview(index: index, key: key, account: account) } }
                                    .accessibilityLabel(L10n.text("Preview text from \(attachment.name)"))
                                    .disabled(busy)
                            }
                        }
                    }
                    if let attachmentPreview {
                        Divider()
                        Text(verbatim: attachmentPreview.name)
                            .desktopUIFont(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L10n.text("Close text preview")) { self.attachmentPreview = nil }
                        Text(verbatim: attachmentPreview.text)
                            .desktopUIFont(.caption, design: .monospaced)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .textSelection(.enabled)
            if let error { Text(L10n.error(error)).foregroundStyle(.orange).textSelection(.enabled) }
        } actions: {
            if let account, account.allowArchive {
                Button(L10n.text("Prepare archive request")) { Task { await prepareArchive(account) } }
                    .disabled(busy)
            }
            Button(L10n.text("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
                .disabled(busy)
        }
    }

    private func attachmentDetails(_ attachment: ToolkitMailAttachment) -> String {
        let size = attachment.byteCount.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        return [attachment.contentType, size, attachment.isInline ? L10n.text("Inline") : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func preview(index: Int, key: String, account: ToolkitMailAccount) async {
        guard !busy else { return }
        busy = true
        error = nil
        attachmentPreview = nil
        defer { busy = false }
        do {
            attachmentPreview = try await workspace.toolkitPost(
                ["mail", "accounts", account.id, "messages", message.id, "attachments", "preview"],
                body: ToolkitMailAttachmentPreviewRequest(index: index, previewKey: key)
            )
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func prepareArchive(_ account: ToolkitMailAccount) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let archive: ToolkitMailArchive = try await workspace.toolkitPost(
                ["mail", "archives"],
                body: ToolkitMailArchiveRequest(id: archiveID, accountID: account.id, messageID: message.id)
            )
            onPrepared(archive)
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ToolkitMailArchiveReviewSheet: View {
    let workspace: Workspace
    @ViewState var archive: ToolkitMailArchive
    let onUpdated: (ToolkitMailArchive) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var isWorking = false
    @ViewState private var error: String?

    var body: some View {
        SettingsFormSheet(title: L10n.text("Archive mail"), idealWidth: 520) {
            SettingsDetail(L10n.text("Account"), value: archive.accountAddress)
            SettingsDetail(L10n.text("Message sender"), value: archive.from)
            SettingsDetail(L10n.text("Subject"), value: archive.subject)
            SettingsDetail(L10n.text("Status"), value: archive.status.title)
            if let error = error ?? archive.error {
                Text(L10n.error(error)).foregroundStyle(.orange).textSelection(.enabled)
            }
        } actions: {
            Button(L10n.text("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            if archive.status == .awaitingConfirmation && archive.requestedByDeviceID == workspace.deviceID {
                Button(L10n.text("Decline"), role: .destructive) { Task { await decide(approved: false) } }
                Button(L10n.text("Confirm and archive")) { Task { await decide(approved: true) } }
                    .buttonStyle(.desktopFlatProminent)
            }
        }
        .disabled(isWorking)
        .textSelection(.enabled)
    }

    private func decide(approved: Bool) async {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            let updated: ToolkitMailArchive = try await workspace.toolkitPost(
                ["mail", "archives", archive.id.uuidString, "decision"], body: ToolkitMailDecision(approved: approved)
            )
            archive = updated
            onUpdated(updated)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            if let list: [ToolkitMailArchive] = try? await workspace.toolkitGet(["mail", "archives"]),
               let updated = list.first(where: { $0.id == archive.id }) {
                archive = updated
                onUpdated(updated)
            }
        }
    }
}

private extension ToolkitMailArchiveStatus {
    var title: String {
        switch self {
        case .awaitingConfirmation: L10n.text("Awaiting confirmation")
        case .archiving: L10n.text("Archiving")
        case .archived: L10n.text("Archived")
        case .declined: L10n.text("Declined")
        case .interrupted: L10n.text("Outcome unknown")
        }
    }
}

private struct ToolkitMailComposeSheet: View {
    let workspace: Workspace
    let account: ToolkitMailAccount
    let onCreated: (ToolkitMailDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var recipients = ""
    @ViewState private var subject = ""
    @ViewState private var message = ""
    @ViewState private var lastRequest: ToolkitMailDraftRequest?
    @ViewState private var busy = false
    @ViewState private var error: String?

    private var addresses: [String] {
        recipients.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
    }

    var body: some View {
        SettingsFormSheet(title: L10n.text("Create mail draft"), idealWidth: 540) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsDetail(L10n.text("From"), value: account.address)
                SettingsField(L10n.text("To (comma-separated addresses)")) {
                    TextField("", text: $recipients)
                }
                SettingsField(L10n.text("Subject")) {
                    TextField("", text: $subject)
                }
                SettingsField(L10n.text("Message")) {
                    TextField("", text: $message, axis: .vertical).lineLimit(5...12)
                }
            }
            .disabled(busy)
            if let error { Text(L10n.error(error)).foregroundStyle(.orange).textSelection(.enabled) }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            Button(L10n.text("Save for review")) { Task { await save() } }
                .buttonStyle(.desktopFlatProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(addresses.isEmpty || subject.trimmed.isEmpty || message.trimmed.isEmpty || busy)
        }
    }

    private func save() async {
        guard !busy else { return }
        let candidate = ToolkitMailDraftRequest(
            id: lastRequest?.id ?? UUID(), accountID: account.id, to: addresses, subject: subject.trimmed, body: message
        )
        let request = lastRequest == candidate ? candidate : ToolkitMailDraftRequest(
            accountID: candidate.accountID, to: candidate.to, subject: candidate.subject, body: candidate.body
        )
        lastRequest = request
        busy = true
        error = nil
        defer { busy = false }
        do {
            let draft: ToolkitMailDraft = try await workspace.toolkitPost(["mail", "drafts"], body: request)
            onCreated(draft)
            dismiss()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ToolkitMailReviewSheet: View {
    let workspace: Workspace
    @ViewState var draft: ToolkitMailDraft
    let onUpdated: (ToolkitMailDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        SettingsFormSheet(title: L10n.text("Mail draft"), idealWidth: 570) {
            SettingsDetail(L10n.text("From"), value: draft.accountAddress)
            SettingsDetail(L10n.text("To"), value: draft.to.joined(separator: ", "))
            SettingsDetail(L10n.text("Subject"), value: draft.subject)
            SettingsDetail(L10n.text("Status"), value: draft.status.title)
            Text(draft.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let error { Text(L10n.error(error)).foregroundStyle(.orange).textSelection(.enabled) }
            if draft.status == .interrupted {
                Text(L10n.text("Check the provider’s Sent folder before creating another copy."))
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
            }
        } actions: {
            Button(L10n.text("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            if draft.status == .awaitingConfirmation && draft.requestedByDeviceID == workspace.deviceID {
                Button(L10n.text("Decline"), role: .destructive) { Task { await decide(approved: false) } }
                Button(L10n.text("Confirm and send")) { Task { await decide(approved: true) } }
                    .buttonStyle(.desktopFlatProminent)
            }
        }
        .disabled(busy)
        .textSelection(.enabled)
    }

    private func decide(approved: Bool) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let updated: ToolkitMailDraft = try await workspace.toolkitPost(
                ["mail", "drafts", draft.id.uuidString, "decision"], body: ToolkitMailDecision(approved: approved)
            )
            draft = updated
            onUpdated(updated)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            if let list: [ToolkitMailDraft] = try? await workspace.toolkitGet(["mail", "drafts"]),
               let updated = list.first(where: { $0.id == draft.id }) {
                draft = updated
                onUpdated(updated)
            }
        }
    }
}

private extension ToolkitMailDraftStatus {
    var title: String {
        switch self {
        case .awaitingConfirmation: L10n.text("Awaiting confirmation")
        case .sending: L10n.text("Sending")
        case .submitted: L10n.text("Submitted to provider")
        case .declined: L10n.text("Declined")
        case .interrupted: L10n.text("Outcome unknown")
        }
    }
}
