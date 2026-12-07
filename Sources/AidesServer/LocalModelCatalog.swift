import AidesCore
import Foundation

/// Small curated catalog of MLX Swift LM-compatible model configurations.
/// Each entry pins the repository revision and the Git blob or LFS hash of
/// every runtime file. The catalog needs no network request of its own.
enum LocalModelCatalog {
    struct Entry: Sendable {
        let id: String
        let name: String
        let artifacts: [LocalModelArtifact]

        var value: LocalModelCatalogEntry {
            LocalModelCatalogEntry(id: id, name: name, variants: artifacts.map(\.variant))
        }
    }

    static func page(query: String, page: Int) -> LocalModelCatalogPage {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = query.split(whereSeparator: { $0.isWhitespace })
        let filtered = entries.filter { entry in
            terms.allSatisfy { term in
                entry.name.localizedCaseInsensitiveContains(term) ||
                    entry.artifacts.contains { $0.variant.repository.localizedCaseInsensitiveContains(term) }
            }
        }
        let limit = 2
        guard page > 0, page <= (filtered.count + limit - 1) / limit else {
            return LocalModelCatalogPage(models: [], nextPage: nil)
        }
        let start = (page - 1) * limit
        let end = min(start + limit, filtered.count)
        return LocalModelCatalogPage(models: filtered[start..<end].map(\.value), nextPage: end < filtered.count ? page + 1 : nil)
    }

