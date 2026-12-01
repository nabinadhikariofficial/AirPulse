import SwiftUI
import UIKit

@main
struct AirHapticsApp: App {
    @UIApplicationDelegateAdaptor(AirHapticsDelegate.self) private var delegate
    @StateObject private var runtime = Runtime.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            MainScreen()
                .environmentObject(runtime)
                .tint(.indigo)
                .task {
                    runtime.monitorBattery()
                    runtime.resumeBluetooth()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { runtime.resumeBluetooth() }
                }
        }
    }
}

@MainActor
final class AirHapticsDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if options?[.bluetoothCentrals] != nil { Runtime.shared.resumeBluetooth() }
        return true
    }
}

struct MainScreen: View {
    @EnvironmentObject private var runtime: Runtime
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { HomeScreen { tab = 4 } }
                .tabItem { Label("Home", systemImage: "house") }.tag(0)
            NavigationStack { AutomationsScreen() }
                .tabItem { Label("Automations", systemImage: "bolt.circle") }.tag(1)
            NavigationStack { PatternsScreen() }
                .tabItem { Label("Patterns", systemImage: "waveform") }.tag(2)
            NavigationStack { ActivityScreen() }
                .tabItem { Label("Activity", systemImage: "clock.arrow.circlepath") }.tag(3)
            NavigationStack { SettingsScreen() }
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(4)
        }
        .alert("AirHaptics", isPresented: Binding(
            get: { runtime.message != nil },
            set: { if !$0 { runtime.message = nil } }
        )) {
            Button("OK") { runtime.message = nil }
        } message: { Text(runtime.message ?? "") }
    }
}

struct HomeScreen: View {
    @EnvironmentObject private var runtime: Runtime
    var openSetup: () -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "waveform.circle.fill").font(.system(size: 44)).foregroundStyle(.indigo)
                    Text(runtime.preferences.device?.name ?? "Connect your Fitbit Air").font(.title2.bold())
                    Text(runtime.status).foregroundStyle(.secondary)
                    if runtime.busyCount > 0 { ProgressView().accessibilityLabel("Fitbit session in progress") }
                    if runtime.preferences.device == nil || !runtime.keysReady {
                        Button("Set Up Fitbit Air", action: openSetup).buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 9)
                LabeledContent("Fitbit battery", value: percent(runtime.fitbitBattery))
                if let date = runtime.batteryReadAt { LabeledContent("Last battery reading", value: date.formatted(date: .omitted, time: .shortened)) }
                LabeledContent("iPhone battery", value: percent(runtime.phoneBattery))
                Button("Refresh Fitbit Battery", systemImage: "arrow.clockwise") {
                    Task { do { _ = try await runtime.readBattery() } catch { runtime.message = error.localizedDescription } }
                }.disabled(runtime.busyCount > 0 || !runtime.keysReady)
            }
            Section("Vibration") {
                BuzzButton(choice: .init(), label: "Test Vibration", source: .test)
                ForEach([PatternKind.single, .double, .triple, .urgent]) { kind in
                    BuzzButton(choice: .init(kind: kind), label: kind.title)
                }
            }
            Section("Readiness") {
                LabeledContent("Background", value: runtime.backgroundReadiness)
                if let date = runtime.lastSuccess {
                    LabeledContent("Last successful vibration", value: date.formatted(date: .abbreviated, time: .shortened))
                } else { LabeledContent("Last successful vibration", value: "—") }
            }
        }
        .navigationTitle("AirHaptics")
    }

    private func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "—" }
}

struct BuzzButton: View {
    @EnvironmentObject private var runtime: Runtime
    let choice: PatternChoice
    let label: String
    var source: AlertSource = .manual

    var body: some View {
        Button(label, systemImage: "waveform") {
            Task {
                let success = await runtime.vibrate(choice, source: source)
                if !success { runtime.message = runtime.status }
            }
        }
        .disabled(runtime.busyCount > 0 || !runtime.keysReady)
    }
}
