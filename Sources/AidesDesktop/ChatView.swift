import AidesCore
import SwiftUI

struct ChatView: View {
    @Environment(\.colorScheme) private var colorScheme
    let workspace: Workspace
    let conversation: Conversation
    @Binding var draft: String
    @Binding var draftAttachments: [ChatFileAttachment]

    @Environment(\.desktopTypography) private var typography

    private let conversationWidth: CGFloat = 736

    @ViewState private var showsFilesMenu = false
    @ViewState private var isPickingFiles = false
    @ViewState private var showsArchive = false
    @ViewState private var showsPreference = false
    @ViewState private var followsLatestReply = true
    @ViewState private var isScrollingManually = false

    private var availableModels: [ModelProfile] {
        workspace.state.conversationModels
    }

    private var selectedModel: ModelProfile? {
        availableModels.first { $0.id == conversation.modelID }
    }

    private var pendingReply: WorkItem? {
        workspace.state.tasks.first {
            $0.threadID == conversation.id && $0.kind == .conversation && [.queued, .running].contains($0.status)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            conversationHeader
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            Divider()

            if conversation.messages.isEmpty && conversation.archivedAt == nil {
                Spacer()
                composerArea
                Spacer()
            } else {
                timeline
            }

            if let archivedAt = conversation.archivedAt {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("Archived \(archivedAt.formatted(.dateTime.year().month(.abbreviated).day().locale(L10n.locale)))"))
                        .desktopUIFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                    if let report = conversation.report, !report.isEmpty {
                        ScrollView {
                            Text(report)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 110)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            } else if !conversation.messages.isEmpty {
                composerArea
            }
        }
        .sheet(isPresented: $showsArchive) {
            ArchiveConversationSheet(workspace: workspace, conversation: conversation)
        }
        .sheet(isPresented: $showsPreference) {
            ReplyPreferenceSheet(workspace: workspace)
        }
    }

