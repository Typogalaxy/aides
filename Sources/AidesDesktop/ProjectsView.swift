import AidesCore
import SwiftUI

struct ProjectsView: View {
    let workspace: Workspace
    @Binding var selection: UUID?
    let showConversation: (UUID) -> Void
    let showWorker: (UUID) -> Void

    @ViewState private var showsProject = false
    @ViewState private var conversationProject: Project?
    @ViewState private var proposalProject: Project?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkRow {
                PageHeading(L10n.text("Projects"), description: L10n.text("Long-running work and its conversations."))
            } actions: {
                Button {
                    showsProject = true
                } label: {
                    Label(L10n.text("New project"), systemImage: "plus")
                }
                .buttonStyle(.desktopFlatProminent)
            }
            .padding(DesktopSurface.pageInset)
            Divider()
            if workspace.state.projects.isEmpty {
                ContentUnavailableView(L10n.text("No projects"), systemImage: "folder", description: Text(L10n.text("Create a project to keep related work together.")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    if geometry.size.width >= 585 {
                        HStack(spacing: 0) {
                            List(workspace.state.projects, selection: $selection) { project in
                                Label(project.name, systemImage: "folder")
                                    .lineLimit(2)
                                    .help(project.name)
                                    .tag(project.id)
                            }
                            .listStyle(.sidebar)
                            .frame(width: 190)
                            Divider()
                            selectedProject
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Menu {
                                ForEach(workspace.state.projects) { project in
                                    Button {
                                        selection = project.id
                                    } label: {
                                        if project.id == selection {
                                            Label(project.name, systemImage: "checkmark")
                                        } else {
                                            Text(project.name)
                                        }
                                    }
                                }
                            } label: {
                                Label(L10n.text("Choose project"), systemImage: "folder")
                            }
                            .fixedSize()
                            .padding(.horizontal, DesktopSurface.pageInset)
                            .padding(.vertical, 10)
                            Divider()
                            selectedProject
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .onChange(of: workspace.state.projects.map(\.id), initial: true) { _, ids in
            if let selection, ids.contains(selection) { return }
            selection = ids.first
        }
        .sheet(isPresented: $showsProject) {
            NewProjectSheet(workspace: workspace) { selection = $0 }
        }
        .sheet(item: $conversationProject) { project in
            NewConversationSheet(workspace: workspace, defaultProjectID: project.id, onCreated: showConversation)
        }
        .sheet(item: $proposalProject) { project in
            NewCodeProposalSheet(workspace: workspace, project: project, onCreated: showWorker)
        }
    }

    @ViewBuilder
    private var selectedProject: some View {
        if let project = workspace.state.projects.first(where: { $0.id == selection }) {
            details(project)
        } else {
            ContentUnavailableView(L10n.text("Select a project"), systemImage: "folder")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func details(_ project: Project) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                PageHeading(project.name, description: L10n.text("Created \(project.createdAt.formatted(.dateTime.year().month(.abbreviated).day().locale(L10n.locale)))"))
                if let directory = project.directory {
                    WorkField(label: L10n.text("Server directory"), value: directory, monospaced: true)
                    WorkRow {
                        Toggle(L10n.text("Watch directory"), isOn: Binding(
                            get: { project.watching == true },
                            set: { enabled in Task { await workspace.setProjectWatching(project.id, enabled: enabled) } }
                        ))
                        .disabled(workspace.isWorking)
                    } actions: {
                        Button(L10n.text("Propose code changes…")) { proposalProject = project }
                            .disabled(workspace.state.workerModels.isEmpty)
                    }
                }
                Divider()
                WorkRow {
                    Text(L10n.text("Project conversations")).desktopUIFont(.headline)
                } actions: {
                    Button(L10n.text("New conversation")) { conversationProject = project }
                }
                let threads = workspace.state.threads.filter { $0.projectID == project.id }
                if threads.isEmpty {
                    Text(L10n.text("No conversations yet.")).foregroundStyle(.secondary)
                }
                ForEach(threads) { conversation in
                    Button {
                        showConversation(conversation.id)
                    } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(chatTitle(conversation), systemImage: conversation.icon)
                                    .lineLimit(3)
                                if conversation.archivedAt != nil {
                                    Text(L10n.text("Archived")).desktopUIFont(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .help(chatTitle(conversation))
                        .padding(11)
                        .background(.quaternary.opacity(0.27), in: .rect(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(DesktopSurface.pageInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct NewProjectSheet: View {
    let workspace: Workspace
    let onCreated: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var name = ""
    @ViewState private var directory = ""

    var body: some View {
        WorkFormSheet(L10n.text("New project")) {
            TextField(L10n.text("Name"), text: $name)
            TextField(L10n.text("Server directory (optional)"), text: $directory)
            Text(L10n.text("Use an existing absolute path on the server Mac."))
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Create")) {
                Task {
                    if let id = await workspace.createProject(name.trimmed, directory: directory.trimmed.isEmpty ? nil : directory.trimmed) {
                        dismiss()
                        onCreated(id)
                    }
                }
            }
            .buttonStyle(.desktopFlatProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(name.trimmed.isEmpty || workspace.isWorking)
        }
    }
}
