import AidesCore
import Foundation
import Vapor

func configureRoutes(_ app: Application, service: AidesService) {
    let api = app.grouped("api", "v1")
    api.get("health") { _ in try json(HealthResult()) }
    api.post("pair") { request in
        let input = try decode(PairingRequest.self, request)
        return try await json(service.pair(code: input.code, name: input.name))
    }

    api.get("state") { request in
        let device = try await service.authenticatedDevice(request)
        return try await json(service.state(deviceID: device))
    }
    api.get("events") { request in
        let device = try await service.authenticatedDevice(request)
        return try await json(service.state(after: request.query[Int.self, at: "after"], deviceID: device))
    }
    api.get("reply-preview") { request in
        _ = try await service.authenticatedDevice(request)
        let update = try await service.jobs.replyPreview(
            after: request.query[UUID.self, at: "after"],
            byteCount: request.query[Int.self, at: "bytes"] ?? 0
        )
        _ = try await service.authenticatedDevice(request)
        return try json(update)
    }
    api.post("pair", "invites") { request in
        _ = try await service.authenticatedDevice(request)
        return try json(InviteResult(code: service.host.createInvite()))
    }
    api.delete("devices", ":id") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.revoke(id(request)))
    }
    api.post("threads") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.createThread(decode(NewThread.self, request)))
    }
    api.post("threads", ":id", "model") { request in
        let device = try await service.authenticatedDevice(request)
        let input = try decode(ConversationModelSelection.self, request)
        return try await json(service.selectConversationModel(input.modelID, in: id(request), deviceID: device))
    }
    api.on(.POST, "threads", ":id", "messages", body: .collect(maxSize: "768kb")) { request in
        let device = try await service.authenticatedDevice(request)
        let input = try decode(NewMessage.self, request)
        guard input.attachments?.isEmpty != false else {
            throw Abort(.badRequest, reason: "Use the file attachment endpoint to send files or folders.")
        }
        return try await json(service.message(in: id(request), input: input, deviceID: device))
    }
    api.on(.POST, "threads", ":id", "attachment-messages", body: .collect(maxSize: "320kb")) { request in
        let device = try await service.authenticatedDevice(request)
        let input = try decode(NewMessage.self, request)
        guard input.attachments?.isEmpty == false else {
            throw Abort(.badRequest, reason: "Attach at least one file or folder.")
        }
        return try await json(service.message(in: id(request), input: input, deviceID: device))
    }
    api.post("threads", ":id", "archive") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.archive(id: id(request), report: decode(ArchiveThread.self, request).report))
    }
    api.post("settings") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.updateSettings(decode(SettingsChange.self, request)))
    }
    api.post("models") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.addModel(decode(NewModel.self, request)))
    }
    registerChatGPTRoutes(app, api: api, service: service)
    registerCloudConnectionRoutes(api, service: service)
    registerLocalModelRoutes(api, service: service)
    api.post("local-models", "profile") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.configureLocalModel(decode(LocalModelProfileChange.self, request)))
    }
    api.post("tasks", ":id", "cancel") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.cancelTask(id(request)))
    }
    api.post("tasks", ":id", "resume") { request in
        _ = try await service.authenticatedDevice(request)
        return try await json(service.resumeTask(id(request)))
    }
    api.post("tasks", ":id", "model") { request in
        _ = try await service.authenticatedDevice(request)
        let input = try decode(ConversationModelSelection.self, request)
        return try await json(service.rebindTaskModel(id(request), to: input.modelID))
    }
}

private func id(_ request: Request) throws -> UUID {
    guard let value = request.parameters.get("id"), let id = UUID(uuidString: value) else {
        throw Abort(.badRequest, reason: "Invalid identifier.")
    }
    return id
}

func decode<Value: Decodable>(_ type: Value.Type, _ request: Request) throws -> Value {
    guard let body = request.body.data else { throw Abort(.badRequest, reason: "Missing request body.") }
    do {
        return try AppJSON.decoder().decode(type, from: Data(body.readableBytesView))
    } catch {
        throw Abort(.badRequest, reason: "The request does not match the expected data format.")
    }
}

func json(_ value: some Encodable) throws -> Response {
    var headers = HTTPHeaders()
    headers.replaceOrAdd(name: .contentType, value: "application/json; charset=utf-8")
    headers.replaceOrAdd(name: .cacheControl, value: "no-store")
    return Response(status: .ok, headers: headers, body: .init(data: try AppJSON.encoder().encode(value)))
}
