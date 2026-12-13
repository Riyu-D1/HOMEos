import Foundation
import HomeCore

public enum RoomGroupKey: Hashable, Sendable {
    case room(RoomID)
    case unassigned
}

/// A stable room/device grouping for dashboard-like presentation. `room == nil`
/// denotes the unassigned group; the view layer owns its display title.
public struct RoomDeviceGroup: Identifiable, Hashable, Sendable {
    public let key: RoomGroupKey
    public let room: Room?
    public let devices: [Device]

    public init(key: RoomGroupKey, room: Room?, devices: [Device]) {
        self.key = key
        self.room = room
        self.devices = devices
    }

    public var id: RoomGroupKey { key }
}

/// Pure model organization helpers. They are deterministic and include tie-breakers so
/// equal display names cannot produce unstable ordering across snapshot refreshes.
public enum HomeModelOrganization {
    public static func sortedDevices(_ devices: [Device]) -> [Device] {
        devices.sorted { lhs, rhs in
            let caseInsensitive = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if caseInsensitive != .orderedSame {
                return caseInsensitive == .orderedAscending
            }
            if lhs.name != rhs.name {
                return lhs.name < rhs.name
            }
            return lhs.id.rawValue < rhs.id.rawValue
        }
    }

    public static func sortedRooms(_ rooms: [Room]) -> [Room] {
        rooms.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            if lhs.name != rhs.name {
                return lhs.name < rhs.name
            }
            return lhs.id.rawValue < rhs.id.rawValue
        }
    }

    /// Returns every known room in stable order, including empty rooms so the view can
    /// render an honest empty state. Devices assigned to a missing room are treated as
    /// unassigned. A non-empty unassigned group is appended after the declared rooms.
    public static func roomGroups(devices: [Device], rooms: [Room]) -> [RoomDeviceGroup] {
        let orderedRooms = sortedRooms(rooms)
        let knownRoomIDs = Set(orderedRooms.map(\.id))
        var devicesByRoom: [RoomID: [Device]] = [:]
        var unassigned: [Device] = []

        for device in devices {
            if let roomID = device.roomID, knownRoomIDs.contains(roomID) {
                devicesByRoom[roomID, default: []].append(device)
            } else {
                unassigned.append(device)
            }
        }

        var groups = orderedRooms.map { room in
            RoomDeviceGroup(
                key: .room(room.id),
                room: room,
                devices: sortedDevices(devicesByRoom[room.id] ?? [])
            )
        }
        if !unassigned.isEmpty {
            groups.append(RoomDeviceGroup(key: .unassigned, room: nil, devices: sortedDevices(unassigned)))
        }
        return groups
    }

    /// Existing favourited devices in stable order. Favourite IDs for deleted or not
    /// yet discovered devices are ignored rather than crashing or fabricating devices.
    public static func favouriteDevices(devices: [Device], favouriteDeviceIDs: Set<DeviceID>) -> [Device] {
        sortedDevices(devices.filter { favouriteDeviceIDs.contains($0.id) })
    }
}
