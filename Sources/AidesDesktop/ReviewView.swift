import AidesCore
import SwiftUI

struct NewReviewSheet: View {
    let workspace: Workspace
    var threadID: UUID? = nil
    var projectID: UUID? = nil
    let onCreated: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var title = ""
    @ViewState private var instruction = ""
    @ViewState private var modelIDs = Set<UUID>()

    var body: some View {
        WorkFormSheet(L10n.text("Review a complex task"), description: L10n.text("Each selected model interprets the same task independently. Compare its assumptions before assigning the work.")) {
            TextField(L10n.text("Title"), text: $title)
            TextField(L10n.text("Task instructions"), text: $instruction, axis: .vertical)
                .lineLimit(3...7)
            Section(L10n.text("Select two to four models")) {
                ForEach(workspace.state.workerModels) { model in
                    Toggle(isOn: Binding(
                        get: { modelIDs.contains(model.id) },
                        set: { selected in
                            if selected {
                                modelIDs.insert(model.id)
                            } else {
                                modelIDs.remove(model.id)
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.name)
                            Text(model.kindLabel).desktopUIFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(modelIDs.count >= 4 && !modelIDs.contains(model.id))
                }
            }
            Text(L10n.text("Cloud models require approval before receiving the instructions."))
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
        } actions: {
            Button(L10n.text("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("Start review")) {
                Task {
                    let selected = workspace.state.workerModels.filter { modelIDs.contains($0.id) }.map(\.id)
                    if let id = await workspace.createReview(ReviewRequest(
                        title: title.trimmed, instruction: instruction.trimmed, modelIDs: selected,
                        threadID: threadID, projectID: projectID
                    )) {
                        dismiss()
                        onCreated(id)
                    }
                }
            }
            .buttonStyle(.desktopFlatProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(title.trimmed.isEmpty || instruction.trimmed.isEmpty || modelIDs.count < 2 || workspace.isWorking)
        }
    }
}

struct ReviewDetails: View {
    let workspace: Workspace
    let review: WorkItem

    @ViewState private var clarification = ""

    private var firstRound: [WorkItem] {
        workspace.state.tasks.filter { $0.parentID == review.id }
    }

    private var followUp: [WorkItem] {
        let initialIDs = Set(firstRound.map(\.id))
        return workspace.state.tasks.filter { $0.parentID.map(initialIDs.contains) == true }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(review.instruction)
                .desktopUIFont(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Divider()
            round(L10n.text("Independent interpretations"), tasks: firstRound)
            if !followUp.isEmpty {
                Divider()
                round(L10n.text("After clarification"), tasks: followUp)
            }
            if review.status == .waiting && followUp.isEmpty {
                Divider()
                if firstRound.contains(where: { $0.status == .completed && $0.result?.trimmed.isEmpty == false }) {
                    TextField(L10n.text("Clarification"), text: $clarification, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.roundedBorder)
                    Button(L10n.text("Send clarification")) {
                        Task {
                            if await workspace.clarifyReview(review.id, clarification: clarification.trimmed) {
                                clarification = ""
                            }
                        }
                    }
                    .buttonStyle(.desktopFlatProminent)
                    .disabled(clarification.trimmed.isEmpty || workspace.isWorking)
                }
                Button(L10n.text("Finish review")) { Task { await workspace.finishReview(review.id) } }
                    .disabled(workspace.isWorking)
            }
        }
    }

    private func round(_ name: String, tasks: [WorkItem]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(name).desktopUIFont(.headline)
            ForEach(tasks) { task in
                VStack(alignment: .leading, spacing: 8) {
                    Text(workspace.state.models.first { $0.id == task.modelID }?.name ?? workerTitle(task))
                        .desktopUIFont(.callout, weight: .medium)
                        .fixedSize(horizontal: false, vertical: true)
                    TaskStatusView(task: task)
                    if task.status == .waitingApproval {
                        ApprovalDetails(workspace: workspace, task: task)
                    }
                    if let error = task.error {
                        Text(L10n.error(error))
                            .desktopUIFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let result = task.result, !result.isEmpty {
                        Text(result)
                            .desktopUIFont(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if task.status == .waiting {
                        Button(L10n.text("Resume run")) { Task { await workspace.resume(task.id) } }
                            .disabled(workspace.isWorking)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 8))
            }
        }
    }
}

struct ApprovalDetails: View {
    let workspace: Workspace
    let task: WorkItem
    var includesFiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text("Cloud approval")).desktopUIFont(.headline)
            if let provider = workspace.state.models.first(where: { $0.id == task.modelID }) {
                WorkField(label: L10n.text("Provider"), value: provider.kindLabel)
            }
            if let project = workspace.state.projects.first(where: { $0.id == task.projectID }) {
                WorkField(label: L10n.text("Project"), value: project.name)
            }
            Text(includesFiles ? L10n.text("The following instructions and the listed file contents will be sent to the provider.") : L10n.text("The following task instructions will be sent to the provider."))
                .desktopUIFont(.caption)
                .foregroundStyle(.secondary)
            Text(task.instruction)
                .desktopUIFont(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let memories = task.sharedMemories, !memories.isEmpty {
                Text(L10n.text("Saved information to send")).desktopUIFont(.callout, weight: .semibold)
                ForEach(memories) { memory in
                    WorkField(label: memory.key, value: memory.value)
                }
            }
            HStack {
                Button(L10n.text("Deny")) { Task { await workspace.approve(task.id, approved: false) } }
                Button(L10n.text("Allow run")) { Task { await workspace.approve(task.id, approved: true) } }
                    .buttonStyle(.desktopFlatProminent)
            }
            .disabled(workspace.isWorking)
        }
    }
}
