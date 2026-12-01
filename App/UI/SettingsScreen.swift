import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import UserNotifications

struct SettingsScreen: View {
    @EnvironmentObject private var runtime: Runtime
    @State private var importing = false
    @State private var confirmingReset = false

    var body: some View {
        Form {
            Section("Manage Fitbit Air") {
                LabeledContent("Selected", value: runtime.preferences.device?.name ?? "None")
                LabeledContent("Keys", value: runtime.keysReady ? "Available" : "Import required")
                Button("Discover Nearby Fitbit Air", systemImage: "antenna.radiowaves.left.and.right") {
                    Task { do { try await runtime.discover() } catch { runtime.message = error.localizedDescription } }
                }
                ForEach(runtime.candidates) { device in
                    Button(device.name) { perform { try runtime.select(device) } }
                }
                Button("Import Device Keys", systemImage: "key") { importing = true }
                    .disabled(runtime.preferences.device == nil || runtime.preview)
                Button("Check Connection", systemImage: "checkmark.circle") {
                    Task { runtime.message = await runtime.check() }
                }
                Button("Remove Fitbit Air", role: .destructive) { perform { try runtime.select(nil) } }
                    .disabled(runtime.preferences.device == nil)
                Link("Pebble device-key instructions", destination: URL(string: "https://github.com/medpar/pebble/blob/ac1b90fc08f923efe0d5f2d3621119f7835fea35/docs/RESEARCH.md")!)
            }
            .disabled(runtime.busyCount > 0)

            Section("Vibration") {
                PatternEditor(choice: $runtime.preferences.standard)
                Toggle("Allow vibration when the Fitbit setting is Off", isOn: $runtime.preferences.overrideDisabled)
                Toggle("Phone notification on unconfirmed vibration", isOn: $runtime.preferences.fallback)
                Button("Allow Phone Notifications") {
                    Task {
                        do {
                            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                            runtime.message = granted ? "Notifications are allowed." : "Enable AirHaptics notifications in iPhone Settings."
                        } catch { runtime.message = "Could not request notification permission." }
                    }
                }
            }
            Section("Connection") {
                Stepper("Connection timeout · \(runtime.preferences.timeout) s", value: $runtime.preferences.timeout, in: 5...15)
                Toggle("Retry a failed connection once", isOn: $runtime.preferences.retry)
                Text("The band disconnects after each operation so Google Health can sync. iOS grants background time as available. Test a locked personal automation after first unlock, and reopen AirHaptics after force-quitting.")
                    .font(.footnote)
            }
            Section("Privacy") {
                Text("AirHaptics keeps device keys in the device-only Keychain. Bluetooth identifiers and activity stay on this iPhone. Exported activity excludes keys, band identifiers and alert labels.")
                    .font(.footnote)
                if let data = try? runtime.history.export(), let json = String(data: data, encoding: .utf8) {
                    ShareLink(item: DiagnosticsDocument(json: json), preview: SharePreview("AirHaptics Diagnostics")) {
                        Label("Export Sanitized Diagnostics", systemImage: "square.and.arrow.up")
                    }
                }
                Button("Reset Configuration", role: .destructive) { confirmingReset = true }
                    .disabled(runtime.busyCount > 0)
            }
            Section("Acknowledgements") {
                ForEach(["Pebble-LICENSE", "GoldenGate-LICENSE", "GoldenGate-NOTICE", "MbedTLS-LICENSE"], id: \.self) { name in
                    NavigationLink(name.replacingOccurrences(of: "-", with: " ")) {
                        ScrollView {
                            Text(license(name)).font(.footnote.monospaced()).textSelection(.enabled).padding()
                        }.navigationTitle(name.replacingOccurrences(of: "-", with: " "))
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            perform { try runtime.importKeys(result.get()) }
        }
        .confirmationDialog("Reset AirHaptics?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Configuration", role: .destructive) { perform { try runtime.reset() } }
        } message: { Text("Removes the selected device, device keys, preferences and activity history.") }
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() }
        catch { runtime.message = (error as? AirError)?.localizedDescription ?? "Could not complete the local file operation." }
    }

    private func license(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt") else { return "See the license in the source project." }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? "See the license in the source project."
    }
}

private struct DiagnosticsDocument: Transferable {
    let json: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { Data($0.json.utf8) }
            .suggestedFileName("AirHaptics-Diagnostics")
    }
}

struct ActivityScreen: View {
    @EnvironmentObject private var runtime: Runtime

    var body: some View {
        List {
            if runtime.history.entries.isEmpty {
                ContentUnavailableView("No Activity Yet", systemImage: "clock", description: Text("Fitbit operations will appear here."))
            }
            ForEach(runtime.history.entries) { item in
                Section {
                    LabeledContent("Timestamp", value: item.date.formatted(date: .abbreviated, time: .standard))
                    if let pattern = item.pattern { LabeledContent("Pattern", value: pattern) }
                    if let time = item.connectionSeconds { LabeledContent("Connection", value: seconds(time)) }
                    LabeledContent("Authentication", value: item.authentication)
                    LabeledContent("Command", value: item.command)
                    LabeledContent("Restoration", value: item.restoration)
                    LabeledContent("Total latency", value: seconds(item.duration))
                    if let failure = item.failure { Text(failure).foregroundStyle(.secondary) }
                } header: { Text(item.source.rawValue) }
            }
        }
        .navigationTitle("Activity")
    }

    private func seconds(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) + " s" }
}
