import AidesExecution
import Foundation
import Testing

#if canImport(MLX)
@Test func rejectsIncompatibleIdeficsProcessorBeforeInitializingMetal() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }

    let configuration = #"{"model_type":"idefics3","vision_config":{"image_size":512,"patch_size":16}}"#
    try Data(configuration.utf8).write(to: directory.appending(path: "config.json"))
    let location = MLXModelLocation(
        modelID: "incompatible-vision-fixture", directory: directory, supportsImages: true,
        weightBytes: 1, contextLength: 8_192, keepLoaded: true
    )
    do {
        try await MLXRuntime().warm(location)
        Issue.record("Idefics3 must be rejected before loading an incompatible processor.")
    } catch MLXRuntimeError.unsupportedModel {
        // The configuration is rejected before the Metal helper is opened.
    }
}
#endif
