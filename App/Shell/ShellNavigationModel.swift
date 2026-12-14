import CoreGraphics
import Foundation
import HomeAppCore
import HomeCore

/// The fixed product destinations in the owner-mandated sidebar order.
///
/// The cases are deliberately independent of SwiftUI so their ordering and
/// selection semantics can be tested without rendering a navigation view.
enum ShellFixedDestination: String, CaseIterable, Hashable, Sendable {
    case dashboard
    case favourites
    case activity
    case integrations
    case settings

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .favourites: return "Favourites"
        case .activity: return "Activity"
        case .integrations: return "Integrations"
        case .settings: return "Settings"
        }
    }

    /// iPadOS-15-safe SF Symbol names. Symbols are navigation accelerators;
    /// the visible title remains the primary meaning.
    var symbolName: String {
        switch self {
        case .dashboard: return "house.fill"
        case .favourites: return "star.fill"
        case .activity: return "clock.fill"
        case .integrations: return "puzzlepiece.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// A shell sidebar destination. Rooms are part of the same selection model as
/// the fixed destinations, even though their detail composition remains
/// injectable while the parallel feature components are built.
enum ShellDestination: Hashable, Sendable {
    case fixed(ShellFixedDestination)
    case room(RoomID)
}

/// One row in the shell sidebar.
struct ShellNavigationItem: Identifiable, Hashable, Sendable {
    let destination: ShellDestination
    let title: String
    let symbolName: String
    let isFixedDestination: Bool

    var id: ShellDestination { destination }
}

/// Pure navigation ordering/selection helpers for the shell.
enum ShellNavigationModel {
    /// The exact fixed order required by the design contract: Dashboard,
    /// Favourites, Activity, Integrations, Settings. Rooms follow after these.
    static let fixedDestinationOrder: [ShellFixedDestination] = [
        .dashboard,
        .favourites,
        .activity,
        .integrations,
        .settings
    ]

    static let fixedItems: [ShellNavigationItem] = fixedDestinationOrder.map { destination in
        ShellNavigationItem(
            destination: .fixed(destination),
            title: destination.title,
            symbolName: destination.symbolName,
            isFixedDestination: true
        )
    }

    static func roomItems(rooms: [Room]) -> [ShellNavigationItem] {
        HomeModelOrganization.sortedRooms(rooms).map { room in
            ShellNavigationItem(
                destination: .room(room.id),
                title: room.name,
                // `square.grid.2x2` is available on iPadOS 15 and avoids the
                // post-iPadOS-15 door symbols forbidden by the design system.
                symbolName: "square.grid.2x2",
                isFixedDestination: false
            )
        }
    }

    /// Fixed destinations first in their mandated order, then rooms in the
    /// same stable order used by the dashboard's room sections.
    static func items(rooms: [Room]) -> [ShellNavigationItem] {
        fixedItems + roomItems(rooms: rooms)
    }

    static var defaultSelection: ShellDestination {
        .fixed(.dashboard)
    }

    /// Returns a valid selection for the current room snapshot. A removed room
    /// never leaves the shell pointing at a destination that no longer exists.
    static func sanitizedSelection(_ selection: ShellDestination?, rooms: [Room]) -> ShellDestination {
        guard let selection else { return defaultSelection }
        switch selection {
        case .fixed:
            return selection
        case .room(let roomID):
            return rooms.contains(where: { $0.id == roomID }) ? selection : defaultSelection
        }
    }

    /// A room selection focuses that room section on the dashboard. Fixed
    /// destinations have no room focus. This helper is deliberately small: it
    /// is the composition boundary future final wiring can use without giving
    /// this component ownership of Activity/Integrations/Settings content.
    static func focusedRoomID(for selection: ShellDestination?) -> RoomID? {
        guard case .room(let roomID) = selection else { return nil }
        return roomID
    }
}

/// Compact-sidebar layout constants and their tile-width invariant.
enum ShellLayout {
    /// Documented target range in design-system.md section 2.
    static let minimumSidebarWidth: CGFloat = 260
    static let maximumSidebarWidth: CGFloat = 280

    /// The midpoint of the owner range. On a 1024 pt iPad mini landscape this
    /// leaves 754 pt before separators, enough for four minimum-width tile
    /// columns; the wider end of the range (280 pt) would not. If a narrower
    /// split-screen detail cannot fit four columns, the grid reduces columns
    /// rather than compressing tiles below 168 pt.
    static let preferredSidebarWidth: CGFloat = 270

    static func detailWidth(totalWidth: CGFloat, sidebarWidth: CGFloat = preferredSidebarWidth) -> CGFloat {
        max(0, totalWidth - sidebarWidth)
    }

    /// Verifies the key landscape invariant for a total width and sidebar
    /// width. Grid column reduction is allowed; tile compression below the
    /// owner minimum is not whenever more than one column is used.
    static func preservesMinimumTileWidth(totalWidth: CGFloat, sidebarWidth: CGFloat = preferredSidebarWidth) -> Bool {
        let detailWidth = detailWidth(totalWidth: totalWidth, sidebarWidth: sidebarWidth)
        let columns = TileGridLayout.columnCount(
            availableWidth: detailWidth,
            orientation: .landscape,
            isAccessibilityTextSize: false
        )
        guard columns > 1 else { return true }
        return TileGridLayout.tileWidth(availableWidth: detailWidth, columns: columns) >= Theme.Tile.minimumWidth
    }
}
