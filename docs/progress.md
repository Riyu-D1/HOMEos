# HOMEos implementation progress

Last updated: 2026-12-15

This file is the honest verification log. It distinguishes code that merely exists, behaviour verified against synthetic fixtures/reference vectors, and behaviour verified against real devices or live accounts.

## Cloud session plan

Historical record: the ordered plan for the 2026-12-11 backend cloud session, all long since executed. Current forward-looking state is in the frontend milestones section and in `docs/HANDOFF.md`.

1. Reconcile the handoff with this cloud Mac's verified state and commit the correction (this section).
2. Implement the native Ring baseline adapter and fixture/unit tests: OAuth/token lifecycle, session creation, device/capability mapping, history/event metadata, honest degraded state for push/live view in the native no-bridge baseline.
3. Implement real `homecore-cli` commands for Tapo, Hive and Ring login/list/control/event inspection through the adapter/capability layer, using Keychain or interactive input only for secrets.
4. Add `docs/frontend-contract.md` and `docs/licenses.md`, then wire the facade gaps needed by that contract without starting UI work.
5. Add and verify the unsigned TrollStore `.ipa` packaging script and iOS simulator Keychain/Security-framework tests.
6. Run the full local verification matrix, push small PRs, fix GitHub Actions, merge only green work, and finish with a definition-of-done audit.

## Cloud orientation revalidation — 2026-12-11

The cloud Mac does **not** reproduce several environment blockers recorded from the previous local Mac:

| Check | Cloud result | Difference from prior handoff |
|---|---|---|
| Toolchain | Xcode 26.6 (17F113), Apple Swift 6.3.3, `xcode-select` already points at `/Applications/Xcode.app/Contents/Developer` | Prior handoff said the licence/Xcode selection blocked plain test and iOS builds. |
| Simulator runtimes | iOS 26.5 and iOS 27.0 runtimes/devices installed; no iOS 15 simulator runtime is available in this Xcode installation | The package deployment target is still iOS 15.0, and current simulators can run an iOS-15-targeted app, but they are not iOS 15 runtime replicas. |
| `swift build` | **PASS**, exit 0 | Matches prior handoff. |
| `swift test` | **PASS**, 58 tests in 14 suites | Prior handoff said this failed before running with `no such module 'Testing'` on the user's local Mac. That was machine-specific. |
| `./scripts/test-local.sh` | **PASS**, 58 tests in 14 suites | Still passes, but its licence workaround is no longer needed on this cloud Mac. |
| iOS `xcodebuild` check | **PASS**, exit 0, using iPhoneOS 26.5 SDK with `arm64-apple-ios15.0` target | Prior handoff said Xcode licence exit 69 on the user's local Mac. |
| unsigned `.ipa` script | **ABSENT** | No such script exists on `main`, so there is nothing to run yet. |
| GitHub Actions on `main` | **FAILING**, one `macos-build-test-ios` job | Earlier jobs failed before startup with reported account payment/spending-limit restrictions for macOS runners. Current job logs remain unavailable, but the full command sequence passes from a clean local checkout, so no source-build failure has been reproduced. |
| `docs/licenses.md` | **ABSENT** | The user's orientation list expected it, but it was never committed. |
| `docs/frontend-contract.md` | **ABSENT** | Matches the previous handoff: still to be written. |

## Backend-refinement catch-up review — 2026-12-11

The refinement session re-reviewed the open cloud stack rather than assuming the prior summary. None of the five PRs is being closed: each is small enough to review, builds in the final stacked state, follows the native/no-server constraint, and is covered by fixture/unit/smoke tests appropriate to its layer. They remain unmerged because GitHub Actions is red and the private-repository visibility/billing blocker is unresolved; this is a process blocker, not a newly found source defect.

| PR | Review result | Caveats |
|---|---|---|
| #6 cloud orientation | Keep/merge when checks allow | Documentation-only correction; no product behaviour. |
| #7 Ring adapter | Keep/merge when checks allow | Scripted/synthetic verification only; no live Ring account. Devin Review clean. |
| #9 homecore-cli | Keep/merge when checks allow | Fake-adapter/unit and no-credential smoke verification only. The automated hidden-prompt redirection finding is not accepted as a normal-terminal defect because sensitive input deliberately uses `/dev/tty`; true non-terminal use fails closed instead of being a supported login path. |
| #10 frontend contract/lifecycle | Keep/merge when checks allow | The automated missing-device finding was already fixed and covered by lossy-rediscovery tests. No live integration restoration yet. |
| #11 unsigned IPA | Keep/merge when checks allow | Packaging/simulator smoke passes locally; physical iPad/TrollStore and iPadOS 15 runtime remain unverified. Devin Review clean after packaging-safety fixes. |
| #12 bridge/server cleanup | Keep/merge when checks allow | Native/no-server constraint cleanup; no live behaviour implication. |
| #13 facade lifecycle refinement | Keep/merge when checks allow | Unit-tested lifecycle/loading behaviour; no live integration restoration yet. |
| #14 AI confirmations | Keep/merge when checks allow | Confirmation flow unit tested; no live AI/provider validation. |
| #15 Hive schedules | Keep/merge when checks allow | Fixture-tested whole-week read/replace and now/next/later; no live schedule validation. |
| #16 diagnostics shell | Keep/merge when checks allow | Simulator smoke/screens verified; physical iPad and real login/device control pending. |
| #17 Ring reconnect health | Keep/merge when checks allow | Scripted failure/recovery and Retry-After coverage only; no live outage validation. |
| #18 overlapping facade loading | Keep/merge when checks allow | Concurrent loading-count semantics unit tested. |
| #19 sanitized live HTTP capture | Keep/merge when checks allow | Capture harness is unit tested and now exercised against live negative Hive/Ring logins; valid user-account capture remains pending. |
| #20 live validation handoff | Documentation only | Updates handoff state, user-action blockers and current stack/test counts after the live negative-login probes. |
| #21 CI/release validation refinement | Keep/merge when checks allow | Uses the GitHub `macos-26` runner so the default Xcode 26.6 image matches the locally validated toolchain; also records optimized Hive SRP evidence. Runner availability still depends on making the private repository public/fixing Actions billing. |
| #22 diagnostics stability counters | Keep/merge when checks allow | Simulator compile/smoke verified; physical battery/thermal/memory validation remains pending. |
| #23 Ring post-write lag suppression | Keep/merge when checks allow | Scripted unit coverage verifies upstream-style suppression of stale cloud light/siren state during the post-write lag window and expiry after that window; no live Ring write validation. |
| #24 parallel facade refresh | Keep/merge when checks allow | Unit coverage verifies independent facade refreshes overlap and loading state clears; live network behaviour remains unverified. |
| #25 sanitized diagnostic error text | Keep/merge when checks allow | Unit coverage verifies key/value tokens, bearer/authorization/cookie material, emails and spaced quoted secrets are redacted before facade diagnostics persist; live error capture remains partial best effort. |
| #26 foreground lifecycle sync | Keep/merge when checks allow | Unit coverage verifies stopped adapters use initial sync without a duplicate facade refresh. |
| #27 bounded persisted history | Keep/merge when checks allow | Unit coverage verifies automatic event/command retention bounds. |
| #28 adapter-health deduplication | Keep/merge when checks allow | Unit coverage verifies unchanged health polls do not flood activity history. |
| #29 CI trigger cost | Keep/merge when checks allow | Workflow-only reduction of duplicate stacked-branch macOS jobs; does not fix runner billing. |
| #30 IPA signature validation | Keep/merge when checks allow | Packaging validation hardened and locally passing. |
| #31 foreground start retry | Keep/merge when checks allow | Unit coverage verifies offline adapter starts retry at health deadlines while foregrounded and authentication failures are not hammered. |
| #32 Tapo network recovery | Keep/merge when checks allow; Devin Review clean at its head | Fixture coverage verifies KLAP/AES session reset and fallback after transport failure. |
| #33 authentication polling suspension | Keep/merge when checks allow; review fixes pushed, final automated review still running at stop time | Fixture coverage verifies operational reauthentication suspends polling without stopping working sessions for interactive prompt failures; Hive pending-login isolation and Tapo rediscovery/sign-out races were fixed in review. |
| unnumbered `devin/1797008900-bound-event-streams` | Code-complete tip branch; no PR opened because the user stopped new PRs | Bounds facade/adapter/health live-stream buffering; `swift test` passed 178/178 immediately before the final handoff docs edit. |

