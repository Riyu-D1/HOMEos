import Testing
@testable import HOMEos

/// Verifies the pending/optimistic copy and accessibility model plus the
/// static ring indicator constants (design-system.md sections 6 and 12):
/// concise copy with typographic ellipsis, requested-on/off distinction,
/// explicitly unconfirmed accessibility semantics, and no confirmed-success
/// presentation anywhere in the pending treatment.
struct TilePendingPresentationTests {

    // MARK: Copy

    @Test func pendingCopyUsesTypographicEllipsisAndSentenceCase() {
        let on = TilePendingPresentation.pendingPowerLabel(turningOn: true)
        let off = TilePendingPresentation.pendingPowerLabel(turningOn: false)
        #expect(on == "Turning on…")
        #expect(off == "Turning off…")
        // Typographic ellipsis U+2026, never three ASCII dots.
        #expect(on.contains("\u{2026}"))
        #expect(!on.contains("..."))
        #expect(off.contains("\u{2026}"))
        // Concise: short enough for a single tile state line.
        #expect(on.count <= 20)
        #expect(off.count <= 20)
    }

    @Test func requestedOnAndOffProduceDistinctCopy() {
        // The copy must distinguish the requested direction: a user who
        // toggled off must not read "Turning on…".
        #expect(
            TilePendingPresentation.pendingPowerLabel(turningOn: true)
                != TilePendingPresentation.pendingPowerLabel(turningOn: false)
        )
        #expect(
            TilePendingPresentation.pendingAccessibilityValue(turningOn: true)
                != TilePendingPresentation.pendingAccessibilityValue(turningOn: false)
        )
    }

    // MARK: Accessibility semantics — never confirmed success

    @Test func pendingAccessibilityValueIsExplicitlyUnconfirmed() {
        for turningOn in [true, false] {
            let value = TilePendingPresentation.pendingAccessibilityValue(turningOn: turningOn)
            // Progressive wording says the command is still in flight…
            #expect(value.lowercased().contains("turning"))
            // …and the unconfirmed qualifier removes any success implication.
            #expect(value.lowercased().contains("not yet confirmed"))
        }
    }

    @Test func pendingSemanticsNeverDescribeEndStateAsConfirmed() {
        // The audit-critical negative property: neither the visible copy nor
        // the accessibility value may read as the bare confirmed end state.
        let confirmedStateWords = ["On", "Off"]
        for turningOn in [true, false] {
            let label = TilePendingPresentation.pendingPowerLabel(turningOn: turningOn)
            let value = TilePendingPresentation.pendingAccessibilityValue(turningOn: turningOn)
            for word in confirmedStateWords {
                #expect(label != word)
                #expect(value != word)
            }
            // Nor may they exactly match common confirmed phrasing.
            #expect(!label.lowercased().hasPrefix("is "))
            #expect(value != (turningOn ? "On" : "Off"))
        }
    }

    // MARK: Resolution over tile states

    @Test func confirmedStatesProduceNoPendingTreatment() {
        for state in [TileVisualState.off, .on] {
            let resolution = TilePendingPresentation.resolve(state)
            #expect(!resolution.showsPendingIndicator)
            #expect(resolution.pendingLabel == nil)
            #expect(resolution.accessibilityValue == nil)
            #expect(resolution.requestedActive == nil)
        }
    }

    @Test func pendingStatesProduceFullUnconfirmedTreatment() {
        let onResolution = TilePendingPresentation.resolve(.pending(requestedActive: true))
        #expect(onResolution.showsPendingIndicator)
        #expect(onResolution.pendingLabel == "Turning on…")
        #expect(onResolution.accessibilityValue == "Turning on, not yet confirmed")
        #expect(onResolution.requestedActive == true)

        let offResolution = TilePendingPresentation.resolve(.pending(requestedActive: false))
        #expect(offResolution.showsPendingIndicator)
        #expect(offResolution.pendingLabel == "Turning off…")
        #expect(offResolution.accessibilityValue == "Turning off, not yet confirmed")
        #expect(offResolution.requestedActive == false)
    }

    // MARK: Static ring constants (no spinning, no fractional implication)

    @Test func ringMetricsAreQuietAndPositive() {
        // The ring reads as a small badge next to the 22 pt capability symbol…
        #expect(Theme.PendingIndicator.ringDiameter > 0)
        #expect(Theme.PendingIndicator.ringDiameter < Theme.Tile.symbolSize)
        #expect(Theme.PendingIndicator.ringLineWidth > 0)
        #expect(Theme.PendingIndicator.ringLineWidth < Theme.PendingIndicator.ringDiameter / 2)
        // …with sane spacing to its label.
        #expect(Theme.PendingIndicator.ringToLabelSpacing > 0)
        #expect(Theme.PendingIndicator.ringToLabelSpacing.truncatingRemainder(dividingBy: 4) == 0)
    }
}
