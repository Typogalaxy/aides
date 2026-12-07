import AidesCore
import Foundation
import Observation

@MainActor
@Observable
final class LocalModelLibrary {
    private(set) var installations: [LocalModelInstallation] = []
    private(set) var isLoading = true
    private(set) var isUpdating = false
    private(set) var refreshError: String?
    private(set) var actionError: String?
    @ObservationIgnored private var requestID = UUID()

    func reset() {
        requestID = UUID()
        installations = []
        isLoading = true
        isUpdating = false
        refreshError = nil
        actionError = nil
    }

    func watch(_ workspace: Workspace) async {
        while !Task.isCancelled && workspace.isConnected {
            await refresh(workspace)
            let downloading = installations.contains { $0.status == .downloading }
            do {
                try await Task.sleep(for: .seconds(downloading ? 1.5 : 6))
            } catch {
                return
            }
        }
    }

    func refresh(_ workspace: Workspace) async {
        guard !isUpdating else { return }
        let id = UUID()
        requestID = id
        do {
            let updated: [LocalModelInstallation]
            if workspace.isPreview {
                updated = [LocalModelLibraryPreview.installation]
            } else {
                updated = try await workspace.authenticated().get(["local-models"])
            }
            guard requestID == id, !Task.isCancelled else { return }
            installations = updated
            refreshError = nil
        } catch {
            guard requestID == id, !Task.isCancelled else { return }
            refreshError = error.localizedDescription
        }
        isLoading = false
    }

    func clearActionError() { actionError = nil }

    @discardableResult
    func download(_ variant: LocalModelVariant, on workspace: Workspace) async -> Bool {
        await apply(on: workspace) { client in
            try await client.post(["local-models", "download"], body: LocalModelDownloadRequest(variantID: variant.id))
        }
    }

    func cancel(_ id: String, on workspace: Workspace) async {
        await apply(on: workspace) { client in
            try await client.post(["local-models", id, "cancel"], body: EmptyModelOperation())
        }
    }

    func remove(_ id: String, from workspace: Workspace) async {
        await apply(on: workspace) { client in
            try await client.delete(["local-models", id])
        }
    }

    @discardableResult
    private func apply(
        on workspace: Workspace, _ operation: (ServerClient) async throws -> [LocalModelInstallation]
    ) async -> Bool {
        guard !isUpdating, workspace.isConnected, !workspace.isPreview else { return false }
        let id = UUID()
        requestID = id
        actionError = nil
        isUpdating = true
        defer {
            if requestID == id {
                isUpdating = false
                isLoading = false
            }
        }
        do {
            let updated = try await operation(workspace.authenticated())
            guard requestID == id, !Task.isCancelled else { return false }
            installations = updated
            refreshError = nil
            return true
        } catch {
            guard requestID == id, !Task.isCancelled else { return false }
            actionError = error.localizedDescription
            return false
        }
    }
}

private struct EmptyModelOperation: Encodable, Sendable {}

enum LocalModelLibraryPreview {
    static let variant = LocalModelVariant(
        id: "example-mlx-4bit", name: "4-bit", repository: "preview/sample-mlx-4bit",
        sizeBytes: 825_000_000, acceptsImages: false, memoryBytes: 1_500_000_000, contextLength: 32_768
    )
    private static let vision = LocalModelVariant(
        id: "example-mlx-8bit", name: "8-bit", repository: "preview/sample-vision-mlx-8bit",
        sizeBytes: 1_280_000_000, acceptsImages: true, memoryBytes: 2_700_000_000, contextLength: 32_768
    )

    static let installation = LocalModelInstallation(
        variant: variant, modelName: "Sample Text", status: .downloaded,
        downloadedBytes: variant.sizeBytes, loaded: false, error: nil
    )

    static func page(query: String) -> LocalModelCatalogPage {
        let entries = [
            LocalModelCatalogEntry(id: "sample-text", name: "Sample Text", variants: [variant]),
            LocalModelCatalogEntry(id: "sample-vision", name: "Sample Vision", variants: [vision])
        ]
        let keyword = query.trimmed
        return LocalModelCatalogPage(
            models: keyword.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(keyword) },
            nextPage: nil
        )
    }
}
