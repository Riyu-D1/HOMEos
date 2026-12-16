# HOMEos design system groundwork

Status: **normative groundwork; first shell implementation merged**. This file remains the design authority. The design-system foundations serialized from it exist in the app target under `App/DesignSystem/` (theme tokens, tile fill policy, background treatment, symbol catalog, grid math and contrast verification), and the product shell built on them now exists: dashboard/navigation in `App/Shell/`, capability detail surfaces in `App/DeviceDetail/`, the activity timeline in `App/Activity/`, the Ask HOMEos bar in `App/AskHome/`, and integration/settings surfaces in `App/Integrations/` and `App/Settings/`. That implementation is simulator-validated only; the physical-hardware validation gates in section 14 (SF Symbols on iPadOS 15.8, composited contrast measurement, AX-size prototyping, A8 performance profiling, VoiceOver/input combinations) remain open. Accessibility polish is merged through PR #68, including simulator evidence for one-column AX-size layout without horizontal overflow. The F9 visual-review capture harness now provides deterministic simulator screenshot evidence, but that evidence does not close the physical-hardware gates or constitute owner visual approval. Values here are scoped to native SwiftUI on iPadOS 15.0–15.8.x and the iPad mini 4 (A8, 2 GB RAM, 1024×768-point landscape / 768×1024-point portrait logical display).

## 1. Design intent

HOMEos should feel like a purpose-built home control appliance, not a generic device database:

1. **Glanceable first.** Power, climate, security, camera and attention states must be understandable within about three feet without reading dense chrome.
2. **Honest over impressive.** Poll-derived state, stale state, unreachable devices, delayed Ring history and unsupported features must never be visually marketed as realtime or certain.
3. **Capability-driven.** Controls come from `Device.capabilities` and `DeviceState`; never infer features from product names or manufacturer labels.
4. **Calm and restrained.** Static wallpaper, generous spacing, disciplined bright-on/material-off tiles, restrained category accents and no continuous decorative animation.
5. **Native iPadOS 15.** Use system type, controls, materials and SF Symbols within iPadOS 15 availability. No Liquid Glass, web view or React/Expo patterns.
6. **Old-hardware budget.** Visual simplicity is a performance feature on A8/2 GB hardware.

## 2. Composition and navigation

- The root experience is an iPadOS 15-safe `NavigationView` with a compact sidebar and a vertically scrolling **Home** dashboard detail surface. Do not use `NavigationSplitView`, `NavigationStack`, custom-window workarounds or other post-iPadOS 15 navigation APIs.
- The sidebar contains fixed destinations for **Dashboard**, **Favourites**, **Activity**, **Integrations** and **Settings**, followed by room navigation. Keep it compact — approximately 260–280 pt wide — so the landscape dashboard retains useful tile width. iPadOS 15 portrait may collapse the sidebar behind the system navigation button; landscape should keep it available without making it dominant. If the wider end of that range would squeeze tiles below their minimum, reduce tile columns rather than narrowing the tiles.
- At the top of Home, place compact summary capsules for climate, lights, security/camera attention and integration health. Capsules are status summaries, not advertisements of realtime delivery. They must wrap at larger text sizes rather than shrink or horizontally scroll critical status.
- The owner-mandated **Favourites** section appears on Home above the room groups. It is a user-facing organization feature even though the initial backend contract has no favourite-device model; persist the first implementation locally in the app and record the contract gap rather than omitting the section.
- The floating **Ask HOMEos** command bar overlays the bottom of the dashboard in all appearances. It is a compact capsule/entry bar, not a toolbar item, sheet-only entry, persistent chat feed or peer-level chatbot tab. Reserve enough bottom content inset that it never covers tile hit targets or final-row copy, and keep it clear of the keyboard. Because the current backend is a one-shot command planner rather than a conversational memory system, opening it presents exact proposed actions and confirmation state honestly.
- Group non-favourite devices by room. A room section has a semantic header, optional count/summary and a tile grid. Sidebar room entries navigate to or filter those sections without replacing the dashboard with a narrow room-only mental model.
- Do not synthesize a Scenes row either. Scene/preset controls may be added only when they map to evidenced device light effects, integration capabilities or an explicit user-defined scene model; copying Apple Home’s scene strip without that model would be decorative fiction.
- Camera previews deserve larger media cards than ordinary control tiles only when actual snapshot/stream content is implemented and available. Otherwise use an ordinary camera tile or detail state; never reserve an empty video-shaped placeholder that implies live view. Ring live view in particular must not be implied while unavailable.
- Device detail opens in a system sheet or popover appropriate to the available width. On iPadOS 15 do not use `presentationDetents`; use the system presentation size or a deliberately designed full-height sheet.
- Keep destructive integration removal in Settings/Integration detail, not on room tiles.
- Ambient display mode should use the dark appearance and a static, low-density summary (time, climate/security state and urgent attention only). It must not use animated wallpaper, a sweeping second hand, moving gradients or other continuous visual work; interaction returns directly to the full dashboard.
- Keep the system status bar visible in the normal dashboard because it carries time, connectivity and battery truth. It may be hidden only in the deliberate ambient mode, and the transition must be predictable rather than context-dependent flicker.