A history scan was run before considering public visibility: every object reachable from all refs (169 blobs) was scanned for private keys, common cloud/provider token formats, JWTs and high-entropy string literals, with binary blobs scanned as raw bytes for strong token markers. No real secret was found. Hits were synthetic fixture values, example emails, test vectors, or upstream/default Tapo setup credentials embedded as protocol constants. Fixture/test emails are example/test domains. Before this handoff, the event-stream tip was also scanned for private keys and strong cloud/GitHub/Slack token markers outside fixtures with no hits. These scans do not prove future commits are safe; real-device fixtures still need sanitisation.

Fresh validation of the exact pre-refinement top-of-stack commit `39eb38d6c26e1e9cf038266ba54d645e84b41404` on this machine:

| Check | Result |
|---|---|
| `swift build` | **PASS** |
| `swift test` | **PASS**, 94/94 tests in 17 suites |
| `./scripts/test-local.sh` | **PASS**, 94/94 tests in 17 suites |
| `scripts/build-unsigned-ipa.sh` | **PASS**, produced `build/unsigned-ipa/HOMEos-unsigned.ipa` |
| `scripts/test-ios-simulator.sh` | **PASS**, `HOMEOS_SIMULATOR_TEST: PASS` on an available modern iPad simulator |

The repository is now public. The payment/spending-limit CI failures described above are historical; current GitHub CI is available, and recent merged backend PRs #40, #41, #42 and #44 passed their macOS checks.

## Live Tapo CLI verification — 2026-12-13

Stored-credential `homecore-cli` verification succeeded against three online Tapo LAN devices over KLAP v2: an L530 bulb named `living room light`, an L900 strip named `printer lights`, and a P100 plug named `lights`. The observed capabilities were:

- L530: `power`, `brightness`, `colorHSV`, `colorTemperature`, `lightEffect` and `connectivity`.
- L900: `power`, `brightness`, `colorHSV`, `colorTemperature` and `connectivity`.
- P100: `power` and `connectivity`.

The successful live checks were discovery/list/state decoding, P100 power control and L900 brightness control. `homecore-cli control tapo lights power off` and the subsequent `power on` both completed with `refresh=true`; the final list showed the P100 as powered on, reachable and non-stale. `homecore-cli control tapo "printer lights" brightness 40` completed with `refresh=true`, a subsequent list showed brightness 40, and the strip was restored to brightness 100 with a final powered-on/non-stale state. Raw evidence remains outside the repository in `/tmp/homeos-live-captures/tapo-positive/` (`cli-list*.json` and `control-*.txt`); no device IDs, native IDs, MAC addresses, IP addresses or credentials are committed.

This is a narrow positive LAN verification only. Feature-specific writes beyond P100 power and L900 brightness—including colour, light-effect, energy-metering, hub/child-device and TRV paths—remain fixture-tested rather than live-verified, and iPad/local-network permission behaviour still needs physical validation. Hive live evidence remains limited to the deliberately invalid-login negative path, and Ring positive authentication/device behaviour remains fixture-only.

## Frontend shell milestones — merged 2026-12-13/14

The SwiftUI product frontend is no longer future work: the shell implementation and accessibility polish merged into `main` through PR #68 (merge commit `8eacacc`). GitHub Actions CI (`macos-build-test-ios` on `macos-26`: generated-project drift check, `swift build`, `swift test`, dynamically selected iPad-simulator `xcodebuild test` covering both `HOMEosTests` and `HOMEosUITests`, unsigned IPA build, simulator smoke test) passed on `main` for that head. Verification is simulator/unit/fixture based throughout: **no physical iPad mini 4, real iPadOS 15.8 runtime, TrollStore install or live-account frontend validation has been performed.** Entries in merge order:

