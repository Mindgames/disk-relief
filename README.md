![Disk Relief](docs/images/disk-relief.jpg)

**A macOS menu bar app that clears developer caches when disk space runs low.** See how much space is left, preview a cleanup, and decide which Git worktrees and Docker data to keep.

**Version 1.2** · macOS 13 or later · Apple silicon and Intel · Swift

[Try it](#try-it-before-installing) · [Automatic cleanup](#what-gets-cleaned-automatically) · [Manual review](#what-needs-your-approval) · [Pause or uninstall](#pause-or-uninstall)

## Try it before installing

You’re welcome to build and run Disk Relief on your Mac. You’ll need Git and a current Swift compiler from Xcode or the Xcode Command Line Tools. If you need the tools, run `xcode-select --install` and finish the installation first.

```sh
git clone https://github.com/Mindgames/disk-relief.git
cd disk-relief
./build.sh --native
"build/package/Disk Relief.app/Contents/MacOS/DiskRelief" --preview
```

The preview reports eligible data without removing it or installing a background job. Some tools only report whether their cache can be cleaned. To explore the menu bar app on its own, run `open "build/package/Disk Relief.app"`.

To see how recovery history, retry delays and a paused schedule affect a background check, try the [Next Automatic Check simulator](Prototypes/NextAutomaticCheck/). It uses sample values and runs separately from the app.

### Enable automatic cleanup

> [!IMPORTANT]
> Installing starts a background check immediately. If space is already low, the first check can delete eligible files. **Quitting the menu bar app leaves scheduled cleanup running.**

From the same directory, run the installer as your usual macOS user, without `sudo`.

```sh
"./build/package/Install Disk Relief.command"
```

The installer puts the app in `~/Applications` and registers two per-user launch agents. One opens the menu bar app at login. The other checks disk space at login and every 15 minutes while you’re signed in.

Click the drive icon to see free space, the cleanup threshold and the recovery target. **Preview Cleanup** shows what qualifies. **Clean Now** skips the retry delay during recovery. **View Last Cleanup** shows the change in free space.

## What gets cleaned automatically

On a **500 GiB** data volume, cleanup starts below **40 GiB** free and aims for **60 GiB**. Disk Relief checks free space between steps and stops once it reaches the target.

- **Docker Desktop** · Prunes unused build cache on the verified local default builder. Cache mounts, containers, networks, images and volumes stay out of automatic cleanup.
- **Project caches** · Scans under `~/Projects` and `~/.codex/worktrees` for generated webpack, Turbopack, Storybook and mypy files at least seven days old. It checks Git ignore rules and project activity, and leaves dependency installations in place.
- **Package and build tools** · Cleans Homebrew downloads older than seven days, Go build files older than fourteen days and the npm package cache. It prunes unreachable uv entries and unreferenced packages in the active pnpm store. A busy uv cache is skipped.
- **Spotify** · Removes matching streaming cache files older than seven days when Spotify is closed and the cache is idle. Offline music stays in place.
- **Managed backups** · Checks only the folder opened by **Open Managed Backups**. Both copies must be at least 30 days old. Disk Relief compares contents, paths and permissions and keeps a verified copy.

<details>
<summary>Space thresholds, retry timing and Docker limits</summary>

Cleanup starts below 8% free, with a minimum threshold of 20 GiB and a maximum of 80 GiB. The recovery target adds another 4% of capacity, bounded to 10–40 GiB. If a pass falls short, the next attempt normally waits six hours. Below 10 GiB free it waits 30 minutes.

Docker Buildx adjusts its cache policy according to free space on the Mac.

- Below 20 GiB, it aims for a 4 GB cache with a 2 GB reserve.
- From 20 GiB up to 40 GiB, it protects the last 24 hours of builds and reserves 4 GB.
- At 40 GiB and above, it protects the last seven days and reserves 8 GB.

Docker images share layers, and Docker Desktop can take time to return space to macOS. Check the free space on your Mac to see how much you recovered.

</details>

## What needs your approval

<img align="right" src="docs/images/review.jpg" width="185" alt="A magnifying glass over a selected orange folder">

Open **Review Worktrees & Docker**. Every item starts unchecked. Select the items you’ve verified, then confirm the action or choose **Keep All** to cancel. Changing categories, filtering or refreshing clears the selection.

**Git worktrees** move intact to Trash, including local and ignored files. Use **Files** to inspect changes or **Reveal** to open Finder. Shift-click or hold Space and click to select a range. Locked or unverifiable worktrees stay disabled.

Git registrations remain in place. To restore a checkout, use Finder’s **Put Back** before Git prunes its registration. Check for unpublished work before emptying Trash to reclaim the space.

**Docker removal is permanent.** The review lists unattached anonymous volumes and images with no container references. An old volume may still hold a database, and an image may exist only on this Mac. Verify backups or rebuild instructions first. Disk Relief rechecks selections and asks Docker to remove them without force.

## Pause or uninstall

Wait for any active cleanup to finish. To pause automatic cleanup while keeping the menu bar app, run these commands in Terminal.

```sh
launchctl disable "gui/$(id -u)/com.mathiasasberg.disk-relief"
launchctl bootout "gui/$(id -u)/com.mathiasasberg.disk-relief"
```

<details>
<summary>Resume automatic cleanup</summary>

```sh
launchctl enable "gui/$(id -u)/com.mathiasasberg.disk-relief"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.mathiasasberg.disk-relief.plist"
```

</details>

<details>
<summary>Remove the installed app</summary>

1. Pause automatic cleanup as shown above and choose **Quit Menu Bar App**.
2. Run `launchctl bootout "gui/$(id -u)/com.mathiasasberg.disk-relief.menu"`.
3. In Finder, use **Go → Go to Folder** to open `~/Library/LaunchAgents`. Move `com.mathiasasberg.disk-relief.plist` and `com.mathiasasberg.disk-relief.menu.plist` to Trash.
4. Move `~/Applications/Disk Relief.app` to Trash. Keep `~/Library/Application Support/Disk Relief` until you’ve checked the **Redundant Backups** folder for files you want.

</details>

## Build and test

```sh
./test.sh
./build.sh
```

The tests use temporary fixtures. The full build compiles for both architectures, verifies the ad hoc signature and creates `build/Disk Relief.zip`. The package is not notarized. For upgrades, the installer checks the build number and startup settings and keeps the previous app.

The installed executable accepts `--status`, `--preview` and `--clean`. To check the current thresholds and last run, use the following command.

```sh
"$HOME/Applications/Disk Relief.app/Contents/MacOS/DiskRelief" --status
```