## 3. Typography

Use the San Francisco system font and built-in Dynamic Type text styles. Do not set fixed point sizes for text. The default sizes below are the iOS large-category reference points; the system scales them.

| Role | Text style and weight | Default reference | Usage |
| --- | --- | ---: | --- |
| Dashboard title | `.largeTitle`, regular or semibold when needed | 34 pt | “Home” or ambient dashboard heading |
| Detail title | `.title2`, semibold | 22 pt | Device/integration sheet title |
| Section header | `.title3`, semibold | 20 pt | Room and major detail sections |
| Tile device name | `.headline` | 17 pt semibold | Device names |
| Tile state/value | `.callout`, medium where supported | 16 pt | On/off, brightness, temperature, availability |
| Detail primary value | `.largeTitle`, semibold | 34 pt | Current/target temperature or primary numeric reading |
| Control/button label | `.headline` | 17 pt semibold | Buttons, confirmation actions |
| Body/explanation | `.body` | 17 pt | Errors, empty states, setup instructions |
| Secondary metadata | `.footnote` | 13 pt | “Last updated” and nonessential metadata; never the only carrier of critical state |

Rules:

- Support the full Dynamic Type range. Text containers use minimum heights and flexible vertical sizing, never fixed heights that clip.
- Use system label hierarchy for most text. Custom on-active text tokens apply only inside active tiles/controls.
- Numbers that align in a control or schedule may use monospaced digits where available; do not use monospace as decoration.
- Sentence case for UI copy. Use exact units (`21.0°C`, `60%`) and localized number formatting.
- Never shrink text below the chosen Dynamic Type style merely to make a tile fit. Reduce columns or scroll instead.

## 4. Layout grid, spacing, radii and targets

Owner-mandated constants are non-negotiable:

| Token | Value | Use |
| --- | ---: | --- |
| Base grid | 8 pt | All spacing derives from this unless explicitly listed here |
| Horizontal screen margin | 20 pt | Dashboard and detail content inset |
| Tile spacing | 12 pt | Horizontal and vertical grid gaps |
| Section spacing | 28 pt | Space between major sections |
| Tile radius | 18 pt | Device/scene/media tiles |
| Detail radius | 28 pt | Device detail surface/panel |
| Pill slider radius | 40 pt | Large capsule slider/track shape |
| Button radius | 12 pt | Rectangular buttons and compact controls |

The mandated values win even where they are not strict multiples of 8. Use 8 pt increments where a spacing choice is otherwise free; platform hit-target and component-specific constants below are deliberate exceptions, not permission to add arbitrary values.

Additional first-draft constants:

- Tile internal padding: **12 pt**.
- Minimum tile height at the default text size: **124 pt**. This reserves a 22 pt icon row, a two-line `.headline` name area (44 pt), and a state row without clipping. Height must grow with Dynamic Type.
- Header-to-section-content spacing: **8 pt**.
- Control row spacing inside detail views: **12 pt**.
- Minimum hit target: **44×44 pt** for every interactive element, including icon-only buttons. Hit areas must not overlap.
- Adjacent filled/bordered controls need at least **12 pt** separation. Borderless icon buttons need enough padding that their effective targets remain distinct.
- Nested rounded shapes: child radius must not exceed the parent. If an inner grouped panel needs its own container, reuse the existing **18 pt** tile radius rather than adding another radius value; buttons remain **12 pt**.

### Tile columns

Use a flexible grid rather than hard-coded device frames. At standard Dynamic Type, use a minimum tile width of **168 pt**. The owner’s typical full-screen targets are **four columns in landscape** and **three columns in portrait**; treat those as the preferred column counts on the iPad mini 4 rather than accidentally adding a fourth narrow portrait column merely because the arithmetic minimum fits:

| Context | Columns | Approximate tile width |
| --- | ---: | ---: |
| Full-screen landscape dashboard detail, with compact sidebar | 4 where detail width permits, otherwise 3 | about 168–172 pt in the four-column case with a roughly 260–275 pt sidebar |
| Full-screen portrait, 768 pt wide | 3 | 234.7 pt |
| Intermediate/split widths | reduce below the preferred count while preserving at least 168 pt per tile | adaptive |

Calculation examples include 20 pt horizontal margins and 12 pt gaps. Portrait `(768 − 40 − 24) / 3 ≈ 234.7`. Landscape must be measured after the sidebar and separator: four columns require at least `4×168 + 3×12 + 2×20 = 748 pt` of detail width. The compact sidebar exists partly to preserve that width. On a 1024 pt-wide mini 4, a sidebar wider than roughly 275 pt leaves too little detail width for four minimum-width columns; drop to three columns instead of compressing tiles below 168 pt.

Accessibility rule mandated by the owner:

