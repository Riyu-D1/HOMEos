# Dedicated-panel setup guide

How to configure the physical iPad mini 4 as an always-on HOMEos wall panel.
This guide is the owner-facing setup path; the in-app behaviours it references
landed with the kiosk-mode milestone.

## What the app does for you

Once HOMEos is installed and running in the foreground:

- **The display never sleeps while the app is open.** The app disables the
  system idle timer on the live shell, because the iPad mini 4 cannot wake a
  genuinely dark display from a screen tap — if the display ever truly slept,
  the panel would need its Home button or power button physically pressed.
- **The panel dims itself when unattended.** After two minutes without any
  touch, a dark ambient display takes over: a large clock and the date over
  the dimmed dashboard. This is the intended resting state — low distraction,
  low glare, still technically awake.
- **Any touch returns instantly to the full dashboard.** The first touch is a
  wake signal and is deliberately not passed to whatever control sits beneath
  it; the second touch acts normally.
- **Device state refreshes when the app returns to the foreground**, so a
  panel that was interrupted by a phone call, a notification pull-down or a
  restart catches up on its own.

## Physical setup checklist

1. **Power.** Keep the iPad connected to its charger permanently. The panel
   design assumes mains power; battery health is not a concern for a
   wall-mounted device that never deep-sleeps.
2. **Install HOMEos through TrollStore** following
   `docs/trollstore-debug-install.md`, and open it once to complete any
   integration sign-ins.
3. **Guided Access** (recommended): Settings → Accessibility → Guided Access →
   on, set a passcode, then triple-click the Home button inside HOMEos and
   start the session. This keeps the panel locked to HOMEos — no accidental
   app switching and no Control Centre pull-ups while it is mounted.
4. **Notifications:** either turn off banners for irrelevant apps or rely on
   Guided Access to suppress them; a banner does not damage the panel but does
   light it up.
5. **Auto-Lock cross-check:** Settings → Display & Brightness → Auto-Lock.
   HOMEos already prevents sleep while it is in the foreground, so the system
   setting only matters when the app is not running — leaving it at the
   default is fine and slightly protects the screen if the app ever exits.
6. **Brightness:** set manually to taste. The ambient display is dark by
   design, so even a fairly bright panel setting rests dim.
7. **Orientation:** rotate the iPad to landscape before starting Guided
   Access; the dashboard is landscape-first.

## What the panel deliberately does not do

- **It is not a background listener.** iPadOS suspends the app when it is not
  on screen, so motion alerts, doorbell pushes and schedule execution happen
  in the manufacturer clouds (Ring, Hive, Tapo), not on the iPad. The panel
  shows truthful state when it is awake; it is not the thing that keeps your
  home running while dark.
- **It does not wake itself.** If the app exits or the iPad reboots (power
  cut, crash, update), someone must unlock the iPad and relaunch HOMEos once;
  Guided Access sessions do not resume by themselves after a restart.

## Verifying a fresh setup

1. Leave the panel untouched for two minutes: the ambient clock display
   should fade in.
2. Touch once: the full dashboard should return immediately, and that first
   touch should not have toggled anything.
3. Toggle a light, wait for confirmation, then walk away again — the panel
   should dim on schedule and still show correct device state after the next
   wake.
