# Wipeout 0.4.25 re-verify

Verified commit: `535b9cdbf264d21cddcf311dbb8ddb2c3d80e66e` (`cursor/settings-0.4.25-5b1b`)
macOS 26.6.2 (25G83), ARM64 VM
Installed: `~/Applications/Wipeout.app` 0.4.25 from a `/tmp` clone
Workspace repo was not modified.

## Build and tests

- `REQUIRE_LAYERED_ICON=1 ./build.sh`: succeeded
- `swift test`: 106 tests, 0 failures

## Toolbar Settings

Fresh launch, then a click on the toolbar Settings button opened `Wipeout Settings`.

- `01-toolbar-settings-opened-full.png`
- `01-main-dark-window.png`
- `02-settings-from-toolbar-window.png`

## Menu and shortcut

After closing Settings:

- `Wipeout > Settings…` opened the same `Wipeout Settings` window (id 226)
- ⌘, opened the same window again (id 226)

Both show the App icon picker and `Notifications always use your system icon style.`

- `03-settings-from-menu-window.png`, `03-settings-from-menu-full.png`
- `04-settings-from-cmd-comma-window.png`, `04-settings-from-cmd-comma-full.png`

## Settings window size

CGWindow bounds: **271 × 123**

The previous tip measured 900 × 123. This window hugs the App icon picker and the notifications note.

## Toolbar gaps

About and Settings still use the same icon-to-text gap.

- Dark: About 5 px, Settings 5 px
- Light: About 6 px, Settings 6 px

A 1 px threshold-sensitive reading appeared at one cutoff; the matching values above are the stable ones, and the screenshots look even.

- `05-main-dark-window.png`, `05-main-dark-full.png`
- `06-main-light-window.png`, `06-main-light-full.png`

## Result

All requested checks passed on `535b9cd`.

## Wipeout menu

The Wipeout menu shows `Settings…` with `⌘,` in both appearances.

- `screenshots/07-wipeout-menu-dark.png`
- `screenshots/08-wipeout-menu-light.png`
