import Testing
import CoreGraphics
import SwiftUI
@testable import HOMEos

/// Pins the owner-required pill-slider semantics: immediate local indicator
/// updates during horizontal direct manipulation, vertical-scroll direction
/// locking, no commit streaming, exactly one commit on release, explicit
/// increment/decrement commits, clamping, stepping and right-to-left math.
struct DeviceDetailPillSliderModelTests {

    @Test func initialValueIsClampedAndQuantized() {
        let low = PillSliderModel(minimumValue: 1, maximumValue: 100, step: 5, initialValue: -20)
        #expect(low.committedValue == 1)
        #expect(low.displayedValue == 1)

        let high = PillSliderModel(minimumValue: 1, maximumValue: 100, step: 5, initialValue: 130)
        #expect(high.committedValue == 100)

        let stepped = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 5, initialValue: 63)
        #expect(stepped.committedValue == 65)
    }

    @Test func dragUpdatesDisplayedValueImmediatelyWithoutCommitting() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 1, initialValue: 50)
        model.beginDirectManipulation()
        model.updateDirectManipulation(fraction: 0.626)

        #expect(model.displayedValue == 63)
        // The committed value is untouched until release: this is the hard
        // boundary that prevents network-command streaming during a drag.
        #expect(model.committedValue == 50)
        #expect(model.isDirectlyManipulating)
    }

    @Test func dragReleaseProducesExactlyOneCommit() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 1, initialValue: 50)
        model.beginDirectManipulation()
        model.updateDirectManipulation(fraction: 0.6)
        let commit = model.endDirectManipulation()

        #expect(commit == PillSliderCommit(value: 60, previousValue: 50, source: .dragRelease))
        #expect(model.committedValue == 60)
        #expect(!model.isDirectlyManipulating)
        // Ending again does not emit a duplicate command.
        #expect(model.endDirectManipulation() == nil)
    }

    @Test func draggingAwayAndBackProducesNoRedundantCommit() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 1, initialValue: 50)
        model.beginDirectManipulation()
        model.updateDirectManipulation(fraction: 0.9)
        model.updateDirectManipulation(fraction: 0.5)
        #expect(model.endDirectManipulation() == nil)
        #expect(model.committedValue == 50)
    }

    @Test func dragFractionsAreClampedAtEndpoints() {
        var model = PillSliderModel(minimumValue: 10, maximumValue: 20, step: 0.5, initialValue: 15)
        model.updateDirectManipulation(fraction: -1)
        #expect(model.displayedValue == 10)
        model.updateDirectManipulation(fraction: 2)
        #expect(model.displayedValue == 20)
    }

    @Test func cancelRestoresCommittedValueWithoutCommit() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 1, initialValue: 50)
        model.updateDirectManipulation(fraction: 0.8)
        #expect(model.displayedValue == 80)
        model.cancelDirectManipulation()
        #expect(model.displayedValue == 50)
        #expect(model.committedValue == 50)
        #expect(!model.isDirectlyManipulating)
    }

    @Test func incrementCommitsOnceAndClampsAtMaximum() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 10, initialValue: 90)
        let first = model.increment()
        #expect(first == PillSliderCommit(value: 100, previousValue: 90, source: .increment))
        // Already at the endpoint: an explicit increment is a no-op rather
        // than a duplicate backend commit.
        #expect(model.increment() == nil)
        #expect(model.committedValue == 100)
    }

    @Test func decrementCommitsOnceAndClampsAtMinimum() {
        var model = PillSliderModel(minimumValue: 5, maximumValue: 32, step: 0.5, initialValue: 5.5)
        let first = model.decrement()
        #expect(first == PillSliderCommit(value: 5, previousValue: 5.5, source: .decrement))
        #expect(model.decrement() == nil)
        #expect(model.committedValue == 5)
    }

    @Test func externalSynchronizationCannotInterruptActiveDrag() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 1, initialValue: 50)
        model.updateDirectManipulation(fraction: 0.7)
        model.synchronizeExternalValue(20)
        #expect(model.displayedValue == 70)
        #expect(model.committedValue == 50)

        let commit = model.endDirectManipulation()
        #expect(commit?.value == 70)
        model.synchronizeExternalValue(20)
        #expect(model.committedValue == 20)
        #expect(model.displayedValue == 20)
    }

    @Test func dragFractionUsesExactHorizontalInset() {
        // Width 312 with 16 pt insets leaves a 280 pt travel area.
        #expect(PillSliderModel.dragFraction(locationX: 16, width: 312, horizontalInset: 16) == 0)
        #expect(PillSliderModel.dragFraction(locationX: 296, width: 312, horizontalInset: 16) == 1)
        #expect(PillSliderModel.dragFraction(locationX: 156, width: 312, horizontalInset: 16) == 0.5)
    }

    @Test func rightToLeftDragFractionIsMirrored() {
        let leading = PillSliderModel.dragFraction(locationX: 16, width: 312, horizontalInset: 16, isRightToLeft: true)
        let trailing = PillSliderModel.dragFraction(locationX: 296, width: 312, horizontalInset: 16, isRightToLeft: true)
        #expect(leading == 1)
        #expect(trailing == 0)
    }

    @Test func dragAxisWaitsForARealDirectionBeforeManipulating() {
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 0, height: 0)) == .undecided)
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 7.9, height: 0)) == .undecided)
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 0, height: -7.9)) == .undecided)
    }

    @Test func horizontalDragAxisRequiresClearHorizontalDominance() {
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 8, height: 0)) == .horizontal)
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: -11, height: 8)) == .horizontal)
        // Diagonal ties and near-ties favour the surrounding vertical
        // ScrollView. This prevents an attempted scroll from becoming an
        // accidental thermostat/brightness value commit.
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 8, height: 8)) == .vertical)
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 9, height: 8)) == .vertical)
    }

    @Test func verticalDragAxisPreservesDetailScrolling() {
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 0, height: 8)) == .vertical)
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 3, height: -20)) == .vertical)
    }

    @Test func nonFiniteDragAxisInputNeverManipulates() {
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: CGFloat.nan, height: 20)) == .undecided)
        #expect(PillSliderModel.dragAxis(translation: CGSize(width: 20, height: CGFloat.infinity)) == .undecided)
    }

    @Test func nonFiniteAndNarrowDragInputIsSafe() {
        #expect(PillSliderModel.dragFraction(locationX: .nan, width: 312, horizontalInset: 16) == 0)
        #expect(PillSliderModel.dragFraction(locationX: 20, width: 20, horizontalInset: 16) == 0)
    }

    @Test func fractionalTemperatureSteppingIsExact() {
        #expect(PillSliderModel.quantizedClamped(21.26, minimum: 5, maximum: 32, step: 0.5) == 21.5)
        #expect(PillSliderModel.quantizedClamped(21.24, minimum: 5, maximum: 32, step: 0.5) == 21)
        #expect(PillSliderModel.quantizedClamped(31.9, minimum: 5, maximum: 32, step: 0.5) == 32)
    }

    @Test func displayedFractionReflectsQuantizedValue() {
        var model = PillSliderModel(minimumValue: 0, maximumValue: 100, step: 1, initialValue: 50)
        #expect(model.displayedFraction == 0.5)
        model.updateDirectManipulation(fraction: 0.75)
        #expect(model.displayedValue == 75)
        #expect(model.displayedFraction == 0.75)
    }

    @Test func nativeColorSchemeContrastIsInterpretedTruthfully() {
        #expect(DeviceDetailAccessibility.isIncreasedContrast(.increased))
        #expect(!DeviceDetailAccessibility.isIncreasedContrast(.standard))
    }

    @Test func inlineValueMovesOutsideBeforeLargeTextCanClip() {
        for category in [ContentSizeCategory.extraSmall, .small, .medium, .large] {
            #expect(PillSliderLayout.showsInlineValue(category))
        }
        for category in [
            ContentSizeCategory.extraLarge,
            .extraExtraLarge,
            .extraExtraExtraLarge,
            .accessibilityMedium,
            .accessibilityLarge,
            .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge,
            .accessibilityExtraExtraExtraLarge
        ] {
            #expect(!PillSliderLayout.showsInlineValue(category))
        }
    }

    @Test func adjustableControlHasAConciseAdjustmentHint() {
        #expect(PillSliderAccessibility.adjustmentHint == "Swipe up or down to adjust the value.")
    }

    @Test func endpointAccessibilityFallbackNeverUsesRawSymbolNames() {
        #expect(PillSliderAccessibility.endpointLabel(
            explicitLabel: nil,
            fallbackLabel: PillSliderAccessibility.decreaseEndpointFallbackLabel
        ) == "Decrease")
        #expect(PillSliderAccessibility.endpointLabel(
            explicitLabel: "  \n ",
            fallbackLabel: PillSliderAccessibility.increaseEndpointFallbackLabel
        ) == "Increase")
        #expect(PillSliderAccessibility.endpointLabel(
            explicitLabel: "Lower brightness",
            fallbackLabel: PillSliderAccessibility.decreaseEndpointFallbackLabel
        ) == "Lower brightness")
        #expect(PillSliderAccessibility.decreaseEndpointFallbackLabel != "minus")
        #expect(PillSliderAccessibility.increaseEndpointFallbackLabel != "plus")
    }
}