    private var conversationHeader: some View {
        HStack(spacing: 12) {
            Text(chatTitle(conversation))
                .desktopUIFont(.headline)
                .lineLimit(1)
                .help(chatTitle(conversation))
            Spacer(minLength: 4)
            Menu {
                if conversation.archivedAt == nil {
                    Button(L10n.text("Archive conversation")) { showsArchive = true }
                }
                Button(L10n.text("Reply preferences…")) { showsPreference = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .help(L10n.text("Conversation options"))
            .accessibilityLabel(L10n.text("Conversation options"))
        }
    }

    private var timeline: some View {
        let preview = workspace.replyPreview(for: conversation.id)
        let hasPreview = preview.map { draft in
            conversation.messages.contains { $0.id == draft.originMessageID } &&
                !conversation.messages.contains { $0.id == draft.id }
        } ?? false
        let isWaiting = preview == nil && pendingReply != nil
        let lastReply = workspace.state.tasks.last { $0.threadID == conversation.id && $0.kind == .conversation }
        var messages = conversation.messages
        if hasPreview, let preview {
            messages.append(Message(preview.text, role: .assistant, id: preview.id))
        }

        return ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 44) {
                        ForEach(messages) { message in
                            ChatMessageView(message: message, isPreview: hasPreview && message.id == preview?.id)
                        }
                        if isWaiting {
                            ThinkingIndicator()
                        }
                        if let task = lastReply, let error = task.error, [.waiting, .failed].contains(task.status) {
                            replyError(task, error: error)
                        }
                    }
                    Color.clear.frame(height: 1).id("conversation-end")
                }
                .frame(maxWidth: conversationWidth)
                .padding(.horizontal, 28)
                .padding(.vertical, 34)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                Self.isNearEnd(geometry)
            } action: { _, nearEnd in
                if isScrollingManually { followsLatestReply = nearEnd }
            }
            .onScrollPhaseChange { _, phase, context in
                switch phase {
                case .tracking, .interacting, .decelerating:
                    isScrollingManually = true
                case .idle:
                    if isScrollingManually { followsLatestReply = Self.isNearEnd(context.geometry) }
                    isScrollingManually = false
                default:
                    break
                }
            }
            .onChange(of: messages.last?.text) { _, _ in
                if followsLatestReply, !isScrollingManually {
                    scroll.scrollTo("conversation-end", anchor: .bottom)
                }
            }
        }
    }

    private static func isNearEnd(_ geometry: ScrollGeometry) -> Bool {
        geometry.contentSize.height - geometry.visibleRect.maxY < 44
    }

    private var composerArea: some View {
        VStack(spacing: 0) {
            if conversation.modelID != nil && selectedModel == nil {
                let legacy = workspace.state.models.contains { $0.id == conversation.modelID && $0.needsMLXReplacement }
                Label(legacy ? L10n.text("Choose an MLX model to replace the previous local model.") :
                    L10n.text("The selected model is unavailable. Choose another model before sending."),
                      systemImage: "exclamationmark.circle")
                    .desktopUIFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: conversationWidth, alignment: .leading)
                    .padding(.horizontal, DesktopSurface.pageInset)
                    .padding(.top, 8)
            }
            composer
        }
    }

    private var composer: some View {
        ChatComposerCard {
            if !draftAttachments.isEmpty {
                draftAttachmentList
            }
            if let attachmentWarning {
                Text(attachmentWarning)
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            let prompt = L10n.text("Message \(chatTitle(conversation))…")
            ChatComposerInput(text: $draft, placeholder: prompt, fontSize: typography.contentSize, send: sendDraft)
                .padding(.vertical, 4)
                .padding(.horizontal, 3)
            ViewThatFits(in: .horizontal) {
                HStack {
                    attachmentMenu
                    Spacer(minLength: 8)
                    modelPicker(compact: false)
                    sendButton
                }
                HStack {
                    attachmentMenu
                    Spacer(minLength: 8)
                    modelPicker(compact: true)
                    sendButton
                }
            }
            if selectedModel?.kind == .chatGPT {
                HStack(spacing: 8) {
                    Text(L10n.text("Using ChatGPT plan")).foregroundStyle(.secondary)
                    Link(L10n.text("Manage usage"), destination: ChatGPTLinks.usage)
                }
                .desktopUIFont(.caption)
            }
        }
    }

    private func modelPicker(compact: Bool) -> some View {
        let title = selectedModel?.name ?? L10n.text("Choose model")
        return Menu {
            if availableModels.isEmpty {
                Text(L10n.text("Add a model in Settings"))
            }
            modelChoices(L10n.text("Local"), models: availableModels.filter { $0.kind.isLocal })
            cloudModelChoices
        } label: {
            if compact {
                Label(title, systemImage: "cpu").labelStyle(.iconOnly)
            } else {
                Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 218)
            }
        }
        .fixedSize(horizontal: compact, vertical: true)
        .help(selectedModel.map { "\($0.name) · \(workspace.state.billingLabel(for: $0))" } ?? L10n.text("Choose a model before sending"))
        .accessibilityLabel(L10n.text("Conversation model"))
        .accessibilityValue(selectedModel.map { L10n.text("\($0.name), \(workspace.state.billingLabel(for: $0))") } ?? L10n.text("Not selected"))
        .disabled(workspace.isWorking)
    }

    private var cloudModelChoices: some View {
        let groups = Dictionary(grouping: availableModels.filter { !$0.kind.isLocal }, by: { workspace.state.billingLabel(for: $0) })
        return ForEach(groups.keys.sorted(), id: \.self) { label in
            modelChoices(label, models: groups[label] ?? [])
        }
    }

    @ViewBuilder
    private func modelChoices(_ title: String, models: [ModelProfile]) -> some View {
        if !models.isEmpty {
            Section(title) {
                ForEach(models) { model in
                    Button {
                        Task { await workspace.selectModel(model.id, in: conversation.id) }
                    } label: {
                        if model.id == selectedModel?.id {
                            Label(model.name, systemImage: "checkmark")
                        } else {
                            Text(model.name)
                        }
                    }
                }
            }
        }
    }

    private func replyError(_ task: WorkItem, error: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.error(error)).foregroundStyle(.secondary)
            if workspace.state.models.contains(where: { $0.id == task.modelID && $0.kind == .chatGPT }) {
                Link(L10n.text("Manage ChatGPT plan usage"), destination: ChatGPTLinks.usage)
            }
            if task.status == .waiting, conversation.archivedAt == nil {
                if workspace.state.models.contains(where: { $0.id == task.modelID && $0.needsMLXReplacement }) {
                    let models = workspace.state.models.filter(\.supportsLocalFiles)
                    Menu(L10n.text("Choose MLX model")) {
                        if models.isEmpty { Text(L10n.text("Download a local model in Settings first.")) }
                        ForEach(models) { model in
                            Button(model.name) {
                                Task { await workspace.rebindReplyModel(task.id, to: model.id) }
                            }
                        }
                    }
                    .disabled(workspace.isWorking)
                } else {
                    Button(L10n.text("Retry reply")) { Task { await workspace.resume(task.id) } }
                        .disabled(workspace.isWorking)
                }
            }
        }
        .desktopUIFont(.callout)
    }

    private var sendButton: some View {
        let canAct = pendingReply == nil ? canSendDraft : !workspace.isWorking
        let title = pendingReply == nil ? L10n.text("Send") : L10n.text("Stop reply")
        return Button {
            if let reply = pendingReply {
                Task { await workspace.cancel(reply.id) }
            } else {
                sendDraft()
            }
        } label: {
            Image(systemName: pendingReply == nil ? "paperplane.fill" : "stop.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(canAct ? DesktopSurface.accentLabel(in: colorScheme) : Color.secondary)
                .frame(width: 32, height: 32)
                .background(canAct ? Color.accentColor : Color.secondary.opacity(0.14), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!canAct)
    }

    private var attachmentMenu: some View {
        Button { showsFilesMenu.toggle() } label: {
            Image(systemName: "plus")
                .desktopUIFont(.headline, weight: .medium)
                .frame(width: 30, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(L10n.text("Add images or files"))
        .accessibilityLabel(L10n.text("Add images or files"))
        .disabled(workspace.isWorking || isPickingFiles)
        .popover(isPresented: $showsFilesMenu, arrowEdge: .bottom) {
            Button {
                showsFilesMenu = false
                Task { await pickFiles() }
            } label: {
                Label(L10n.text("Images and Files"), systemImage: "paperclip")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(10)
            .frame(minWidth: 180)
            .disabled(!canPickFiles)
            .help(L10n.text("Choose local images or files"))
        }
    }

    private var canPickFiles: Bool {
        selectedModel?.supportsLocalFiles == true
    }

    private var attachmentWarning: String? {
        guard !draftAttachments.isEmpty else { return nil }
        guard canPickFiles else { return L10n.text("Choose an available local model to send attachments.") }
        if draftAttachments.contains(where: { $0.image != nil }), selectedModel?.acceptsLocalImages != true {
            return L10n.text("Choose a local model with image input to send pictures.")
        }
        return nil
    }

    private var draftAttachmentList: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draftAttachments) { attachment in
                    HStack(spacing: 6) {
                        Label(attachment.name, systemImage: attachment.label.icon)
                            .lineLimit(1)
                        Button {
                            draftAttachments.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.plain)
                        .help(L10n.text("Remove \(attachment.name)"))
                        .accessibilityLabel(L10n.text("Remove \(attachment.name)"))
                        .disabled(workspace.isWorking || isPickingFiles)
                    }
                    .desktopUIFont(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func pickFiles() async {
        guard canPickFiles, !isPickingFiles else { return }
        isPickingFiles = true
        defer { isPickingFiles = false }
        do {
            if let selected = try await ChatFilePicker.select(
                keeping: draftAttachments, supportsImages: selectedModel?.acceptsLocalImages == true
            ) {
                draftAttachments = selected
            }
        } catch {
            workspace.error = error.localizedDescription
        }
    }

    private var canSendDraft: Bool {
        workspace.isConnected && !workspace.isConnectionBusy && workspace.connectionError == nil &&
            !workspace.isWorking && pendingReply == nil && !isPickingFiles && !draft.trimmed.isEmpty &&
            selectedModel != nil && attachmentWarning == nil
    }

    private func sendDraft() {
        guard canSendDraft, let selectedModel else { return }
        let original = draft
        let message = original.trimmed
        let attachments = draftAttachments
        let conversationID = conversation.id
        Task {
            if await workspace.send(
                message, in: conversationID, modelID: selectedModel.id, approveCloud: !selectedModel.kind.isLocal,
                attachments: attachments
            ) {
                if draft == original { draft = "" }
                if draftAttachments.map(\.id) == attachments.map(\.id) { draftAttachments = [] }
            }
        }
    }
}

struct ChatComposerCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .trailing, spacing: 10, content: content)
            .padding(12)
            .background(.background, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.separator, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: 736)
            .padding(.horizontal, 28)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
    }
}

private struct ThinkingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if reduceMotion {
                Text(L10n.text("Thinking")).foregroundStyle(.secondary)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let sweep = timeline.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1.8) / 1.8
                    let center = sweep * 1.7 - 0.35
                    let gray = Color(white: colorScheme == .dark ? 0.62 : 0.47)
                    Text(L10n.text("Thinking"))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [gray, Color(white: 0.95), gray],
                                startPoint: UnitPoint(x: center - 0.32, y: 0.5),
                                endPoint: UnitPoint(x: center + 0.32, y: 0.5)
                            )
                        )
                }
            }
        }
        .desktopUIFont(.callout, weight: .medium)
    }
}