- At Dynamic Type accessibility sizes — Accessibility Medium through Accessibility Extra Extra Extra Large, often shortened to AX1–AX5 — the tile grid becomes a **single column in portrait and landscape**. Do not use a two-column accessibility layout.
- Never introduce horizontal scrolling. In narrow multitasking widths, use fewer columns as required by the actual width; the single-column accessibility rule still applies.
- Device names must always have room for **at least two lines**. At standard size the tile reserves both lines even when a short name uses one, keeping the grid visually aligned. Truncation after those lines is acceptable only when the detail view and VoiceOver label expose the full name.

Layout must continue to adapt to iPadOS 15 Split View/Slide Over widths, both orientations and right-to-left layout direction. Do not use device orientation alone as the only input; use actual available width.

## 5. Color tokens

The hex values below are sRGB reference values for implementation as dynamic asset-catalog colors, not permission to hard-code one fixed color everywhere. They need light/dark and increased-contrast variants. Use the custom text tokens on HOMEos custom surfaces; system label colors remain appropriate inside unmodified system forms and controls.

Measured normal-mode contrast for the primary solid fallback pairs is strong: light `textPrimary` on `surface` is 16.68:1 and light `textSecondary` on `tileOffFallback` is 5.57:1; dark equivalents are 15.07:1 and 7.60:1. On a fully opaque white active-tile reference, `tileOnTextPrimary` is about 17.01:1, `tileOnTextSecondary` about 9.27:1 and the first-column category accents range from about 4.48:1 upward. The real active fill is translucent over wallpaper, so those pure-white numbers are upper references rather than final measurements. Dark-surface category-accent variants are at least about 6.21:1 against `tileOffFallback`. Thin-material and active-fill compositing varies with the wallpaper and system rendering, so final serialized values must be re-measured over the actual gradient before implementation sign-off.

### Wallpaper, core surfaces and text

Home uses a premium **static wallpaper-style gradient**, not a flat solid canvas. The gradient is part of the appliance identity and remains still; it never animates. Reference stops:

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `wallpaperTop` | `#DCE9F5` | `#091724` | Cool upper wash |
| `wallpaperMiddle` | `#F4EFE7` | `#111925` | Neutral middle transition |
| `wallpaperBottom` | `#EADFD2` | `#231B17` | Warm lower glow |
| `surface` | `#FFFEFA` | `#1B1C1F` | Sheets, detail panels, opaque material fallback |
| `separator` | `#CFCBC2` | `#3B3C41` | Sparse separators and material fallback edge |
| `textPrimary` | `#1D1D1F` | `#F2F1EC` | Essential primary text on solid/material surfaces |
| `textSecondary` | `#5C5A55` | `#B8B7AF` | Essential secondary text/status |

Render the wallpaper as a static vertical or gently diagonal linear gradient using the three stops. The implementation may tune stop locations for visual quality but must not add motion, noise textures, large image assets or per-frame redraw work.

Do not introduce a lighter tertiary text token for essential copy. Disabled appearance may reduce contrast only when the control is genuinely unavailable and its state is explained nearby.

### Tile fill and text

The owner-mandated tile treatment follows Apple Home’s bright-on/material-off pattern:

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `tileOnFill` | white at 0.92 opacity | white at 0.88 opacity | Confirmed-current active/on tile fill over wallpaper |
| `tileOnPressed` | white at 0.78 opacity | white at 0.72 opacity | Pressed active tile |
| `tileOnTextPrimary` | `#1C1C1E` | `#1C1C1E` | Device name/primary text on the bright active tile in both appearances |
| `tileOnTextSecondary` | `#4A4740` | `#4A4740` | State/value text on the bright active tile in both appearances |
| `tileOnBorder` | black at 0.08 opacity | black at 0.10 opacity | Subtle decorative boundary for the bright tile, never the sole state cue |
| `tileOffMaterial` | `thinMaterial` | `thinMaterial` | Inactive/off tile fill over the wallpaper |
| `tileOffFallback` | `#E9E7E1` | `#242529` | Opaque Reduce Transparency replacement for `thinMaterial` |
| `tileOffPressedFallback` | `#DFDCD6` | `#2B2C31` | Pressed off fallback when transparency is reduced |
| `tileOffBorder` | `#87837B` at 0.35 opacity | `#736E64` at 0.45 opacity | Optional decorative hairline boundary when needed over complex wallpaper; use full strength for Increase Contrast |

The bright active tile deliberately uses dark text in both light and dark appearance. Off tiles use primary text and the iPadOS 15 `thinMaterial` over the wallpaper. Do not stack a second material inside either tile state.

### Category accents

Use category accents primarily for the 22 pt tile symbol, detail iconography and small control emphasis — not as full-tile fills. Because active tiles remain bright in dark mode, use the first-column bright/light variant for symbols drawn directly on a bright active tile or light neutral surface even when the system appearance is dark. Use the second-column dark-surface variant on dark material/off tiles and other dark neutral surfaces.

