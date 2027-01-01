import SwiftUI
import HomeAppCore
import HomeCore

// MARK: - Settings

/// Small truthful settings surface. Diagnostics stays visible and fully
/// functional behind this explicit advanced destination.
struct SettingsView<DiagnosticsContent: View>: View {
    let startupMessage: String?
    let startupError: String?
    let isSampleMode: Bool
    var rooms: [Room] = []
    var actions: ShellActions? = nil
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                settingsSection(title: "Wallpaper") {
                    WallpaperPicker()
                }

                settingsSection(title: "Rooms") {
                    if isSampleMode || actions == nil || actions?.isReadOnly == true {
                        SettingsTextRow(
                            title: "Rooms",
                            detail: "Rooms can be added, renamed or removed in the live HOMEos app. Sample mode is read-only."
                        )
                    } else if let actions {
                        RoomManagementSettingsSection(rooms: rooms, actions: actions)
                    }
                }

                settingsSection(title: "This iPad") {
                    SettingsTextRow(
                        title: "Favourites",
                        detail: "Favourites are stored only in this app on this iPad. They do not sync to other devices."
                    )
                    if isSampleMode {
                        SettingsTextRow(
                            title: "Sample UI mode",
                            detail: "Devices are read-only samples. Diagnostics shows the actual app status."
                        )
                    }
                }

                settingsSection(title: "System status") {
                    if startupError != nil {
                        SettingsTextRow(
                            title: "Startup failed",
                            detail: "Open Diagnostics for startup details."
                        )
                    } else if startupMessage != nil {
                        SettingsTextRow(
                            title: "Startup complete",
                            detail: "HOMEos started. Integration health is reported per integration."
                        )
                    } else {
                        SettingsTextRow(
                            title: "Starting",
                            detail: "Preparing your home…"
                        )
                    }
                }

