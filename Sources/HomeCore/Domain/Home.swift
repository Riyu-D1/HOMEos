import Foundation

public struct Home: Identifiable, Hashable, Codable, Sendable {
    public var id: HomeID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: HomeID = HomeID(rawValue: UUID().uuidString), name: String, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct Room: Identifiable, Hashable, Codable, Sendable {
    public var id: RoomID
    public var homeID: HomeID
    public var name: String
    public var sortOrder: Int

    public init(id: RoomID = RoomID(rawValue: UUID().uuidString), homeID: HomeID, name: String, sortOrder: Int = 0) {
        self.id = id
        self.homeID = homeID
        self.name = name
        self.sortOrder = sortOrder
    }
}