private struct ChatMessageView: View {
    let message: Message
    let isPreview: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.desktopTypography) private var typography

    var body: some View {
        Group {
            if message.isUser {
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: 38)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(message.text)
                            .font(.system(size: typography.contentSize))
                            .lineSpacing(5)
                            .textSelection(.enabled)
                        if let attachments = message.attachments {
                            ForEach(attachments) { attachment in
                                Label(attachment.name, systemImage: attachment.icon)
                                    .desktopUIFont(.caption)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11 + 1 / displayScale)
                    .foregroundStyle(colorScheme == .dark ? Color(red: 0.86, green: 0.96, blue: 0.89) : Color(red: 0.09, green: 0.22, blue: 0.15))
                    .background(
                        colorScheme == .dark ? Color(red: 0.13, green: 0.25, blue: 0.20) : Color(red: 0.85, green: 0.95, blue: 0.89),
                        in: .rect(cornerRadius: 20)
                    )
                    .frame(maxWidth: 514, alignment: .trailing)
                }
            } else if message.role == .assistant {
                ChatMarkdownView(source: message.text, bodySize: typography.contentSize, codeSize: typography.codeSize)
            } else {
                Text(systemMessageText)
                    .desktopUIFont(.body)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .help(isPreview ? L10n.text("Receiving a reply") : message.createdAt.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(L10n.locale)))
    }

    private var systemMessageText: String {
        let text = message.text
        if text.hasPrefix("Scheduled: ") {
            return L10n.text("Scheduled: \(text.dropFirst("Scheduled: ".count))")
        }
        if text.hasPrefix("Computer Use: ") {
            return L10n.text("Computer Use: \(text.dropFirst("Computer Use: ".count))")
        }
        guard message.notificationKind == .sourceUpdate else { return text }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let header = lines.first,
              header.hasPrefix("["), header.hasSuffix(" file changes"),
              let separator = header.range(of: "] ", options: .backwards),
              let count = Int(header[separator.upperBound...].dropLast(" file changes".count)) else {
            return L10n.lookup(text)
        }
        let project = header[header.index(after: header.startIndex)..<separator.lowerBound]
        let summary = L10n.text("[\(project)] \(count) file changes")
        let changes = lines.dropFirst().map { line -> String in
            if line.hasPrefix("Added: ") { return L10n.text("Added: \(line.dropFirst("Added: ".count))") }
            if line.hasPrefix("Changed: ") { return L10n.text("Changed: \(line.dropFirst("Changed: ".count))") }
            if line.hasPrefix("Removed: ") { return L10n.text("Removed: \(line.dropFirst("Removed: ".count))") }
            return String(line)
        }
        return ([summary] + changes).joined(separator: "\n")
    }
}

