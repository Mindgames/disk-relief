import Foundation
#if os(macOS)
import SwiftUI
#endif

@main
enum Demo {
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        #if os(macOS)
        if arguments.isEmpty {
            NextCheckApp.main()
            return
        }
        #endif
        guard let example = scenario(arguments) else {
            let usage = "Usage: next-check --text [enabled|paused|unknown|unloaded|conflict 9|10|39|40|45|60 idle|recovering never|29|30|359|360 [no-space|bad-history]]\n"
            FileHandle.standardError.write(Data(usage.utf8))
            exit(64)
        }

        let space = example.readings == .unavailable ? "Free space unavailable" : "\(example.freeGiB) GiB free"
        let lastPass = example.minutesSincePass.map { "\($0) min ago" } ?? "never"
        let history = example.readings == .corrupt ? "History unreadable"
            : "Recovery \(example.wasRecovering ? "active" : "inactive") · Last pass \(lastPass)"
        print("""
            Next Automatic Check · Simulation only · v1.2 · 12:00
            \(Scenario.policy)
            Job: \(example.job.label) · \(space)
            \(history)

            \(example.decision.title)
            \(example.reason)
            \(example.timing)

            After a successful v1.2 install or upgrade
            \(example.installation)
            \(Scenario.schedule)

            What an eligible pass can touch
            \(Scenario.scope)
            \(Scenario.reviewOnly)
            """)
    }

    private static func scenario(_ arguments: [String]) -> Scenario? {
        if arguments == ["--text"] { return Scenario() }
        guard (5...6).contains(arguments.count), arguments[0] == "--text",
              let job = Scenario.Job(rawValue: arguments[1]),
              let readings = Scenario.Readings(rawValue: arguments.count == 6 ? arguments[5] : "valid"),
              let free = Int(arguments[2]), Scenario.freeChoices.contains(free),
              ["idle", "recovering"].contains(arguments[3]) else { return nil }
        let age = Int(arguments[4])
        guard arguments[4] == "never" || (age != nil && Scenario.ageChoices.contains(age)) else { return nil }
        return Scenario(job: job, freeGiB: free, wasRecovering: arguments[3] == "recovering",
                        minutesSincePass: age, readings: readings)
    }
}
