# Hive feature parity research

Research date: 2026-12-14. Author: research subagent; no live Hive account was contacted for this document. This is a research/planning document only — it does not change any product code.

## 1. Scope, constraints and how to read this document

HOMEos is a native Swift/SwiftUI iPadOS 15 app targeting an iPad mini 4 (A8, 2 GB RAM, 1024×768). There is **no server or bridge of any kind**: the iPad may talk only directly to device LANs and vendors' own clouds. For Hive that means the app itself must perform AWS Cognito SRP authentication and HTTPS REST calls to Hive's "Beekeeper" cloud API, exactly as the official Hive app and the open-source clients do.

The owner's live inventory is now confirmed as **one heating zone with no hot-water product** (`docs/inventory.md`). Hot-water rows remain in this matrix because the adapter and UI must light up automatically if a dual-channel receiver is added later, but they are not applicable to today's account. The owner-required P0 functions are:

1. Current and target temperature
2. Adjust target temperature
3. Boost heating **and** hot water with a duration
4. Cancel boost
5. View the full weekly schedule
6. Edit the schedule
7. Modes: schedule / manual / off (frost)
8. Hot water on/off/schedule (if present)
9. Holiday mode

### Status labels

Each function row ends with exactly one status label describing the **current HOMEos implementation**, per house rules:

| Label | Meaning |
|---|---|
| `drafted` | researched here; no implementation, or only partial design notes exist |
| `implemented` | code exists and passes fixture/unit tests, but no live-account or live-device evidence |
| `verified live` | exercised successfully against the real Hive cloud or real hardware |
| `verified on iPad` | exercised on the physical iPad mini 4 target |

Post-research live verification on 2026-12-14: the owner completed email/password plus SMS 2FA through `homecore-cli`; `/nodes/all` was read successfully; the heating device/state inventory was read successfully; and the full seven-day heating schedule (six slots per day) was read successfully. The live account has one heating zone and **no hot-water product**. No write/control command was run. Rows are marked `verified live` only where that read/sign-in path was actually exercised; write rows remain `implemented` until the owner approves live write validation. Nothing is `verified on iPad` yet.

### Sources used

Reverse-engineered open-source clients (primary wire-format evidence):