| Category/action | Bright-tile/light-surface variant | Dark material/surface variant | Use |
| --- | --- | --- | --- |
| Lights | `#A66A00` | `#FFC640` | Yellow/amber light accent |
| Climate heating | `#B05100` | `#FF9F0A` | Orange while heat is active or heat is commanded |
| Climate cooling/idle cooling | `#0057B8` | `#64A7FF` | Blue for cooling action where supported |
| Security/camera | `#0057B8` | `#64A7FF` | Security and camera attention accent |
| Plugs/switches | `#00736A` | `#30C7B7` | Greenish-teal plug accent |
| Neutral automation/unknown | `#5C5A55` | `#B8B7AF` | Non-category fallback |

Climate color follows the actual `heatingAction`/capability state honestly. Do not infer cooling support merely from a thermostat capability. Category accents are non-text symbol/control cues, not essential text colors. On the translucent bright tile they must still measure at least 3:1 over the worst actual composite; essential words always use `textPrimary`/`textSecondary` on neutral surfaces and `tileOnTextPrimary`/`tileOnTextSecondary` on active tiles rather than accent-colored text.

### Semantic state colors

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `warning` | `#9A4E00` | `#FF9F0A` | Attention/degraded orange triangle/icon and small emphasis |
| `critical` | `#C40010` | `#FF6961` | Error red and destructive/critical emphasis |
| `offlineStale` | `#5C5A55` | `#B8B7AF` | Offline/stale secondary grey text and symbols |
| `success` | `#1E7B34` | `#35C759` | Success check/icon and positive confirmation |

State colors are cues, not complete messages. Essential status words use `textPrimary`/`textSecondary`; the state color is paired with a symbol and explicit text. For example, an offline tile is not merely red or gray: it says “Offline” or “Unreachable”.

## 6. Tile anatomy and state precedence

A standard device tile contains:

1. a 22 pt capability symbol at the leading/top edge;
2. a device name in `.headline`, with room for at least two lines;
3. one concise state/value line in `.callout`;
4. optional quiet metadata only when it carries useful truth, such as “Last updated 10:04”.

Interaction:

- The tile body is the quick power `Button` for devices with writable power capability. Tapping the 22 pt capability symbol opens the detail sheet. Implement these as sibling hit regions inside the tile container, not as a button nested inside another button: carve the symbol detail affordance’s non-overlapping **44×44 pt** hit target out of the tile-body power hit region. For devices without writable power, the tile body opens detail rather than becoming a dead control.
- The power action must be capability-driven: hide or disable it when `power` is absent or not writable. Do not infer support from a device name, model or generic room role.
- Feedback starts on touch-down through immediate tint plus 0.98 scale feedback. Do not wait for network completion.
- While a command is executing, prevent duplicate submissions from the same control and show the owner-required pending treatment: an optimistic overlay plus a progress ring/indicator and concise pending label such as “Turning on…”.
- The overlay may present the requested end-state treatment immediately, but it must remain visually distinguishable as unconfirmed. When a `deviceStateChanged` invalidation leads to a snapshot refresh confirming execution, clear the pending overlay and render the confirmed state. If execution fails or is rejected, roll back to the last confirmed state and show actionable error copy.

Visual state precedence:

1. **Unavailable/unsupported** — neutral off-tile appearance; unavailable controls are absent or disabled with explanation.
2. **Unreachable/offline/authentication blocked** — neutral off-tile appearance even if the last-known state was on; copy preserves the last-known value and time where useful.
3. **Stale or unknown** — neutral treatment plus explicit staleness/unknown copy. Do not use a bright active fill as if the state were current.
4. **Command pending/optimistic** — apply the requested end-state treatment only as a clearly marked pending overlay with progress indication and pending copy; never present it as confirmed success. Roll back on failure.
5. **Current confirmed state** — active/on uses the bright `tileOnFill` treatment with dark active-tile text; off uses `thinMaterial` (or its solid fallback) and normal text tokens.
6. **Attention condition** — warning/critical symbol plus explicit text. The condition must not be conveyed by color alone.

Concrete base treatments:

| Tile treatment | Fill and border | Capability symbol | Device name | State/value text |
| --- | --- | --- | --- | --- |
| Off, unknown, stale, unavailable or unreachable | `thinMaterial` over wallpaper, or `tileOffFallback` when transparency is reduced | `offlineStale`/category-neutral as appropriate | `textPrimary` | `textSecondary` |
| Confirmed current On/active | `tileOnFill` with `tileOnBorder` | category accent in its bright/light variant | `tileOnTextPrimary` | `tileOnTextSecondary` |
| Pressed off/neutral | pressed material/fallback treatment | unchanged from neutral state | unchanged | unchanged |
| Pressed on/active | `tileOnPressed` with `tileOnBorder` | unchanged from active state | unchanged | unchanged |
| Pending/optimistic | requested-state treatment plus pending badge/ring and reduced-emphasis unconfirmed cue | unchanged category cue | unchanged | pending copy in the appropriate secondary token |

