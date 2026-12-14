import SwiftUI
import HomeCore

/// Reusable iPadOS-15-safe shell navigation composition.
///
/// This view owns only the sidebar ordering/selection mechanics and the compact
/// `NavigationView` structure. It deliberately does **not** know how Activity,
/// Integrations, Settings or final room experiences are implemented: every
/// destination's detail content is injected by the caller. That keeps this PR's
/// composition boundary honest and prevents fixed future destinations from
/// becoming fake feature screens.
struct HomeShellView<DetailContent: View>: View {
    let rooms: [Room]
    @Binding var selection: ShellDestination?
    let detailContent: (ShellDestination) -> DetailContent

    init(
        rooms: [Room],
        selection: Binding<ShellDestination?>,
        @ViewBuilder detailContent: @escaping (ShellDestination) -> DetailContent
    ) {
        self.rooms = rooms
        self._selection = selection
        self.detailContent = detailContent
    }

    private var effectiveSelection: ShellDestination {
        ShellNavigationModel.sanitizedSelection(selection, rooms: rooms)
    }

    private var fixedItems: [ShellNavigationItem] {
        ShellNavigationModel.fixedItems
    }

    private var roomItems: [ShellNavigationItem] {
        ShellNavigationModel.roomItems(rooms: rooms)
    }

    var body: some View {
        NavigationView {
            sidebar
            // The injected dashboard composition is a real detail surface, not
            // a placeholder. Selection-driven NavigationLink destinations take
            // over when the user chooses another injected destination.
            detailContent(effectiveSelection)
        }
        .navigationViewStyle(DoubleColumnNavigationViewStyle())
        .onAppear {
            let sanitized = ShellNavigationModel.sanitizedSelection(selection, rooms: rooms)
            if selection != sanitized {
                selection = sanitized
            }
        }
        .onChange(of: rooms) { updatedRooms in
            let sanitized = ShellNavigationModel.sanitizedSelection(selection, rooms: updatedRooms)
            if selection != sanitized {
                selection = sanitized
            }
        }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section(header: Text("Home")) {
                ForEach(fixedItems) { item in
                    navigationLink(for: item)
                }
            }
            Section(header: Text("Rooms")) {
                ForEach(roomItems) { item in
                    navigationLink(for: item)
                }
            }
        }
        .listStyle(SidebarListStyle())
        .frame(width: ShellLayout.preferredSidebarWidth)
        .navigationTitle("HOMEos")
    }

    private func navigationLink(for item: ShellNavigationItem) -> some View {
        NavigationLink(tag: item.destination, selection: $selection) {
            detailContent(item.destination)
        } label: {
            Label(item.title, systemImage: item.symbolName)
        }
    }
}