- **pyhive-integration** (`apyhiveapi`/`pyhiveapi`, the library behind Home Assistant's core `hive` integration), `Pyhass/Pyhiveapi` master and `Pyhass/Pyhive` 1.0.x line — <https://github.com/Pyhass/Pyhiveapi>, <https://github.com/Pyhass/Pyhive>. HOMEos pins `pyhive-integration==1.0.10` as its behavioural reference (`docs/architecture.md` line 22); HA core dev currently pins exactly that version (`homeassistant/components/hive/manifest.json`).
- **Home Assistant core `hive` integration** — <https://github.com/home-assistant/core/tree/dev/homeassistant/components/hive> and docs at <https://www.home-assistant.io/integrations/hive> plus the boost action pages (<https://www.home-assistant.io/actions/hive.boost_heating_on/>, `.../hive.boost_heating_off/`, `.../hive.boost_hot_water/`).
- **Pyhass/Hive-Custom-Component** — extended HA integration with extra sensors <https://github.com/Pyhass/Hive-Custom-Component>; holiday-mode library PR with live-account testing notes: <https://github.com/Pyhass/Pyhive/pull/149> (merged 2026-09-26) and backport <https://github.com/Pyhass/Pyhive/pull/194>.
- **hive-mcp** (Go MCP server, independently reverse-engineered, unusually well documented) — <https://github.com/mattoddie/hive-mcp> and <https://hive-mcp.mattoddie.dev/docs/compatibility/>. Note hive-mcp itself states it had not been tested against a live Hive account at the time of writing; treat its wire details as well-researched secondary evidence.
- HOMEos's own adapted MIT pyhive 1.0.10 anonymised `/nodes/all` fixture: `Tests/HomeCoreTests/Fixtures/hive/nodes-all-pyhive-1-0-10-anonymized.json` (licence: `Tests/HomeCoreTests/Fixtures/hive/LICENSE.pyhive`).

Official Hive documentation (feature/UX evidence):

- Hive support portal (`support.hivehome.com`), legacy FAQ portal (`prod.hivehome.com/ie/support/...`, `connectedhome.my.site.com/community/s/article/...`), the Hive shop/marketing pages (`www.hivehome.com`) and official user-guide PDFs. Specific URLs are given per row.

Where endpoint evidence is uncertain or inferred, the row says so explicitly in **bold uncertainty notes**. Do not treat anything here as confirmed wire truth until exercised against the owner's real account with the sanitized capture harness (`HOMECORE_CAPTURE_DIR`).

---

## 2. Transport and API reference (wire evidence)

### 2.1 Authentication: AWS Cognito SRP (implemented in HOMEos)

Evidence: pyhiveapi `src/api/hive_auth_async.py`, `src/api/srp_crypto.py`, `src/api/device_registration.py`; hive-mcp `internal/hive/auth.go`, `cognito.go`, `srp.go`; HOMEos `Sources/HomeCore/Hive/HiveAuthService.swift`, `HiveCognitoClient.swift`, `HiveSRP.swift`.

Flow:

1. `GET https://sso.hivehome.com/` — scrape `window.HiveSSOPoolId` and `window.HiveSSOPublicCognitoClientId` from the first inline script; region is the pool-ID prefix (production: `eu-west-1`).
2. Cognito IDP endpoint `https://cognito-idp.eu-west-1.amazonaws.com/` with `X-Amz-Target` headers:
   - `AWSCognitoIdentityProviderService.InitiateAuth` — `USER_SRP_AUTH` with `USERNAME` + `SRP_A`.
   - `AWSCognitoIdentityProviderService.RespondToAuthChallenge` — `PASSWORD_VERIFIER` (SRP proof with HKDF key, `Caldera Derived Key` truncated to 16 bytes, Cognito hex padding rules); may return tokens directly, an `SMS_MFA` challenge (2FA code texted to the account phone), or `DEVICE_SRP_AUTH` when a remembered device is present.
   - `DEVICE_SRP_AUTH` then `DEVICE_PASSWORD_VERIFIER` — remembered-device login without SMS.
   - `AWSCognitoIdentityProviderService.ConfirmDevice` + `UpdateDeviceStatus` (remembered) — register this client as a remembered device so future logins skip SMS. Uses the Cognito **access token**.
   - `AWSCognitoIdentityProviderService.ForgetDevice` — remote sign-out.
   - `InitiateAuth` with `REFRESH_TOKEN_AUTH` (+ `DEVICE_KEY` when present) — token refresh. pyhiveapi refreshes at 90% of token lifetime; refresh responses may omit the refresh token (keep the old one). On expired/invalid refresh, fall back to full login at retry delays of 0/5/10 seconds.
3. The resulting **ID token** authenticates Beekeeper API calls.

Cost notes for A8: SRP is pure-Swift BigInt modular exponentiation. In release builds the password-SRP half-round-trip measured 0.064 s on an arm64 Mac; unoptimised debug builds take ~18 s (see `docs/progress.md`). The A8 is far slower than that Mac — expect first interactive login plus device registration to take a few seconds of CPU even in release, and tens of seconds in debug. This is a one-time cost per login, not per poll. No iOS 16 API needed; HOMEos already implements all of it.

### 2.2 Beekeeper REST API baseline

Evidence: pyhiveapi `src/api/hive_async_api.py`; hive-mcp `internal/hive/client.go`; HOMEos `Sources/HomeCore/Hive/HiveAPIClient.swift`.

- Base URL: `https://beekeeper.hivehome.com/1.0`
- Headers: `content-type: application/json`, `Accept: */*`, `User-Agent: Hive/12.04.0 iOS/18.3.1 Apple` (mobile-app UA), `Authorization: <idToken>` — the raw Cognito ID token, **no `Bearer` prefix**. Timeout 5 s in both clients.
- 401/403 → token rejected → refresh/re-login; other non-2xx → API error.

### 2.3 Endpoint inventory

| Endpoint | Method/body | Evidence strength | Notes |
|---|---|---|---|
| `/nodes/all?products=true&devices=true&actions=true` | GET | **Strong** — used by every client; HOMEos has an anonymised real response fixture | Whole-home snapshot. Top-level keys seen: `user`, `products`, `devices`, `actions`; hive-mcp also reads `homes.homes` (multi-home list with `location.timeZone`, `primary`) and a top-level `holidayMode` object. The HOMEos fixture (single-home account) contains none of those two keys, so their presence/shape is **uncertain beyond hive-mcp's reading of live data**. |
| `/nodes/{productType}/{productId}` | POST, JSON object of state fields | **Strong** — all clients; live-used for years | The one universal write path for products (heating, hotwater, lights, plugs…). Payloads per function in §4. Server returns 200 and echoes product state. **Type-encoding uncertainty**: legacy pyhiveapi 0.5.x serialised every value as a JSON *string* (`{"target": "20.5"}`); current pyhiveapi master and hive-mcp send native JSON types (`{"target": 20.5}`) — both lineages reportedly work live, so Beekeeper appears to tolerate either, but this is unverified for HOMEos. HOMEos currently sends **strings** for scalar writes (matching legacy pyhiveapi) and a nested object for schedules (there is no alternative for schedules). |
| `/holiday-mode` | GET / POST / DELETE | **Moderate–strong** — implemented in pyhiveapi master (`src/api/hive_async_api.py`, `src/devices/hub.py`), live-tested by the PR author on his own account per <https://github.com/Pyhass/Pyhive/pull/149> ("scheduled holiday mode, watched it go scheduled → active, cancelled it, and let another window end on its own … The Hive app matched each time"); independently re-implemented in hive-mcp `internal/tools/home.go` | POST body `{"start": <epoch ms>, "end": <epoch ms>, "temperature": <°C float>}`. DELETE with empty JSON object `{}` cancels. GET response shape per pyhiveapi tests: `{"active": bool, "enabled": bool, "start": ms, "end": ms, "temperature": float}` — **exact key set is only moderately certain** (test-mock derived, not captured). hive-mcp additionally reads `holidayMode` embedded in `/nodes/all` and per-product `props.holidayMode` (present in HOMEos's fixture: `{"enabled": false, "start": null, "end": null, "temperature": 7}` on heating; similar on hotwater). |
| `/history/heating/{productId}` | GET, query `start=<ms>&end=<ms>&timeUnit=HOURS&rate=1&operation=AVG` | **Moderate** — implemented in pyhiveapi master `get_heating_history`; response `{"data": [{"date": <ms>, "temperature": <float>}, ...]}` averaged per bucket; `timeUnit` one of YEARS/DAYS/HOURS/MINUTES/SECONDS | TRV (`trvcontrol`) zones return 404 per pyhiveapi comments — thermostat zones only. No other known client uses it; not yet live-verified by anyone whose notes we have. **Uncertain whether Hive+ gates part of this server-side** (the app gates week/year views by subscription). |
| `/actions` | GET | Strong (part of `/nodes/all` anyway) | Lists Hive Actions (automations). |
| `/actions/{actionId}` | PUT, full action object with `enabled` flipped | **Moderate** — pyhiveapi `set_action` (sends caller-built data), hive-mcp copies the action object and sets `enabled` | Enable/disable only. **No confirmed evidence for creating, editing or trigger-on-demand execution of actions** — hive-mcp explicitly documents that running a quick action on demand "hasn't been confirmed". |
| `/devices`, `/products` | GET | Moderate | Individual listing endpoints exist in pyhiveapi's URL table but no client uses them in normal operation — everything goes through `/nodes/all`. |
| `/security-lite?homeId=…` | GET/POST | Weak/legacy | Present in pyhiveapi 1.0.x URL table for the HomeShield alarm; **HomeShield was discontinued 2025-08-01**, so this is effectively dead. |
| `https://weather.prod.bgchprod.info/weather<path>` | GET | Weak/legacy | Outside-weather display in the app; exact query construction in pyhiveapi is vestigial and the URL composition looks stale. Treat as unverified. |
| `https://api.prod.bgchprod.info/omnia/accessTokens` | POST | Weak/legacy | Pre-Cognito "long-lived token" API from the original pyhiveapi; not used by any current client. Dead-end, do not implement. |
| Camera event/playlist hosts (`event-history-service.prod.hcam.bgchtest.info`) | GET | Weak/legacy | Hive View cameras **discontinued 2025-08-01**. Dead-end. |
| `https://sso.hivehome.com/` | GET | Strong | Login configuration scrape (see §2.1). Also `beekeeper …/cognito/login` and `…/cognito/refresh-token` exist in pyhiveapi's URL table but are deprecated/unused since direct Cognito auth — do not implement. |

### 2.4 Polling behaviour

pyhiveapi's session gate defaults to **120 s** between whole-home polls (`src/helper/hivedataclasses.py` `_SCAN_INTERVAL`), minimum 15 s, single-flighted; HA entities nominally declare 15 s scan intervals but the library gate dominates. Writes are followed by an immediate forced whole-home re-fetch. hive-mcp additionally treats reads within ~10 s of a write as unsettled. HOMEos matches: 120 s poll interval, single-flight fetch semaphore, forced refresh after writes, 30 s retry after failure (`Sources/HomeCore/Hive/HiveAdapter.swift` lines 764–792). There is **no realtime push channel** in the reverse-engineered API — everything is polling, so state can lag reality by up to one poll interval plus settle time.

### 2.5 Product state model (heating/hot water) — fixture-verified shapes

From the anonymised real `/nodes/all` fixture:

**`heating` product** (`type: "heating"`, e.g. model `SLR1` single-channel receiver; `SLR2` = dual-channel with hot water):

```
props:
  online: true
  model/modelVariant/version, zone, pmz
  capabilities: ["INFORMATION","RENAME","HEATING_ALERTS","GEOLOCATION","HOLIDAY_MODE","BOOST","OPTIMUM_START"]
  temperature: 20.28            # current room temperature, arbitrary precision
  working: true                 # calling for heat right now
  previous: {mode: "SCHEDULE", target: 19.5}   # what to restore when a boost is cancelled/ends
  scheduleOverride: true
  holidayMode: {enabled: false, start: null, end: null, temperature: 7}
  autoBoost: {active: false, target: 21, duration: 30, trvs: [...]}   # Heat on Demand, present only when TRV-capable
  readyBy: false                # Ready By / optimum start toggle state
state:
  name: "Heating"
  mode: "SCHEDULE" | "MANUAL" | "OFF" | "BOOST"
  target: 22                    # current target °C
  boost: 8                      # minutes remaining while boosting
  frostProtection: 7            # frost threshold °C
  optimumStart: true/false
  failureStatus: "NORMAL"
  schedule: {monday…sunday: [{start: <minutes past midnight int>, value: {target: <°C>}}, …]}
```

**`hotwater` product** (exists on dual-channel receivers, e.g. `SLR2`):

```
props: online, model SLR2, zone, maxEvents: 6, capabilities: ["BOOST","HOLIDAY_MODE"],
       holidayMode: {enabled, start, end}, previous: {mode: "OFF"}, pmz
state:
  mode: "SCHEDULE" | "MANUAL" | "OFF" | "BOOST"     # MANUAL is presented as "On"
  status: "ON" | "OFF"                              # whether water is heating now
  schedule: {monday…sunday: [{start: <minutes>, value: {status: "ON"|"OFF"}}, …]}
  boost: <minutes remaining> (present during boost)
```

**`trvcontrol` product** (radiator-valve zone): same shape as heating minus zone boiler fields; fixture state keys include `mode`, `target`, `frostProtection`, `schedule`, plus TRV-specific `autoBoost`/`autoBoostTarget`/`zone`; props include `trvs` (valve device IDs), `zoneName`, `working`, `temperature`, `previous`. Capabilities include `TRV_AUTO_BOOST`, `TRV_AUTO_BOOST_READY`, `HOLIDAY_MODE`, `BOOST`. TRV hardware devices (`type: "trv"`) carry battery/signal/calibration/mounting/child-lock props. pyhiveapi treats heating and TRV zones identically for control.

**Wire value semantics confirmed across clients:**

- Heating targets: **5–32 °C in 0.5 °C steps** (hive-mcp validates this explicitly; pyhiveapi validates boost targets against min 5 / max 32; HA's boost service UI uses 7–35 °C step 0.5 but that is an HA-side nicety, not Hive's range).
- Boost durations: hive-mcp and pyhiveapi accept 1–360 minutes. Officially the app offers **15 minutes–6 hours** (Thermostat Mini on-device boost goes down to 5 minutes). Default boost: 1 hour at 22 °C.
- Setting `target` while in `SCHEDULE` mode is a **temporary override until the next scheduled slot** (`props.scheduleOverride` surfaces this); in `MANUAL` it holds indefinitely. Documented by hive-mcp tool descriptions and matching the thermostat-dial behaviour in official user guides.
- `OFF` mode **is** frost protection: heating fires only below 7 °C (official FAQ "How do I ensure my pipes don't freeze…"; user guide "Off leaves your heating in Frost Protection – so your heating will only come on if your home drops below 7°C"). There is no separate frost mode on the wire.
- Cancelling a boost = POST the previous mode back: `{"mode": props.previous.mode}` plus `{"target": props.previous.target}` when the previous mode was `MANUAL` or `OFF` (both pyhiveapi `set_boost_off` and hive-mcp `cancelBoostBody`; fall back to `SCHEDULE` / target `7` if previous data missing).
- Writing any heating/hot-water mode cancels an active boost (hive-mcp documents this; consistent with `previous` bookkeeping).
- Hot water has **no temperature control** — officially "Control of your water temperature is not supported by Hive Active Heating. You can turn your hot water on or off, set a schedule or Boost it" (<https://connectedhome.my.site.com/community/s/article/Can-I-control-my-hot-water-if-I-have-Hive-Active-Heating-Updated>).
- Officially "During a boost you won't be able to view or edit your schedule" in the Hive app (<https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=240902101504143>) — worth mirroring as a UI hint, though nothing suggests the API rejects schedule writes during boost.
- Schedules: **maximum 6 slots per day** (officially "3 on slots and 3 off slots … work in pairs"), every day present and non-empty, unique start minutes, whole week written at once. Hive accepts the write with HTTP 200 even when it ignores/mangles it — both pyhiveapi and HOMEos therefore re-read and compare exactly after writing.
- Schedule times are minutes past midnight **in the home's local time zone** (`user.timezone` / home `location.timeZone`; HOMEos uses the account timezone already).

---

## 3. Account, authentication and session functions

| # | Official function | Source(s) | API evidence | On-device? | A8/iPadOS 15 cost or risk | Priority | HOMEos status | Label |
|---|---|---|---|---|---|---|---|---|
| A1 | Email+password login | Hive app; HA docs note 2FA must be enabled and the **account owner** credentials are required (shared/secondary users do not work) — <https://www.home-assistant.io/integrations/hive> | Cognito `USER_SRP_AUTH` → `PASSWORD_VERIFIER` (§2.1) | Yes — pure HTTPS+BigInt, no server needed | One-time CPU cost (seconds on A8 release, tens of seconds debug); no iOS 16 API | P0 (provisional — prerequisite for everything) | Full implementation in `HiveAuthService`/`HiveCognitoClient`/`HiveSRP` + interactive UI in `App/Integrations`; fixture/reference-vector tested. Live evidence is negative-path only in the repo fixtures, and the owner completed a successful live password login on 2026-12-14 | verified live |
| A2 | SMS two-factor login | Same as above | `SMS_MFA` challenge → `RespondToAuthChallenge` with `SMS_MFA_CODE` | Yes | Trivial | P0 (provisional) | Implemented incl. continuation UI; the owner completed the real SMS 2FA challenge on 2026-12-14 | verified live |
| A3 | Remembered-device login (skip SMS on later logins) | pyhiveapi device registration flow | `ConfirmDevice` + `UpdateDeviceStatus(remembered)`, then `DEVICE_SRP_AUTH`/`DEVICE_PASSWORD_VERIFIER` | Yes | One-time CPU cost similar to A1 | P0 (provisional) — without it every re-login needs a new SMS | Implemented; fixture-tested only | implemented |
| A4 | Token refresh / persistent session | — | `REFRESH_TOKEN_AUTH` at 90% lifetime; re-login fallback at 0/5/10 s | Yes | Trivial | P0 (provisional) | Implemented; fixture-tested | implemented |
| A5 | Sign out / forget device | Hive app sign-out | `ForgetDevice` + local credential deletion | Yes | Trivial | P1 | Implemented (best-effort remote forget, local secrets always deleted); fixture-tested | implemented |
| A6 | Multiple users / shared access | Hive app supports additional users; HA docs warn only the **owner** account works for API access | None needed — account-side | n/a — HOMEos signs in as the owner | — | P2 | Out of scope by design (owner signs in on the iPad) | drafted |
| A7 | Multi-home accounts | hive-mcp reads `homes.homes` with `primary` flag and per-home timezone | `/nodes/all` returns the primary home; no known client implements home switching. **Uncertain how non-primary homes would even be addressed** | Technically yes if reverse-engineered, but no evidence exists | — | P2 (owner almost certainly has one home) | Not implemented; single-home assumed everywhere | drafted |

---

## 4. Heating thermostat functions (owner device — core)

| # | Official function | Source(s) | API evidence | On-device? | A8/iPadOS 15 cost or risk | Priority | HOMEos status | Label |
|---|---|---|---|---|---|---|---|---|
| H1 | View current temperature | App dashboard/thermostat page; user guide PDFs | Read `props.temperature` from `/nodes/all` (§2.5) | Yes | Trivial — one polled JSON field | **P0** (provisional) | Implemented end-to-end: mapper reads it (`HiveDeviceMapper` line 65–67), detail UI shows it large (`DeviceDetailClimateControls.swift`); fixture-tested. Read live on 2026-12-14 (20.8 °C) | verified live |
| H2 | View target temperature | Same | Read `state.target`; pyhiveapi falls back to a `state.heat` key when `target` is absent (defensive — which firmware/versions actually emit `heat` is undocumented) | Yes | Trivial | **P0** (provisional) | Implemented incl. the `heat` fallback (`HiveDeviceMapper` line 68); UI pill slider; fixture-tested. Read live on 2026-12-14 (7.0 °C target) | verified live |
| H3 | Adjust target temperature | App: drag/dial; thermostat: rotate dial. In schedule mode it holds only until the next scheduled change; in manual it holds indefinitely | `POST /nodes/heating/{id} {"target": <°C>}` — pyhiveapi `set_target_temperature`, hive-mcp `hive_set_heating_temperature`; 5–32 °C, 0.5 steps | Yes | Trivial write + forced refresh | **P0** (provisional) | Implemented: `.setThermostatSetpoint` → `{"target": …}` (string-encoded, see §2.3 uncertainty) with post-write verification refresh; UI slider with 0.5 step + confirmation flow; fixture-tested | implemented |
| H4 | Mode: Schedule | Official modes are exactly Schedule/Manual/Off (user guide: "Your thermostat has 3 different heating modes: Schedule, Manual and Off") | `POST {"mode": "SCHEDULE"}` | Yes | Trivial | **P0** (provisional) | Implemented: `.setThermostatMode(.schedule)` → `{"mode":"SCHEDULE"}`; UI mode buttons with consequence text; fixture-tested | implemented |
| H5 | Mode: Manual (hold temperature indefinitely) | Same | `POST {"mode": "MANUAL"}`; clients optionally include `target` in the same write (hive-mcp does) | Yes | Trivial | **P0** (provisional) | Implemented (`MANUAL`); HOMEos sends mode only, target separately — same as pyhiveapi | implemented |
| H6 | Mode: Off = frost protection (7 °C) | User guide: "Off leaves your heating in Frost Protection – so your heating will only come on if your home drops below 7°C"; FAQ frost article | `POST {"mode": "OFF"}`; frost threshold readable as `state.frostProtection` (7 in fixture) | Yes | Trivial | **P0** (provisional) — this *is* the "frost" mode the owner requires; there is no separate frost mode | Implemented as `.off`; UI copy explains frost protection indirectly via consequence text. **Gap: `state.frostProtection` is not surfaced as a reading** — minor, arguably unnecessary since it is fixed at 7 °C and not known to be writable (hive-mcp: no client known that changes it) | implemented |
| H7 | See whether heating is actively calling for heat | App shows flame/heating state | Read `props.working` bool | Yes | Trivial | P1 — genuinely useful daily glanceable info | Implemented: `.heatingAction` state + UI indicator row; fixture-tested. Read live on 2026-12-14 (idle) | verified live |
| H8 | Boost heating with duration and target temperature | Official: 15 min–6 h in app, default 1 h/22 °C (<https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=240909070515450>); HA `hive.boost_heating_on` | `POST {"mode":"BOOST","boost":<minutes int>,"target":<°C>}` — pyhiveapi `set_boost_on`, hive-mcp `hive_boost_heating` (1–360 min). Replaces any running boost | Yes | Trivial | **P0** (provisional) | Implemented: `.startHeatingBoost(minutes:targetCelsius:)` exact payload match; UI duration stepper + target slider + confirmation; boost capability gated on `props.capabilities` containing `BOOST`. Note: HOMEos imposes no duration ceiling — official ceiling is 360 min; consider clamping UI to 360 with the official 15-min floor as a hint, not a hard validation (pyhiveapi accepts any positive int) | implemented |
| H9 | Cancel heating boost early | App "Stop boost"; thermostat Back button | Read `props.previous.{mode,target}`, POST `{"mode": prev}` (+ `{"target": t}` when prev is MANUAL/OFF); fallbacks SCHEDULE/7 °C | Yes | Trivial | **P0** (provisional) | Implemented (`HiveAdapter.commandFields` lines 633–640) matching hive-mcp's fallback semantics: missing previous mode ⇒ `SCHEDULE`, missing target ⇒ 7 °C. Note pyhiveapi instead *refuses* the cancel when `props.previous` is absent — a deliberate behavioural divergence to be aware of, not a bug; either is defensible, but live validation should confirm Hive accepts the fallback write. Rejects as no-op when not boosting; UI "Review stop boost"; fixture-tested | implemented |
| H10 | View boost time remaining | App shows countdown | Read `state.boost` (int minutes remaining); `state.mode == "BOOST"` while active | Yes | Trivial | P1 (needed for good boost UX anyway) | Implemented: `.boostRemainingMinutes` + UI "Boost active · N remaining"; fixture-tested. **Caveat: value is only as fresh as the last poll (≤120 s + settle) — countdown precision is inherently approximate**; the UI shows the polled value rather than ticking locally | implemented |
| H11 | View full weekly heating schedule (all 7 days) | App: Heating → View Schedule; up to 6 slots/day, copy day-to-day in the official app | Read `state.schedule` in product JSON (§2.5) | Yes | Negligible CPU; the real cost is UI design for 1024×768 — seven days × up to 6 slots needs a compact day-column or day-picker layout | **P0** (provisional) | **Backend implemented** (`HiveScheduleCodec.decode`, `heatingSchedule(deviceID:)`, now/next/later derivation) and exposed in `homecore-cli`; **no app UI exists** — the biggest visible P0 gap along with H12/holiday. Fixture-tested backend. Read live on 2026-12-14: seven days, six slots per day | verified live |
| H12 | Edit heating schedule | Same; officially slots come in on/off pairs ending at 7 °C frost slots; copy-one-day-to-others is a core app convenience | `POST {"schedule": {<whole week nested object>}}` — whole week mandatory; server can return 200 without storing, so verify by re-read (both pyhiveapi and HOMEos do this) | Yes | Write + forced refresh + exact verification; validation logic already implemented. UI editing cost is the main work: slot list editor, copy-day affordance | **P0** (provisional) | **Backend implemented** (`replaceHeatingSchedule` with validation: 7 non-empty days, unique minutes, 0–1439, target within device min/max °C, post-write exact verification) + CLI `--set-file`; **no app UI**. Fixture-tested backend. **Gap vs official app: no enforcement of the 6-slots/day ceiling** — HOMEos validates uniqueness/emptiness but not `count ≤ 6`; hive-mcp enforces 6 as "the most periods a day can have, as in the Hive app". Add that validation when building UI | implemented |
| H13 | Now/next/later schedule preview | App shows current and upcoming schedule slots on the thermostat page | Pure client-side derivation from the weekly schedule (pyhiveapi `get_schedule_nnl`) | Yes | Trivial calendar math; DST care needed (already handled) | P1 — major UX win for a wall panel | Implemented in backend (`HiveWeeklySchedule.nowNextLater` with careful clock-change handling); not yet surfaced in UI | implemented |
| H14 | Multi-zone heating (multiple thermostats/receivers) | Officially supported; HA docs mention multi-zone detection | Each zone is a separate `heating` product — no extra endpoints | Yes | Trivial | P2 provisional (owner inventory pending; most single-thermostat homes have one zone) | Implemented implicitly — every `heating` product maps to its own HOMEos device | implemented |
| H15 | Heating on/off/away quick control from dashboard | App dashboard quick control | Same mode writes as H4–H6 | Yes | Trivial | P1 — dashboard tile tap-to-boost or mode shortcut would be the daily-use path on a wall iPad | Partially: device tiles exist generically; no heating-specific quick action on the dashboard tile yet | drafted |
| H16 | Thermostat battery level / online status / signal | App device settings/info | Linked `thermostatui` device props `battery`, `signal`, `online` | Yes | Trivial | P1 — battery warning is genuinely useful | Implemented: battery/signal/online mapped from linked device (`HiveDeviceMapper` lines 135–143); surfaced as generic state. Read live on 2026-12-14 (60% battery, signal 100, online) | verified live |
| H17 | Temperature graphs / heating history (day view free; week/year views are Hive+) | <https://www.hivehome.com/shop/smart-heating/hive-plus> feature table; T3 review mentions daily usage graph | `GET /history/heating/{id}?start&end&timeUnit&rate&operation=AVG` → `{"data":[{date,temperature}]}`; TRV zones 404 (§2.3) | Yes — plain REST, render with lightweight drawing | Moderate UI cost: custom chart on iPadOS 15 without Swift Charts (iOS 16+) — needs manual Canvas/Path drawing; data volume trivial | P1 provisional (nice-to-have; not in owner P0 list) | Not implemented | drafted |
| H18 | Min/max target range enforcement | — | 5–32 °C; NA `nathermostat` reads `props.minHeat`/`maxHeat` | Yes | Trivial | P0-adjacent correctness | Implemented: capability carries min/max from props with 5/32 fallback; schedule writes validated against it | implemented |

---

## 5. Hot water functions (owner device *if present* — provisional)

| # | Official function | Source(s) | API evidence | On-device? | A8/iPadOS 15 cost or risk | Priority | HOMEos status | Label |
|---|---|---|---|---|---|---|---|---|
| W1 | Hot water present detection | App dashboard shows Hot Water when a dual-channel receiver (e.g. SLR2) is installed | `hotwater` product exists in `/nodes/all` | Yes | Trivial | **P0** (provisional on inventory) | Implemented: `hotwater` maps to a device with `HotWaterCapability`; fixture-tested | implemented |
| W2 | Hot water on (continuous) / off | Thermostat menu "Always On / Always Off"; app toggle | `POST {"mode": "MANUAL"}` for on, `{"mode": "OFF"}` — HA `water_heater.py` `HASS_TO_HIVE_STATE` maps HA "on"→`MANUAL`; the wire never uses the literal `"ON"` for mode writes (pyhiveapi translates `MANUAL`→"ON" only for display) | Yes | Trivial | **P0** (provisional) | Implemented: `.setHotWaterMode(.manual)` → `MANUAL`, `.off` → `OFF`; UI buttons; fixture-tested | implemented |
| W3 | Hot water schedule mode | App "Schedule" mode | `POST {"mode": "SCHEDULE"}` | Yes | Trivial | **P0** (provisional) | Implemented; fixture-tested | implemented |
| W4 | Boost hot water with duration | Official: boost turns hot water on for a limited time, 15 min–6 h app-side (1 h per press on the thermostat); returns to previous mode after | `POST {"mode":"BOOST","boost":<minutes>}` — no target (hot water has no temperature control) | Yes | Trivial | **P0** (provisional) | Implemented exactly; UI duration stepper + confirmation; fixture-tested | implemented |
| W5 | Cancel hot-water boost | App Stop boost | POST `{"mode": props.previous.mode}`. Fallback handling differs across clients: pyhiveapi refuses the cancel when `props.previous` is absent; HOMEos falls back to `OFF` (the safe default, and the value seen in fixture data) — same divergence note as H9 | Yes | Trivial | **P0** (provisional) | Implemented; fixture-tested | implemented |
| W6 | View/edit hot-water weekly schedule | Officially same 6-slot structure as heating, values are on/off not temperatures | `state.schedule` with `value: {"status": "ON"|"OFF"}`; write whole week like heating | Yes | Same UI cost as H11/H12, mostly shared work | **P0** (provisional) | Backend implemented (`hotWaterSchedule`/`replaceHotWaterSchedule`) + CLI; **no app UI**; fixture-tested backend | implemented |
| W7 | Hot water current state (heating now vs idle) | App shows whether water is heating | `state.status` (`"ON"`/`"OFF"`) is present directly in the fixture — a real field, not inference. pyhiveapi additionally re-derives it in SCHEDULE mode from schedule-now/boost for freshness between polls | Yes | Trivial | P1 | **Gap: mode and boost-remaining are mapped, but `state.status` is not read or exposed** — small, well-evidenced fix (read one string field) | drafted |
| W8 | Hot water temperature control | **Does not exist** — officially unsupported ("You can usually set the temperature of the hot water directly on your cylinder") | — | — | — | not-applicable | Correctly absent from HOMEos | drafted |

---

## 6. Holiday mode (owner P0 — the largest single gap)

Official behaviour (<https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=251117151117503> and legacy FAQ pages): from the thermostat's settings, the user picks **away dates** (start and return date/time) and **the temperature to hold while away**. At the end, normal schedules resume. Older documentation also mentions choosing a temperature to come home to — the reverse-engineered API only carries one temperature, so the return temperature in current app versions is simply the normal schedule resuming; treat the historical two-temperature UI as legacy. Holiday mode is standard/free; **Hive+ members instead see "Away Mode"** (§8), a different newer feature. Per-product `props.holidayMode` exists on both heating and hotwater products in the fixture, and cancel returns "the heating **and hot water**" to normal (hive-mcp) — holiday mode is home-wide, not per-zone.

| # | Official function | Source(s) | API evidence | On-device? | A8/iPadOS 15 cost or risk | Priority | HOMEos status | Label |
|---|---|---|---|---|---|---|---|---|
| M1 | View holiday mode state (enabled/scheduled/active, start, end, temperature) | Support article above | `GET /holiday-mode` → `{active, enabled, start, end, temperature}` (moderate certainty §2.3); cross-checkable via top-level `holidayMode` in `/nodes/all` and per-product `props.holidayMode` | Yes | Trivial | **P0** (provisional) | **Not implemented** — no code anywhere in the repo (only fixture data carries the fields) | drafted |
| M2 | Set holiday mode: start/end datetime + away temperature | Same; app flow "Set your away dates and the temperature you want to maintain" | `POST /holiday-mode` body `{"start": <epoch ms>, "end": <epoch ms>, "temperature": <°C>}`; epoch **milliseconds**, times in the home's timezone semantics; hive-mcp caps at 60 days client-side (defensive, not a known server limit); re-setting replaces any existing holiday mode | Yes | Trivial networking; main cost is a date/time picker UI that works well at iPadOS 15 / 1024×768 and correct timezone handling (convert picked local datetimes in the **home's** timezone, not the iPad's, though they will normally match) | **P0** (provisional) | Not implemented | drafted |
| M3 | Cancel holiday mode | App: cancel/edit holiday mode | `DELETE /holiday-mode` with empty JSON `{}` body | Yes | Trivial | **P0** (provisional) | Not implemented | drafted |
| M4 | Edit holiday mode | Officially "Edit Holiday Mode … Update" | No separate endpoint — edit is just POST again (replaces) | Yes | Trivial | P1 | Not implemented | drafted |
| M5 | Per-product reflection of holiday state | — | `props.holidayMode.{enabled,start,end,temperature}` on heating/hotwater; hive-mcp reads `props.holidayMode.active` per product — **the `active` key is not in the fixture** (only `enabled/start/end/temperature`), so exact per-product key set is uncertain | Yes | Trivial | P1 — useful for honest UI ("Holiday mode is holding your heating") | Not implemented | drafted |

Implementation planning notes for holiday mode: all wire shapes needed are in §2.3/§6 — no further research should be required. The one genuinely uncertain item is the exact GET response key set; mitigate by treating all fields as optional when decoding and by capturing one live sanitized response during first live validation.

---

## 7. Heating extra features (thermostat-adjacent)

| # | Official function | Source(s) | API evidence | On-device? | A8/iPadOS 15 cost or risk | Priority | HOMEos status | Label |
|---|---|---|---|---|---|---|---|---|
| X1 | Ready By / optimum start (pre-heat so the room is at target *by* the slot start; max 1 h early; not on Hive 1/Thermostat Mini; disabled when TRVs are used) | <https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=240321125346590> | Toggle state visible in fixture: `state.optimumStart` bool + `props.readyBy` bool; capability `OPTIMUM_START`. **No known open-source client implements toggling it** — presumably `POST {"optimumStart": true/false}` or a `readyBy` field to the heating node, but that is inference, not evidence. **Uncertain** | Probably yes, pending live capture of the official app's write | Trivial once endpoint confirmed | P2 — not in owner P0 list; the computation itself happens in Hive's cloud/hub regardless | Not implemented | drafted |
| X2 | Heat on Demand (TRVs can fire the boiler through the thermostat zone) | <https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=240913105451200>, connectedhome FAQ | `POST {"autoBoost": "ENABLED"/"DISABLED"}` on the heating product — pyhiveapi `set_heat_on_demand`, hive-mcp `hive_set_heat_on_demand`; support detection via `state.autoBoost` presence or `TRV_AUTO_BOOST_READY` capability; active state readable via `props.autoBoost.active` | Yes | Trivial | P2 (provisional) — only meaningful with Hive radiator valves, which the owner is not expected to have. Note the auto-boost runtime behaviour (dynamic trigger temperature, OpenTherm-aware) happens entirely in Hive's hub/cloud — nothing for HOMEos to do | Implemented end-to-end already: `.setHeatOnDemand` + UI control, gated on `props.autoBoost` presence; fixture-tested | implemented |
| X3 | Geolocation heating alerts ("left heating on when you went out" / "home cold when nearly back") | <https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=240311182433700> | **App-local feature**: the official app uses the phone's GPS + geofences and merely reads target temperature over the API; it never changes heating automatically. `GEOLOCATION` capability flag in fixture. No server-side endpoint needed beyond normal reads | Technically possible on iPadOS (geofencing exists since iOS 5), **but the concept does not transfer**: HOMEos runs on a stationary wall-mounted iPad — the iPad's location never represents the owner's presence. Not-applicable in practice | Would require location permissions + always-on location — pointless on fixed hardware | not-applicable / P2 | Correctly absent; do not implement. (Presence-driven automation would need some other presence source — out of scope) | drafted |
| X4 | Heating alerts / Heating Performance Monitor (slow warm-up detection etc.) | Hive+ membership page; `HEATING_ALERTS` capability in fixture | Server-side analysis feature; alerts arrive as push notifications in the official app. No reverse-engineered endpoint for alerts content; Hive+ gated | No meaningful on-device equivalent — would require reimplementing Hive's heuristics from polled data (possible in principle: warm-up-rate tracking from H17 history, but speculative) | High effort, speculative value | P2 | Not implemented | drafted |
| X5 | Frost protection as a schedule concept (set "off" slots to 7 °C) | Official schedule guidance: end slots target 7 °C for frost protection | Nothing special on the wire — a 7 °C target is just a target | Yes | Trivial | P1 — important UX guidance when building the schedule editor (the UI should offer "Off (7 °C frost)" as a first-class slot value rather than making users dial 7.0) | Partially: backend accepts any valid target including 7; no UI yet | drafted |
| X6 | Failure/fault status visibility | App shows boiler/receiver faults | `state.failureStatus: "NORMAL"` in fixture; `props.pmz` fields. No documentation of other values — **uncertain what non-normal values look like** | Yes (read-only surfacing) | Trivial | P1 — cheap honesty win: surface non-NORMAL failureStatus in device detail | Not implemented — mapper ignores `failureStatus`/`pmz` today | drafted |
| X7 | Outside temperature / weather display in app | Legacy app feature; Integrated Weather is a Hive+ history feature | `weather.prod.bgchprod.info` endpoint (weak/legacy evidence §2.3) | Probably yes if the endpoint still lives — unverified | Trivial | P2 | Not implemented | drafted |

---

## 8. Hive+ subscription features

These are official current features (<https://www.hivehome.com/shop/smart-heating/hive-plus>, <https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?solutionid=240325135202253>). Almost all of the intelligence runs in Hive's cloud; the app is a viewer/editor of subscription state. None are in the owner's P0 list; all are P2 for HOMEos, but they are documented here because the owner will see them in the official app and may ask.

| # | Official function | API evidence | On-device? | Priority | HOMEos status | Label |
|---|---|---|---|---|---|---|
| P1 | Away Mode (Hive+ replacement for Holiday Mode): one-tap pause/override across heating, lights, plugs, TRVs with per-device behaviour and optional return time | **No reverse-engineered endpoint evidence at all** — post-dates the reverse-engineered surface; pyhiveapi/hive-mcp do not implement it. Unknown whether it rides on `/holiday-mode` or a new API | Unknown until captured | P2 (subscription + uncertain) | Not implemented | drafted |
| P2 | Saver Mode (cloud-managed budget-driven heating control) | Server-side; no client evidence | No — meaningless without Hive's cloud doing it | P2 | Not implemented | drafted |
| P3 | Budget Tracker / cost views | Server-side energy-tariff computation; no client evidence. Would need tariff data HOMEos doesn't have | No realistic path | P2 | Not implemented | drafted |
| P4 | Schedule Assist (server-generated schedule suggestions) | Server-side; no evidence | No | P2 | Not implemented | drafted |
| P5 | Advanced heating history (weekly/monthly/cost/integrated-weather views) | The free day-view data is plausibly the `/history/heating/...` endpoint (H17); advanced views are subscription-gated presentation of server data | Day-view yes (H17); advanced views no | P2 | Not implemented | drafted |
| P6 | Remote diagnostics / extended warranty / discounts / SMS notifications | Account/commercial features, not device control | n/a | not-applicable | n/a | drafted |

---

## 9. Non-owned device types — explicitly included, marked not-applicable/P2

The owner is expected to have heating (± hot water) only. None of these should drive design decisions; several are already implemented in HOMEos anyway because pyhiveapi made them cheap. Priorities assume the owner does **not** own the device type — if inventory proves otherwise, re-triage.

| # | Device/function | API evidence | HOMEos status | Priority | Label |
|---|---|---|---|---|---|
| N1 | Hive Radiator Valves (TRVs): per-room target/mode/schedule/boost | `trvcontrol` products controlled with the exact same payloads as heating (`POST /nodes/trvcontrol/{id}`), per pyhiveapi/hive-mcp; HA boost action explicitly supports TRVs | Fully implemented in backend already (`trvcontrol` is in `supportedProductTypes`, schedules included); no TRV-specific UI distinctions | not-applicable/P2 | implemented |
| N2 | TRV hardware settings: child lock, calibration cycle, valve mounting state, grouping valves into one zone | Visible in device props (hive-mcp surfaces calibration/mounting/child lock read-only); **no reverse-engineered write evidence — hive-mcp explicitly refuses to guess**. Grouping is a cloud-side config concept with no captured endpoint | Not implemented | not-applicable/P2 | drafted |
| N3 | Hive lights: on/off/brightness/colour-temperature/HSV colour, light groups, mimic mode, light schedules | `POST /nodes/{warmwhitelight,tuneablelight,colourtuneablelight}/{id}` with `status`, `brightness` (1–100, HA rounds to 5%), `colourTemperature` (K) + `colourMode: "WHITE"`, or `colourMode: "COLOUR"` + `hue`/`saturation`/`value`. Light `SCHEDULE`/`MIMIC_MODE` capabilities exist in fixture but **no client implements light schedules or mimic** — uncertain endpoints | Power/brightness/colour-temp/HSV implemented and fixture-tested (incl. the brightness-preserving HSV write, PR #61); mimic/light-schedules not implemented | not-applicable/P2 | implemented (partial) |
| N4 | Hive smart plugs: on/off, power metering | `{"status":"ON"/"OFF"}`; watts read from `props.powerConsumption` | Implemented incl. energy reading; fixture-tested | not-applicable/P2 | implemented |
| N5 | Motion/contact sensors: state, battery; sensor-event history endpoint `/products/{type}/{id}/events?from&to` exists in pyhiveapi (motion event history) | Read-only product state; events endpoint weak evidence (legacy pyhiveapi only) | Read state implemented; event history not implemented | not-applicable/P2 | implemented (partial) |
| N6 | Hive Hub / Hive Sense: hub online/firmware; Sense smoke/CO/dog-bark/glass-break detection | Read-only props; HA binary sensors | Sense/hub intentionally omitted from mapping (honest unsupported) per `docs/progress.md` | not-applicable/P2 | drafted |
| N7 | Hive Actions (automations "When/While/Then") and Quick Actions (dashboard-run actions; also Siri shortcuts/widgets) | List via `/actions` (already inside `/nodes/all`); enable/disable via `PUT /actions/{id}` with the full action object carrying flipped `enabled`. **Creating/editing actions: no endpoint evidence. Triggering a quick action on demand: unconfirmed (hive-mcp)** | Not implemented | not-applicable/P2 — the owner could keep using the official app for these; overlapping automation engines are a footgun | drafted |
| N8 | Hive View cameras, HomeShield alarm (keypad/siren/`security-lite` endpoint), Hive Leak Sensor, NA-market `nathermostat` | All discontinued (cameras+alarm ended 2025-08-01; leak sensor 2023-09-01) or dead markets; camera/alarm endpoints are legacy debris in pyhiveapi | Deliberately unmapped (fixture-tested omission of `hivecamera`, `nathermostat`, siren shapes) | not-applicable/P2 | drafted |
| N9 | EV charging, solar, heat pumps, energy management | Entirely different systems/APIs within the Hive app ecosystem; nothing to do with Beekeeper `/nodes` | Out of scope | not-applicable/P2 | drafted |

---

## 10. Platform/ecosystem features of the official app

For completeness — these are why the owner might still keep the official app installed, and none belong in HOMEos:

| # | Feature | Notes for HOMEos | Priority | Label |
|---|---|---|---|---|
| E1 | Apple Home / Siri integration for heating, TRVs, lights, plugs (official, current — <https://support.hivehome.com/portal/app/portlets/results/viewsolution.jsp?linw=&sl=&solutionid=240315134129950>) | Interesting escape hatch: basic control exists outside Hive's app entirely. HOMEos is itself the alternative controller; no action | not-applicable/P2 | drafted |
| E2 | Alexa/Google voice control incl. boost voice commands | Vendor-cloud-to-vendor-cloud; nothing for HOMEos | not-applicable/P2 | drafted |
| E3 | iOS/Android home-screen widgets (quick actions; heating info widget Android-only) | iPadOS 15 supports widgets, but HOMEos itself is the panel — a HOMEos widget is possible future work, unrelated to Hive API | P2 | drafted |
| E4 | Device install/pairing/remove/rename, hub management, device sharing | Pairing uses hub-local/cloud flows never reverse-engineered; `RENAME` capability exists but no client implements rename — endpoint uncertain. Keep the official app for device lifecycle chores | not-applicable/P2 | drafted |
| E5 | Dashboard personalisation/reordering | HOMEos has its own dashboard/favourites already — no parity needed | not-applicable/P2 | drafted |
| E6 | Push notifications (heating alerts, sensor notifications, boost/schedule reminders) | HOMEos is a foreground wall panel; it has no push infrastructure and no server. In-app surfacing of fault/attention states (X6) is the honest equivalent | P2 | drafted |

---

## 11. Cross-cutting gaps, risks and honest uncertainties

Ordered by importance for the owner's P0 set:

1. **Holiday mode is entirely unimplemented** (M1–M5) yet is an owner P0. Wire format is moderately well evidenced (§2.3, §6) but HOMEos has zero code — no model, no client methods, no UI. This is the clearest implementation-ready piece of work: endpoint, payload, and cancel semantics are all documented above.
2. **No schedule UI exists** (H11/H12/W6). Backend read/replace/validate/verify is implemented and fixture-tested, CLI-accessible. The entire remaining cost is SwiftUI design for 1024×768 iPadOS 15 (day picker or 7-column week view, slot editor with 0.5 °C steps, copy-day affordance, "off = frost 7 °C" first-class slot treatment, boost-active editing caveat, confirmation flow per the frontend contract's sensitive-write rules).
3. **Scalar write type encoding** (strings vs native JSON numbers/bools): HOMEos currently stringifies scalar values in `POST /nodes` writes, matching legacy pyhiveapi; current pyhiveapi master and hive-mcp send native types. Both lineages reportedly work live, but until HOMEos is validated against the owner's account this is the single most important wire uncertainty to capture with the sanitized live harness. If writes are rejected or ignored, switching encoding is a one-line change concentrated in `HiveAdapter.postState`/`commandFields`.
4. **Reads and sign-in are now live-verified, but no successful write is.** `/nodes/all` is confirmed to include top-level `homes` and `holidayMode` on the owner's account; the heating schedule read is verified. With owner approval, the first write-validation session should capture one scalar write of each kind, a schedule write/verify cycle, and a `GET/POST/DELETE /holiday-mode` round trip — all through `HOMECORE_CAPTURE_DIR` sanitisation.
5. **`/holiday-mode` GET response keys** (`active`/`enabled` distinction, exact key names) are mock-derived; decode defensively.
6. **Boost duration bounds**: official app 15 min–6 h; clients accept 1–360. HOMEos UI currently imposes no ceiling (`HeatingBoostCapability.maximumMinutes` is nil for Hive). Decide deliberately: clamp to 360 or leave open with honest copy.
7. **Boost-cancel correctness depends on `props.previous`** being accurate in the poll preceding the cancel — during the post-write settle window (~10 s per hive-mcp) a cancel could restore stale state. HOMEos computes the cancel payload from the *cached* product of the last poll with no forced refresh first; consider forcing a refresh before computing cancel payloads.
8. **`state.boost` countdown freshness**: remaining minutes update only on poll. Acceptable for a wall panel, but the UI should avoid implying second-precision.
9. **Hot-water "heating now" state** (W7): `state.status` is present in the fixture so reading it is well evidenced, but whether Hive updates it promptly (vs only at schedule transitions) is unknown — pyhiveapi's extra schedule/boost re-derivation hints at freshness quirks. Low importance.
10. **Ready By/optimum-start write endpoint unknown** (X1); read-only surfacing of `state.optimumStart` would be trivial and honest if wanted.
11. **Multi-home**: if the owner's account somehow has multiple homes, current behaviour (whatever `/nodes/all` returns by default — believed to be the primary home) is unverified. Very unlikely to matter.
12. **Rate limiting / good citizenship**: no documented Hive rate limits exist in the reverse-engineering literature, but HA's minimum scan interval guidance (30 s in integration options; pyhiveapi hard floor 15 s, default 120 s) suggests staying at HOMEos's 120 s default. hive-mcp's 10 s post-write settle concept is worth adopting if write-verification flakes appear.
13. **A8 performance risk is concentrated in SRP auth**, not in the REST API. Mitigations already exist (release builds are ~280× faster than debug for this path). UI work (schedule grid) is the other perf-sensitive area on 2 GB RAM — keep the week view statically laid out, no per-row timers, consistent with existing design-system rules.
14. **iPadOS 15 constraints**: nothing in this research requires iOS 16+ APIs. Charts (if H17 is ever built) must be hand-drawn; `Canvas` is iOS 15-available. Date pickers for holiday mode are fine on iOS 15.

---

## 12. Suggested implementation order (planning aid, not a commitment)

1. Holiday mode backend (model + `/holiday-mode` GET/POST/DELETE in `HiveAPIClient`/`HiveAdapter`, defensive decoding, fixture tests mirroring the pyhiveapi shapes in §6) — small, self-contained, owner-P0.
2. Holiday mode UI (thermostat detail section: status display, set/cancel/edit flow with confirmation).
3. Schedule viewing UI (read-only first) for heating + hot water, then editing with copy-day and frost-slot UX; enforce ≤ 6 slots/day to match the official ceiling.
4. Live-capture validation pass on the owner's account covering §11.4, then fix whatever the wire actually shows (type encoding, holiday key shapes).
5. Nice-to-haves in owner-priority order: boost ceiling decision, fault-status surfacing (X6), schedule now/next/later on the thermostat detail/dashboard (H13 — backend already done), dashboard quick boost/mode control (H15), then heating history (H17) only if the owner wants it.

Everything needed to implement items 1–3 without further external research is contained in §2, §4, §5 and §6 of this document.