| PR | What merged | Verification evidence |
|---|---|---|
| #48 | Xcode app pipeline: committed XcodeGen-generated `HOMEos.xcodeproj` from `project.yml`, pinned hash-verified `scripts/install-xcodegen.sh`, generated-project drift check in CI, exact-size-aware `scripts/select-ipad-simulator.py`, generated app icon; restructured `App/` (still a diagnostics-only host at this point — the product shell arrives in #60) | CI workflow steps exist and pass on main; packaging/simulator smoke structural validation |
| #49 | Design-system foundations in `App/DesignSystem/`: serialized theme tokens, tile fill policy, wallpaper treatment, symbol catalog, grid math, contrast verification, plus the `HOMEosTests` Swift Testing app-test target | App unit tests pin owner-mandated constants and measured contrast ratios |
| #50 | `HomeAppCore` app-model package: main-actor `HomeStore` over `HomeController` — subscribe-before-seed ordering, invalidation coalescing, authoritative snapshot re-reads, single command write path with validation/duplicate prevention/sensitive gating/optimistic pending/timeout rollback, app-local favourites | `Tests/HomeAppCoreTests/` fake-adapter unit tests |
| #51 | Xcode 16 synchronized folders for app/test source roots, so adding ordinary source files no longer regenerates the project | Generated-project drift check reproducibility hardening |
| #52 | Reusable integrations settings and authentication UI: list/detail rows, add/refresh/sign-in flows, authentication continuation sheets, removal confirmation | `HOMEosTests` integration reducer/presentation/coordinator tests with fake backends |
| #53 | Pending-command confirmation hardening: adapter verification claims honoured for no-op writes | `HomeAppCoreTests` command-pipeline tests |
| #54, #57 | Reusable device-detail capability controls: pill slider, power/brightness/HSV/colour-temperature/thermostat/hot-water sections, sensitive-command proposals, Ring camera copy without fake live view, explicit pending accessibility state | `HOMEosTests` detail presentation/command-mapper/slider/HSV-conversion tests |
| #56 | Reusable activity timeline (durable-history-only projection, precomputed rows, no per-row timers) and Ask HOMEos command-bar components with one-shot proposal/confirmation reducer logic | `HOMEosTests` activity/Ask presentation, reducer and coordinator tests |
| #58 | Secure AI provider configuration backend boundary in HomeCore: occupancy-only configuration snapshots, Keychain-only key writes, HTTPS-only endpoint validation | HomeCore unit tests; no live provider contacted |
| #60 | Landscape-first product shell: iPadOS-15-safe double-column navigation, compact sidebar, dashboard with room grouping/favourites/summary capsules, floating Ask bar, device detail sheets, `--sample-ui` deterministic read-only sample mode | `HOMEosUITests` geometry tests: compact sidebar width, four-column landscape grid at 1024×768 detail width, portrait cap |
| #61 | Backend fix: Hive HSV colour writes without an explicit brightness now reuse the device's current brightness state instead of resetting it to 100 | HomeCore fixture tests |
| #62 | Reusable AI provider settings surface (provider/model/endpoint editing, secure key entry that never echoes stored keys) | `HOMEosTests` AI settings reducer/coordinator tests |
| #63 | AI command execution bridged through `HomeStore` so approved AI commands share validation, duplicate prevention, pending presentation and error reconciliation instead of bypassing the store | `HomeAppCoreTests` externally-approved-execution tests |
| #64 | AI endpoint hardening: user-configured endpoints must be complete HTTPS URLs with a host and no embedded credentials/fragments | HomeCore unit tests |
| #65 | Shell/component integration: reusable destinations wired into the shell, live Ask execution routed through HomeStore, portrait grid UI-test coverage | `HOMEosUITests` extended; CI green at merge |
| #66 | AI provider settings wired into shell Settings under Ask HOMEos | App unit/UI tests; CI green at merge |
| #67 | Truthful summary capsules: climate/lights/security/integration capsules report configured state, counts and degradation honestly rather than marketing realtime certainty | `HOMEosTests` presentation tests; CI green on main at the merge commit |
| #68 | Accessibility and Dynamic Type polish: accessibility-size sidebar labels wrap/stack instead of truncating, Reduce-Motion-aware scrolling and press feedback, increased-contrast control fills, larger-text slider/room-jump behaviour and exact-size AX UI coverage | 243/243 SwiftPM tests, 380/380 hosted app tests and 8/8 exact-size simulator UI tests locally; PR CI green before merge |

### F9 visual-review capture harness — local simulator verification

The F9 harness is implemented by `HOMEosUITests/HOMEosVisualScreenshotTests.swift`, `scripts/capture-visual-screenshots.sh` and the dedicated `HOMEosVisualScreenshots` scheme. It is explicitly opt-in: the ordinary `HOMEos` scheme skips the capture class, while the script builds once, batches passes only by device-wide accessibility state, requires every exact test method to pass, exports result-bundle attachments, strips Xcode's UUID suffixes and enforces deterministic pass names, exact image counts, contiguous numbering, PNG format and exact landscape/portrait dimensions before reporting success.

On 2026-12-14 the full harness completed locally on the exact-size iPad mini 5 device-type simulator (the same 1024×768-point size as the iPad mini 4 target): **14/14 capture passes passed and 34/34 expected PNGs exported**. Landscape images measured 2048×1536 px and portrait images 1536×2048 px. The matrix covers landscape/portrait light and dark dashboards plus detail sheets; the expanded landscape-light activity/integrations/Ring/settings/Ask-keyboard sequence; Increase Contrast, Reduce Transparency and their combination in both appearances; and AX1/AX3/AX5 large-text dashboard/tile-grid captures, including AX3 detail and portrait AX5. Artifacts remain ignored local review evidence under `build/visual-screenshots/artifacts/`; they are not committed baselines, pixel-regression approval, owner visual signoff, physical iPad mini 4 evidence or iPadOS 15.8 runtime validation.

Open frontend work at this checkpoint, deliberately **not** claimed above:

- Owner visual review of the generated F9 captures remains a human design-review step; the harness only produces evidence.
- No physical iPad validation of any frontend behaviour: performance budgets, SF Symbols on iPadOS 15.8, composited contrast, VoiceOver, local-network permission and TrollStore installation all remain open hardware gates.

## Hive weekly schedule frontend — local branch 2026-12-15

The owner-P0 Hive weekly schedule frontend is implemented on the local `devin/hive-schedule-ui` branch; it is **not pushed, merged into `main`, or live-verified**. Heating/TRV schedules enter only through a Hive thermostat capability and hot-water schedules only through a Hive hot-water capability. The full-screen surface performs an explicit schedule-data refresh before showing a week, keeps the last confirmed week separate from the editable draft, validates all seven days locally before review, shows the complete confirmed-versus-replacement week, requires a fresh single-use destructive confirmation, and uses the HomeCore fresh pre-write validation plus forced post-write exact-verification path. Successful replacement also restores mode/range context from the post-verification device snapshot rather than reusing the pre-edit snapshot. It honestly discloses whole-week replacement/non-merge semantics, schedule arithmetic versus actual device behaviour, timezone fallback, offline/unknown mode state, read-only sample provenance, and uncertain-versus-unsent write failure outcomes. `--sample-ui` exposes deterministic read-only schedule fixtures only; it does not imitate a successful replacement write.

