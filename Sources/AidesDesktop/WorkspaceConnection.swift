import Foundation

enum WorkspaceServerMode: Codable, Equatable {
    case local
    case remote(String)

    var isLocal: Bool { self == .local }
}

struct WorkspaceConnection: Codable, Equatable {
    var mode: WorkspaceServerMode
    var transition: Transition? = nil

    struct Transition: Codable, Equatable {
        enum Step: String, Codable {
            case checkingRemote
            case erasingLocal
            case leavingRemote
        }

        let id: UUID
        let destination: WorkspaceServerMode
        let oldAddress: String
        let localLocation: String?
        var step: Step
    }
}

struct WorkspaceConnectionStore {
    private let file: URL

    init(directory: URL) {
        file = directory.appending(path: "connection.json")
    }

    static var application: Self {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return Self(directory: support.appending(path: "Aides Desktop", directoryHint: .isDirectory))
    }

    func load() throws -> WorkspaceConnection? {
        do {
            return try JSONDecoder().decode(WorkspaceConnection.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ connection: WorkspaceConnection) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(connection).write(to: file, options: .atomic)
    }
}

enum WorkspaceClientData {
    static func clear(for endpoint: ServerEndpoint) throws {
        try CredentialStore.delete(for: endpoint)
        try LocalKeychain(service: "org.typogalaxy.aides.folder").deleteAll()
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("aides.computer-approvals.") {
            defaults.removeObject(forKey: key)
        }
    }
}

@MainActor
struct WorkspaceTransition {
    let save: (WorkspaceConnection) throws -> Void
    let hasLocalData: () async throws -> Bool
    let stopLocal: (String?) async throws -> Void
    let startLocal: () async throws -> Void
    let verifyRemote: (String, UUID) async throws -> Void
    let finalizeRemoteCredential: (String, UUID) throws -> Void
    let eraseLocal: (String) async throws -> Void
    let clearClient: (String) throws -> Void
    let clearSavedRemoteCredential: (String) throws -> Void
    let prepareFreshLocal: (UUID) async throws -> Void
    let discardRemoteCredential: (UUID) throws -> Void

    // The intent and the point of no return are separate durable writes.
    // Only a validated target can move a local workspace across that boundary.
    func switchToRemote(
        fromLocalAt address: String, location: String, to target: String, confirmed: Bool
    ) async throws {
        try await requireConfirmationIfNeeded(confirmed)
        var transition = WorkspaceConnection.Transition(
            id: UUID(), destination: .remote(target), oldAddress: address,
            localLocation: location, step: .checkingRemote
        )
        let checking = WorkspaceConnection(mode: .local, transition: transition)
        try save(checking)
        do {
            try await stopLocal(location)
            try await requireConfirmationIfNeeded(confirmed)
            try await verifyRemote(target, transition.id)
            transition.step = .erasingLocal
            try save(WorkspaceConnection(mode: .local, transition: transition))
        } catch {
            try await resume(checking)
            throw error
        }
        try await resume(WorkspaceConnection(mode: .local, transition: transition))
    }

    private func requireConfirmationIfNeeded(_ confirmed: Bool) async throws {
        if !confirmed, try await hasLocalData() {
            throw ConnectionChangeError.confirmationRequired
        }
    }

    func leaveRemote(_ address: String, for destination: WorkspaceServerMode) async throws {
        let transition = WorkspaceConnection.Transition(
            id: UUID(), destination: destination, oldAddress: address,
            localLocation: nil, step: .leavingRemote
        )
        let leaving = WorkspaceConnection(mode: .remote(address), transition: transition)
        try save(leaving)
        try await resume(leaving)
    }

    func resume(_ connection: WorkspaceConnection) async throws {
        guard let transition = connection.transition else { return }
        switch (connection.mode, transition.step, transition.destination) {
        case (.local, .checkingRemote, .remote):
            try await startLocal()
            try discardRemoteCredential(transition.id)
            try save(WorkspaceConnection(mode: .local))
        case (.local, .erasingLocal, .remote(let target)):
            guard let location = transition.localLocation else { throw ConnectionChangeError.invalidProgress }
            try await eraseLocal(location)
            try clearClient(transition.oldAddress)
            try finalizeRemoteCredential(target, transition.id)
            try save(WorkspaceConnection(mode: transition.destination))
        case (.remote(let source), .leavingRemote, _) where source == transition.oldAddress:
            try await stopLocal(nil)
            try clearClient(source)
            switch transition.destination {
            case .local:
                try await prepareFreshLocal(transition.id)
            case .remote(let address):
                try clearSavedRemoteCredential(address)
            }
            try save(WorkspaceConnection(mode: transition.destination))
        default:
            throw ConnectionChangeError.invalidProgress
        }
    }
}

enum ConnectionChangeError: LocalizedError {
    case invalidProgress
    case confirmationRequired
    case enterPairingCode
    case enterRemoteAddress
    case localServiceStillStarting

    var errorDescription: String? {
        switch self {
        case .invalidProgress: "The saved server switch could not be recovered."
        case .confirmationRequired: "Confirm permanent deletion of the local workspace before switching."
        case .enterPairingCode: "Enter a pairing code from the server Mac."
        case .enterRemoteAddress: "Enter the HTTPS address of another device."
        case .localServiceStillStarting: "The local App Server did not become ready. Try again."
        }
    }
}
