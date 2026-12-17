# Wake-to-app on the iPad mini 4 (iPadOS 15.8, TrollStore, no jailbreak)

Last updated: 2026-12-17. Status: **implemented** (in-app part), **not verified on iPad**.

## Goal

Touching the panel should land straight in HOMEos, with no swipe-up or unlock.

## What is possible

- **Skipping the Lock Screen after the display has slept: not possible.** iPadOS always shows the Lock Screen when the display wakes from sleep, even with no passcode. No public API, and no TrollStore entitlement known to be safe, changes this. TrollStore only lets an app hold entitlements; it does not modify SpringBoard.
- **Never letting the display sleep: possible, and the recommended route.** If the backlight never turns off, there is no Lock Screen to dismiss.
  - HOMEos already sets `UIApplication.isIdleTimerDisabled = true` while the shell is on screen (kiosk mode, #84). That keeps the display awake only while HOMEos is in the foreground.
  - Settings → Display & Brightness → Auto-Lock → **Never** covers the moments when another app or Settings is in front.
- **Keeping HOMEos in front: Guided Access.** Settings → Accessibility → Guided Access → On. Under Passcode Settings, set a Guided Access passcode. Under Display Auto-Lock, choose **Never**. Open HOMEos, triple-click the Home button and tap Start. Triple-click again (with the passcode) to leave.
- **Dimming without sleeping: implemented in-app.** When the idle timer shows the ambient clock, HOMEos lowers `UIScreen.main.brightness` to 5%. The first touch restores the owner's level and the dashboard. Brightness is also restored when HOMEos leaves the foreground, so other apps are never left dark. This uses only public API.
- **Turning the backlight fully off while staying "awake": possible only with private API, and not recommended.** BackBoard/SpringBoard services can switch the backlight off, but touch delivery while dark, the resulting lock behaviour and the effect on TrollStore apps are undocumented. A mistake can leave the panel dark and unresponsive. Not implemented.
- **If the panel does sleep (for example after a reboot or a power cut):** with no passcode, Settings → Accessibility → Home Button → **Rest Finger to Open** lets a finger resting on the Home button open the iPad without pressing it. It still goes through the Lock Screen, but in one step.

## Trade-offs

- **Burn-in.** The iPad mini 4 has an LCD, which does not burn in like OLED. Long-static content can leave brief image retention. The ambient clock is low-contrast and dim, which keeps that negligible.
- **Battery.** A screen that stays on needs mains power. Keeping a 2015 battery at 100% and warm all day ages it faster and, over years, can cause swelling. iPadOS 15 has no charge limit for this iPad. Check the case for bulging every few months. If you want charge cycling, use a mechanical plug timer; HOMEos never writes to your plug.
- **Heat.** Lower brightness reduces both heat and backlight wear. 5% on the ambient screen is the main mitigation.

## Recommended setup

1. Settings → Touch ID & Passcode → Turn Passcode Off.
2. Settings → Display & Brightness → Auto-Lock → Never.
3. Settings → Accessibility → Guided Access → On, set its passcode, and set Display Auto-Lock to Never.
4. Settings → Accessibility → Home Button → Rest Finger to Open (fallback after a reboot).
5. Open HOMEos, triple-click Home, Start Guided Access.
6. Leave it on mains power.