    static let entries: [Entry] = [
        .init(id: "qwen2.5-0.5b-instruct", name: "Qwen2.5-0.5B-Instruct", artifacts: [
            .init(
                id: "qwen2.5-0.5b-instruct-4bit", modelName: "Qwen2.5-0.5B-Instruct", repository: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
                revision: "a5339a4131f135d0fdc6a5c8b5bbed2753bbe0f3", architecture: "qwen2", quantizationBits: 4,
                acceptsImages: false, contextLength: 32768, memoryBytes: 1500000000,
                files: [
                    .init("added_tokens.json", 605, "482ced4679301bf287ebb310bdd1790eb4514232"),
                    .init("config.json", 783, "e3c0e76e4e54c951f36d49e3042347b58382136e"),
                    .init("merges.txt", 1671853, "31349551d90c7606f325fe0f11bbb8bd5fa0d7c7"),
                    .init("model.safetensors", 278064920, "ddffab9cbc7bf6dde941c6724841eeca8981fcfa81ca20ff8efff1396326d153"),
                    .init("model.safetensors.index.json", 44209, "8831428421e282132532f717fcaba43f8c7f5445"),
                    .init("special_tokens_map.json", 613, "ac23c0aaa2434523c494330aeb79c58395378103"),
                    .init("tokenizer.json", 7031673, "d24314ef7f0afd1b678c2e24c767e19f24f86b0e"),
                    .init("tokenizer_config.json", 7308, "482ccbc1096b0e9400e86e33f189681c2aebdab9"),
                    .init("vocab.json", 2776833, "4783fe10ac3adce15ac8f358ef5462739852c569"),
                ]
            ),
            .init(
                id: "qwen2.5-0.5b-instruct-8bit", modelName: "Qwen2.5-0.5B-Instruct", repository: "mlx-community/Qwen2.5-0.5B-Instruct-8bit",
                revision: "6474d4c1a05bd7bd634a9c993560e4e7272eda3d", architecture: "qwen2", quantizationBits: 8,
                acceptsImages: false, contextLength: 32768, memoryBytes: 1750000000,
                files: [
                    .init("added_tokens.json", 605, "482ced4679301bf287ebb310bdd1790eb4514232"),
                    .init("config.json", 783, "0f8a3ebb9378dfd6fd82eb1cc89bcde3aa49166c"),
                    .init("merges.txt", 1671853, "31349551d90c7606f325fe0f11bbb8bd5fa0d7c7"),
                    .init("model.safetensors", 525045902, "3dd0b6c2983ac5fe35f60ba260b1c7c35e4c38f17f3d5139d0bb477924e7aef4"),
                    .init("model.safetensors.index.json", 44209, "547a9eaad139391397c25aed54ee3b5e30fc5d82"),
                    .init("special_tokens_map.json", 613, "ac23c0aaa2434523c494330aeb79c58395378103"),
                    .init("tokenizer.json", 7031673, "d24314ef7f0afd1b678c2e24c767e19f24f86b0e"),
                    .init("tokenizer_config.json", 7308, "482ccbc1096b0e9400e86e33f189681c2aebdab9"),
                    .init("vocab.json", 2776833, "4783fe10ac3adce15ac8f358ef5462739852c569"),
                ]
            ),
        ]),
        .init(id: "smolvlm-256m-instruct", name: "SmolVLM-256M-Instruct", artifacts: [
            .init(
                id: "smolvlm-256m-instruct-4bit", modelName: "SmolVLM-256M-Instruct", repository: "mlx-community/SmolVLM-256M-Instruct-4bit",
                revision: "69cb5195f414ceb6398c5581254673d2c6c8d0d8", architecture: "idefics3", quantizationBits: 4,
                acceptsImages: true, contextLength: 8192, memoryBytes: 1250000000,
                files: [
                    .init("added_tokens.json", 4739, "71dc811700b6aa9274d3697ee7d4fb2d5375e766"),
                    .init("chat_template.json", 430, "1d342e4f070c962a14ba4ece4e06212bc70d8e36"),
                    .init("config.json", 10243, "7a9ca57d1f13db9eaf948cc3aa7237797ba253d0"),
                    .init("merges.txt", 466391, "69503b13f727ba3812b6803e97442a6de05ef5eb"),
                    .init("model.safetensors", 145470213, "a283e0ef139e8a31fe5dc25bcdb0f3ee4ecf28aa6820840e49eb3519cdbec3e6"),
                    .init("model.safetensors.index.json", 83919, "9369c709027fa66152a0029b60dc7fe2469eb885"),
                    .init("preprocessor_config.json", 486, "893236748032d4bf033823d6a4a0d62b78b6bc0e"),
                    .init("processor_config.json", 68, "b3b1deadd0e6e18c2070fdb0c29074892ea58ffe"),
                    .init("special_tokens_map.json", 1069, "647565708c361dc42350b5c7b79c46a4ff153b18"),
                    .init("tokenizer.json", 3548256, "a4005d1cf3170a31600a5c96f95768166cbc2b28"),
                    .init("tokenizer_config.json", 28271, "1623b00714de875db34b711540773ac5d04405d4"),
                    .init("vocab.json", 800662, "0ad5ecc2035b7031b88afb544ee95e2d49baa484"),
                ]
            ),
        ]),
        .init(id: "qwen2.5-vl-3b-instruct", name: "Qwen2.5-VL-3B-Instruct", artifacts: [
            .init(
                id: "qwen2.5-vl-3b-instruct-4bit", modelName: "Qwen2.5-VL-3B-Instruct", repository: "mlx-community/Qwen2.5-VL-3B-Instruct-4bit",
                revision: "46d4cf06a06ffc1a766c214174f9cbed2f45bcab", architecture: "qwen2_5_vl", quantizationBits: 4,
                acceptsImages: true, contextLength: 128000, memoryBytes: 5000000000,
                files: [
                    .init("added_tokens.json", 605, "482ced4679301bf287ebb310bdd1790eb4514232"),
                    .init("chat_template.json", 1050, "732bd68bc5427d1fb6c06a59b3bf2456b2155d24"),
                    .init("config.json", 1659, "6591b2b2020603589734a35be69c2be63d63e5b2"),
                    .init("merges.txt", 1671853, "31349551d90c7606f325fe0f11bbb8bd5fa0d7c7"),
                    .init("model.safetensors", 3073720461, "636982419c940321ac0f7793dc9dc3575a4ee4843a6b167b2e8c3d3cd25dacf4"),
                    .init("model.safetensors.index.json", 108307, "54d1138a16c6f250d9f543012bba117f015370da"),
                    .init("preprocessor_config.json", 350, "7f3b746825e5eef53ed8ed57a91df9e86ee62c0a"),
                    .init("special_tokens_map.json", 613, "ac23c0aaa2434523c494330aeb79c58395378103"),
                    .init("tokenizer.json", 11421896, "9c5ae00e602b8860cbd784ba82a8aa14e8feecec692e7076590d014d7b7fdafa"),
                    .init("tokenizer_config.json", 7256, "df3a9d96759529ca1006eb6db024bbb099a97578"),
                    .init("vocab.json", 2776833, "4783fe10ac3adce15ac8f358ef5462739852c569"),
                ]
            ),
        ]),
        .init(id: "qwen3.8-27b", name: "Qwen3.8-27B", artifacts: [
            .init(
                id: "qwen3.8-27b-8bit", modelName: "Qwen3.8-27B", repository: "mlx-community/Qwen3.8-27B-8bit",
                revision: "1159008f24a3f97d7afd366fcfee9a79f3bd2b94", architecture: "qwen3_5", quantizationBits: 8,
                acceptsImages: true, contextLength: 262144, memoryBytes: 38000000000,
                files: [
                    .init("chat_template.jinja", 8952, "c0c686f9c38d70d179fb7b5f5aa7530bc913dda3"),
                    .init("config.json", 4932, "52ce4562cbed340b0feaf6feb89f8e6f43f4deea"),
                    .init("generation_config.json", 202, "023756cfadf88e5bf69eefeee3e172f38c448d64"),
                    .init("merges.txt", 3353259, "a494e019ca1502219fd0128658b979e5f05ae8e8"),
                    .init("model-00001-of-00006.safetensors", 5317707581, "c7921fe72af5c961c3c4230ea25068ed6d1e502d5ecb2b4a53b7c9c213effa0c"),
                    .init("model-00002-of-00006.safetensors", 5354102610, "e9d93d15495354045da281f102649b99793e5b6ed0e05852c58f46e6616b54a0"),
                    .init("model-00003-of-00006.safetensors", 5354184694, "7015f40310c86a18230e28644832b624532333d5dfbf7584e6c62341dbd8975e"),
                    .init("model-00004-of-00006.safetensors", 5337309653, "7dc8ae53ed51d153e6b59499cdf004bf6ef15aab6757c7604ed4834774abc2c2"),
                    .init("model-00005-of-00006.safetensors", 5292848464, "8817c22c01aebdcde54eac315e9766f705eb512ba7ba84ac47501c663f930ac5"),
                    .init("model-00006-of-00006.safetensors", 2845065477, "fce51843fc07e1c67c5ec6d19edb46e4fa8d2b51a1cb6c8316b0a7cc069c0eb4"),
                    .init("model.safetensors.index.json", 218281, "2201d72086cbb2e5dd524d3937182a859b685fc3"),
                    .init("preprocessor_config.json", 390, "2ea84a437d448ff71b08df68fdd949d5cc4ebb64"),
                    .init("processor_config.json", 991, "4bbac788e2cf449e619d7fee64f206c793a4695e"),
                    .init("tokenizer.json", 12809320, "0997f410c57a1f4e53b09e4be8f4a172d90edd9564368fb0847030937229b9f3"),
                    .init("tokenizer_config.json", 1165, "1d134cd298be1e3be25db393d93a1cefe80e3214"),
                    .init("video_preprocessor_config.json", 385, "3ba673a5ad7d4d13f54155ecd38b2a94a6dac8fe"),
                    .init("vocab.json", 6722759, "0aa0ce0658d60ac4a5d609f4eadb0e8e43514176"),
                ]
            ),
        ]),
    ]