Validation of the exact branch code before commit:

| Check | Result | Honest scope |
|---|---|---|
| `swift test` | **PASS**, 245 tests in 24 suites | macOS fixture/unit coverage, including Hive forced schedule refresh, fresh pre-write offline rejection, nested whole-week JSON and accepted-but-not-stored verification failure |
| hosted `HOMEosTests` on `HOMEos iPad mini 5 size` simulator `9051CCE4-6CA2-4F77-A0E6-B39F23DCDC14` (iOS 18.6) | **PASS**, 422 tests in 31 suites | reducer/presentation/coordinator/backend-boundary tests for exact-week loading, editing validation, complete review, single-use confirmation, post-write mode/range context restoration, failure recovery, hot-water independence, read-only sample mode and accessibility/copy invariants |
| hosted `HOMEosUITests` on the same iOS 18.6 iPad mini 5-size simulator | **PASS**, 11 tests | sample-mode thermostat and hot-water schedule opening, truthful read-only/provenance copy, full-week presence, portrait/accessibility-size horizontal containment, vertical reachability, minimum hit targets, and the existing shell geometry/navigation tests |
| `./scripts/test-ios-simulator.sh` on `HOMEos iPad mini 5 size` simulator `2482F966-2141-4B3E-808C-1BA4E090F41C` (iOS 26.3) | **PASS**, exact `HOMEOS_SIMULATOR_TEST: PASS` | app build/install/launch plus HomeCore startup, Keychain CRUD and Security key-generation smoke only; this does not exercise the schedule editor |

The UI tests intentionally use read-only sample fixtures, so they do **not** prove live editing or a real Hive write. Edit/review/confirmation/write behaviour is deterministic unit/fixture coverage only. No live Hive account, physical iPad mini 4, real iPadOS 15.8 runtime or TrollStore install has validated this feature.

## Verified locally

