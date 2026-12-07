import AidesCore
import AidesExecution
import Foundation
import Vapor

extension LocalModelLibrary {
    func withModel<Result: Sendable>(
        _ profile: ModelProfile, perform: @escaping @Sendable (MLXModelLocation) async throws -> Result
    ) async throws -> Result {
        guard profile.supportsLocalFiles else {
            throw StorageError(profile.needsMLXReplacement ? LocalModelMigration.required : "The MLX model is unavailable.")
        }
        return try await withInstalled(variantID: profile.model) { directory, variant in
            let location = MLXModelLocation(
                modelID: variant.id, directory: directory, supportsImages: variant.acceptsImages,
                weightBytes: variant.sizeBytes, contextLength: profile.contextLength ?? min(32_768, variant.contextLength),
                keepLoaded: profile.keepLoaded == true
            )
            return try await perform(location)
        }
    }
}

extension AidesService {
    func configureLocalModel(_ input: LocalModelProfileChange) async throws -> AppState {
        let snapshot = await store.snapshot()
        guard let profile = snapshot.app.models.first(where: { $0.id == input.id && $0.supportsLocalFiles }),
              let variant = await localModels.variant(for: profile.model) else {
            throw Abort(.notFound, reason: "The MLX model is unavailable.")
        }
        if let limit = input.contextLength, !(512...variant.contextLength).contains(limit) {
            throw Abort(.badRequest, reason: "The requested context length is outside this model’s supported range.")
        }
        let result = try await change { state in
            guard let index = state.app.models.firstIndex(where: { $0.id == input.id && $0.supportsLocalFiles }) else {
                throw Abort(.notFound, reason: "The MLX model is unavailable.")
            }
            if let limit = input.contextLength { state.app.models[index].contextLength = limit }
            if let keepLoaded = input.keepLoaded {
                state.app.models[index].keepLoaded = keepLoaded
                if keepLoaded {
                    for other in state.app.models.indices where other != index && state.app.models[other].keepLoaded == true {
                        state.app.models[other].keepLoaded = false
                    }
                }
            }
        }
        await updateResidentModel(result)
        return result
    }

    func updateResidentModel(_ state: AppState) async {
        let resident = state.models.first { $0.supportsLocalFiles && $0.keepLoaded == true }
        await MLXRuntime.shared.retainOnlyResidentModel(modelID: resident?.model)
        if let resident {
            let library = localModels
            Task {
                try? await library.withModel(resident) { try await MLXRuntime.shared.warm($0) }
            }
        }
    }
}

struct LocalModelProfileChange: Decodable {
    let id: UUID
    let contextLength: Int?
    let keepLoaded: Bool?
}
