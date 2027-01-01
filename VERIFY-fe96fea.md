# Wipeout 0.4.25 verification

Verified commit: `fe96fea6c54cd698d73359ce1daba55f868034e3` (`cursor/settings-0.4.25-5b1b`)
Later origin tip at verify time: `7c6cdbef672186be510ae5599dbc5b5557eb8c06` (comment-only change so the About source check no longer matches the Settings comment)

macOS 26.6.2 (25G83), ARM64 VM
Appearance: Dark (`AppleInterfaceStyle=Dark`)
Icon & widget style: Dark Always (`AppleIconAppearanceTheme=RegularDark`)

Installed app: `~/Applications/Wipeout.app` version 0.4.25, built from a `/tmp` clone. The workspace repo was not modified.

## Build and tests

- `REQUIRE_LAYERED_ICON=1 ./build.sh`: succeeded. `Assets.car` compiled. Bundled `AppIcon-light-dock.png` and `AppIcon-dark-dock.png`.
- Dock override plates are on Apple's grid: 1024 canvas, body 824x824, inset 100 px on each side (~9.8%). Calculator `NSWorkspace` icon: body 826x833, insets 99/100/99/91.
- `swift test` on `fe96fea`: 106 tests, 1 failure.
  - `SettingsWindowTests.testAboutNoLongerHostsTheAppIconChoice` failed because the slice from `AboutView` to `SettingsView` included the comment `The App icon choice lives here`.
- Same Settings tests on later tip `7c6cdbe`: 5/5 passed after the comment was changed to `Dock icon choice`.

## Main window

About and Settings are both in the trailing toolbar.

Icon-to-text gap, measured on the window captures:

- Dark: About 5 px, Settings 5 px
- Light: About 6 px, Settings 6 px

The two buttons match in each appearance.

Screenshots:

- `01-main-dark-window.png`, `01-main-dark-full.png`
- `02-main-light-window.png`, `02-main-light-full.png`

## Settings window

- Toolbar Settings button: **did not open Settings**. Fresh launch, CGEvent click, AX click, and AXPress all left only `Wipeout Drive Formatter` on screen. `04-after-toolbar-settings-click-full.png`
- `Wipeout > Settings…` and ⌘,: opened `Wipeout Settings`.
- Settings shows the App icon picker (Automatic / Orange / Black) and the note `Notifications always use your system icon style.`
- The Settings window is 900×123, much wider than the two controls.

Screenshots:

- `03-settings-from-menu-window.png`, `03-settings-from-menu-full.png`
- `05-settings-from-menu-item-window.png`, `05-settings-from-menu-item-full.png`

## Dock icons, Dark Always

Compared at the same Dock size next to Calculator and Finder.

| State | Wipeout body | Calculator | Finder | Notes |
| --- | --- | --- | --- | --- |
| Automatic | 35×33 | 39×37 | 40×32 | Dark black-and-orange layered icon, Apple margin |
| Orange | 34×33 | 39×37 | 40×32 | Orange plate with margin, not full-bleed |
| Black | 34×33 | 39×37 | 40×32 | Dark plate with margin |
| Automatic after Orange | 35×33 | 39×37 | 40×32 | Restored to the dark layered icon immediately |

Screenshots:

- `06-dock-automatic.png`, `06-dock-automatic-right.png`, `06-dock-automatic-full.png`
- `07-dock-orange.png`, `07-dock-orange-right.png`, `07-dock-orange-full.png`
- `08-dock-black.png`, `08-dock-black-right.png`, `08-dock-black-full.png`
- `09-dock-automatic-after-orange.png`, `09-dock-automatic-after-orange-right.png`, `09-dock-automatic-after-orange-full.png`

## Orange then Automatic leftover inspect

After Orange:

- `Icon\r` present
- `com.apple.FinderInfo` flags `0x0400`
- `applicationIconImage` size 1024×1024

After Automatic:

- `Icon\r` gone
- FinderInfo custom-icon flag clear (`FinderInfo: none`)
- `applicationIconImage` getter returns the 128×128 system image
- Dock restored to the dark layered icon with no Dock restart

`inspect-automatic-after-orange.txt`

## 0.4.24 Orange → Automatic, for comparison

On 0.4.24, Automatic also cleared `Icon\r` and the FinderInfo `0x0400` flag, and set `applicationIconImage` back to the system image. The running Dock tile stayed full-bleed orange (44×43 vs Calculator 40×39) until `killall Dock`. After the Dock restart, Wipeout returned to the 36×35 dark layered icon. Fresh 0.4.24 Automatic was already 36×35. The 0.4.24 override PNG was a 1024 full-bleed squircle with 0 px inset.

## Result

Icon grid, Automatic restore, leftover custom-icon clear, Settings contents, and About/Settings toolbar gaps passed on `fe96fea`.

The toolbar Settings button did not open the Settings window. Menu and ⌘, did.

`fe96fea` had one failing source-check test. Later tip `7c6cdbe` fixes that comment match only.
