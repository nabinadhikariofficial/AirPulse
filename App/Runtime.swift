import Foundation
import Combine
import UIKit
import UserNotifications
import OSLog

@MainActor
final class Runtime: ObservableObject {
    static let shared = Runtime()
    @Published var preferences: Preferences {
        didSet {
            guard !preferencesLoadPending else { return }
            do { try persistPreferences(preferences) }
            catch { message = AirError.storage.rawValue }
        }
    }
    @Published private(set) var history = DiagnosticHistory()
    @Published private(set) var candidates: [BandDevice] = []
    @Published private(set) var keysReady = false
    @Published private(set) var busyCount = 0
    @Published private(set) var status = "Ready"
    @Published private(set) var fitbitBattery: Int?
    @Published private(set) var batteryReadAt: Date?
    @Published private(set) var phoneBattery: Int?
    @Published var message: String?
    let preview: Bool

    private var preferencesLoadPending = false
    private let keyStore: any KeyStoring
    private let link: any BandLink
    private let gate = SessionGate()
    private let root: URL
    private let mockJournal = MemoryJournal()
    private let logger = Logger(subsystem: "AirHaptics", category: "Sessions")
    private var batteryObserver: AnyCancellable?

    init() {
        #if targetEnvironment(simulator)
        preview = true
        #else
        preview = ProcessInfo.processInfo.arguments.contains("--preview")
        #endif
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(preview ? "AirHapticsPreview" : "AirHaptics")
        root = directory
        do { preferences = try Self.loadPreferences(in: directory) }
        catch {
            preferences = Preferences()
            preferencesLoadPending = true
        }
        if preview {
            let mock = MockBandLink()
            link = mock
            keyStore = MockKeyStore()
            preferences.device = mock.device
        } else {
            link = BluetoothService()
            keyStore = KeychainStore()
        }
        let historyURL = root.appendingPathComponent("activity.json")
        if let data = try? Data(contentsOf: historyURL), let entries = try? JSONDecoder().decode([Receipt].self, from: data) {
            history = DiagnosticHistory(entries: entries)
        }
        updateKeys()
    }