| Area | Status | Evidence |
|---|---|---|
| HomeCore foundation | macOS `swift build` passes | domain model, adapter protocol, persistence, credential-store abstraction, event bus, `HomeController` facade |
| No-server/no-bridge cleanup | **94/94 tests pass on macOS after cleanup** | `IntegrationKind` is limited to Tapo/Hive/Ring; bridge configuration/auth/event/error cases and Node-bridge ignore rules are removed; architecture/contract no longer describe a HOMEos bridge or Home Assistant-server adapter |
| HomeController lifecycle refinement | **103/103 tests pass on macOS at its reviewed head** | uniform adapter sign-out, integration removal, room rename/delete with device unassignment, persisted lifecycle/command events, live loading state, replacement-adapter shutdown, and Tapo/Hive start retry after missing credentials are fixed |
| Facade concurrent loading state | scripted unit tested only | overlapping same-integration refreshes and same-device commands keep their public loading IDs occupied until the last operation finishes; manual refresh APIs are now explicit in the frontend contract |
| Complete Swift package test suite | **count recomputed after post-merge validation below** | `swift test` passes after Ring rate-limit backoff, concurrent facade loading, sanitized capture and Ring post-write suppression and parallel facade refresh, diagnostic-redaction, foreground lifecycle/start-retry, Tapo startup classification/fallback/recovery, bounded persistence-retention, adapter-health-deduplication, authentication-failure polling-suspension, bounded live-event-buffering, Tapo hub/power-strip child coverage, SMART list pagination, positive Tapo KLAP transport-fixture validation, Tapo device-local automation rules, scripted Hive holiday-mode coverage, live-evidenced heat-on-demand enablement semantics, Hive schedule forced-refresh/write-verification coverage and the app-model command/favourites pipeline tests |
| Hive SRP release-mode cost | release-build test verified on the cloud arm64 Mac, not on A8 | the focused Hive password-SRP test passes in **0.064 seconds** in a release build versus roughly 18 seconds in unoptimised debug test runs; this confirms the debug cost is dominated by optimisation level, but physical iPad mini 4/A8 release performance still requires measurement |
| Tapo KLAP v1/v2 crypto | fixture/reference-vector tested | exact upstream-derived vectors for auth hashes, handshake digests, AES-CBC payloads, sequence/signature validation |
| Tapo AES securePassthrough | scripted fixture tested | RSA-1024 SPKI handshake, fixed 314-byte handshake body/header, PKCS#1 decrypt, login, token URL, encrypted passthrough; fallback login remains available after transport-failure session reset |
| Tapo UDP discovery framing | reference-vector tested | XOR algorithm, CRC32, modern discovery header/CRC framing, RSA OAEP-SHA1 round trip |
| Tapo SMART protocol | scripted fixture tested | single-request envelopes, 5-method batching with fallback to individual requests, upstream-style `start_index`/`sum` list pagination with empty-page protection, terminal UUID/time fields, authentication/non-retryable error mapping |
| Tapo adapter | scripted end-to-end KLAP fixture tested; **KLAP v2 login, LAN discovery/list/state decoding, P100 power control and L900 brightness control live-verified** | discovery-provider initialisation, component negotiation, bulb mapping, fixture-tested power/brightness/HSV/colour-temperature/effect writes plus verified refresh; hub and power-strip child devices are exposed through fixture-tested upstream-compatible `control_child` writes, including child plug/switch power, TRV setpoint/frost-protection control and sensor state; startup falls back to direct refresh of known devices when broadcast rediscovery is empty, rejected-credential/unsupported-only startup is classified as user-action/permanent rather than offline retry, and transport failure resets KLAP session state so recovery can return to ready health. An owner-provided live LAN capture from real L900-5/P100 hardware contains repeated HTTP-200 KLAP v2 handshakes and encrypted session responses; only sanitised transport sizes are committed as a fixture. A stored-credential CLI run on 2026-12-13 then discovered three online LAN devices (L530/L900/P100), decoded their list/state output, completed P100 power-off/power-on commands with `refresh=true`, and set the L900 brightness to 40 before restoring it to 100. Other Tapo feature-specific writes and unexercised device paths remain fixture-only unless separately noted. |
| Tapo component/capability mapping | synthetic fixture tested | brightness, HSV, colour-temperature range/degenerate range, light effects, energy milliwatt→watt conversion, stable IDs, parent/child metadata, child availability, TRV/sensor/battery state and Fahrenheit→Celsius conversion |
| Tapo device-local automation rules | scripted end-to-end fixture tested only | schedule, countdown-timer and away-mode read snapshots plus add/edit/remove/enable writes map the reverse-engineered SMART `schedule`/`countdown`/`antitheft` wire shapes, including clock/sunrise/sunset times with ±360-minute offsets, weekday bitmasks, one-shot versus weekly modes, device-assigned IDs, remove-all-then-add timer replacement and hub child routing through `control_child`; unknown firmware fields round-trip through edits; the CLI exposes a read-only `automation` snapshot command. Schedule/countdown writes follow published reverse-engineered clients, but away-mode write payloads are inferred from the observed read shape because no open-source client documents a successful write, and no automation write has been verified on a real device |
| Tapo automation detail sections | implemented; sample/fixture-tested, not live-verified | capability-generated Schedule/Timer/Away-mode detail sections with on-demand rule reads (never implied live polling), schedule/timer/away editors with deliberate commit, delete confirmation, honest empty/master-disabled/error states, statically derived countdown remaining time with explicit refresh, and read-only sample-mode behaviour; writes flow through the documented automation adapter helpers rather than the command pipeline |
| Hive Cognito SRP | deterministic synthetic reference-vector tested | password and remembered-device authentication keys/signatures, Cognito padding, timestamps, HKDF truncation, device salt/verifier encoding |
| Hive SSO/Cognito HTTP behaviour | scripted fixture tested | SSO script-value parsing, exact Cognito targets, error-to-authentication mapping, device registration/remembered status, access-token use for Cognito device APIs |
| Hive token refresh/re-login | scripted fixture tested | refresh at 90% lifetime, single-flight lock behaviour in implementation, `DEVICE_KEY` inclusion, refresh-token preservation when rotation omits it, invalid-refresh fallback to remembered-device login at pyhive retry delays, no expensive re-login on ordinary Cognito endpoint failure |
| Hive Beekeeper API behaviour | scripted fixture tested | `/1.0` path joining, 5-second timeout, mobile user agent, raw ID token in `Authorization` with no `Bearer` prefix, 401/403 versus server/invalid-response mapping |
| Hive interactive authentication | scripted fixture tested | lowercase username, password verifier, SMS challenge continuation, automatic remembered-device registration, session persistence, remote `ForgetDevice` sign-out, local secret deletion even if remote sign-out fails |
| Hive whole-home mapping | synthetic fixture plus adapted pyhive 1.0.10 anonymised fixture tested | heating, TRV control, hot water, plugs, all three light classes, contact and motion sensors; 16 supported logical devices from the real payload shape; unsupported `hivecamera`, `nathermostat`, `sense` and siren/alarm-shaped products are omitted rather than misrepresented |
| Hive commands | scripted end-to-end fixture tested | heating setpoint/mode/boost start/stop, hot-water mode/boost start/stop, plug/light power, brightness, colour temperature and HSV payloads; writes are followed by whole-home verification refresh; offline devices reject writes before network I/O |
| Hive polling/cache failure behaviour | scripted fixture tested | 120-second effective gate, no duplicate immediate refresh, failed cloud fetch marks cached state stale without changing the last known connectivity state, empty product/device data requires reauthentication |
| Hive temperature-unit boundary | synthetic fixture tested only | canonical Celsius internally; Fahrenheit-labelled account values convert at read/write boundaries; physical 5–32 °C limits are not incorrectly converted |
| Hive weekly schedules | scripted end-to-end fixture tested only | heating/TRV and hot-water whole-week read/replace, exact seven-day/non-empty/unique-minute validation, canonical Celsius values, account timezone annotation, nested JSON writes, forced pre-write context validation and post-write refresh, exact verification failure when a write is accepted but not stored, explicit schedule-surface refresh bypassing ordinary poll coalescing, CLI JSON/file round trip, and deterministic pyhive-style now/next/later boundary, week-wrap and clock-change derivation; no live Hive account has been contacted |
| Hive holiday mode | scripted end-to-end fixture tested only | account-level `GET`/`POST`/`DELETE /1.0/holiday-mode` methods/headers/bodies, epoch-millisecond absolute windows, empty/near-empty write-response tolerance, truthful active/scheduled/off decoding including partial optional fields and malformed/empty read rejection, end-order and physical 5–32 °C validation, Fahrenheit wire-boundary conversion, forced whole-home refresh plus endpoint verification after writes, cancellation verification, unauthorized re-authentication/retry and polling suspension after definitive re-authentication failure, and read-only CLI output. No live Hive account has been contacted; upstream authors' live-account reports remain upstream evidence only. |
| Ring OAuth/session/device API | scripted cloud fixture tested | form/Basic-auth OAuth shape, hardware id, 2FA continuation/retry, wrapped refresh-token decoding, single-flight refresh rotation, unauthorized retry, 12-hour session refresh, bearer/hardware headers |
| Ring capability mapping | synthetic fixture tested | camera metadata, connectivity, battery, motion/ding event-history capability, camera light and siren from modelled Ring payload fields |
| Ring commands/history | scripted end-to-end fixture tested | floodlight/siren endpoint selection with JSON-null PUT bodies, capability rejection, post-write verification refresh, pinned doorbell-history parsing including lossless 64-bit ding IDs, HomeController capability routing |
| Ring post-write lag suppression | scripted unit tested only | successful camera-light/siren writes keep their commanded state authoritative for the same post-write lag window used before verification, preventing concurrent or lagging cloud reads from immediately overwriting them; expiry back to cloud state is fixture-tested |
| Parallel facade refresh | scripted unit tested only | `refreshAll` fans independent integration refreshes out concurrently while preserving per-integration failure isolation and overlapping loading-state accounting |
| Foreground lifecycle sync/start retry | scripted unit tested only | stopped adapters use their initial `start()` sync without a duplicate facade refresh; already-running adapters still refresh on foreground; transiently offline failed starts retry at adapter health deadlines while foregrounded, authentication failures do not, and backgrounding cancels pending retries |
| Authentication-failure polling suspension | scripted fixture tested only | Tapo, Hive and Ring cancel their polling loops when normal operation definitively detects rejected/expired credentials, preventing continuous service hammering; transient Cognito outages remain retryable offline failures, and user-initiated sign-in prompts/cancellations/mistyped replacement passwords do not stop an existing working session |
| Bounded persisted history | scripted unit tested only | event insertion automatically retains at most 1,000 events within seven days; command-result insertion retains at most 500 results within 30 days, protecting long-running storage on the 2 GB iPad target |
| Bounded live event buffering | scripted unit tested only | facade/adapter/health `AsyncStream` subscribers no longer use unbounded buffering; slow consumers keep only bounded newest events/latest health and re-read snapshots instead of growing memory indefinitely |
| Adapter health event churn | scripted unit tested only | repeated unchanged adapter health refreshes the snapshot without emitting duplicate `.adapterHealthChanged` activity events, preventing normal polling from flooding bounded history |
| CI trigger cost | implemented only | CI now runs for pull requests, manual dispatches and pushes to `main` only, avoiding duplicate push+pull_request macOS jobs on every stacked-branch update; this does not prove the existing private-repo runner failure is fixed |
| Diagnostic error redaction | scripted unit tested only | facade diagnostics/command failures and adapter health/error paths apply shared key-value, bearer/authorization/cookie, email, JWT and long-token redaction before diagnostics persist; embedded malformed/escaped responses remain best-effort rather than a secrecy proof |
| Ring polling reconnect health | scripted failure/recovery fixture tested only | failed device polling publishes offline health with a retry timestamp; startup preserves long Ring Retry-After delays in offline health; event-history failure is reported as degraded motion/ding capability health instead of falsely claiming recovered history, with the latest Ring Retry-After rate-limit delay honoured across mixed device failures and applied to startup/manual polling schedules; successful polling restores the explicit native degraded realtime/live-view limitation state; no live Ring outage has been tested |
| Adapter device snapshots | unit tested | late `HomeController` observers replay the latest adapter device snapshot, avoiding missed initial discovery races |
| homecore-cli command surface | fake-adapter unit tested plus executable smoke tested | login continuation prompts, Ring refresh-token input, text/JSON list output, all typed command parsing, device matching, capability validation, sensitive-command `--yes` gate, read-only Hive holiday-mode text/JSON output, production factory construction |
| homecore-cli production entry point | smoke tested locally without credentials; **Tapo stored-credential list/control live verified** | `swift run homecore-cli help` prints usage; `swift run homecore-cli list ring` exits 1 with `Ring credentials are missing` and does not contact Ring; the 2026-12-13 stored-credential Tapo discovery/list, P100 power and L900 brightness evidence is summarised in the live-verification section above |
| Sanitized live HTTP capture | unit tested; live negative-login captures verified for Hive/Ring; positive Tapo KLAP v2 login capture verified on real hardware | opt-in `HOMECORE_CAPTURE_DIR` wraps adapter HTTP traffic, redacts credentials/tokens/emails/stable identifiers/serials/locations/binary media before writing JSONL, applies user-only capture permissions, rejects symlinked capture files, fails closed if evidence cannot be written and is documented as diagnostic evidence rather than committable fixture data; live negative-login captures exist locally for Hive and Ring, and a positive owner-provided Tapo LAN capture has been reduced to the committed transport-shape fixture in `Tests/HomeCoreTests/Fixtures/tapo/` without ciphertext, credentials, tokens, emails, MACs, IPs or device IDs |
| Hive wrong-password failure path | **live Hive cloud verified once with a deliberately invalid example account** | SSO scraping reached the live Cognito `PASSWORD_VERIFIER` challenge, Hive returned `400 NotAuthorizedException`, and `homecore-cli login hive` exited 2 with `Hive password was rejected`; the three-record capture contains no raw fake username/password or account identifier markers. Valid login, SMS 2FA, remembered-device login and real device state remain unverified. |
| Ring wrong-password failure path | **live Ring cloud attempted once with a deliberately invalid example account; not yet a behavioural match proof** | `oauth.ring.com` returned HTTP 406 `text/plain` from Cloudflare through HOMEos. A direct curl probe using `ring-client-api`'s JSON/no-Basic wire shape and the pinned `ring-doorbell==0.11.0` Python client both also returned 406 from this VM, so the evidence points away from a HOMEos-only wire-shape defect but still does not isolate account rejection from cloud-edge/TLS blocking. Valid-account/user-network evidence is still required. |
| Frontend integration lifecycle facade | unit tested with in-memory persistence/fake adapters | canonical integration factory, configure/restore/lookup, persistent production database path, adapter-health persistence |
| Lossy rediscovery safety | unit tested | `.devicesChanged` refreshes preserve missing cached/persisted devices and room assignments while marking them stale/unreachable |
| Frontend contract/licensing documentation | documentation complete, not runtime evidence | `docs/frontend-contract.md` and `docs/licenses.md` now exist and describe implemented APIs/gaps/provenance |
| Unsigned TrollStore IPA script | built and structurally validated locally | `scripts/build-unsigned-ipa.sh` produced `build/unsigned-ipa/HOMEos-unsigned.ipa`; arm64 executable reports minimum iOS 15.0; ad-hoc signature embeds TrollStore keychain/multicast entitlements; signature/entitlement checks now match captured tool output and print the actual evidence if validation fails |
| iOS simulator smoke test | passed on an available modern iPad simulator | `scripts/test-ios-simulator.sh` installed/launched the smoke shell and observed `HOMEOS_SIMULATOR_TEST: PASS` for HomeCore startup, Keychain CRUD and Security RSA key generation |
| iPad diagnostics app | implemented and simulator smoke/UI verified; physical validation pending | `App/Diagnostics/DiagnosticsViewController.swift`, now hosted inside the product shell behind Settings → Advanced → Diagnostics (and as the startup-failure fallback), exposes integration sign-in/refresh/sign-out, device state, safe one-touch controls, event log, uptime, current/peak memory, start/current/lowest battery, current/worst thermal state and command counters; `docs/trollstore-debug-install.md` gives exact TrollStore installation steps. No real account/device or physical iPad validation is claimed. |
| Keychain/Security unit tests | pass on macOS | two focused Swift Testing tests cover Keychain CRUD/update/delete and Security RSA key generation |
| AI assistant command flow | unit tested with scripted providers/HTTP responses | redacted opaque-reference snapshots, OpenAI-compatible/Anthropic request-response shapes, deterministic command parsing/validation, immediate normal commands, sensitive/bulk durable confirmations, approve/reject/expiry, persistence and event publication; no live model account has been contacted |
| Foreground resume | unit tested | adapters are restarted before refresh after backgrounding |