                settingsSection(title: "Advanced") {
                    SettingsNavigationRow(
                        title: "Diagnostics",
                        detail: "Advanced runtime state, event log and low-level integration diagnostics.",
                        systemImage: SymbolCatalog.status.information.activeName,
                        destination: diagnosticsContent
                    )
                    .accessibilityIdentifier("settings.diagnostics")
                }
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.top, Theme.Spacing.horizontalScreenMargin)
            .padding(.bottom, Theme.Spacing.sectionSpacing)
            .background(ImmediateScrollTouches())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, Theme.Spacing.controlRow)
        .background(WallpaperBackground())
        .navigationTitle("Settings")
        .accessibilityIdentifier("shell.settings")
    }

    @ViewBuilder
    private func settingsSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsNavigationRow<Destination: View>: View {
    let title: String
    let detail: String
    let systemImage: String
    let destination: Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: Theme.Spacing.controlRow) {
                Image(systemName: systemImage)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text(detail)
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.Spacing.controlRow)
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .accessibilityHidden(true)
            }
            .padding(Theme.Spacing.tileInternalPadding)
            .frame(maxWidth: .infinity, minHeight: Theme.HitTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .fill(Theme.Colors.surface.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsTextRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
            Text(detail)
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(Theme.Colors.surface.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Compact room management backed by the existing `HomeController` room APIs
/// (through `ShellActions`). Creating, renaming and deleting are explicit
/// confirmed writes; nothing is shown until the controller reports success.
private struct RoomManagementSettingsSection: View {
    let rooms: [Room]
    let actions: ShellActions

    @State private var newRoomName = ""
    @State private var renamingRoom: Room?
    @State private var renameText = ""
    @State private var pendingDelete: Room?
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
            HStack(spacing: Theme.Spacing.headerToContent) {
                TextField("New room name", text: $newRoomName)
                    .textInputAutocapitalization(.words)
                    .disableAutocorrection(true)
                    .padding(.horizontal, Theme.Spacing.tileInternalPadding)
                    .frame(minHeight: Theme.HitTarget.minimum)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .fill(Theme.Colors.surface.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                    )
                    .accessibilityIdentifier("settings.rooms.newName")
                Button("Add") {
                    let name = newRoomName
                    newRoomName = ""
                    run { try await actions.createRoom(named: name) }
                }
                .buttonStyle(.shellSecondary)
                .disabled(isWorking || newRoomName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("settings.rooms.add")
            }

            if rooms.isEmpty {
                SettingsTextRow(
                    title: "No rooms yet",
                    detail: "Add a room here, then assign devices from each device’s detail sheet."
                )
            } else {
                ForEach(rooms) { room in
                    Group {
                        if renamingRoom?.id == room.id {
                            HStack(spacing: Theme.Spacing.headerToContent) {
                                TextField("Room name", text: $renameText)
                                    .textInputAutocapitalization(.words)
                                    .disableAutocorrection(true)
                                    .padding(.horizontal, Theme.Spacing.tileInternalPadding)
                                    .frame(minHeight: Theme.HitTarget.minimum)
                                    .background(
                                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                            .fill(Theme.Colors.surface.color)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                            .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                                    )
                                    .accessibilityIdentifier("settings.rooms.renameField")
                                Button("Save") {
                                    let name = renameText
                                    renamingRoom = nil
                                    run { try await actions.renameRoom(id: room.id, to: name) }
                                }
                                .buttonStyle(.shellSecondary)
                                .disabled(isWorking || renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityIdentifier("settings.rooms.renameSave")
                                Button("Cancel") {
                                    renamingRoom = nil
                                }
                                .buttonStyle(.shellSecondary)
                            }
                        } else {
                            HStack(spacing: Theme.Spacing.headerToContent) {
                                Text(room.name)
                                    .font(.body)
                                    .foregroundColor(Theme.Colors.textPrimary.color)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: Theme.Spacing.headerToContent)
                                Button("Rename") {
                                    renamingRoom = room
                                    renameText = room.name
                                }
                                .buttonStyle(.shellSecondary)
                                .disabled(isWorking)
                                .accessibilityIdentifier("settings.rooms.rename.\(room.id.rawValue)")
                                Button("Delete", role: .destructive) {
                                    pendingDelete = room
                                }
                                .buttonStyle(.shellSecondary)
                                .disabled(isWorking)
                                .accessibilityIdentifier("settings.rooms.delete.\(room.id.rawValue)")
                            }
                        }
                    }
                    .padding(Theme.Spacing.tileInternalPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .fill(Theme.Colors.surface.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                    )
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.rooms.error")
            }
        }
        .alert("Delete room?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                guard let room = pendingDelete else { return }
                pendingDelete = nil
                run { try await actions.deleteRoom(id: room.id) }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Devices in this room stay in HOMEos and become unassigned. Nothing changes in the vendor app.")
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            do {
                try await operation()
            } catch {
                errorMessage = "HOMEos could not save that room change. The previous room list is still shown."
            }
            isWorking = false
        }
    }
}

/// Built-in wallpaper choice, shown as swatches like Apple Home's wallpaper
/// picker. Each swatch previews the light or dark variant that is active.
private struct WallpaperPicker: View {
    @AppStorage(Theme.Wallpaper.Option.defaultsKey) private var selection = Theme.Wallpaper.Option.daylight.rawValue

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: Theme.Spacing.tileSpacing)], alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
            ForEach(Theme.Wallpaper.Option.allCases) { option in
                let isSelected = option.rawValue == selection
                Button {
                    selection = option.rawValue
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        option.artwork
                            .frame(height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                    .stroke(isSelected ? Theme.Colors.textPrimary.color : Theme.Colors.separator.color, lineWidth: isSelected ? 3 : 1)
                            )
                            .overlay(alignment: .topTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.body)
                                        .foregroundColor(Theme.Colors.textPrimary.color)
                                        .padding(8)
                                        .accessibilityHidden(true)
                                }
                            }
                        Text(option.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.title) wallpaper")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("settings.wallpaper.\(option.rawValue)")
            }
        }
        .animation(.easeOut(duration: 0.2), value: selection)
    }
}
