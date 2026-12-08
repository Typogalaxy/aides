import AppKit
import SwiftUI

struct DeviceFilesView: View {
    let workspace: Workspace

    @ViewState private var pickedFolder: DirectorySelection?
    @ViewState private var selectedGrant: DeviceFileGrant?
    @ViewState private var revoking: DeviceFileGrant?

    private var relay: DeviceFileRelay { workspace.fileRelay }

    var body: some View {
        Form {
            if let request = relay.pendingMove {
                Section(L10n.text("File change requested on this Mac")) { pendingMove(request) }
            }
            if let error = relay.error {
                Section {
                    Label(L10n.error(error), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }
            Section(L10n.text("File and folder access")) {
                HStack {
                    Button(L10n.text("Share local folder…")) { chooseFolder() }
                    Button(L10n.text("Refresh")) { Task { await relay.refresh() } }
                }
                ForEach(relay.manifest.grants) { grant in
                    WorkRow {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(grant.name)
                                .desktopUIFont(.body, weight: .medium)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(deviceName(grant.deviceID)) · \(accessLabel(grant))")
                                .desktopUIFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } actions: {
                        HStack(spacing: 8) {
                            Button(L10n.text("File action…")) { selectedGrant = grant }
                            if grant.deviceID == workspace.deviceID {
                                Button(L10n.text("Revoke"), role: .destructive) { revoking = grant }
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
                if relay.manifest.grants.isEmpty {
                    Text(L10n.text("Share a specific folder to request file operations from paired Macs."))
                        .desktopUIFont(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section(L10n.text("File requests")) {
                if relay.manifest.jobs.isEmpty {
                    Text(L10n.text("No requests yet.")).foregroundStyle(.secondary)
                }
                ForEach(relay.manifest.jobs.reversed()) { request in
                    VStack(alignment: .leading, spacing: 5) {
                        WorkRow {
                            Text(L10n.lookup(request.operation.title)).desktopUIFont(.body, weight: .medium)
                        } actions: {
                            Text(L10n.lookup(request.status.capitalized)).desktopUIFont(.caption).foregroundStyle(.secondary)
                        }
                        Text("\(deviceName(request.deviceID)) · \(request.grantName) / \(request.path)")
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        if let destination = request.destination {
                            WorkField(label: L10n.text("Destination"), value: destination, monospaced: true)
                        }
                        if let result = request.result {
                            DisclosureGroup(L10n.text("Result")) {
                                ScrollView {
                                    Text(request.operation == .read || request.operation == .list ? result : L10n.lookup(result))
                                        .desktopUIFont(.caption, design: .monospaced)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 240)
                            }
                        }
                        if let error = request.error {
                            Text(L10n.error(error)).desktopUIFont(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 3)
                }
                Text(L10n.text("Aides must be open on the target Mac to handle these requests."))
                    .desktopUIFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await relay.refresh() }
        .sheet(item: $pickedFolder) { picked in
            ShareFolderSheet(relay: relay, folder: picked.url)
        }
        .sheet(item: $selectedGrant) { grant in
            FileJobSheet(relay: relay, grant: grant)
        }
        .confirmationDialog(L10n.text("Revoke folder access?"), isPresented: Binding(
            get: { revoking != nil },
            set: { if !$0 { revoking = nil } }
        ), presenting: revoking) { grant in
            Button(L10n.text("Revoke"), role: .destructive) { Task { await relay.revoke(grant) } }
        } message: { grant in
            Text(grant.name)
        }
    }

    private func deviceName(_ id: UUID) -> String {
        if id == workspace.deviceID { return L10n.text("This Mac") }
        return workspace.state.devices.first { $0.id == id }?.name ?? L10n.text("Paired Mac")
    }

    private func accessLabel(_ grant: DeviceFileGrant) -> String {
        var labels = [L10n.text("Read")]
        if grant.allowMoves { labels.append(L10n.text("move")) }
        if grant.allowWrites == true { labels.append(L10n.text("write")) }
        return labels.joined(separator: " · ")
    }

    private func reviewText(_ label: String, _ text: String) -> some View {
        DisclosureGroup(label) {
            ScrollView {
                Text(text.isEmpty ? L10n.text("(Empty)") : text)
                    .desktopCodeFont()
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120)
        }
    }

    private func pendingMove(_ request: DeviceFileJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WorkField(label: L10n.text("Folder"), value: request.grantName)
            WorkField(label: L10n.text("Path"), value: request.path, monospaced: true)
            if let destination = request.destination {
                WorkField(label: L10n.text("Destination"), value: destination, monospaced: true)
            }
            if let expected = request.expectedText { reviewText(L10n.text("Expected text"), expected) }
            if let text = request.text { reviewText(L10n.text("New text"), text) }
            HStack {
                Button(L10n.text("Decline")) { Task { await relay.respondToMove(request.id, approved: false) } }
                Button(L10n.lookup(request.operation.title)) { Task { await relay.respondToMove(request.id, approved: true) } }
                    .buttonStyle(.desktopFlatProminent)
            }
            .disabled(relay.isWorking)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.text("Choose folder")
        panel.begin { response in
            if response == .OK, let url = panel.url {
                pickedFolder = DirectorySelection(url: url)
            }
        }
    }
}

private struct DirectorySelection: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ShareFolderSheet: View {
    let relay: DeviceFileRelay
    let folder: URL
    @Environment(\.dismiss) private var dismiss
    @ViewState private var name = ""
    @ViewState private var allowMoves = false
    @ViewState private var allowWrites = false

    var body: some View {
        WorkFormSheet(L10n.text("Share a local folder")) {
            WorkField(label: L10n.text("Local directory"), value: folder.path, monospaced: true)
            TextField(L10n.text("Name on other Macs"), text: $name)
            Toggle(L10n.text("Allow move requests"), isOn: $allowMoves)
            Toggle(L10n.text("Allow text write requests"), isOn: $allowWrites)
            Text(L10n.text("Paired devices can list the directory or request text files. File changes require approval on this Mac. The folder’s local path stays on this Mac."))
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
            if let error = relay.error {
                Text(L10n.error(error)).desktopUIFont(.callout).foregroundStyle(.orange)
            }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Share folder")) {
                Task {
                    if await relay.grantAccess(
                        to: folder, displayName: name.trimmed, allowMoves: allowMoves, allowWrites: allowWrites
                    ) { dismiss() }
                }
            }
            .buttonStyle(.desktopFlatProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(name.trimmed.isEmpty || relay.isWorking)
        }
        .onAppear { name = folder.lastPathComponent }
    }
}

private struct FileJobSheet: View {
    let relay: DeviceFileRelay
    let grant: DeviceFileGrant
    @Environment(\.dismiss) private var dismiss
    @ViewState private var operation = FileOperation.list
    @ViewState private var path = ""
    @ViewState private var destination = ""
    @ViewState private var text = ""
    @ViewState private var expectedText = ""
    @ViewState private var lastSubmission: (request: FileJobRequest, id: UUID)?

    private var operations: [FileOperation] {
        var actions: [FileOperation] = [.list, .read]
        if grant.allowMoves { actions.append(.move) }
        if grant.allowWrites == true { actions += [.create, .replace] }
        return actions
    }

    private var isValid: Bool {
        (operation == .list || !path.trimmed.isEmpty) &&
            (operation != .move || (!destination.trimmed.isEmpty && path.trimmed != destination.trimmed)) &&
            (!operation.writesText || (text.utf8.count <= 4_096 && expectedText.utf8.count <= 4_096))
    }

    var body: some View {
        WorkFormSheet(L10n.text("Request a file action")) {
            WorkField(label: L10n.text("Shared folder"), value: grant.name)
            Picker(L10n.text("Action"), selection: $operation) {
                ForEach(operations) { action in Text(L10n.lookup(action.title)).tag(action) }
            }
            TextField(operation == .list ? L10n.text("Relative path (optional)") : L10n.text("Relative path"), text: $path)
            if operation == .move {
                TextField(L10n.text("Destination relative path"), text: $destination)
            }
            if operation == .replace {
                TextField(L10n.text("Expected text"), text: $expectedText, axis: .vertical).lineLimit(2...5)
            }
            if operation.writesText {
                TextField(L10n.text("New text"), text: $text, axis: .vertical).lineLimit(2...5)
            }
            if let error = relay.error {
                Text(L10n.error(error)).desktopUIFont(.callout).foregroundStyle(.orange)
            }
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Send request")) {
                let request = FileJobRequest(
                    grantID: grant.id, operation: operation, path: path.trimmed,
                    destination: operation == .move ? destination.trimmed : nil,
                    text: operation.writesText ? text : nil,
                    expectedText: operation == .replace ? expectedText : nil
                )
                let invocationID = lastSubmission.flatMap { $0.request == request ? $0.id : nil } ?? UUID()
                lastSubmission = (request, invocationID)
                Task {
                    if await relay.submit(request, invocationID: invocationID) { dismiss() }
                }
            }
            .buttonStyle(.desktopFlatProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!isValid || relay.isWorking)
        }
    }
}
