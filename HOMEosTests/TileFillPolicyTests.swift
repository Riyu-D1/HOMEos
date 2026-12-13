import Testing
@testable import HOMEos

/// Verifies the Reduce Transparency / Increase Contrast fallback policy and
/// the tile state treatments, independently and in combination, in both
/// appearances — the exact matrix design-system.md section 8 requires.
struct TileFillPolicyTests {

    private func resolve(
        state: TileVisualState,
        isPressed: Bool = false,
        appearance: ThemeAppearance = .light,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ResolvedTileBackground {
        TileFillPolicy.resolve(
            state: state,
            isPressed: isPressed,
            appearance: appearance,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
    }

    // MARK: Default environment (transparency allowed, no increased contrast)

    @Test func offTileUsesThinMaterialOnlyWhenTransparencyAllowed() {
        let resolved = resolve(state: .off)
        #expect(resolved.fill == .thinMaterial)
        // The decorative hairline at documented reduced emphasis.
        #expect(resolved.borderColor == Theme.Colors.tileOffBorder.light)
        #expect(resolved.borderWidth == 0.5)
        #expect(!resolved.borderDashed)
    }

    @Test func activeTileUsesTranslucentFillByDefault() {
        let light = resolve(state: .on, appearance: .light)
        #expect(light.fill == .color(.white.withAlpha(0.92)))
        #expect(light.borderColor == Theme.Colors.tileOnBorder.light)

        let dark = resolve(state: .on, appearance: .dark)
        #expect(dark.fill == .color(.white.withAlpha(0.88)))
    }

    @Test func activeTileUsesDarkTextInBothAppearances() {
        for appearance in [ThemeAppearance.light, .dark] {
            let resolved = resolve(state: .on, appearance: appearance)
            #expect(resolved.primaryText == SRGBColor.verified(hex: "#1C1C1E"))
            #expect(resolved.secondaryText == SRGBColor.verified(hex: "#4A4740"))
        }
    }

    @Test func offTileUsesStandardTextTokens() {
        let light = resolve(state: .off, appearance: .light)
        #expect(light.primaryText == SRGBColor.verified(hex: "#1D1D1F"))
        #expect(light.secondaryText == SRGBColor.verified(hex: "#5C5A55"))

        let dark = resolve(state: .off, appearance: .dark)
        #expect(dark.primaryText == SRGBColor.verified(hex: "#F2F1EC"))
        #expect(dark.secondaryText == SRGBColor.verified(hex: "#B8B7AF"))
    }

    @Test func pressedStatesHaveDistinctTreatments() {
        // Pressed active uses the pressed fill token.
        let pressedOn = resolve(state: .on, isPressed: true, appearance: .light)
        #expect(pressedOn.fill == .color(.white.withAlpha(0.78)))
        let pressedOnDark = resolve(state: .on, isPressed: true, appearance: .dark)
        #expect(pressedOnDark.fill == .color(.white.withAlpha(0.72)))

        // Pressed off over material keeps the material and adds a visible scrim.
        let pressedOff = resolve(state: .off, isPressed: true, appearance: .light)
        #expect(pressedOff.fill == .thinMaterial)
        #expect(pressedOff.pressedScrim != nil)
        let pressedOffDark = resolve(state: .off, isPressed: true, appearance: .dark)
        #expect(pressedOffDark.pressedScrim != nil)
        #expect(pressedOffDark.pressedScrim != pressedOff.pressedScrim)

        // Unpressed fills carry no scrim.
        #expect(resolve(state: .off).pressedScrim == nil)
        #expect(resolve(state: .on).pressedScrim == nil)
    }

    // MARK: Pressed-active fallback under opaque policy (RT/IC feedback bug)

    @Test func pressedActiveUsesOpaqueFallbackUnderReduceTransparency() {
        for appearance in [ThemeAppearance.light, .dark] {
            let pressed = resolve(state: .on, isPressed: true, appearance: appearance, reduceTransparency: true)
            let expected = Theme.Colors.tileOnPressedOpaqueFallback.resolve(for: appearance)
            #expect(pressed.fill == .color(expected))
            // Critically distinct from the unpressed opaque white — this is
            // the only press feedback when Reduce Motion removes the scale.
            let unpressed = resolve(state: .on, isPressed: false, appearance: appearance, reduceTransparency: true)
            #expect(unpressed.fill == .color(.white))
            #expect(pressed.fill != unpressed.fill)
        }
    }

    @Test func pressedActiveUsesOpaqueFallbackUnderIncreaseContrast() {
        for appearance in [ThemeAppearance.light, .dark] {
            let pressed = resolve(state: .on, isPressed: true, appearance: appearance, increaseContrast: true)
            let expected = Theme.Colors.tileOnPressedOpaqueFallback.resolve(for: appearance)
            #expect(pressed.fill == .color(expected))
            let unpressed = resolve(state: .on, isPressed: false, appearance: appearance, increaseContrast: true)
            #expect(pressed.fill != unpressed.fill)
        }
    }

    @Test func pressedFeedbackExistsInEveryRTICCombination() {
        // Full matrix: active/off × pressed/unpressed × RT × IC independent
        // and combined × light/dark. In every cell the pressed treatment must
        // be distinguishable from the unpressed treatment without relying on
        // motion: either the fill itself differs or a pressed scrim appears.
        for appearance in [ThemeAppearance.light, .dark] {
            for reduceTransparency in [false, true] {
                for increaseContrast in [false, true] {
                    for activeState in [TileVisualState.on, TileVisualState.off] {
                        let pressed = resolve(
                            state: activeState,
                            isPressed: true,
                            appearance: appearance,
                            reduceTransparency: reduceTransparency,
                            increaseContrast: increaseContrast
                        )
                        let unpressed = resolve(
                            state: activeState,
                            isPressed: false,
                            appearance: appearance,
                            reduceTransparency: reduceTransparency,
                            increaseContrast: increaseContrast
                        )
                        let fillDiffers = pressed.fill != unpressed.fill
                        let scrimAppears = pressed.pressedScrim != nil && unpressed.pressedScrim == nil
                        #expect(
                            fillDiffers || scrimAppears,
                            """
                            pressed must be visibly distinct: state \(activeState) \
                            appearance \(appearance) RT \(reduceTransparency) IC \(increaseContrast)
                            """
                        )
                    }
                }
            }
        }
    }

    @Test func pressedOpaqueActiveFallbackIsNeverTranslucent() {
        // The pressed-active fallback must be a solid color — translucent
        // pressed feedback would be invisible over an opaque unpressed white.
        for reduceTransparency in [false, true] {
            for increaseContrast in [false, true] where reduceTransparency || increaseContrast {
                for appearance in [ThemeAppearance.light, .dark] {
                    let pressed = resolve(
                        state: .on,
                        isPressed: true,
                        appearance: appearance,
                        reduceTransparency: reduceTransparency,
                        increaseContrast: increaseContrast
                    )
                    if case .color(let color) = pressed.fill {
                        #expect(color.alpha == 1)
                    } else {
                        Issue.record("pressed active fill must be a color under the opaque policy")
                    }
                }
            }
        }
    }

    // MARK: Increased Contrast text strengthening

    @Test func increaseContrastResolvesStrengthenedLightSecondaryText() {
        // On off/neutral tiles the light secondary text switches to the
        // deliberately strengthened 7.39:1 variant under Increase Contrast…
        let strengthened = resolve(state: .off, appearance: .light, increaseContrast: true)
        #expect(strengthened.secondaryText == SRGBColor.verified(hex: "#4A4844"))
        // …while the normal environment keeps the exact owner-mandated value.
        let normal = resolve(state: .off, appearance: .light)
        #expect(normal.secondaryText == SRGBColor.verified(hex: "#5C5A55"))
        // Reduce Transparency alone does not switch the text variant — it is
        // a contrast accommodation, not a transparency one.
        let rtOnly = resolve(state: .off, appearance: .light, reduceTransparency: true)
        #expect(rtOnly.secondaryText == SRGBColor.verified(hex: "#5C5A55"))
    }

    @Test func increaseContrastDarkSecondaryTextSerializesUnchanged() {
        // Dark secondary already measures 7.60:1 — above the enhanced target —
        // so its increased-contrast variant is deliberately the same value.
        let strengthened = resolve(state: .off, appearance: .dark, increaseContrast: true)
        #expect(strengthened.secondaryText == SRGBColor.verified(hex: "#B8B7AF"))
        #expect(strengthened.primaryText == SRGBColor.verified(hex: "#F2F1EC"))
    }

    @Test func activeTileTextIsUnaffectedByIncreaseContrastVariants() {
        // Active-tile text colors are uniform tokens measuring far above the
        // enhanced target; their increased-contrast variants deliberately
        // serialize the same values in both appearances.
        for appearance in [ThemeAppearance.light, .dark] {
            let resolved = resolve(state: .on, appearance: appearance, increaseContrast: true)
            #expect(resolved.primaryText == SRGBColor.verified(hex: "#1C1C1E"))
            #expect(resolved.secondaryText == SRGBColor.verified(hex: "#4A4740"))
        }
    }

    // MARK: Reduce Transparency

    @Test func reduceTransparencyReplacesMaterialWithOpaqueFallback() {
        for appearance in [ThemeAppearance.light, .dark] {
            let resolved = resolve(state: .off, appearance: appearance, reduceTransparency: true)
            let expected = Theme.Colors.tileOffFallback.resolve(for: appearance)
            #expect(resolved.fill == .color(expected))
            #expect(resolved.fill != .thinMaterial)

            let pressed = resolve(state: .off, isPressed: true, appearance: appearance, reduceTransparency: true)
            let expectedPressed = Theme.Colors.tileOffPressedFallback.resolve(for: appearance)
            #expect(pressed.fill == .color(expectedPressed))
        }
    }

    @Test func reduceTransparencyMakesActiveTileOpaqueWhite() {
        for appearance in [ThemeAppearance.light, .dark] {
            let resolved = resolve(state: .on, appearance: appearance, reduceTransparency: true)
            #expect(resolved.fill == .color(.white))
            // Fully opaque: the normal alpha compositing is not preserved.
            if case .color(let color) = resolved.fill {
                #expect(color.alpha == 1)
            } else {
                Issue.record("expected opaque color fill")
            }
        }
    }

    @Test func reduceTransparencyAddsSeparatorEdge() {
        let resolved = resolve(state: .off, reduceTransparency: true)
        #expect(resolved.borderColor == Theme.Colors.separator.light)
        #expect(resolved.borderWidth == 0.5)

        let dark = resolve(state: .off, appearance: .dark, reduceTransparency: true)
        #expect(dark.borderColor == Theme.Colors.separator.dark)
    }

    // MARK: Increase Contrast

    @Test func increaseContrastUsesFullStrengthBorderAtOnePoint() {
        for appearance in [ThemeAppearance.light, .dark] {
            for state in [TileVisualState.off, .on] {
                let resolved = resolve(state: state, appearance: appearance, increaseContrast: true)
                let expected = Theme.Colors.tileOffBorderFullStrength.resolve(for: appearance)
                #expect(resolved.borderColor == expected)
                #expect(resolved.borderColor.alpha == 1)
                #expect(resolved.borderWidth == 1)
            }
        }
    }

    @Test func increaseContrastDoesNotRelyOnTranslucency() {
        // Increase Contrast alone forces opaque surfaces even when Reduce
        // Transparency is off.
        let off = resolve(state: .off, increaseContrast: true)
        #expect(off.fill != .thinMaterial)
        #expect(off.fill == .color(Theme.Colors.tileOffFallback.light))

        let on = resolve(state: .on, increaseContrast: true)
        #expect(on.fill == .color(.white))
    }

    @Test func reduceTransparencyAndIncreaseContrastTogether() {
        let resolved = resolve(
            state: .off,
            appearance: .dark,
            reduceTransparency: true,
            increaseContrast: true
        )
        // Increase Contrast border wins; fills stay opaque.
        #expect(resolved.borderWidth == 1)
        #expect(resolved.borderColor == Theme.Colors.tileOffBorderFullStrength.dark)
        #expect(resolved.fill == .color(Theme.Colors.tileOffFallback.dark))

        let on = resolve(
            state: .on,
            appearance: .light,
            reduceTransparency: true,
            increaseContrast: true
        )
        #expect(on.fill == .color(.white))
        #expect(on.borderWidth == 1)
    }

    // MARK: Pending/optimistic

    @Test func pendingUsesRequestedEndStateFillWithUnconfirmedCue() {
        // Pending-on presents the requested active treatment…
        let pendingOn = resolve(state: .pending(requestedActive: true))
        let confirmedOn = resolve(state: .on)
        #expect(pendingOn.fill == confirmedOn.fill)
        #expect(pendingOn.primaryText == confirmedOn.primaryText)
        // …but remains visually distinguishable as unconfirmed.
        #expect(pendingOn.borderDashed)
        #expect(!confirmedOn.borderDashed)

        // Pending-off presents the neutral treatment, still dashed.
        let pendingOff = resolve(state: .pending(requestedActive: false))
        #expect(pendingOff.fill == .thinMaterial)
        #expect(pendingOff.borderDashed)
    }

    @Test func pendingPolicyHoldsUnderAccessibilityFlags() {
        let pendingOn = resolve(
            state: .pending(requestedActive: true),
            reduceTransparency: true,
            increaseContrast: true
        )
        #expect(pendingOn.fill == .color(.white))
        #expect(pendingOn.borderDashed)
    }

    // MARK: Accent resolution

    @Test func accentUsesBrightVariantOnActiveTileEvenInDarkMode() {
        let accent = Theme.Accents.lights
        // Active tiles remain bright in dark mode, so the bright/light-surface
        // variant applies even when the system appearance is dark.
        #expect(
            TileFillPolicy.resolveAccent(accent, state: .on, appearance: .dark)
                == accent.onLightSurface
        )
        #expect(
            TileFillPolicy.resolveAccent(accent, state: .pending(requestedActive: true), appearance: .dark)
                == accent.onLightSurface
        )
    }

    @Test func accentFollowsSurfaceOnOffTiles() {
        let accent = Theme.Accents.plugs
        #expect(
            TileFillPolicy.resolveAccent(accent, state: .off, appearance: .light)
                == accent.onLightSurface
        )
        #expect(
            TileFillPolicy.resolveAccent(accent, state: .off, appearance: .dark)
                == accent.onDarkSurface
        )
        #expect(
            TileFillPolicy.resolveAccent(accent, state: .pending(requestedActive: false), appearance: .dark)
                == accent.onDarkSurface
        )
    }
}
