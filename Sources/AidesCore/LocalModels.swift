public struct LocalModelCatalogPage: Codable, Sendable {
    public let models: [LocalModelCatalogEntry]
    public let nextPage: Int?

    public init(models: [LocalModelCatalogEntry], nextPage: Int?) {
        self.models = models
        self.nextPage = nextPage
    }
}

public struct LocalModelCatalogEntry: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let variants: [LocalModelVariant]

    public init(id: String, name: String, variants: [LocalModelVariant]) {
        self.id = id
        self.name = name
        self.variants = variants
    }
}

public struct LocalModelVariant: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let repository: String
    public let sizeBytes: Int64
    public let acceptsImages: Bool
    public let memoryBytes: Int64?
    public let contextLength: Int

    public static func defaultContextLength(maximum: Int) -> Int { min(65_536, maximum) }

    public var defaultContextLength: Int { Self.defaultContextLength(maximum: contextLength) }

    public init(
        id: String, name: String, repository: String, sizeBytes: Int64,
        acceptsImages: Bool, memoryBytes: Int64?, contextLength: Int
    ) {
        self.id = id
        self.name = name
        self.repository = repository
        self.sizeBytes = sizeBytes
        self.acceptsImages = acceptsImages
        self.memoryBytes = memoryBytes
        self.contextLength = contextLength
    }
}

public enum LocalModelInstallStatus: String, Codable, Sendable {
    case downloading, downloaded, failed, cancelled
}

public enum LocalModelReferenceKind: String, Codable, Sendable {
    case automation = "secretary" // Keep the existing wire value for paired clients.
    case chat = "conversation"
    case review, task, schedule, computer
}

public struct LocalModelReference: Hashable, Codable, Sendable {
    public let kind: LocalModelReferenceKind
    public let title: String?

    public init(_ kind: LocalModelReferenceKind, title: String? = nil) {
        self.kind = kind
        self.title = title
    }
}

public struct LocalModelInstallation: Codable, Identifiable, Sendable {
    public var id: String { variant.id }
    public let variant: LocalModelVariant
    public let modelName: String
    public let status: LocalModelInstallStatus
    public let downloadedBytes: Int64
    public var loaded: Bool
    public var references: [LocalModelReference]
    public let error: String?

    public init(
        variant: LocalModelVariant, modelName: String, status: LocalModelInstallStatus,
        downloadedBytes: Int64, loaded: Bool = false, references: [LocalModelReference] = [], error: String? = nil
    ) {
        self.variant = variant
        self.modelName = modelName
        self.status = status
        self.downloadedBytes = downloadedBytes
        self.loaded = loaded
        self.references = references
        self.error = error
    }
}

public struct LocalModelDownloadRequest: Codable, Sendable {
    public let variantID: String

    public init(variantID: String) {
        self.variantID = variantID
    }
}
