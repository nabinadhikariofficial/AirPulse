import AppIntents

enum ShortcutPattern: String, AppEnum {
    case single, double, triple, longGap, urgent, custom

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Vibration Pattern"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .single: "Single", .double: "Double", .triple: "Triple",
        .longGap: "Long Gap", .urgent: "Urgent", .custom: "Custom"
    ]

    var kind: PatternKind { PatternKind(rawValue: rawValue) ?? .single }
}

struct VibrateFitbitIntent: AppIntent {
    static let title: LocalizedStringResource = "Vibrate Fitbit Air"
    static let description = IntentDescription("Delivers a selected vibration pattern to your Fitbit Air.")
    static let openAppWhenRun = false

    @Parameter(title: "Pattern") var pattern: ShortcutPattern?
    @Parameter(title: "Custom Pulse Count") var pulses: Int?
    @Parameter(title: "Custom Gap in Seconds") var interval: Double?
    @Parameter(title: "Saved Pattern Name") var savedName: String?
    @Parameter(title: "Alert Label") var label: String?
    @Parameter(title: "Phone Notification Fallback") var fallback: Bool?

    static var parameterSummary: some ParameterSummary {
        Summary("Vibrate Fitbit Air with \(\.$pattern)") {
            \.$pulses
            \.$interval
            \.$savedName
            \.$label
            \.$fallback
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let runtime = Runtime.shared
        let choice = try shortcutChoice(kind: pattern?.kind, pulses: pulses, interval: interval,
                                        savedName: savedName, preferences: runtime.preferences)
        let success = await runtime.vibrate(choice, source: .shortcut, label: label, fallback: fallback)
        return .result(value: success, dialog: vibrationDialog(success, runtime))
    }
}

struct LowBatteryAlertIntent: AppIntent {
    static let title: LocalizedStringResource = "Low Battery Alert"
    static let description = IntentDescription("Runs your low-battery vibration pattern. The default is three pulses.")
    static let openAppWhenRun = false
    static var parameterSummary: some ParameterSummary { Summary("Send Low Battery Alert") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let runtime = Runtime.shared
        let success = await runtime.vibrate(runtime.preferences.low, source: .low)
        return .result(value: success, dialog: vibrationDialog(success, runtime))
    }
}

struct ChargingCompleteIntent: AppIntent {
    static let title: LocalizedStringResource = "Charging Complete Alert"
    static let description = IntentDescription("Runs your charging-complete vibration pattern. The default is two pulses.")
    static let openAppWhenRun = false
    static var parameterSummary: some ParameterSummary { Summary("Send Charging Complete Alert") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let runtime = Runtime.shared
        let success = await runtime.vibrate(runtime.preferences.high, source: .high)
        return .result(value: success, dialog: vibrationDialog(success, runtime))
    }
}

struct GetFitbitBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Fitbit Battery Level"
    static let description = IntentDescription("Reads the Fitbit Air battery percentage as a number.")
    static let openAppWhenRun = false
    static var parameterSummary: some ParameterSummary { Summary("Get Fitbit Battery Level") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let value = try await Runtime.shared.readBattery()
        return .result(value: value, dialog: "Fitbit Air is at \(value) percent.")
    }
}

struct CheckFitbitConnectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Fitbit Connection"
    static let description = IntentDescription("Checks Bluetooth, Fitbit reachability and authentication.")
    static let openAppWhenRun = false
    static var parameterSummary: some ParameterSummary { Summary("Check Fitbit Connection") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let result = await Runtime.shared.check()
        return .result(value: result, dialog: "\(result)")
    }
}

struct TestFitbitVibrationIntent: AppIntent {
    static let title: LocalizedStringResource = "Test Fitbit Vibration"
    static let description = IntentDescription("Sends one test pulse and verifies the original intensity.")
    static let openAppWhenRun = false
    static var parameterSummary: some ParameterSummary { Summary("Test Fitbit Vibration") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let runtime = Runtime.shared
        let success = await runtime.vibrate(PatternChoice(), source: .test)
        return .result(value: success, dialog: vibrationDialog(success, runtime))
    }
}

@MainActor
private func vibrationDialog(_ success: Bool, _ runtime: Runtime) -> IntentDialog {
    if success { return runtime.preview ? "Simulated vibration completed." : "Fitbit vibration completed. Original setting verified." }
    return "Fitbit vibration not confirmed. \(runtime.status)"
}

struct AirHapticsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: VibrateFitbitIntent(), phrases: ["Vibrate my Fitbit with \(.applicationName)"],
                    shortTitle: "Vibrate Fitbit Air", systemImageName: "waveform")
        AppShortcut(intent: LowBatteryAlertIntent(), phrases: ["Send low battery alert with \(.applicationName)"],
                    shortTitle: "Low Battery Alert", systemImageName: "battery.25percent")
        AppShortcut(intent: ChargingCompleteIntent(), phrases: ["Send charging complete alert with \(.applicationName)"],
                    shortTitle: "Charging Complete Alert", systemImageName: "battery.100percent.bolt")
        AppShortcut(intent: GetFitbitBatteryIntent(), phrases: ["Get Fitbit battery with \(.applicationName)"],
                    shortTitle: "Fitbit Battery", systemImageName: "battery.75percent")
        AppShortcut(intent: CheckFitbitConnectionIntent(), phrases: ["Check Fitbit with \(.applicationName)"],
                    shortTitle: "Check Connection", systemImageName: "antenna.radiowaves.left.and.right")
        AppShortcut(intent: TestFitbitVibrationIntent(), phrases: ["Test Fitbit vibration with \(.applicationName)"],
                    shortTitle: "Test Vibration", systemImageName: "applewatch.radiowaves.left.and.right")
    }
}
