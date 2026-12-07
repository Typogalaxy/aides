import AidesCore

enum LocalModelMigration {
    static let required = "Choose an MLX model to replace the previous local model."

    static func needsMigration(_ state: ServerState) -> Bool {
        let ids = Set(state.app.models.filter(\.needsMLXReplacement).map(\.id))
        return state.app.tasks.contains {
            $0.kind != .reminder && $0.kind != .review && !$0.status.isTerminal &&
                $0.modelID.map(ids.contains) == true && ($0.status != .waiting || $0.error != required)
        } || state.app.models.contains {
            $0.needsMLXReplacement && $0.id == state.app.settings.defaultModelID &&
                ($0.contextLength == nil || $0.keepLoaded == nil)
        }
    }

    static func apply(to state: inout ServerState) {
        let ids = Set(state.app.models.filter(\.needsMLXReplacement).map(\.id))
        for index in state.app.tasks.indices {
            let task = state.app.tasks[index]
            guard task.kind != .reminder, task.kind != .review, !task.status.isTerminal,
                  task.modelID.map(ids.contains) == true else { continue }
            state.app.tasks[index].status = .waiting
            state.app.tasks[index].error = required
        }
        if let index = state.app.models.firstIndex(where: {
            $0.needsMLXReplacement && $0.id == state.app.settings.defaultModelID
        }) {
            state.app.models[index].contextLength = state.app.models[index].contextLength ?? 32_768
            state.app.models[index].keepLoaded = state.app.models[index].keepLoaded ?? true
        }
    }
}
