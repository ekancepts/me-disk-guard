# mE - Disk Guard

A small Mac menu bar app that tells you when your disk is getting full, and shows what you can clear and how.

- **Alert at a limit you set.** 75% by default, from 50% to 95%. It alerts when you cross the limit, then again only if the disk grows 5 more points or a day passes.
- **Safe to clear here.** App caches, Xcode build files, npm and Gradle downloads, and Docker's build cache. Each one says what it is and what happens once it is gone, and asks before it deletes.
- **Check these yourself.** Docker images and volumes, AI models, simulators, device backups, Downloads and Trash. The app shows the size, how to clear it, and opens the place. It never deletes these.
- **Your biggest folders.** Finds folders over 3 GB in your home folder.

Nothing leaves your Mac: the app makes no network requests and collects nothing.

## What it will delete

Only what is inside these folders, and only after you confirm:

- one folder at a time in `~/Library/Caches`, never Apple's own
- `~/Library/Developer/Xcode/DerivedData` and `iOS DeviceSupport`
- `~/.npm/_cacache` and `~/.gradle/caches`

It also runs `docker builder prune -af` if you clear Docker's build cache. Anything else is refused in code, links included: see `Sources/DiskCore/Cleaner.swift`. These deletions do not go through the Trash.

## Install

There is no ready-made download yet. For now, build it yourself as below.

## Build

Needs macOS 14 or later and Xcode 16 or later.

```sh
swift test
./scripts/bundle.sh        # makes dist/mE - Disk Guard.app
```

Move the app to Applications, open it, and turn on "Start at login" if you want it always running.

## Release

`./scripts/release.sh` signs the app with a Developer ID certificate, has Apple notarize it, and makes the zip to attach to a GitHub release. The setup it needs is described at the top of the script.

## License

MIT. See [LICENSE](LICENSE).