    private static func loadPreferences(in root: URL) throws -> Preferences {
        do {
            let data = try Data(contentsOf: root.appendingPathComponent("preferences.json"))
            return try JSONDecoder().decode(Preferences.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Preferences()
        }
    }

    private func persistPreferences(_ value: Preferences) throws {
        try writeProtected(JSONEncoder().encode(value), to: root.appendingPathComponent("preferences.json"))
    }

    private func refreshPreferencesIfNeeded() throws {
        guard preferencesLoadPending else { return }
        do {
            let stored = try Self.loadPreferences(in: root)
            preferences = stored
            preferencesLoadPending = false
        } catch { throw AirError.storage }
    }

    func resumeBluetooth() {
        try? refreshPreferencesIfNeeded()
        if preferences.device != nil { (link as? BluetoothService)?.activate() }
        updateKeys()
    }

    func monitorBattery() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshPhoneBattery()
        batteryObserver = NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.refreshPhoneBattery() } }
    }

    private func refreshPhoneBattery() {
        let level = UIDevice.current.batteryLevel
        phoneBattery = level >= 0 ? Int((level * 100).rounded()) : nil
    }

    var bluetoothStatus: String { link.bluetoothStatus }
    var backgroundReadiness: String {
        if preview { return "Simulator preview" }
        if preferences.device == nil || !keysReady { return "Complete device setup" }
        return "Configured. Verify with a locked iPhone."
    }
    var lastSuccess: Date? { history.entries.first { $0.pattern != nil && $0.command == "Verified" }?.date }

    func discover() async throws {
        guard busyCount == 0 else { throw AirError.busy }
        busyCount += 1
        defer { busyCount -= 1 }
        try refreshPreferencesIfNeeded()
        candidates = []
        status = "Searching nearby"
        do {
            candidates = try await gate.withSession { try await link.discover() }
            status = "Select your Fitbit Air"
        } catch {
            status = error.localizedDescription
            throw error
        }
    }

    func select(_ device: BandDevice?) throws {
        guard busyCount == 0 else { throw AirError.busy }
        try refreshPreferencesIfNeeded()
        let old = preferences.device
        if let old, old.id != device?.id {
            guard try journal(old.id).load() == nil else { throw AirError.recovery }
        }
        var updated = preferences
        updated.device = device
        try persistPreferences(updated)
        if let old, old.id != device?.id {
            do { try keyStore.remove(for: old.id) }
            catch {
                try persistPreferences(preferences)
                throw error
            }
        }
        preferences = updated
        updateKeys()
        fitbitBattery = nil
        batteryReadAt = nil
        status = device == nil ? "No Fitbit selected" : "Fitbit selected"
    }

    func importKeys(_ url: URL) throws {
        guard busyCount == 0 else { throw AirError.busy }
        guard let device = preferences.device else { throw AirError.missingBand }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let keys = try DeviceKeys.decode(input.read(upToCount: 16_385) ?? Data())
        try keyStore.save(keys, for: device.id)
        updateKeys()
        status = "Keys imported. Check the connection to verify them."
    }

    private func updateKeys() {
        keysReady = preview || (preferences.device.map { (try? keyStore.load(for: $0.id)) != nil } ?? false)
    }

    private func journal(_ id: UUID) -> any RecoveryStoring {
        if preview { return mockJournal }
        return LocalJournal(url: root.appendingPathComponent(id.uuidString + ".recovery.json"))
    }

    func reset() throws {
        try select(nil)
        preferences = Preferences()
        history = DiagnosticHistory()
        let url = root.appendingPathComponent("activity.json")
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    func vibrate(_ choice: PatternChoice, source: AlertSource, label: String? = nil, fallback: Bool? = nil) async -> Bool {
        let fallback = fallback ?? preferences.fallback
        do {
            try await session(source, pattern: choice.kind.title) { haptics, receipt in
                let plan = try choice.resolve()
                receipt.pattern = "\(choice.kind.title) · \(plan.pulses) pulse(s)"
                receipt.restoration = "Not needed"
                do {
                    try await haptics.play(plan, overrideDisabled: preferences.overrideDisabled) {
                        receipt.restoration = "Verified"
                    }
                    receipt.command = "Verified"
                } catch {
                    receipt.command = (error as? AirError)?.localizedDescription ?? "Failed"
                    if receipt.restoration != "Verified", (try? haptics.journal.load()) != nil {
                        receipt.restoration = "Recovery pending"
                        throw AirError.recovery
                    }
                    throw error
                }
            }
            return true
        } catch {
            if fallback && !preview {
                let notification = UNMutableNotificationContent()
                notification.title = "Fitbit vibration not confirmed"
                let clean = label?.trimmingCharacters(in: .whitespacesAndNewlines)
                notification.body = clean.flatMap { $0.isEmpty ? nil : String($0.prefix(100)) } ?? source.rawValue
                let request = UNNotificationRequest(identifier: UUID().uuidString, content: notification, trigger: nil)
                do { try await UNUserNotificationCenter.current().add(request) }
                catch { logger.notice("Local notification could not be delivered.") }
            }
            return false
        }
    }

    func readBattery(source: AlertSource = .battery) async throws -> Int {
        try await session(source) { _, receipt in
            let value = try await link.battery()
            fitbitBattery = value
            batteryReadAt = Date()
            receipt.command = "Verified"
            return value
        }
    }

    func check() async -> String {
        do {
            _ = try await readBattery(source: .check)
            return "\(bluetoothStatus). Fitbit reachable and authenticated."
        } catch {
            return "\(bluetoothStatus). \(keysReady ? "Keys available." : "Keys unavailable.") \(error.localizedDescription)"
        }
    }

    private func session<T>(_ source: AlertSource, pattern: String? = nil,
                            run: (Haptics, inout Receipt) async throws -> T) async throws -> T {
        let started = ContinuousClock.now
        var receipt = Receipt(source: source, pattern: pattern)
        busyCount += 1
        defer {
            busyCount -= 1
            receipt.duration = seconds(started.duration(to: .now))
            history.record(receipt)
            do {
                try writeProtected(JSONEncoder().encode(history.entries), to: root.appendingPathComponent("activity.json"))
            } catch { logger.error("Could not save activity history.") }
            logger.info("Session completed. Source: \(source.rawValue, privacy: .public)")
        }

        do {
            return try await gate.withSession {
                try refreshPreferencesIfNeeded()
                guard let device = preferences.device else { throw AirError.missingBand }
                let keys = try preview ? MockBandLink.testKeys : keyStore.load(for: device.id)
                let haptics = Haptics(link: link, journal: journal(device.id))
                if try haptics.journal.load() != nil { receipt.restoration = "Recovery pending" }
                let background = SessionBackgroundTask()
                background.begin { [weak self] in self?.link.abort(.background) }
                let deadline = Task {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    link.abort(.timeout)
                }
                defer {
                    deadline.cancel()
                    link.close()
                    background.end()
                }
                status = "Connecting to Fitbit"
                let connecting = ContinuousClock.now
                do {
                    try await connectWithRetry(retry: preferences.retry, wait: { try await Task.sleep(for: .milliseconds(500)) }) {
                        try await link.open(device: device, keys: keys, timeout: .seconds(min(15, max(5, preferences.timeout))))
                    }
                } catch {
                    receipt.connectionSeconds = seconds(connecting.duration(to: .now))
                    receipt.authentication = (error as? AirError) == .authentication ? "Failed" : "Not confirmed"
                    throw error
                }
                receipt.connectionSeconds = seconds(connecting.duration(to: .now))
                receipt.authentication = "Verified"
                status = "Authenticated"
                if try await haptics.recover() { receipt.restoration = "Verified" }
                let output = try await run(haptics, &receipt)
                status = preview ? "Preview complete" : "Operation complete"
                return output
            }
        } catch {
            let safe = (error as? AirError)?.localizedDescription ?? (error is CancellationError ? "Request cancelled." : AirError.command.rawValue)
            receipt.failure = safe
            status = safe
            if error is CancellationError { throw CancellationError() }
            throw (error as? AirError) ?? .command
        }
    }

    private func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

@MainActor
private final class SessionBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(expire: @escaping @MainActor () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Fitbit short session") { [weak self] in
            MainActor.assumeIsolated {
                expire()
                self?.end()
            }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