This deliberately means an offline lamp that was last known on does **not** look like a currently glowing lamp. Honesty beats visual brightness.

## 7. Detail controls

Device detail surfaces:

- Use a 28 pt-radius detail surface over the dashboard or within a system sheet/popover.
- Use 20 pt outer padding and 28 pt spacing between major control groups.
- The primary capability symbol is **32 pt** in detail views.
- The primary value uses `.largeTitle` only when it is genuinely the main reading (for example, thermostat temperature).
- Show capability-specific controls only when present in `capabilities`; hide unsupported controls rather than dimming an entire panel into noise.
- For Hive colour-temperature lights, do not imply an atomic combined colour-temperature-plus-brightness write: the backend contract requires separate colour-temperature and brightness commands.

Capability-specific detail baseline:

| Capability family | Detail-control rule |
| --- | --- |
| Power | One prominent power control plus truthful pending/completion state. The owner-mandated tile quick toggle mirrors the same command path and pending/rollback rules outside detail. |
| Brightness | Pill slider as specified below. |
| Colour/HSV | Prefer the native iPadOS 15 `ColorPicker` where it can represent the device contract, with brightness separate. Buffer its continuous binding updates and commit once interaction settles rather than streaming every colour change. If an advanced custom picker is needed, make it at least 240×240 pt at the default text size and provide accessible hue/saturation adjustment or numeric entry as an alternative path. |
| Colour temperature | Pill slider with warm/cool endpoint symbols and a Kelvin value; keep brightness separate, especially for Hive. |
| Thermostat/TRV | Large current temperature, target-temperature control, mode control and exact sensitive-command confirmation after the user commits a proposed value. |
| Hot water/boost | Mode/boost controls with exact duration/value copy and confirmation; never hide schedule replacement inside an ordinary save action. |
| Camera | Real media first only when implemented; otherwise capability/status copy without a fake video surface. |
| Sensors/metering/battery | Read-only values with units and last-updated/staleness context; do not render controls merely because a tile exists. |
| Events/activity | Concise event summary plus age/delay context, especially for Ring cloud-history events. |

### Pill slider

Use the large pill treatment for major continuous controls such as brightness, volume-like intensity or temperature range selection:

- radius: **40 pt** exactly;
- default height: **64 pt**;
- horizontal inset inside the track: **16 pt**;
- endpoint/primary symbols: **32 pt** where symbols are used;
- minimum useful width: **280 pt**, expanding to the detail width;
- fill uses active/accent tokens only for the actual current value, not as decoration.

A custom pill slider must expose adjustable accessibility behavior with increment/decrement actions, an accessible value (`60%`, `21.0°C`) and keyboard/pointer operability. Prefer a native `Slider` unless the visual requirement cannot be met accessibly. Use compact native controls (`Toggle`, `Stepper`, segmented controls or a compact `Slider`) for minor capabilities where a large pill would waste space. Direct horizontal finger movement must update the indicator immediately once direction is established; backend confirmation is represented separately and honestly. Inside a vertically scrolling detail surface, a mostly vertical pan that begins on the pill remains a scroll gesture and must never become an accidental value commit.

Do not stream a network command for every drag position. Non-sensitive continuous controls commit once on release or another explicit commit action. Sensitive thermostat/hot-water adjustments stage the proposed value locally, then present the required confirmation before execution.

### Buttons and confirmations

- Rectangular buttons use 12 pt radius, at least 44 pt height and 12–16 pt horizontal padding.
- One primary action per detail view. Put secondary/advanced actions behind a clearly labelled menu once there are more than three.
- Sensitive commands require explicit confirmation before execution: thermostat setpoint/mode, heating boost, Heat on Demand, hot-water mode/boost and siren on/off.
- Replacing a Hive weekly heating/hot-water schedule is destructive of the existing schedule. Confirmation must summarize the schedule being replaced and the device it affects.
- AI proposals containing multiple commands or sensitive commands must show the exact device, action and value list before approval. Approval state and expiry must be visible; approval does not claim success until execution completes.
- Destructive integration removal requires a destructive-role confirmation that names the integration and consequence.

## 8. Materials, depth and transparency

Use depth sparingly:

- Material use is restricted to the owner-approved surfaces: the off-tile fill, the floating Ask HOMEos command bar and the detail sheet background. Use `thinMaterial` for off tiles as specified; use the least translucent iPadOS 15 material that preserves legibility for the bar/sheet, normally `regular` or `thick` rather than `ultraThin`.
- At most one material layer may appear within a tile, and material layers must never be nested. The bright on-tile is not a material layer. Do not put a second material behind every tile or inside tile controls.
- Tiles use fill/material plus the specified subtle border rather than decorative shadows; system sheets/popovers keep their system-provided elevation.
- Liquid Glass, `glassEffect`, glass button styles, scroll-edge effects and related modern APIs are out of scope for iPadOS 15.

Reduced Transparency fallback:

