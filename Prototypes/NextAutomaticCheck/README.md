# Next Automatic Check

Explore whether the **v1.2** background job could start a cleanup pass. The panel uses a fictional 500 GiB volume at noon. It runs as a separate program, with no connection to the installed app, launch agents, status file, disk inventory or cleanup tools.

## Open the sample panel on macOS 13 or later

From the repository root, build just the demo with the Xcode Command Line Tools.

```sh
p=Prototypes/NextAutomaticCheck
mkdir -p build
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macosx13.0" "$p"/*.swift -o build/next-check
build/next-check
```

No installer or login item is needed. The controls change the example only.

## Read the panel

| Sample at noon | What the panel should show | Why |
|---|---|---|
| Enabled, 45 GiB, inactive recovery | Skip cleanup | Starting a new recovery requires less than 40 GiB free. |
| Enabled, 45 GiB, active recovery, last pass 359 minutes ago | Eligible at 12:01, first regular check at 12:15 | Recovery continues to 60 GiB. The six-hour delay has one minute left. |
| Paused, 9 GiB, no previous pass | No scheduled retry while paused. Installing v1.2 could start cleanup immediately. | The [installer](../../Install%20Disk%20Relief.command#L91-L98) enables the job and may load it. |
| Unknown job setting | No reliable prediction | The job could still be enabled. |
| Enabled but unloaded, 9 GiB | No regular check until loaded | The load time is unknown and a check could run immediately at load. |
| Disabled but still loaded | Uncertain | A disabled setting alone does not establish that the job has stopped. |
| Free space unavailable | No reliable retry time | This check cannot start a pass without a space reading. |
| Corrupt history | No reliable retry time | [v1.2 falls back to empty history](../../Sources/System.swift#L182-L186), which can lose the previous retry delay. |

The first result describes the selected background job. The installation section assumes a successful v1.2 installation with the same sample history and free space. It never changes either job. The final section lists possible categories. It makes no estimate of eligible items or recovered space.

Eligible [generated cache files inside worktrees](../../Sources/ProjectCaches.swift#L161-L203) can be cleaned automatically. [Moving an entire worktree to Trash](../../Sources/Worktrees.swift#L77-L90) requires explicit review.

The [scheduler](../../Sources/Cleanup.swift#L18-L57) uses saved recovery state, [space thresholds](../../Sources/System.swift#L9-L15) and a retry delay. Below 10 GiB the delay drops to 30 minutes. Exactly 10 GiB still uses six hours. The [regular checks](../../LaunchAgent.plist#L15-L23) fall on quarter hours. A check at load can happen sooner. Timing assumes stable inputs and an available run lock. The app’s separate cleanup preview lists eligible data without applying these scheduling rules.

## Replay in Terminal

Use `--text` for the default example. To change the sample, supply the job state, free GiB, prior recovery state and minutes since the last pass. Use `unloaded` for an enabled job awaiting load or `conflict` for a disabled job that is still loaded. Optionally append `no-space` to withhold the free-space reading or `bad-history` to simulate an unreadable status record.

```sh
build/next-check --text
build/next-check --text paused 9 idle never
build/next-check --text unknown 45 recovering 359
build/next-check --text unloaded 9 idle never
build/next-check --text conflict 9 idle never
build/next-check --text enabled 9 idle never no-space
build/next-check --text enabled 9 recovering 29 bad-history
```

The text mode also builds on Linux with `swiftc -parse-as-library "$p"/*.swift -o build/next-check`. Both modes use the same sample values and decisions.

## Check the example

```sh
p=Prototypes/NextAutomaticCheck
mkdir -p build
swiftc -parse-as-library "$p/Scenario.swift" "$p/Tests/ScenarioTests.swift" -o build/next-check-tests
build/next-check-tests
```

The tests cross six free-space levels, two prior recovery states and five pass ages. Expect 20 eligible, 20 waiting and 20 idle results, plus eight cases comparing paused or unknown jobs with a successful installation. The tests also cover three invalid inputs and rounding to the next quarter hour.

Eight additional checks exercise loaded, unloaded, disabled, conflicting and unknown settings, unavailable space, corrupt history and a paused job with a pending retry after installation.

For native review, open the sample panel, reproduce the eight rows above and compare with text mode. Check keyboard navigation, visible simulation labeling, long warnings and light and dark appearance. Close and reopen the demo to confirm the default example returns. No installation, source checkout scan or live cleanup is part of this review.
