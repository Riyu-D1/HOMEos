# Install the HOMEos diagnostics IPA with TrollStore

This is the validation path for the backend diagnostics app. It is not the product UI; the SwiftUI shell owns the app lifecycle and hosts the plain diagnostics controller.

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

## 3. First launch

1. Open **HOMEos** from the Home Screen.
2. Accept the local-network permission prompt if iPadOS presents it. Tapo discovery/control cannot work without it.
3. The diagnostics screen should show `HOMEos backend diagnostics`, the Tapo/Hive/Ring integration rows, an empty device list, and a startup Keychain/Security line in the event log.
4. Use **Sign in** on one integration at a time. Usernames/passwords/2FA codes are entered only in the app and stored by HomeCore in Keychain.
5. After login, wait for the device list to populate. Use only small, safe one-touch controls first (power/brightness or a ±0.5°C thermostat change). Do not use boost/hot-water controls unless the physical system is being supervised.

## 4. Foreground stability validation

For a long run:

1. Keep the app in the foreground.
2. Set **Settings → Display & Brightness → Auto-Lock → Never** for the test.
3. For battery/heat measurement, keep the iPad unplugged and note starting battery; for a pure soak test it may be plugged in, but that is not a battery-drain measurement.
4. Record the uptime, current/peak resident memory, battery start/current/lowest percentages, thermal current/worst states, and command failure counts at the top at the start, after 30 minutes, hourly when practical, and at the end.
5. Toggle Wi-Fi off for a minute and back on. Confirm adapter health/events recover without restarting the app.
6. Force-quit and relaunch the app. Confirm stored sessions return without entering credentials again.
7. Move the app to the background and return it to the foreground. The SwiftUI shell maps those scene transitions to HomeCore, and adapter refresh/event flow should recover without a restart.

## 5. Removing the validation build

Delete HOMEos from the Home Screen like a normal app, or remove it through TrollStore. Keychain items created by the app may remain unless the integration is signed out inside the diagnostics screen first; use each integration's **Sign out** before deletion when testing credential cleanup.

## Known validation limits

- The diagnostics interface deliberately remains plain UIKit controls inside the SwiftUI app shell so the backend can be tested without starting the product UI.
- Ring realtime push and live view are unavailable in the native no-server baseline; polled history/snapshots are the validation target.
- iPadOS normally suspends apps in the background. The diagnostics app validates foreground operation and foreground/background recovery; it does not claim reliable background execution.
