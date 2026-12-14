import SwiftUI
import HomeAppCore
import HomeCore

/// Transitional iPadOS-15-safe detail sheet. It intentionally provides only
/// truthful status/capability context, quick power and app-local favourites;
/// the rich capability control cards belong to the parallel F5 feature.
struct DeviceDetailSheet: View {
    let detail: DeviceDetailPresentation
    let actions: ShellActions

    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var appearance: ThemeAppearance {
        ThemeAppearance(colorScheme: colorScheme)
    }

    private var increaseContrast: Bool {
        switch colorSchemeContrast {
        case .increased: return true
        case .standard: return false
        @unknown default: return false
        }
    }

    private var accentColor: Color {
        let accent: Theme.CategoryAccent
        switch detail.tile.accentCategory {
        case .lights: accent = Theme.Accents.lights
        case .climateHeating: accent = Theme.Accents.climateHeating
        case .climateCooling: accent = Theme.Accents.climateCooling
        case .securityCamera: accent = Theme.Accents.securityCamera
        case .plugs: accent = Theme.Accents.plugs
        case .neutral: accent = Theme.Accents.neutral
        }
        return TileFillPolicy.resolveAccent(accent, state: detail.tile.visualState, appearance: appearance).color
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Detail.controlGroupSpacing) {
                HStack {
                    Spacer()
                    Button("Done") {
                        presentationMode.wrappedValue.dismiss()
                    }
                    .buttonStyle(.shellSecondary)
                    .accessibilityIdentifier("shell.detail.done")
                }

                HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                    Image(spec: detail.tile.symbolSpec, isActive: detail.tile.visualState.presentsActive)
                        .symbolRenderingMode(detail.tile.symbolSpec.renderingGuidance.renderingMode)
                        .font(.system(size: Theme.Detail.symbolSize))
                        .foregroundColor(accentColor)
                        .frame(width: Theme.HitTarget.minimum, alignment: .center)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(detail.tile.device.name)
                            .font(.title2.weight(.semibold))
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .fixedSize(horizontal: false, vertical: true)
                        if let primaryValueText = detail.primaryValueText {
                            Text(primaryValueText)
                                .font(.largeTitle.weight(.semibold))
                                .foregroundColor(Theme.Colors.textPrimary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("shell.detail.primaryValue")
                        }
                        Text(detail.tile.stateText)
                            .font(.callout)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("shell.detail.header")

                if case .pending(let requestedActive) = detail.tile.visualState {
                    TilePendingOverlay(
                        turningOn: requestedActive,
                        foreground: Theme.Colors.textSecondary.resolve(
                            for: appearance,
                            increaseContrast: increaseContrast
                        )
                    )
                    .accessibilityHidden(true)
                }

                if let error = detail.tile.commandError, let presentation = detail.tile.commandErrorPresentation {
                    CommandErrorNotice(
                        presentation: presentation,
                        identifierSuffix: detail.id.rawValue,
                        retry: presentation.canRetry ? {
                            _ = actions.submitCommand(error.command, on: error.deviceID)
                        } : nil,
                        dismiss: {
                            actions.clearCommandError(for: error.key)
                        }
                    )
                }

                DetailSectionView(title: "Status") {
                    DetailTextRow(title: "Availability", value: detail.availabilityExplanation)
                    DetailTextRow(title: "Last update", value: detail.lastUpdatedText)
                    if let room = detail.tile.roomName {
                        DetailTextRow(title: "Room", value: room)
                    } else {
                        DetailTextRow(title: "Room", value: "Unassigned")
                    }
                }

                if let power = detail.powerControl {
                    DetailSectionView(title: "Power") {
                        Button(power.title) {
                            if let outcome = actions.submitCommand(power.command, on: detail.id),
                               case .duplicate(_) = outcome {
                                // HomeStore already exposed the existing
                                // pending command; no duplicate is submitted.
                                return
                            }
                        }
                        .buttonStyle(.shellPrimary)
                        .disabled(!power.isEnabled || detail.tile.isPending)
                        .accessibilityIdentifier("shell.detail.power.\(detail.id.rawValue)")
                        if let disabledExplanation = power.disabledExplanation, !power.isEnabled {
                            Text(disabledExplanation)
                                .font(.callout)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if detail.tile.isPending {
                            Text("Command sent. The confirmed state will appear when the next authoritative snapshot confirms it.")
                                .font(.footnote)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                DetailSectionView(title: "Favourite") {
                    Button(detail.favouriteButtonTitle) {
                        _ = actions.toggleFavourite(detail.id)
                    }
                    .buttonStyle(.shellSecondary)
                    .disabled(detail.sampleNotice != nil)
                    .accessibilityIdentifier("shell.detail.favourite.\(detail.id.rawValue)")
                    Text(detail.favouriteFootnote)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if let sampleNotice = detail.sampleNotice {
                        Text(sampleNotice)
                            .font(.footnote)
                            .foregroundColor(Theme.StateColors.warning.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                DetailSectionView(title: "Capabilities") {
                    ForEach(detail.capabilityRows) { row in
                        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                            Image(systemName: row.symbolName)
                                .symbolRenderingMode(.monochrome)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title)
                                    .font(.headline)
                                    .foregroundColor(Theme.Colors.textPrimary.color)
                                if let value = row.valueText {
                                    Text(value)
                                        .font(.callout)
                                        .foregroundColor(Theme.Colors.textSecondary.color)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                DetailSectionView(title: "Integration") {
                    DetailTextRow(title: detail.integrationTitle, value: detail.integrationHealthText)
                }
            }
            .padding(Theme.Detail.outerPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DetailSheetBackground())
        .accessibilityIdentifier("shell.detail")
    }
}

/// Detail sheets may use the owner-approved regular material. Reduce
/// Transparency and native Increase Contrast replace it with the opaque
/// surface token rather than relying on translucency for separation.
private struct DetailSheetBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var useOpaqueSurface: Bool {
        if reduceTransparency { return true }
        switch colorSchemeContrast {
        case .increased: return true
        case .standard: return false
        @unknown default: return false
        }
    }

    var body: some View {
        Group {
            if useOpaqueSurface {
                Theme.Colors.surface.color
            } else {
                Rectangle()
                    .fill(.regularMaterial)
            }
        }
        .ignoresSafeArea()
    }
}

private struct DetailSectionView<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(Theme.Detail.outerPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(Theme.Colors.tileOffFallback.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
        )
        .accessibilityElement(children: .contain)
    }
}

private struct DetailTextRow: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