struct NewConversationSheet: View {
    let workspace: Workspace
    let onCreated: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeading(L10n.text("New conversation"))
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text("Title")).desktopUIFont(.callout, weight: .medium)
                TextField(L10n.text("Title"), text: $title)
                    .labelsHidden()
                    .accessibilityLabel(L10n.text("Title"))
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("Create")) {
                    Task {
                        if let id = await workspace.createConversation(title.trimmed) {
                            dismiss()
                            onCreated(id)
                        }
                    }
                }
                .buttonStyle(.desktopFlatProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmed.isEmpty || workspace.isWorking)
            }
        }
        .padding(22)
        .frame(width: 415)
    }
}

private struct ArchiveConversationSheet: View {
    let workspace: Workspace
    let conversation: Conversation

    @Environment(\.dismiss) private var dismiss
    @ViewState private var report = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeading(L10n.text("Archive conversation"), description: L10n.text("Record the outcome and any work still outstanding."))
            TextField(L10n.text("Short report"), text: $report, axis: .vertical)
                .lineLimit(3...7)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("Archive")) {
                    Task {
                        if await workspace.archive(conversation.id, report: report.trimmed) { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(report.trimmed.isEmpty || workspace.isWorking)
            }
        }
        .padding(22)
        .frame(width: 455)
    }
}

private struct ReplyPreferenceSheet: View {
    let workspace: Workspace

    @Environment(\.dismiss) private var dismiss
    @ViewState private var preference = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeading(L10n.text("Reply preferences"), description: L10n.text("Apply to future replies in every conversation."))
            TextField(L10n.text("Global reply preference"), text: $preference, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
            if let error = workspace.error {
                Text(L10n.error(error)).desktopUIFont(.callout).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text("Save")) {
                    Task {
                        if await workspace.saveReplyPreference(preference.trimmed) { dismiss() }
                    }
                }
                .buttonStyle(.desktopFlatProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(workspace.isWorking || preference == workspace.state.settings.preference)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear { preference = workspace.state.settings.preference }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}


private extension ChatAttachmentLabel {
    var icon: String {
        if isImage == true { return "photo" }
        return kind == .folder ? "folder" : "doc"
    }
}