## Backend definition-of-done audit — 2026-12-11

This subsection is preserved as the 2026-12-11 audit snapshot; the 2026-12-13 Tapo CLI section above supersedes its Tapo live-validation statements. Its merge/CI/visibility rows are likewise historical: the repository is now public, the stack and all later work merged into `main`, CI passes on `main`, and the frontend milestones section above is the current state.

| Requirement | Honest status | Evidence/gap |
|---|---|---|
| Tapo, Hive and Ring adapters work through the capability model and `HomeController` | **Implemented and fixture/unit verified; not live verified** | 178/178 macOS tests pass at the pre-handoff tip, including adapter command/capability routing tests with fake transports/responses. No real account or device has been contacted. |
| `homecore-cli` can log in, list devices and control each ecosystem | **Implemented; not live verified** | Fake-adapter tests cover login continuation, list output, command parsing, matching, validation and sensitive-command gates for all three integrations. Production executable smoke tests run without credentials. |
| `swift test` green | **Yes locally; no green CI result** | 178/178 tests in 19 suites pass with `swift test` at the pre-handoff tip. `test-local`/IPA/simulator last passed at PR #33 tip with 175/175 tests and were not rerun after the final stop/handoff edit. |
| iOS 15 xcodebuild passes | **Yes locally as a compile/package check; not an iOS 15 runtime test** | Generic iOS Release build succeeds inside `scripts/build-unsigned-ipa.sh`; linked executable is arm64 with minimum iOS 15.0. The cloud image has no iPadOS 15 simulator runtime. |
| Simulator Keychain/Security tests pass | **Yes as an app smoke test on a modern simulator; not the full Swift test suite and not iOS 15** | `scripts/test-ios-simulator.sh` observes `HOMEOS_SIMULATOR_TEST: PASS` for `HomeController` startup, Keychain CRUD/update/delete and Security RSA generation on an available iPadOS 26.5 iPad simulator. SwiftPM's simulator XCTest host could not receive the required Keychain entitlement, so the unit suite itself is macOS-only. |
| Unsigned `.ipa` builds | **Yes locally; physical install unverified** | `scripts/build-unsigned-ipa.sh` produces `build/unsigned-ipa/HOMEos-unsigned.ipa` with no Apple identity, an ad-hoc/fake signature, TrollStore keychain/multicast entitlements and validated ZIP/plist/Mach-O structure. It has not been installed through TrollStore on the iPad mini 4. |
| CI green on main | **No** | All stacked PR checks currently fail before usable logs (`BlobNotFound`). Earlier startup failures reported account payment/spending-limit restrictions for macOS runners; the repository is still private. Nothing has merged to `main`, so there is no green-main result. |
| `docs/frontend-contract.md` fully describes the UI-phase API | **Yes, with gaps explicitly stated** | The contract covers startup/lifecycle, canonical integrations, restoration, interactive auth, snapshots/events, room assignment, capability/state/command mapping, sensitive commands, adapter health, ecosystem caveats, Ring helper APIs, credential rules and unavailable features. |
| `docs/progress.md` and `docs/HANDOFF.md` honest/current | **Yes after this audit** | Remaining gaps are listed here and in `docs/HANDOFF.md`. |
| PRs merged into main | **No** | Stack #8 PRs #6, #7 and #9–#33 remain open and unmerged; the bounded-event-stream tip branch has no PR because the user stopped new PRs. Current `main` remains `94ad0c26d035fc37b7231ba543ae11185fc7f3d9`. |

