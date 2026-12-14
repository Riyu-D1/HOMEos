# Install the HOMEos app with TrollStore

This is the validation path for the HOMEos iPad app on the physical iPad mini 4. The app now boots the live product shell by default — a capability-driven dashboard over the real backend — and the original plain diagnostics controller remains available inside it as an advanced surface. No physical-device validation has been performed yet, so this guide is the procedure to follow for that first validation, not a record of completed results.

## 1. Build on a Mac with Xcode

```sh
git checkout <the commit or branch being validated>
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/build-unsigned-ipa.sh
```

The committed `HOMEos.xcodeproj` is used directly; XcodeGen is not required for this build. The script runs a Release `iphoneos` xcodebuild with Apple signing disabled, copies the resulting `HOMEos.app` into a Payload directory, ad-hoc signs it with `App/Resources/TrollStoreEntitlements.plist`, and validates the architecture, minimum iOS version, signature, entitlements and zip contents.

The output is:

```text
build/unsigned-ipa/HOMEos-unsigned.ipa
```

“Unsigned” here means no Apple signing identity or provisioning profile. The package is ad-hoc/fake signed so the TrollStore keychain and local-network multicast entitlements are present.

## 2. Copy the IPA to the iPad

Use either of these paths:

- AirDrop `HOMEos-unsigned.ipa` to the iPad, then choose **TrollStore** if the share sheet offers it; or
- copy it into iCloud Drive/Files on the iPad, open **TrollStore**, tap the install/+ control, and import the IPA from Files.

The exact wording varies slightly by TrollStore version. If AirDrop only previews the file, save it to Files first and import it from inside TrollStore.

## 3. First launch: what to expect

1. Open **HOMEos** from the Home Screen.
2. The app boots the **live product shell**: a navigation sidebar (Dashboard, Favourites, Activity, Integrations, Settings, then rooms) and the Home dashboard. This is the real backend, not a demo. A production install never uses the `--sample-ui` read-only sample snapshot; that mode exists only for simulator UI tests, screenshots and layout validation.
3. With no integrations configured yet, the dashboard truthfully shows an empty state (“No devices yet…”) rather than fake devices. The summary capsules likewise report that nothing is configured instead of inventing status.
4. The shell does not scan networks or contact cloud services before an integration exists. The iPadOS **local-network permission prompt** is expected later, when the Tapo integration first performs UDP discovery — typically during or right after Tapo sign-in, or when a previously configured Tapo integration starts. Accept it: Tapo discovery/control cannot work without it.
5. Sign in from the **Integrations** destination (add an integration, then use its sign-in flow). Usernames/passwords/2FA codes are entered only in the app and stored by HomeCore in Keychain. Ring can use either password/2FA or a refresh token. The advanced **Diagnostics** surface (Settings → Advanced → Diagnostics) still offers its own sign-in path to the same backend if a lower-level view is wanted.
6. After login, wait for devices to appear. Remember the honest-state rules: Hive and Ring are cloud polling (roughly 120-second and one-minute cadences), so state is never realtime; stale/unreachable devices are labelled as such.

## 4. Safe exploration versus real control

The shell is a real controller. There is no simulation layer in a production install:

- **Read-only exploration is safe:** browsing the dashboard, room sections, activity timeline, integration detail and settings changes nothing in the home. Device detail sheets that only display state (sensors, battery, connectivity, energy) are also read-only.
- **Tile power taps are real writes.** Tapping the body of a device tile with a writable power capability immediately commands the real device. Expect lamps/plugs to actually switch.
- **Continuous controls are real writes on commit.** Brightness/colour sliders commit when the interaction settles.
- **Sensitive commands require explicit confirmation** — thermostat setpoint/mode, heating boost, Heat on Demand, hot-water mode/boost and siren. Read the exact confirmation before approving, and do not exercise heating/hot-water writes unless the physical system is supervised.
- **Ask HOMEos cannot contact a provider or execute anything until an AI provider is configured** in Settings → Ask HOMEos → AI provider. Until then it can only report its not-ready state; no network call to a provider and no device command is possible. Even once configured, sensitive or multi-command proposals cannot execute without an explicit approval of the exact command list. Do not enter a real provider key during casual first validation unless AI behaviour is being deliberately tested.
- **Integration removal is destructive locally** (it deletes cached devices for that integration) and sign-out deletes the stored session from Keychain; both sit behind explicit confirmations.

## 5. Foreground stability validation

For a long run:

1. Keep the app in the foreground.
2. Set **Settings → Display & Brightness → Auto-Lock → Never** for the test.
3. For battery/heat measurement, keep the iPad unplugged and note starting battery; for a pure soak test it may be plugged in, but that is not a battery-drain measurement.
4. Open **Settings → Advanced → Diagnostics** and record the uptime, current/peak resident memory, battery start/current/lowest percentages, thermal current/worst states, and command failure counts at the start, after 30 minutes, hourly when practical, and at the end. The shell itself does not duplicate these counters; diagnostics is the measurement surface.
5. Toggle Wi-Fi off for a minute and back on. Confirm adapter health/events recover without restarting the app.
6. Force-quit and relaunch the app. Confirm stored sessions return without entering credentials again and the dashboard repopulates from cache before refresh completes.
7. Move the app to the background and return it to the foreground. The shell maps those scene transitions to HomeCore, and adapter refresh/event flow should recover without a restart.
8. While validating, watch specifically for the performance budgets in `docs/design/design-system.md` section 12 (launch responsiveness, scroll hitching, idle CPU, memory growth). The A8/2 GB hardware is the acceptance target; a modern simulator proves nothing about these budgets.

## 6. Removing the validation build

Delete HOMEos from the Home Screen like a normal app, or remove it through TrollStore. Keychain items created by the app may remain unless the integration is signed out first; use each integration's sign-out (in Integrations or Diagnostics) before deletion when testing credential cleanup. Favourites are app-local UserDefaults state and are removed with the app; they never synced anywhere.

## Known validation limits

- Everything in this guide is a procedure, not evidence: no physical iPad mini 4/TrollStore installation has been performed yet, and no iPadOS 15 simulator runtime exists in current Xcode images, so runtime behaviour on real iPadOS 15.8 (Swift-library compatibility, local-network permission granularity, Keychain entitlements, memory use) is unverified.
- Ring realtime push and live view are unavailable in the native no-server baseline; polled history/snapshots are the validation target, and the shell must never present them as realtime.
- iPadOS normally suspends apps in the background. The app validates foreground operation and foreground/background recovery; it does not claim reliable background execution.
- SF Symbols rendering, composited tile contrast over the real wallpaper, Dynamic Type accessibility sizes and VoiceOver behaviour all need on-hardware verification per the open gates in `docs/design/design-system.md` section 14.
