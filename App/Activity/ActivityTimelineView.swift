import SwiftUI
import HomeCore

/// Reusable durable-activity timeline.
///
/// This view deliberately consumes a fully prepared `ActivityTimelineModel`;
/// it does not subscribe to `HomeController.eventStream()`, infer realtime
/// delivery, sort/filter in `body`, construct formatters in `body` or create
/// per-row timers. A later shell integration can load
/// `HomeController.recentEvents(limit:)`, map it once, and pass the result in.
struct ActivityTimelineView: View {
    let model: ActivityTimelineModel
    var retryAction: (() -> Void)?
    var addIntegrationAction: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.sizeCategory) private var sizeCategory

    /// Native iPadOS-15-safe Increase Contrast environment value.
    private var increaseContrast: Bool {
        switch colorSchemeContrast {
        case .increased: return true
        case .standard: return false
        @unknown default: return false
        }
    }

    init(
        model: ActivityTimelineModel,
        retryAction: (() -> Void)? = nil,
        addIntegrationAction: (() -> Void)? = nil
    ) {
        self.model = model
        self.retryAction = retryAction
        self.addIntegrationAction = addIntegrationAction
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
                if model.showsLiveOnlyInvalidationNotice {
                    liveOnlyNotice
                }
                content
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.vertical, Theme.Spacing.sectionSpacing)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .empty(let title, let message):
            emptyState(title: title, message: message)
        case .error(let title, let message):
            errorState(title: title, message: message)
        case .sections(let sections):
            ForEach(sections) { section in
                sectionView(section)
            }
        }
    }

    private var liveOnlyNotice: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
            Image(systemName: SymbolCatalog.status.staleHistoryDelayed.activeName)
                .font(.body)
                .foregroundColor(Theme.StateColors.offlineStale.color)
                .accessibilityHidden(true)
            Text(ActivityTimelineModel.liveOnlyInvalidationNotice)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBackground)
        .overlay(panelBorder)
        .accessibilityElement(children: .combine)
    }

    private func sectionView(_ section: ActivitySectionPresentation) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(section.title)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: Theme.Spacing.headerToContent) {
                ForEach(section.rows) { row in
                    rowView(row)
                }
            }
        }
        .padding(.bottom, Theme.Spacing.headerToContent)
    }

    private func rowView(_ row: ActivityRowPresentation) -> some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                accessibilityRowLayout(row)
            } else {
                standardRowLayout(row)
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBackground)
        .overlay(panelBorder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }

    private func standardRowLayout(_ row: ActivityRowPresentation) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
            rowSymbol(row)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Text(row.title)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = row.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Spacing.headerToContent)
            Text(row.timeText)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func accessibilityRowLayout(_ row: ActivityRowPresentation) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
                rowSymbol(row)
                Text(row.title)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail = row.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(row.timeText)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rowSymbol(_ row: ActivityRowPresentation) -> some View {
        Image(systemName: row.symbolName)
            .font(.body)
            .foregroundColor(toneColor(row.tone))
            .frame(minWidth: Theme.Spacing.baseGrid * 3, alignment: .leading)
            .accessibilityHidden(true)
    }

    private func emptyState(title: String, message: String) -> some View {
        statePanel(
            symbolName: SymbolCatalog.status.staleHistoryDelayed.activeName,
            symbolColor: Theme.Colors.textSecondary.color,
            title: title,
            message: message
        ) {
            if let addIntegrationAction {
                ActivityActionButton(
                    title: "Set up integration",
                    systemImage: SymbolCatalog.status.add.activeName,
                    prominent: true,
                    action: addIntegrationAction
                )
            }
            if let retryAction {
                ActivityActionButton(
                    title: "Refresh activity",
                    systemImage: SymbolCatalog.status.refresh.activeName,
                    prominent: false,
                    action: retryAction
                )
            }
        }
    }

    private func errorState(title: String, message: String) -> some View {
        statePanel(
            symbolName: SymbolCatalog.status.warningDegraded.activeName,
            symbolColor: Theme.StateColors.warning.color,
            title: title,
            message: message
        ) {
            if let retryAction {
                ActivityActionButton(
                    title: "Try again",
                    systemImage: SymbolCatalog.status.refresh.activeName,
                    prominent: true,
                    action: retryAction
                )
            }
        }
    }

    private func statePanel<Actions: View>(
        symbolName: String,
        symbolColor: Color,
        title: String,
        message: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
                Image(systemName: symbolName)
                    .font(.title3)
                    .foregroundColor(symbolColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                    Text(title)
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(.body)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Group {
                if sizeCategory.isAccessibilityCategory {
                    VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                        actions()
                    }
                } else {
                    HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                        actions()
                    }
                }
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBackground)
        .overlay(panelBorder)
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
            .fill(Theme.Colors.surface.color)
    }

    private var panelBorder: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
            .stroke(
                increaseContrast
                    ? Theme.Colors.tileOffBorderFullStrength.color
                    : Theme.Colors.separator.color,
                lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
            )
    }

    private func toneColor(_ tone: ActivityRowTone) -> Color {
        switch tone {
        case .neutral:
            return Theme.Colors.textSecondary.color
        case .information:
            let accent = colorScheme == .dark
                ? Theme.Accents.securityCamera.onDarkSurface
                : Theme.Accents.securityCamera.onLightSurface
            return accent.color
        case .success:
            return Theme.StateColors.success.color
        case .warning:
            return Theme.StateColors.warning.color
        case .critical:
            return Theme.StateColors.critical.color
        }
    }
}

/// A 44 pt-minimum explicit action button using the rectangular button radius
/// mandated by the design system. Buttons are real controls with text labels;
/// symbols are decorative accelerators only.
private struct ActivityActionButton: View {
    let title: String
    let systemImage: String
    let prominent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.headerToContent) {
                Image(systemName: systemImage)
                    .font(.body)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
            .padding(.horizontal, Theme.Spacing.controlRow)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(prominent ? Theme.Colors.textPrimary.color : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .stroke(prominent ? Color.clear : Theme.Colors.textSecondary.color, lineWidth: Theme.Border.hairlineWidth)
            )
            .foregroundColor(prominent ? Theme.Colors.surface.color : Theme.Colors.textPrimary.color)
        }
        .buttonStyle(.shellActionFeedback(prominent: prominent))
        .accessibilityLabel(title)
    }
}
