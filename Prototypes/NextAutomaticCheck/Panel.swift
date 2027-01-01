#if os(macOS)
import SwiftUI

// Deliberately separate from Disk Relief's menu, installer and background job.
struct NextCheckApp: App {
    var body: some Scene {
        Window("Next Automatic Check", id: "next-check") {
            ScrollView { NextCheckPanel() }
                .frame(minWidth: 620, maxWidth: 840, minHeight: 440)
        }
        .defaultSize(width: 660, height: 690)
        .windowResizability(.contentMinSize)
    }
}

private struct NextCheckPanel: View {
    @State private var example = Scenario()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Simulation only · v1.2 · 12:00", systemImage: "clock")
                .font(.headline)
            Text("Change the sample values to explore the schedule. This panel uses no data from your Mac.")
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Background job")
                    Picker("Background job", selection: $example.job) {
                        ForEach(Scenario.Job.allCases, id: \.self) { job in
                            Text(job.label).tag(job)
                        }
                    }
                    .pickerStyle(.menu)
                }
                GridRow {
                    Text("Sample readings")
                    Picker("Sample readings", selection: $example.readings) {
                        Text("Available").tag(Scenario.Readings.valid)
                        Text("Space unavailable").tag(Scenario.Readings.unavailable)
                        Text("Corrupt history").tag(Scenario.Readings.corrupt)
                    }
                }
                GridRow {
                    Text("Free space (GiB)")
                    Picker("Free space in GiB", selection: $example.freeGiB) {
                        ForEach(Scenario.freeChoices, id: \.self) { free in
                            Text(String(free)).tag(free)
                        }
                    }
                    .disabled(example.readings == .unavailable)
                }
                GridRow {
                    Text("Prior recovery")
                    Picker("Prior recovery", selection: $example.wasRecovering) {
                        Text("Inactive").tag(false)
                        Text("Active").tag(true)
                    }
                    .disabled(example.readings == .corrupt)
                }
                GridRow {
                    Text("Last pass (min ago)")
                    Picker("Minutes since last pass", selection: $example.minutesSincePass) {
                        ForEach(Scenario.ageChoices, id: \.self) { age in
                            Text(age.map { String($0) } ?? "Never").tag(age)
                        }
                    }
                    .disabled(example.readings == .corrupt)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 8) {
                Label(example.decision.title, systemImage: symbol).font(.title2.bold())
                Text(example.reason)
                Text(example.timing).fontWeight(.medium).monospacedDigit()
                Text(Scenario.policy).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 6) {
                Label("After a successful v1.2 install or upgrade", systemImage: example.job == .enabled
                      ? "info.circle" : "exclamationmark.triangle.fill").font(.headline)
                Text(example.installation)
                Text(Scenario.schedule).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("What an eligible pass can touch").font(.headline)
                Text(Scenario.scope)
                Text(Scenario.reviewOnly).fontWeight(.medium)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
    }

    private var symbol: String {
        switch example.decision {
        case .eligible: return "exclamationmark.circle"
        case .waiting: return "clock"
        case .idle: return "minus.circle"
        case .paused: return "pause.circle"
        case .unloaded: return "clock.badge.questionmark"
        case .unknown: return "questionmark.circle"
        }
    }
}
#endif
