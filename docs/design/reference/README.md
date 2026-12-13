# Design reference review

Reference capture date: **13 December 2026**.

The captures below were reviewed locally as temporary PNG files in `/tmp/homeos-reference/`. They are **not copied into this repository and must not be committed**. They include Apple marketing imagery, Apple interface screenshots and Apple Human Interface Guidelines artwork whose redistribution terms are separate from the public web pages. HOMEos may use the pages as design evidence, but it must draw its own interface rather than copying the artwork, screenshots or page composition.

## Captured public references

| Public URL | Local capture(s), retained outside the repo | What was examined |
| --- | --- | --- |
| <https://www.apple.com/uk/home-app/> | `apple-home.png`, `apple-home-full.png`, `home-hero-devices-crop.png` | Apple Home's cross-device hero presentation and high-level hierarchy: summary capsules, camera prominence, scenes and room grouping. The capture shows current Apple features that are not HOMEos commitments. |
| <https://www.apple.com/uk/home-app/> | `home-welcoming-crop.png` | Home-tab detail: compact climate/lights/security capsules, camera grid, scene buttons, room section headers and active/inactive accessory tile contrast. Useful evidence for glanceable hierarchy and touch-oriented grouping, not a layout to copy wholesale. |
| <https://www.apple.com/uk/home-app/> | `home-accessories-crop.png` | Camera/activity presentation: large media first, thumbnail strip, concise event summary, playback controls and dark media chrome. Relevant only as media hierarchy evidence; Ring's actual HOMEos capabilities remain constrained by the backend contract. |
| <https://developer.apple.com/design/human-interface-guidelines/designing-for-ipados> | `hig-ipados.png` | iPadOS-specific use of the larger display, support for multiple input modes, orientation and multitasking adaptation, control reachability and restraint around modal/full-screen transitions. Later windowing guidance is filtered through the iPadOS 15 target. |
| <https://developer.apple.com/design/human-interface-guidelines/layout> | `hig-layout.png` | Visual hierarchy, grouping, alignment, progressive disclosure, safe areas and adaptation to text-size, orientation, locale and window-size changes. The current page includes newer platform examples; only principles applicable to native iPadOS 15 are used. |
| <https://developer.apple.com/design/human-interface-guidelines/color> | `hig-color.png` | Semantic and dynamic color guidance, Dark Mode adaptation, avoiding color as the only signal and accessibility contrast. |
| <https://developer.apple.com/design/human-interface-guidelines/materials> | `hig-materials.png` | The iOS/iPadOS 15-relevant material family (`ultraThin`, `thin`, `regular` and `thick`), contrast trade-offs and the need for reduced-transparency fallbacks. Liquid Glass is explicitly excluded because it belongs to a much newer design system. |
| <https://developer.apple.com/design/human-interface-guidelines/typography> | `hig-typography.png` | System typeface use, legibility, built-in text styles, Dynamic Type and avoiding brittle fixed text containers. |
| <https://developer.apple.com/design/human-interface-guidelines/sf-symbols> | `hig-sf-symbols.png` | Symbol availability by OS version, rendering modes, weights/scales, fill variants and the requirement that symbols communicate alongside accessible text. Symbol animation effects are excluded when unavailable on iPadOS 15. |

## Additional public guidance reviewed

These pages were also reviewed in local Markdown snapshots and informed the design-system rules, although no additional PNG capture is required here:

- <https://developer.apple.com/design/human-interface-guidelines/accessibility>
- <https://developer.apple.com/design/human-interface-guidelines/dark-mode>
- <https://developer.apple.com/design/human-interface-guidelines/icons>
- <https://developer.apple.com/design/human-interface-guidelines/motion>
- <https://developer.apple.com/design/human-interface-guidelines/writing>
- <https://developer.apple.com/design/human-interface-guidelines/designing-for-ios>

## Copyright and provenance note

Apple's pages, screenshots, device renders, marketing photographs, diagrams, SF Symbols and related artwork remain the property of their respective rights holders. Public accessibility of a page does not grant redistribution permission. For that reason:

1. no reference PNG is committed;
2. no Apple image is copied into HOMEos assets;
3. `docs/design/reference/*.png` is ignored in case a developer keeps local captures beside this note;
4. implementation may use system-provided SF Symbols at runtime subject to Apple's platform terms, but must verify iPadOS 15 symbol availability and must not reuse Apple marketing or HIG artwork.