- Replace material with opaque `surface` or the specified `tileOffFallback` for off tiles. Make the active tile fill opaque white rather than preserving its normal alpha compositing.
- Add a 0.5 pt `separator` edge where layer separation is still needed, increasing to 1 pt for Increase Contrast or when legibility requires it.
- Preserve the same layout, spacing and hierarchy; do not simply remove the visual layer and leave floating content ambiguous.

Increase Contrast fallback:

- Use opaque surfaces and replace subtle `separator` edges with the full-strength `tileOffBorder` color at 1 pt rather than its low-emphasis optional hairline treatment.
- Do not rely on translucency, shadows or low-contrast borders.
- Validate light and dark appearances with Reduce Transparency and Increase Contrast independently and together.

## 9. SF Symbols rules and initial capability mapping

Use SF Symbols in monochrome by default. Use hierarchical, palette or multicolor rendering only where it improves readability and is supported by that exact symbol on iPadOS 15; verify in SF Symbols 3 or on iPadOS 15.8 hardware before committing implementation. Use filled symbol variants when a device is on/active and outline variants when off where both variants exist and are iPadOS 15-safe. Text labels must remain nearby; symbols are accelerators, not the only meaning.

Fixed sizes required by the owner:

- **22 pt** symbols on tiles.
- **32 pt** symbols in detail views.
- Toolbar and inline status symbols may use system text-relative sizing; do not scale them decoratively.
- No SF Symbol animation effects, variable-color animation or `SymbolEffect` APIs on the iPadOS 15 target.

Initial capability mapping, restricted to symbols available no later than iPadOS 15.0 in at least monochrome form:

| Capability or UI meaning | Symbol | First iPadOS availability used |
| --- | --- | ---: |
| Power/plug/switch | `power` | 13.0 |
| Light/power presence | `lightbulb.fill` | 13.0 |
| Brightness endpoints | `light.min`, `light.max` | 13.0 |
| Colour/HSV | `paintpalette.fill` | 14.0 |
| Colour temperature | `thermometer.sun.fill` | 14.0 |
| Lighting effect | `sparkles` | 13.0 |
| Thermostat | `thermometer.sun.fill` | 14.0 |
| Temperature sensor | `thermometer.sun` | 13.0 |
| Humidity sensor | `humidity.fill` | 15.0 |
| Heating boost | `flame.circle.fill` | 15.0 |
| Heat on Demand/heating active | `flame.fill` | 13.0 |
| Hot water | `drop.fill` | 14.0 |
| Camera | `camera.fill` | 13.0 |
| Motion sensor/events | `figure.walk.circle.fill` or `figure.walk` | 14.0 |
| Ding/doorbell event | `bell.fill` | 13.0 |
| Contact sensor | `rectangle.split.2x1.fill` | 14.0 |
| Battery | legacy `battery.0`, `.25`, `.50`, `.75`, `.100`, `.100.bolt` | no later than 15.0 |
| Connectivity | `wifi`, `wifi.slash`, `wifi.exclamationmark` | 13.0 |
| Energy metering | `bolt.circle.fill` | 13.0 |
| Camera light | `flashlight.on.fill` | 13.1 |
| Siren/alarm sound | `speaker.wave.3.fill` | 14.0 naming family |

Operational/status symbols:

| Meaning | Symbol | First iPadOS availability used |
| --- | --- | ---: |
| Ready/success | `checkmark.circle.fill` | 13.0 |
| Warning/degraded | `exclamationmark.triangle.fill` | 13.0 |
| Critical/unsupported | `xmark.octagon.fill` | 13.0 |
| Authentication required | `key.fill` | 14.0 |
| Stale/history/delayed | `clock.fill` | 13.0 |
| Refresh | `arrow.clockwise` | 13.0 |
| Settings | `gearshape.fill` | 14.0 |
| Add | `plus` | 13.0 |
| More/menu | `ellipsis` | 13.0 |
| Information | `info.circle.fill` | 13.0 |
| Weekly schedule | `calendar` | 13.0 |
| Unknown/fallback | `questionmark.circle.fill` | 13.0 |

Important restrictions and cautions:

- Do not use `door.left.hand.open`, `sensor.fill`, `water.waves`, `heater.vertical`, `lightbulb.led`, `fan.fill`, `lightbulb.min`, `lightbulb.max`, most `gauge.*` symbols or other iPadOS 16/17-era symbols in the first draft.
- Do not use the iOS 17-era `battery.*percent` names on an iPadOS 15 runtime. Use the legacy non-`percent` names above. `battery.50` and `battery.75` were added with SF Symbols 3/iOS 15 even though current catalogs may show blank availability rows because those names were later renamed.
- `thermometer.sun.fill` is reused for colour temperature and thermostat because iPadOS 15 lacks a purpose-built thermostat symbol. The visible capability label and control context must disambiguate it. A custom SF Symbol can be considered later, but is not required now.
- `rectangle.split.2x1.fill` is an approximate contact-sensor metaphor, not a perfect door/window glyph. Do not “upgrade” to a newer door symbol that is unavailable on iPadOS 15.
- `camera.fill` is preferred over `video.fill` for camera devices because video/telephony symbols can carry different product meanings.
- Validate every selected symbol and rendering mode on physical iPadOS 15.8 hardware; compile-time acceptance on a modern SDK is not runtime proof.

