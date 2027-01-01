// A fixed 500 GiB example of the v1.2 scheduler in Sources/Cleanup.swift.
// This target has no access to the app's layout, status storage or cleanup APIs.
struct Scenario: Equatable {
    enum Job: String, CaseIterable {
        case enabled, paused, unknown, unloaded, conflict

        var label: String {
            switch self {
            case .enabled: return "Enabled and loaded"
            case .paused: return "Disabled and unloaded"
            case .unknown: return "Unknown setting"
            case .unloaded: return "Enabled but unloaded"
            case .conflict: return "Disabled but still loaded"
            }
        }
    }

    enum Readings: String {
        case valid
        case unavailable = "no-space"
        case corrupt = "bad-history"
    }

    enum Decision: Equatable {
        case eligible
        case waiting(minutes: Int)
        case idle
        case paused
        case unloaded
        case unknown

        var title: String {
            switch self {
            case .eligible: return "Cleanup could start now"
            case .waiting(let minutes): return "Retry possible in \(minutes) min"
            case .idle: return "This check would skip cleanup"
            case .paused: return "Automatic checks are paused"
            case .unloaded: return "Enabled but waiting to load"
            case .unknown: return "Automatic cleanup is uncertain"
            }
        }
    }

    static let freeChoices = [9, 10, 39, 40, 45, 60]
    static let ageChoices: [Int?] = [nil, 29, 30, 359, 360]
    static let policy = "500 GiB volume · Starts below 40 GiB · Stops at 60 GiB"
    static let scope = """
        A pass can check Docker build cache, Spotify streaming cache, generated project caches, \
        Homebrew downloads, npm, uv, pnpm, Go build cache and verified duplicates in Managed Backups. \
        Each step has its own checks. Recovery can stop early. No space savings are guaranteed.
        """
    static let reviewOnly = """
        Eligible generated cache files inside Git worktrees can be removed automatically. \
        Removing a whole worktree, Docker image or volume requires separate manual review.
        """
    static let schedule = "When enabled, the job checks at load and every 15 minutes while signed in. Quitting the menu leaves it enabled."

    var job: Job = .enabled
    var freeGiB = 45
    var wasRecovering = true
    var minutesSincePass: Int? = 359  // nil means there has been no previous pass.
    var readings: Readings = .valid

    // Apply the saved recovery flag between trigger and target, then the retry delay.
    // The example clock is fixed at noon. All inputs are whole GiB and minutes.
    var ifEnabled: Decision {
        guard readings == .valid, (0...500).contains(freeGiB), (minutesSincePass ?? 0) >= 0 else { return .unknown }
        if freeGiB >= 60 || (freeGiB >= 40 && !wasRecovering) { return .idle }
        let delay = freeGiB < 10 ? 30 : 360
        if let age = minutesSincePass, age < delay { return .waiting(minutes: delay - age) }
        return .eligible
    }

    var decision: Decision {
        switch job {
        case .enabled: return ifEnabled
        case .paused: return .paused
        case .unloaded: return .unloaded
        case .unknown, .conflict: return .unknown
        }
    }

    var reason: String {
        switch decision {
        case .paused:
            return "The job is disabled and unloaded. A pass already in progress could still finish."
        case .unloaded:
            return "The job is enabled but unloaded. A check could start immediately when it loads."
        case .unknown:
            if job == .conflict { return "The setting is disabled but the job is still loaded. Cleanup may still run." }
            if job == .unknown { return "The job’s setting is unknown. Cleanup may still run." }
            switch readings {
            case .unavailable: return "Free space is unavailable. This check cannot start a pass. A later check may still run."
            case .corrupt: return "History is unreadable. v1.2 can fall back to empty history and miss a retry delay."
            case .valid: return "The example has invalid space or history data. No prediction is possible."
            }
        case .idle:
            return freeGiB >= 60
                ? "The target has been reached. Recovery ends."
                : "Space is at or above the trigger and recovery was inactive."
        case .eligible, .waiting:
            let trigger = freeGiB < 40
                ? "Space is below the trigger."
                : "Recovery was active and space is still below the target."
            let delay = freeGiB < 10 ? "30 minutes below 10 GiB" : "6 hours at 10 GiB or above"
            return "\(trigger) The retry delay is \(delay)."
        }
    }

    var timing: String {
        switch decision {
        case .eligible:
            return "Eligible at noon. A check still needs the run lock and up-to-date space readings."
        case .waiting(let minutes):
            let regularCheck = ((minutes + 14) / 15) * 15
            return "Eligible at \(time(after: minutes)). First regular check at \(time(after: regularCheck)) if conditions stay the same."
        case .idle: return "A new recovery starts only below 40 GiB."
        case .paused: return "No scheduled retry while paused."
        case .unloaded: return "The next load time is unknown."
        case .unknown: return "No reliable retry time."
        }
    }

    var installation: String {
        let change: String
        switch job {
        case .enabled: change = "The job stays enabled."
        case .paused: change = "The v1.2 installer would turn automatic checks back on."
        case .unknown: change = "The v1.2 installer enables automatic checks even if the prior setting is unknown."
        case .unloaded: change = "The installer can load the enabled job."
        case .conflict: change = "The installer enables the job that is already loaded."
        }
        if ifEnabled == .unknown { return "\(change) The sample data cannot predict cleanup after installation." }
        return "\(change) A check may run immediately. \(ifEnabled.title) with these sample values."
    }

    private func time(after minutes: Int) -> String {
        let remainder = minutes % 60
        return "\(12 + minutes / 60):\(remainder < 10 ? "0" : "")\(remainder)"
    }
}
