@main
enum ScenarioTests {
    typealias Decision = Scenario.Decision

    static func main() {
        // Hand-written expectations for the v1.2 trigger, target and both retry boundaries.
        // Columns are previous pass ages in minutes, in the order below.
        let ages: [Int?] = [nil, 29, 30, 359, 360]
        let critical: [Decision] = [.eligible, .waiting(minutes: 1), .eligible, .eligible, .eligible]
        let normal: [Decision] = [.eligible, .waiting(minutes: 331), .waiting(minutes: 330), .waiting(minutes: 1), .eligible]
        let idle = [Decision](repeating: .idle, count: 5)
        let rows: [(free: Int, inactive: [Decision], recovering: [Decision])] = [
            (9, critical, critical), (10, normal, normal), (39, normal, normal),
            (40, idle, normal), (45, idle, normal), (60, idle, idle)
        ]
        precondition(Scenario.ageChoices == ages && Scenario.freeChoices == rows.map(\.free))
        var eligible = 0, waiting = 0, skipped = 0
        for row in rows {
            for active in [false, true] {
                for (column, age) in ages.enumerated() {
                    let example = Scenario(freeGiB: row.free, wasRecovering: active, minutesSincePass: age)
                    let expected = (active ? row.recovering : row.inactive)[column]
                    precondition(example.decision == expected, "\(example) expected \(expected)")
                    switch example.decision {
                    case .eligible: eligible += 1
                    case .waiting: waiting += 1
                    case .idle: skipped += 1
                    default: preconditionFailure("Unexpected job state for \(example)")
                    }
                }
            }
        }
        precondition(eligible == 20 && waiting == 20 && skipped == 20)
        print("60/60 scheduler cases passed (20 eligible, 20 waiting, 20 idle).")

        // A successful v1.2 install can enable the job, but must not bypass the delay.
        let cases: [(example: Scenario, now: Decision, enabled: Decision)] = [
            (Scenario(job: .paused, freeGiB: 9, minutesSincePass: nil), .paused, .eligible),
            (Scenario(job: .paused, freeGiB: 9, minutesSincePass: 29), .paused, .waiting(minutes: 1)),
            (Scenario(job: .paused), .paused, .waiting(minutes: 1)),
            (Scenario(job: .paused, wasRecovering: false), .paused, .idle),
            (Scenario(job: .unknown, freeGiB: 39, minutesSincePass: nil), .unknown, .eligible),
            (Scenario(job: .unknown, freeGiB: 10, minutesSincePass: 30), .unknown, .waiting(minutes: 330)),
            (Scenario(job: .unknown, freeGiB: 45, minutesSincePass: 360), .unknown, .eligible),
            (Scenario(job: .unknown, freeGiB: 60), .unknown, .idle)
        ]
        for (example, now, enabled) in cases {
            precondition(example.decision == now && example.ifEnabled == enabled, "\(example)")
            precondition(example.installation.contains(enabled.title))
            if example.job == .paused { precondition(example.installation.contains("back on")) }
            if example.job == .unknown { precondition(example.reason.contains("may still run")) }
        }
        print("8/8 paused, unknown and reinstall cases passed.")

        // The job setting and whether launchd has loaded it are separate observations.
        // An unavailable reading is also different from a valid sample with no prior pass.
        let guardrails: [(Scenario, Decision, String, Decision)] = [
            (Scenario(freeGiB: 9, minutesSincePass: nil), .eligible, "below the trigger", .eligible),
            (Scenario(job: .paused, freeGiB: 9), .paused, "disabled and unloaded", .eligible),
            (Scenario(job: .unloaded, freeGiB: 9), .unloaded, "when it loads", .eligible),
            (Scenario(job: .conflict, freeGiB: 9), .unknown, "still loaded", .eligible),
            (Scenario(job: .unknown, freeGiB: 9), .unknown, "may still run", .eligible),
            (Scenario(freeGiB: 9, readings: .unavailable), .unknown, "space is unavailable", .unknown),
            (Scenario(freeGiB: 9, readings: .corrupt), .unknown, "History is unreadable", .unknown),
            (Scenario(job: .paused, freeGiB: 10, minutesSincePass: 30), .paused, "disabled", .waiting(minutes: 330))
        ]
        for (example, expected, explanation, afterInstall) in guardrails {
            precondition(example.decision == expected && example.reason.contains(explanation), "\(example)")
            precondition(example.ifEnabled == afterInstall)
            if expected == .unknown { precondition(example.timing == "No reliable retry time.") }
            if afterInstall == .unknown { precondition(example.installation.contains("cannot predict")) }
            if example.job == .paused { precondition(example.installation.contains("back on")) }
        }
        precondition(Scenario.reviewOnly.contains("inside Git worktrees can be removed automatically"))
        precondition(Scenario.reviewOnly.contains("whole worktree") && Scenario.reviewOnly.contains("manual review"))
        print("8/8 injected job, reading and reinstall cases passed. Worktree scope verified.")

        for invalid in [Scenario(freeGiB: -1), Scenario(freeGiB: 501), Scenario(minutesSincePass: -1)] {
            precondition(invalid.decision == .unknown && invalid.ifEnabled == .unknown)
        }
        print("3/3 invalid-input cases passed.")

        precondition(Scenario().timing.contains("12:01") && Scenario().timing.contains("12:15"))
        let exact = Scenario(freeGiB: 10, minutesSincePass: 30)
        precondition(exact.timing.contains("17:30") && !exact.timing.contains("17:45"))
        let rounded = Scenario(freeGiB: 10, minutesSincePass: 29)
        precondition(rounded.timing.contains("17:31") && rounded.timing.contains("17:45"))
        print("Eligibility and quarter-hour timing checks passed.")
    }
}