The backend implementation therefore reaches the requested code/test/package milestone locally, but it does **not** yet meet the full definition of done because CI/main merging and physical/live validation are unresolved.

## Live validation status and remaining real-device/account gaps

- **Tapo now has narrow positive live LAN validation.** On 2026-12-13, stored-credential `homecore-cli` KLAP v2 discovery/list/state decoding succeeded for three online devices (an L530 bulb, an L900 strip and a P100 plug); P100 power-off/power-on commands and an L900 brightness change to 40 followed by restoration to 100 completed with `refresh=true`. This does not cover colour, light-effect, energy-metering, hub/child-device, TRV, device-churn or iPad local-network behaviour. Hive successful login/device state and Ring positive account/device behaviour remain unverified; the only Hive live evidence remains the deliberately invalid-login negative path.
- Hive live SSO scraping, Cognito SRP, SMS delivery, remembered-device registration, token rotation and Beekeeper acceptance may differ from the scripted responses.
- Hive account temperature-unit behaviour needs live evidence. The implementation follows HA/pyhive semantics (raw values are labelled with the account unit), but the pinned fixture account is Celsius and current pyhive documentation often describes heating values simply as Celsius.
- Hive TRV writes, grouped heating products, boost restoration of `props.previous`, Heat on Demand writes, plug power-consumption freshness and light colour-mode edge cases need live-account validation.
- Hive holiday mode remains scripted-fixture verified only. Its endpoint shape and near-empty write-response shapes follow Pyhass/Pyhive PR evidence, while truly empty 2xx write bodies are defensive HOMEos tolerance verified only in scripted tests; HOMEos has not validated scheduling, transition to active, cancellation, natural expiry, empty-response frequency or account-unit behaviour against a live Hive account.
- Hive cloud rate limits are unknown. The 120-second default follows effective pinned HA/pyhive behaviour rather than an official published limit.
- Hive SRP tests take several seconds each in an unoptimised debug test build on the user's Intel Mac because modular exponentiation uses pure-Swift BigInt. This is not necessarily representative of an optimised iPad build, but real A8 performance still needs measurement.
- Tapo LAN discovery is now verified once from the macOS CLI on the owner's current three-device network. The UDP broadcast/unicast implementation uses BSD UDP sockets for upstream-compatible unconnected datagram semantics; iOS local-network permission, router isolation, alternative network topologies and physical iPad validation remain unverified.
- KLAP v2 interoperability is verified against real L530/L900/P100 devices for login, discovery/list/state decoding, P100 power writes and L900 brightness writes. Broader KLAP/AES interoperability, other encrypted method behaviour and AES securePassthrough still follow pinned `python-kasa==0.13.0` behaviour and synthetic wire fixtures.
- Manual-host probing when UDP discovery is blocked. It tries SMART KLAP v2/v1 and AES login v1/v2, but real firmware behaviour may differ.
- Tapo light-effect activation and effect-rule brightness editing. Enable/disable by rule ID and upstream-compatible `edit_dynamic_light_effect_rule` brightness writes are implemented and fixture-tested; the live L900 brightness verification does not cover these effect-rule paths.
- Tapo energy metering state. The milliwatt-to-watt conversion is fixture-tested, but no real P110/P115-class device has validated firmware-version-specific energy methods.
- Tapo device churn/IP changes. Stable-ID mismatch protection exists, but real DHCP rediscovery needs validation.
- Tapo schedule/countdown/away-mode automation. Reads and writes are fixture-tested against reverse-engineered SMART wire shapes, and the CLI can read snapshots live, but no write has been verified against real firmware; the away-mode write shape in particular is inferred rather than evidenced by any published client.
- Tapo hub/power-strip child behaviour. Child discovery, `control_child` power writes, TRV frost-protection/setpoint writes, sensor state, offline-child write rejection and parent/child topology updates are fixture-tested, but real hub/strip firmware behaviour, child limits and pairing/removal timing need validation.
- Ring subscription, Ring Edge/end-to-end-encryption, per-model light/siren support, snapshot freshness and event-history latency need live-account validation.