## 10. Motion rules

Owner rule: **no continuous animation**.

Allowed motion:

- Immediate press feedback on touch-down: a tint/fill change plus `scaleEffect(0.98)`, using `.easeOut(duration: 0.2)` and restoring on release.
- Short state cross-fades of about **120–160 ms**.
- Small non-looping confirmation transitions no longer than **200 ms**.
- System-provided sheet, alert, navigation and keyboard motion, subject to the user's system Reduce Motion setting.
- Direct-manipulation movement of a slider while the finger or pointer is actively dragging.
- Camera/video playback when a capability genuinely exists; media motion is content, not decorative interface animation. This does not create Ring live-view support that the backend does not provide.

Forbidden custom motion:

- looping pulses, breathing glows, shimmer/skeleton motion, decorative spinning indicators, animated gradients, particle effects, parallax, marquee activity strips and continuously animated icons;
- bouncy spring overshoot that calls attention to itself;
- scroll-jacking or scroll-driven decorative movement;
- large-scale sliding/scaling used repeatedly for ordinary state changes;
- motion required to understand state or complete a task.

Loading and progress:

- Prefer static status text such as “Refreshing…” or “Turning on…” plus an explicit completion/failure update.
- A small progress ring/indicator is permitted on the individual tile or control while a command is actively executing because the owner requires command progress feedback. It must disappear as soon as execution completes, fails or times out; it is not a persistent dashboard decoration. Reduced Motion may replace it with a static pending symbol plus text.
- Do not use an indefinite spinning `ProgressView` as the default dashboard loading treatment on this hardware and under the no-continuous-animation rule.
- If a determinate operation has real progress, show a static or occasionally updated determinate indicator; do not fabricate progress.

Reduced Motion:

- Replace remaining movement with instant state changes or opacity/color fades of at most **100 ms**.
- Remove scale/slide/displacement effects, including the 0.98 press scale.
- All information and controls must be fully usable with motion removed.

## 11. Accessibility and input

- Dynamic Type is mandatory across the full size range, including AX1–AX5.
- At accessibility sizes the grid follows the single-column rule in section 4; text must not clip or force horizontal scrolling.
- Every interactive element is a real control with an accessible label. Icon-only buttons use explicit labels such as “Integration settings”, not merely the symbol name.
- A tile with separate power/detail hit regions must expose them as separate accessible elements. The power element includes device name, room when needed, current/last-known state, availability and action, for example “Kitchen lamp, last known on, offline, power button”. The detail affordance uses a label such as “Open Kitchen lamp controls”. A read-only tile body uses the detail-action label rather than pretending to be a power control.
- While a command is pending, the accessible state/value must say pending and must not describe the optimistic requested end state as confirmed.
- Custom adjustable controls expose increment/decrement and meaningful values.
- VoiceOver reading order follows importance: title/status first, primary control next, secondary metadata later.
- Do not rely on color alone. Offline, stale, warning, active and unsupported states all have text and/or symbols.
- Respect Reduce Motion, Reduce Transparency, Increase Contrast and Dark Mode. Test combinations, not just defaults.
- Touch is primary, but pointer and keyboard operation must not be second-class on iPadOS. Focus/selection must remain visible when keyboard or trackpad input is used.
- Do not inhibit system Zoom, Dynamic Type, VoiceOver, Switch Control or other assistive technologies.

## 12. A8 performance budget

These are acceptance targets for the frontend, not evidence of current performance. Measure them in a Release build on the physical iPad mini 4; a modern simulator is not proof.

| Area | Budget / rule |
| --- | --- |
| Touch feedback | Visible local feedback within 50 ms of touch-down; never waits for adapter/network completion |
| Dashboard launch | Cached/last-known dashboard visible within 1.0 s of a warm cached launch and interactive within 2.0 s; adapter refresh may complete later and must be labelled as such |
| Event-to-pixel update | A delivered `deviceStateChanged` invalidation triggers the needed snapshot re-read and updates the affected tile within 300 ms, excluding backend/network latency |
| Scrolling | Hold a 60 fps target with no user-visible hitches over 100 ms during ordinary room-grid scrolling with a 100-device/20-room stress fixture |
| Idle CPU | Near-zero recurring UI work when idle; target under 3% average app CPU over a quiet 60-second interval excluding scheduled adapter poll spikes |
| Memory | Stay under 150 MB total app memory after 10 minutes with the same stress fixture; no unbounded growth across repeated foreground/background or refresh cycles |
| Images/media | Downsample camera snapshots to display size; decoded image cache capped at 32 MB unless measurement justifies otherwise |
| View updates | Stable identities; lazy grid/list containers; narrow observation; no sorting/filtering/formatting or formatter construction in `body`; no broad top-level tree replacement for one tile update |
| Visual effects | The approved `thinMaterial` off-tile treatment is the only per-tile material; no nested tile materials or heavy shadows. Other persistent material is limited to the Ask HOMEos bar and detail sheet. Measure the material cost during grid scrolling on A8; animation durations are bounded and non-looping |
| Timers | No per-row/per-tile visual timers. Relative time text updates on appearance or meaningful events; use at most one shared low-frequency timer and only when measurement shows it is necessary |

