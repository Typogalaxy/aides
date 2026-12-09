import Foundation

public enum AreaIcon: String, Codable, CaseIterable, Identifiable, Sendable {
    case folder
    case briefcase
    case book
    case star
    case heart
    case house
    case leaf
    case sparkles
    case graduationCap = "graduationcap"
    case hammer
    case paintbrush
    case globe

    public var id: Self { self }
}

public struct Area: Codable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var icon: AreaIcon
    public let sortOrder: Int

    public init(id: UUID = UUID(), name: String, icon: AreaIcon, sortOrder: Int) {
        self.id = id
        self.name = name
        self.icon = icon
        self.sortOrder = sortOrder
    }
}
