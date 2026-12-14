import CoreGraphics
import SwiftUI
import HomeAppCore
import HomeCore
import Testing
@testable import HOMEos

/// Pins the shell destination ordering and the compact-sidebar/tile-width
/// invariant required by design-system.md section 2.
struct ShellNavigationModelTests {

    @Test func fixedDestinationsUseExactMandatedOrder() {
        #expect(ShellFixedDestination.allCases == [.dashboard, .favourites, .activity, .integrations, .settings])
        #expect(ShellNavigationModel.fixedDestinationOrder == [.dashboard, .favourites, .activity, .integrations, .settings])
        #expect(ShellNavigationModel.fixedItems.map(\.title) == [
            "Dashboard",
            "Favourites",
            "Activity",
            "Integrations",
            "Settings"
        ])
        #expect(ShellNavigationModel.fixedItems.allSatisfy { $0.isFixedDestination })
    }

    @Test func sidebarItemsAreFixedDestinationsThenStableSortedRooms() {
        // Reverse the input to prove ordering comes from the organization
        // helper's stable sort rather than caller array order.
        let rooms = Array(SampleHomeData.rooms.reversed())
        let items = ShellNavigationModel.items(rooms: rooms)

        #expect(items.prefix(5).map(\.title) == [
            "Dashboard",
            "Favourites",
            "Activity",
            "Integrations",
            "Settings"
        ])
        #expect(items.dropFirst(5).map(\.title) == [
            "Kitchen",
            "Bedroom",
            "Hall",
            "Office",
            "Outside"
        ])
        #expect(items.dropFirst(5).allSatisfy { !$0.isFixedDestination })

        let kitchen = rooms.first { $0.name == "Kitchen" }
        #expect(items.dropFirst(5).first?.destination == kitchen.map { .room($0.id) })
    }

    @Test func removedRoomSelectionFallsBackToDashboard() {
        let kitchen = SampleHomeData.rooms[0]
        #expect(ShellNavigationModel.sanitizedSelection(.room(kitchen.id), rooms: SampleHomeData.rooms) == .room(kitchen.id))
        #expect(ShellNavigationModel.sanitizedSelection(.room(kitchen.id), rooms: []) == .fixed(.dashboard))
        #expect(ShellNavigationModel.sanitizedSelection(nil, rooms: SampleHomeData.rooms) == .fixed(.dashboard))
        #expect(ShellNavigationModel.sanitizedSelection(.fixed(.activity), rooms: []) == .fixed(.activity))
    }

    @Test func roomFocusIsDerivedOnlyFromRoomSelection() {
        let room = SampleHomeData.rooms[0]
        #expect(ShellNavigationModel.focusedRoomID(for: .room(room.id)) == room.id)
        #expect(ShellNavigationModel.focusedRoomID(for: .fixed(.dashboard)) == nil)
        #expect(ShellNavigationModel.focusedRoomID(for: nil) == nil)
    }

    @Test func detailContentCompositionClosureIsInjectableAndExercisable() {
        var requestedDestinations: [ShellDestination] = []
        let binding = Binding<ShellDestination?>.constant(nil)
        let shell = HomeShellView(rooms: SampleHomeData.rooms, selection: binding) { destination in
            requestedDestinations.append(destination)
            return Text("injected test content")
        }

        _ = shell.detailContent(.fixed(.activity))
        _ = shell.detailContent(.room(SampleHomeData.rooms[0].id))

        // Future fixed destinations and room destinations both remain caller-
        // supplied composition; the shell itself contains no fake feature
        // screen for either case.
        #expect(requestedDestinations == [
            .fixed(.activity),
            .room(SampleHomeData.rooms[0].id)
        ])
    }

    @Test func preferredSidebarWidthIsInOwnerRangeAndPreservesLandscapeTileWidth() {
        #expect(ShellLayout.preferredSidebarWidth >= ShellLayout.minimumSidebarWidth)
        #expect(ShellLayout.preferredSidebarWidth <= ShellLayout.maximumSidebarWidth)
        #expect(ShellLayout.preferredSidebarWidth == 270)

        // iPad mini 4 landscape is 1024 pt wide. A 270 pt compact sidebar
        // leaves 754 pt before separators, enough for the preferred four
        // minimum-width tile columns. The wider end of the owner range would
        // drop the column count rather than compressing tiles.
        let detailWidth = ShellLayout.detailWidth(totalWidth: 1024)
        #expect(detailWidth == 754)
        let columns = TileGridLayout.columnCount(
            availableWidth: detailWidth,
            orientation: .landscape,
            isAccessibilityTextSize: false
        )
        #expect(columns == 4)
        #expect(TileGridLayout.tileWidth(availableWidth: detailWidth, columns: columns) >= Theme.Tile.minimumWidth)
        #expect(ShellLayout.preservesMinimumTileWidth(totalWidth: 1024))
    }
}
