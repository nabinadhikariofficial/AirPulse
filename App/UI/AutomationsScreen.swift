import SwiftUI

struct AutomationsScreen: View {
    @EnvironmentObject private var runtime: Runtime
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section("Low Battery Alert") {
                Stepper("Threshold · \(runtime.preferences.lowThreshold)%", value: $runtime.preferences.lowThreshold, in: 1...99)
                PatternEditor(choice: $runtime.preferences.low)
                BuzzButton(choice: runtime.preferences.low, label: "Test Low Battery Alert", source: .low)
                Text("For exactly \(runtime.preferences.lowThreshold)%, choose Equals. Add Get Battery State set to Is Connected to Charger. Call Low Battery Alert in the Otherwise branch of an If that checks for a charger connection.")
                    .font(.footnote)
                Text("For directional crossing, choose Falls Below \(runtime.preferences.lowThreshold)%. The trigger requires a reading under the threshold.")
                    .font(.footnote)
            }
            Section("Charging Complete Alert") {
                Stepper("Threshold · \(runtime.preferences.highThreshold)%", value: $runtime.preferences.highThreshold, in: 1...99)
                PatternEditor(choice: $runtime.preferences.high)
                BuzzButton(choice: runtime.preferences.high, label: "Test Charging Complete Alert", source: .high)
                Text("For exactly \(runtime.preferences.highThreshold)%, choose Equals. Add Get Battery State set to Is Charging and run Charging Complete Alert only if true.")
                    .font(.footnote)
                Text("For directional crossing, choose Rises Above \(runtime.preferences.highThreshold)%. The trigger requires a reading over the threshold.")
                    .font(.footnote)
            }
            Section("Create in Shortcuts") {
                Text("Open Shortcuts → Automation → + → Battery Level. Select the threshold and Run Immediately, then add the matching AirHaptics action. Repeat for the other alert.")
                Text("Personal automations are created in Shortcuts. Update their triggers there when you change a threshold in AirHaptics.")
                    .foregroundStyle(.secondary)
                Button("Open Shortcuts", systemImage: "arrow.up.right.square") {
                    openURL(URL(string: "shortcuts://")!) { accepted in
                        if !accepted { runtime.message = "Open Shortcuts from the Home Screen or App Library." }
                    }
                }
            }
        }
        .navigationTitle("Automations")
    }
}

struct PatternEditor: View {
    @Binding var choice: PatternChoice

    var body: some View {
        Picker("Pattern", selection: $choice.kind) {
            ForEach(PatternKind.allCases) { Text($0.title).tag($0) }
        }
        if choice.kind == .custom {
            Stepper("Pulses · \(choice.pulses)", value: $choice.pulses, in: 1...5)
                .onChange(of: choice.pulses) { _, pulses in if pulses == 5 { choice.gap = min(choice.gap, 1.8) } }
            Stepper("Gap · \(choice.gap.formatted(.number.precision(.fractionLength(1)))) s",
                    value: $choice.gap, in: 1.2...(choice.pulses == 5 ? 1.8 : 3.4), step: 0.1)
        }
    }
}

struct PatternsScreen: View {
    @EnvironmentObject private var runtime: Runtime
    @State private var draft = PatternChoice(kind: .custom)
    @State private var name = ""

    var body: some View {
        Form {
            Section("Predefined") {
                ForEach(PatternKind.allCases.filter { $0 != .custom }) { kind in
                    BuzzButton(choice: .init(kind: kind), label: "\(kind.title) · \(kind.plan.pulses)")
                }
            }
            Section("Create a Pattern") {
                TextField("Pattern name", text: $name)
                PatternEditor(choice: $draft)
                BuzzButton(choice: draft, label: "Preview Pattern")
                Button("Save Pattern", action: save)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("Saved Patterns") {
                ForEach(runtime.preferences.saved) { item in
                    HStack {
                        BuzzButton(choice: item.choice, label: item.name)
                        Spacer()
                        Menu {
                            Button("Low Battery Alert") { runtime.preferences.low = item.choice }
                            Button("Charging Complete Alert") { runtime.preferences.high = item.choice }
                            Button("Default Pattern") { runtime.preferences.standard = item.choice }
                        } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Assign \(item.name)") }
                    }
                }
                .onDelete { runtime.preferences.saved.remove(atOffsets: $0) }
                if runtime.preferences.saved.isEmpty { Text("Saved patterns appear here.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Patterns")
    }

    private func save() {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
        do {
            _ = try draft.resolve()
            if let index = runtime.preferences.saved.firstIndex(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
                runtime.preferences.saved[index].choice = draft
            } else {
                runtime.preferences.saved.append(NamedPattern(name: clean, choice: draft))
            }
            name = ""
        } catch { runtime.message = error.localizedDescription }
    }
}
