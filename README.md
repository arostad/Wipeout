# Wipeout

<img src="icon/app.png" width="180" align="left" alt="Wipeout">

If a drive shows up smaller than it should after erasing it in the macOS Disk Utility, it's usually because of a partition Disk Utility can't see. This tool wipes a USB stick, SD card, or any non-system drive back to one full-size partition with the file system of your choosing without having to dive into terminal commands. I built this tool for my own workflow, but if it's useful to anyone else, all the better.

App created by [Andy Rostad](https://github.com/arostad).  Released under the [MIT License](https://github.com/arostad/Wipeout/blob/main/LICENSE).

<br clear="all">

## Features

- **Common filesystems** — ExFAT, FAT32, Mac OS Extended (Journaled), and APFS. NTFS is available when Paragon NTFS or Tuxera NTFS for Mac is installed.
- **UEFI shell sticks** — Formats FAT32 and stages `EFI/BOOT/BOOTX64.EFI` plus an `Update/` folder for BIOS payloads. Secure Boot usually needs to be off.
- **Deep wipe** — Optionally zeros the disk before formatting.
- **Dry run** — Prints the full plan without touching the disk.
- **No password prompt** — Formats, including deep wipe, run as you and do not ask for an administrator password on external drives. Full Disk Access is not needed. The administrator prompt appears only if macOS refuses a diskutil step for lack of permission, or if diskutil reports it couldn't open the device, and then the format is retried once as administrator.
- **Live console** — Plain-English steps, color-coded by severity, with the raw `diskutil` output a click away.
- **Eject when done** — After a successful format, the button turns into Eject.
- **Built-in safeguards** — Blocks the Mac's boot disk and every internal fixed disk. SD cards, including a card in the built-in reader, and other removable or ejectable media are listed by default. Show internal disks can reveal remaining internal disks, but those cannot be formatted.
- **Clean volume labels** — Sanitizes the label for the selected filesystem.

## Download

[**Download Wipeout.zip**](https://github.com/arostad/Wipeout/releases/download/latest/wipeout.app.zip)

Apple Silicon only. GitHub Actions rebuilds this download on every push to `main`. Unzip to get `wipeout.app`.

Wipeout is not signed or notarized by Apple. To open it the first time, Control-click `wipeout.app`, choose Open, then Open again. You can also open System Settings > Privacy & Security and click Open Anyway.

> Wipeout destroys the selected disk. The Mac's boot disk is blocked.

## Privacy

Each counted update check adds to a daily count by country and region only. The app asks to be counted at most once per day. Its later checks that day still look for updates but are not counted.

The IP address and User-Agent are never stored. To limit repeat counting, the server turns the request’s IP address into a one-way scrambled code with a key that changes every day. It keeps that code for up to one day, then deletes it. One internet address can add at most 20 counted checks per day.

No identifiers, cookies, or telemetry are used. The automatic check can be turned off in the About window. If the update server can’t be reached, the app asks GitHub for `version.txt` instead. Cloudflare or GitHub sees the IP address during the connection, as with any web request. Update files download from GitHub only after the user chooses to update.

The update server is `wipeout-update-pings.dataspike.workers.dev`.

The About wordmark uses [Plus Jakarta Sans](https://github.com/tokotype/PlusJakartaSans) SemiBold (SIL OFL 1.1) by Tokotype.