## Deliberately deferred or unsupported in the current milestones

### Hive

- Heating/hot-water schedules as a generic canonical capability. Adapter-specific whole-week read/replace and pyhive-style now/next/later derivation are implemented and fixture-tested, but still need real-device verification before they are treated as proven.
- Account-level holiday mode as a generic device capability or `DeviceCommand`; it is deliberately adapter-specific whole-home state. Read/replace/cancel are implemented and fixture-tested, but live transition/expiry/account-unit behaviour still needs real-account verification.
- Sense smoke/CO/glass-break/dog-bark detection. These need accurate safety-sensor capability types; they must not be misrepresented as generic motion events.
- Siren/alarm control panel and standalone hub diagnostic devices. Security semantics need deliberate modelling and confirmations.
- Hive actions/automations. pyhive contains action switch code, but the pinned discovery condition does not actually create those entities in the pinned HA path.
- Hive cameras and `nathermostat`. Camera support is commented out upstream, and `nathermostat` appears in the fixture but not in pinned HA's supported product map.
- Realtime motion/contact events. Hive is cloud polling; sensors expose poll-derived state only.

### Ring

- Realtime motion/ding push. The mature reference path uses Android FCM push-receiver semantics. Delayed native history polling is the supported baseline; the 2026-12-15 spike makes a fragile foreground-only socket technically plausible, but background/screen-off realtime remains impossible.
- Live view/WebRTC. Native A8 WebRTC playback is unproven and live view remains explicitly unavailable rather than simulated. The spike's compile/link evidence permits a later hidden experiment, not a supported feature.
- Missed events while the iPad is suspended. Polled history can recover recent cloud history after resume, but there is no always-on receiver.
- Ring motion/settings writes beyond camera light and siren.

### Tapo

- Legacy XOR device control transport. XOR discovery framing/encryption is implemented and tested, but legacy IoT JSON command transport is not yet part of the first SMART plug/bulb adapter milestone.
- SMART camera HTTPS/SSL AES transport.
- Tapo hub-child features beyond the evidenced power/TRV/sensor/battery scope, including water-leak/button state semantics, trigger logs, child energy metering and advanced child light effects.

## Environment blockers

Historical record from the original local Mac, preserved for machines that reproduce the same state; none of this is current on the cloud/CI machines:

- Local plain `swift test` failed before running tests with `no such module 'Testing'` because `xcode-select` pointed at Command Line Tools and the Xcode licence was not accepted. `./scripts/test-local.sh` remains the compatibility fallback for machines in that state.
- Local `xcodebuild`/iOS validation exited 69 until the Xcode licence was accepted with administrator privileges (`sudo xcodebuild -license`). `.github/workflows/ci.yml` now triggers on pull requests, manual dispatches and `main` pushes rather than duplicating push+pull_request jobs for every stacked-branch update. The early hosted-CI failures (payment/spending-limit startup failures, later `BlobNotFound` log fetches) are resolved history: the repository is public and CI passes on `main`.
- The Mac's system disk was nearly full during earlier implementation. HOMEos build artifacts were cleaned once with `swift package clean`; no user data was removed. Disk space is sufficient at the time of this update, but the broader disk issue still needs attention.

## Security and credential handling notes

- Hive passwords, tokens and remembered-device secrets are stored only behind `CredentialStore` (Keychain in production, in-memory in tests), not SQLite or fixture files.
- Hive error/health messages redact the currently stored username/password/tokens/device secrets, pending passwords, SMS codes at the authentication boundary, JWT-shaped token strings and common key/value secret forms. This is defence in depth, not a substitute for avoiding secret logging.
- The CLI always uses interactive hidden entry for passwords, verification codes and refresh tokens; secret values are rejected if supplied as process arguments.
- Ring passwords are held only while interactive authentication is pending and are never persisted. The persisted Ring credential is a hardware-ID/token session behind `CredentialStore`; Ring errors redact current access/refresh tokens, pending passwords and common key/value secret forms.
- No real credentials are present in fixtures or documentation.

## Licensing/fixture hygiene

- `python-kasa` and `plugp100` are GPL-licensed behavioural references only. HOMEos does not copy their implementation or fixture files.
- Tapo tests use synthetic fixture payloads shaped from documented/observed protocol behaviour and exact independently computed cryptographic vectors, plus a sanitised owner-captured positive KLAP v2 transport transcript that omits ciphertext, credentials, identifiers and network locations.
- `tapo-rs` remains the cleaner MIT-licensed secondary implementation reference where behaviour is ambiguous.
- The Hive `/nodes/all` test fixture is the already-anonymised parsed sample from MIT-licensed `pyhive-integration==1.0.10`; attribution and the upstream MIT licence are in `Tests/HomeCoreTests/Fixtures/hive/`.
- Ring tests use synthetic fixture payloads shaped from `ring-client-api` types and pinned `ring-doorbell`/Home Assistant behaviour; no upstream fixture files, real identifiers, tokens or account data are copied.