The frontend must subscribe to `HomeController.eventStream()` before reading the initial snapshot so updates are not missed. Streams are live-only and bounded; `.deviceUpdated`, `.deviceStateChanged` and `.loadingStateChanged` are invalidations rather than durable activity history. The UI must re-read snapshots/health both when an invalidation requires current state and after falling behind, rather than pretending event-by-event reconstruction is complete.

## 13. Honest state and copy rules

Copy is part of correctness. Use concise sentence-case copy, active voice and a useful next step. Do not expose raw adapter exceptions, endpoint URLs, tokens, account secrets or implementation jargon in normal UI.

| Situation | Preferred pattern | Do not say/imply |
| --- | --- | --- |
| Device offline with last-known state | “Office Plug is offline. Last known On, updated 10:04.” | “On” as a current fact |
| Stale poll-derived state | “Last updated 2 min ago” or “May be stale” | “Live”, “Realtime” |
| Manual refresh completed | “Checked just now” | “Synced” or proof that every device is reachable |
| Command accepted but incomplete | “Command sent” or “Turning on…” | The requested end state before confirmation |
| Command failed | “Couldn’t turn on Kitchen Lamp. Try again.” with retry/details | Raw adapter error text |
| State unknown | “State unknown” | Guess “Off” because no state exists |
| Integration not configured | “Set up Ring” with a setup action | A generic failure or blank section |
| Authentication in progress | “Signing in to Ring…” | An indefinite spinner with no explanatory state |
| Authentication needed | “Sign in required for Hive.” with a sign-in action | Silent indefinite retry |
| Unsupported capability | “This device doesn’t support colour temperature.” | A disabled unexplained control |
| Tapo sensor/device state | “Last updated 10:04” or “May be stale while HOMEos is inactive” | Realtime trigger/stream language |
| Ring motion/ding history | “Motion detected about 2 min ago. Ring history can be delayed.” | “Realtime motion alert” |
| Ring live view unavailable | “Live view isn’t available in HOMEos.” | A live-view button that cannot work |
| Ring snapshot/recording unavailable | “Recording isn’t available for this camera.” plus connectivity/subscription/encryption reason when known | A broken media surface or implication that every Ring camera always records |
| Empty room | “No devices in Kitchen yet.” plus an assign/setup action | A blank grid |
| Empty integrations | “No integrations are set up.” plus “Add integration” | A dashboard that looks broken |

Additional copy rules:

- `AdapterHealth.ready` means the adapter reached a ready state; it does not prove every individual device is online. Surface per-device reachability separately.
- `.degraded` copy must name the affected capability or uncertainty when known.
- Authentication continuation is adapter-dependent. Do not hard-code when a password/2FA prompt appears; render the continuation state supplied by the backend.
- Never echo passwords, one-time codes, tokens, session secrets or provider keys in copy, logs, files, SQLite, analytics or repository fixtures.
- Relative times should be coarse (“2 min ago”) unless exactness is useful; use local timestamps where precision matters.
- Empty/error states include a next action when one exists.
- Use the typographic ellipsis `…` in progress labels, not three ASCII dots.

## 14. Open validation gates before implementation sign-off

1. Validate all selected SF Symbols and rendering modes in SF Symbols 3 documentation and on physical iPadOS 15.8 hardware.
2. Measure final asset-catalog color pairs and composited tile/text contrast over the actual wallpaper in light/dark plus Increase Contrast combinations; adjust tokens if serialized values differ from this draft.
3. Prototype the tile grid at large, AX1, AX3 and AX5 text sizes in both orientations and common iPadOS 15 split widths.
4. Profile a 100-device stress fixture on the physical iPad mini 4 in Release mode, specifically including the scrolling cost of many `thinMaterial` off tiles, before accepting the performance budget as met.
5. Test VoiceOver order, adjustable sliders, keyboard/trackpad operation, Reduce Motion, Reduce Transparency and Increase Contrast together.
6. Review every user-facing state against `docs/frontend-contract.md` so unsupported, stale, delayed and authentication-dependent behavior remains explicit.
7. Reconcile the owner-mandated Favourites section with the backend contract if a durable cross-device favourite model is required; the first implementation may be app-local, but the limitation must be explicit.
8. Verify the compact sidebar plus floating Ask HOMEos bar in portrait, landscape, Split View and both light/dark appearances on iPadOS 15.
