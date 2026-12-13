# Skill and guidance material used

This file records the exact local skill files reviewed while preparing the HOMEos design groundwork. The files are outside this repository and were used as evidence, not copied into it. Owner-mandated values and the iPadOS 15/backend contract override borrowed guidance whenever they conflict.

## Precedence used for conflicts

1. The user's explicit design decisions and product brief.
2. `docs/frontend-contract.md`, `docs/architecture.md`, the iPadOS 15.0 deployment target and the iPad mini 4 hardware constraint.
3. Apple Human Interface Guidelines and SwiftUI availability facts.
4. Transferable accessibility, layout, copy, motion and performance principles.
5. Everything else. Browser-, React-, Expo-, server- or post-iOS-15-specific instructions were deliberately rejected when they did not apply.

## Taste and interface-craft material

Reviewed files:

- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/gate.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/system.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/icons.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/motion.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/perf.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/cards.md`
- `/Users/deepakdiwan/homeos-skills/taste-skill/skills/taste-skill/references/layout-v4.md`

Applied:

- Treat polish as a system: hierarchy, spacing, state honesty, copy, motion and performance must agree rather than being layered on separately.
- Prefer calm, purposeful interfaces over decoration; use active state and emphasis only where they carry meaning.
- Test reduced motion, empty/error/loading states, text truncation and low-end hardware as first-class states.
- Keep animation interruptible and short; do not use continuous decorative motion.
- Use typographic ellipsis characters where appropriate and give errors a useful next step.

Deliberately ignored:

- HTML, CSS, browser viewport, fixed-height “one section per screen” and React-specific implementation advice.
- Any instruction that would require a server, Vercel deployment model or web rendering path.
- Visual examples that depend on large desktop screens rather than a 1024×768-point iPad mini 4-class canvas.

## Web-design guideline material

Reviewed files:

- `/Users/deepakdiwan/homeos-skills/agent-skills/skills/web-design-guidelines/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agent-skills/skills/web-design-guidelines/references/command.md`

Applied only where platform-independent:

- Use direct, specific button labels.
- Avoid dead-end empty states.
- Confirm destructive or irreversible actions.
- Give concise errors with a next step.
- Respect reduced-motion preferences.

Deliberately ignored:

- CSS selectors, DOM semantics, React component structure, browser animation details, web-performance loading rules and all website-specific layout rules.

## Apple Human Interface Guidelines material

Reviewed files:

- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/apple-design/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-components-layout/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/accessibility.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/color.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/dark-mode.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/icons.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/layout.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/materials.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/motion.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/sf-symbols.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/typography.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-foundations/references/writing.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-platforms/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-platforms/references/designing-for-ios.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/hig-platforms/references/designing-for-ipados.md`

Applied:

- Adapt to orientation, multitasking width, Dynamic Type, Dark Mode, safe areas and localization rather than designing one frozen canvas.
- Group related content with space first and keep controls visually distinct from passive content.
- Use the San Francisco system font, built-in text styles, Dynamic Type, SF Symbols and system-provided controls as defaults.
- Do not communicate state through color alone; pair color with labels, icons and accessible state.
- Use system appearance adaptation and custom asset-catalog colors rather than fixed one-mode values.
- Keep motion purposeful, brief, optional and subordinate to control feedback.
- Materials may separate layers, but legibility and reduced-transparency fallbacks take priority.
- Write in plain, sentence-case, action-oriented language with a clear recovery action.

Deliberately ignored or filtered:

- Liquid Glass, scroll-edge effects, modern symbol effects, convertible-tab-bar APIs and windowing examples that are unavailable or unproven on iPadOS 15.
- visionOS/watchOS/tvOS guidance and game-specific motion guidance.
- Any suggestion that would replace the owner-mandated compact iPad sidebar with unrelated desktop/web navigation chrome. The sidebar remains deliberate product navigation, not generic chrome.

## SwiftUI material

Reviewed files:

- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-expert-skill/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-expert-skill/references/accessibility-patterns.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-expert-skill/references/latest-apis.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-expert-skill/references/performance-patterns.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-ui-patterns/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-ui-patterns/references/performance.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/swiftui-performance-audit/SKILL.md`

Applied:

- Use real `Button` controls rather than tap gestures, preserve accessible labels/values/traits and expose adjustable behavior for custom sliders.
- Prefer stable view identity, lazy grid/list containers, narrow observation, precomputed presentation data and no sorting/filtering/formatter creation inside `body`.
- Keep frequently changing event/scroll/timer values away from broad view dependencies.
- Measure on the real target rather than trusting simulator feel.
- For iPadOS 15, use `ObservableObject`/`@StateObject` patterns and iOS-15-safe navigation/presentation APIs.

Deliberately ignored:

- `@Observable`, `NavigationStack`, `NavigationSplitView`, presentation detents, `sensoryFeedback`, `Tab` API, zoom transitions, scroll-edge effects, `glassEffect`, `ConcentricRectangle`, modern `Slider` tick APIs and all other post-iOS-15 conveniences.
- The newest iOS 26 nested-lazy-scroll notes; they are useful context but not a runtime contract for this product.

## Mobile-design and mobile-native material

Reviewed files:

- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-design/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-design/platform-ios.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-design/mobile-color-system.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-design/mobile-typography.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-design/mobile-performance.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-design/mobile-navigation.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/mobile-native/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/building-native-ui/SKILL.md`

Applied:

- Touch-first hit targets, immediate press feedback, Dynamic Type, Dark Mode, contrast, redundant status cues, reduced motion and testing on old hardware.
- Platform input reality: the panel may be used by touch or a trackpad/keyboard, so pointer capability should not replace touch affordances.
- Avoid large eager collections and unnecessary full-screen recomputation on low-memory devices.

Deliberately ignored:

- Browser viewport units, tap-highlight CSS, web safe-area `env()` handling, user-agent/capability media queries, pull-to-refresh browser behavior and other mobile-web instructions.
- Expo Router, React Native navigation, `expo-glass-effect`, Android/web fallbacks and package recommendations. HOMEos is native SwiftUI, not Expo or React Native.

## Accessibility, design-system and layout material

Reviewed files:

- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/accessibility-compliance-accessibility-audit/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/ui-a11y/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/better-accessibility/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/better-layout/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/accessible-animation/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/accessible-animation/references/guide.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/design-system/SKILL.md`
- `/Users/deepakdiwan/homeos-skills/agentic-awesome-skills/skills/design-token-contrast/SKILL.md`

Applied:

- 4.5:1 normal-text contrast, 3:1 large-text and meaningful-graphic minimums, and measurement of actual foreground/background pairs in both appearances.
- Do not use color alone for state; pair it with words and symbols.
- 44×44-point-class targets, no overlapping hit areas, a non-pointer path for important interactions and accessible names for icon-only controls.
- Reduced motion is tiered: remove vestibular movement, keep short opacity/color transitions where they preserve orientation, and never rely on motion as the only signal.
- Group with whitespace first; one primary action per view; keep controls in stable, visible locations; allow text to grow and wrap.
- Tokens must be semantic and centrally defined rather than scattered hard-coded hex values.
- Transient status text should not destabilize persistent chrome.

Deliberately ignored:

- DOM/ARIA implementation details that have no native SwiftUI counterpart, except where they map conceptually to labels, roles, focus/order and announcements.
- Font self-hosting, webfont-loading, `prefers-reduced-motion` CSS and web token-checker implementation details.
- The animation guide's allowance to keep loading spinners as Tier 3 feedback. The owner's no-continuous-animation rule is stricter for HOMEos, so static loading copy is the default.
- Fixed web breakpoint rules. The grid is driven by the iPad content width, Dynamic Type and the owner's explicit single-column accessibility-size rule.

## Material deliberately omitted

The research branch behind this document deliberately created no generative design system, visual theme, `Theme.swift`, SwiftUI component or app-target implementation — the omission described the research scope, not a permanent state. The initial design-system foundations serialized from the groundwork now exist under `App/DesignSystem/` in the app target. Post-iOS-15 visual systems and APIs are noted only as exclusions. Reference images remain local-only and are documented in `docs/design/reference/README.md` rather than committed.