    static let artifacts = Dictionary(uniqueKeysWithValues: entries.flatMap(\.artifacts).map { ($0.variant.id, $0) })
}

struct LocalModelArtifact: Sendable {
    let variant: LocalModelVariant
    let modelName: String
    let revision: String
    let architecture: String
    let quantizationBits: Int
    let files: [LocalModelFile]

    init(
        id: String, modelName: String, repository: String, revision: String, architecture: String, quantizationBits: Int,
        acceptsImages: Bool, contextLength: Int, memoryBytes: Int64?, files: [LocalModelFile]
    ) {
        variant = LocalModelVariant(
            id: id, name: "\(quantizationBits)-bit", repository: repository, sizeBytes: files.reduce(0) { $0 + $1.bytes },
            acceptsImages: acceptsImages, memoryBytes: memoryBytes, contextLength: contextLength
        )
        self.modelName = modelName
        self.revision = revision
        self.architecture = architecture
        self.quantizationBits = quantizationBits
        self.files = files
    }

    func source(for file: LocalModelFile) -> URL {
        var url = URL.httpsHuggingFace
        for segment in variant.repository.split(separator: "/") { url.append(path: String(segment)) }
        return url.appending(path: "resolve").appending(path: revision).appending(path: file.name)
    }
}

struct LocalModelFile: Sendable {
    let name: String
    let bytes: Int64
    let digest: String

    init(_ name: String, _ bytes: Int64, _ digest: String) {
        self.name = name
        self.bytes = bytes
        self.digest = digest
    }
}

private extension URL {
    static let httpsHuggingFace = URL(string: "https://huggingface.co")!
}
