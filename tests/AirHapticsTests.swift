import Foundation

@MainActor
@main
struct AirHapticsTests {
    static func main() async throws {
        try patternsAndParameters()
        try keysAndDiagnostics()
        try journalPersistence()
        try await restoration()
        try await recoveryAfterUncertainWrite()
        try await cancellationRestores()
        try await serializationAndTimeout()
        try await retryPolicy()
        print("PASS: AirHaptics patterns, intent input, key abstraction, diagnostics, haptics, recovery, cancellation, serialization, timeout and retry")
    }

    private static func patternsAndParameters() throws {
        precondition(PatternKind.triple.plan.pulses == 3)
        precondition(PatternKind.urgent.plan.pulses == 5)
        precondition(PatternKind.longGap.plan.gap > PatternKind.double.plan.gap)
        precondition((try? PulsePlan.custom(pulses: 6, gap: 1.2)) == nil)
        precondition((try? PulsePlan.custom(pulses: 2, gap: .nan)) == nil)
        precondition((try? PulsePlan.custom(pulses: 2, gap: 0.1)) == nil)
        precondition((try? PulsePlan.custom(pulses: 5, gap: 3.4)) == nil)
        var preferences = Preferences()
        preferences.saved = [NamedPattern(name: "Work", choice: .init(kind: .triple))]
        let saved = try shortcutChoice(kind: nil, pulses: nil, interval: nil, savedName: "work", preferences: preferences)
        precondition(saved.kind == .triple)
        let implied = try shortcutChoice(kind: nil, pulses: 4, interval: nil, savedName: nil, preferences: preferences)
        precondition(implied.kind == .custom && implied.pulses == 4)
        let fallback = try shortcutChoice(kind: nil, pulses: nil, interval: nil, savedName: nil, preferences: preferences)
        precondition(fallback == preferences.standard)
    }

    private static func keysAndDiagnostics() throws {
        let key = Data(repeating: 1, count: 16).base64EncodedString()
        let original = DeviceKeys(keys: ["primaryKey": .init(key: key, keyId: 1), "secondaryKey": .init(key: key, keyId: 2)])
        let keys = try DeviceKeys.decode(JSONEncoder().encode(original))
        let store: any KeyStoring = MockKeyStore()
        let band = UUID()
        try store.save(keys, for: band)
        let loaded = try store.load(for: band)
        precondition(loaded.ordered.map(\.keyId) == [1, 2])
        precondition((try? store.load(for: UUID())) == nil)
        try store.remove(for: band)
        precondition((try? store.load(for: band)) == nil)
        precondition((try? DeviceKeys.decode(Data("{}".utf8))) == nil)

        var diagnostics = DiagnosticHistory()
        for index in 0...120 { diagnostics.record(Receipt(source: .shortcut, duration: Double(index))) }
        precondition(diagnostics.entries.count == 100 && diagnostics.entries.first?.duration == 120)
        let data = try diagnostics.export()
        let json = String(decoding: data, as: UTF8.self)
        precondition(json.contains("Vibrate Fitbit Air") && !json.contains(key) && !json.contains(band.uuidString))
    }

    private static func journalPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("haptic.json")
        let journal = LocalJournal(url: url)
        let empty = try journal.load()
        precondition(empty == nil)
        let original = try HapticSetting(data: Proto.message(1, Proto.message(1, Proto.integer(1, 2))))
        let pending = try HapticPulseTransaction(original: original, supported: [2, 3])
        try journal.save(pending)
        let reloaded = try LocalJournal(url: url).load()
        precondition(reloaded?.original.matches(original) == true)
        precondition(reloaded?.alternate.intensity == 3)
        try journal.clear()
        let cleared = try journal.load()
        precondition(cleared == nil)
    }

    private static func restoration() async throws {
        let link = TestLink()
        let journal = MemoryJournal()
        link.beforeWrite = { precondition(journal.current != nil) }
        let haptics = Haptics(link: link, journal: journal, pause: { _ in })
        var verified = false
        try await haptics.play(PatternKind.triple.plan, overrideDisabled: false) { verified = true }
        precondition(verified && journal.current == nil && link.writes == [3, 2, 3, 2, 3, 2] && link.reads == 2)
        link.value = 1
        do {
            try await haptics.play(PatternKind.single.plan, overrideDisabled: false) {}
            preconditionFailure("Disabled setting must be respected")
        } catch AirError.disabled {}
        try await haptics.play(PatternKind.single.plan, overrideDisabled: true) {}
        precondition(link.value == 1 && link.writes.suffix(2) == [2, 1])
    }

    private static func recoveryAfterUncertainWrite() async throws {
        let link = TestLink()
        let journal = MemoryJournal()
        let haptics = Haptics(link: link, journal: journal, pause: { _ in })
        link.failAfterWrite = true
        do {
            try await haptics.play(PatternKind.single.plan, overrideDisabled: false) {}
            preconditionFailure("Timed-out write must not report success")
        } catch AirError.timeout {}
        precondition(link.writes == [3] && journal.current != nil)
        link.failAfterWrite = false
        link.value = 1
        do {
            _ = try await haptics.recover()
            preconditionFailure("External change must be preserved")
        } catch AirError.conflict {}
        precondition(link.writes == [3] && journal.current != nil)
        link.value = 3
        let recovered = try await haptics.recover()
        precondition(recovered && link.writes == [3, 2] && journal.current == nil)
    }

    private static func cancellationRestores() async throws {
        let link = TestLink()
        let journal = MemoryJournal()
        let haptics = Haptics(link: link, journal: journal, pause: { _ in throw CancellationError() })
        var verified = false
        do {
            try await haptics.play(PatternKind.triple.plan, overrideDisabled: false) { verified = true }
            preconditionFailure("Cancelled operation must stop")
        } catch is CancellationError {}
        precondition(verified && journal.current == nil && link.writes == [3, 2])
    }

    private static func serializationAndTimeout() async throws {
        let gate = SessionGate()
        var order: [Int] = []
        let first = Task {
            try await gate.withSession {
                order.append(1)
                try await Task.sleep(for: .milliseconds(150))
                order.append(2)
            }
        }
        while order.isEmpty { await Task.yield() }
        try await gate.withSession { order.append(3) }
        try await first.value
        precondition(order == [1, 2, 3])

        let shortGate = SessionGate(maxWait: .milliseconds(25))
        let holder = Task {
            try await shortGate.withSession {
                order.append(4)
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        while order.last != 4 { await Task.yield() }
        do {
            try await shortGate.withSession { preconditionFailure("Busy request started") }
        } catch AirError.busy {}
        try await holder.value
    }

    private static func retryPolicy() async throws {
        var attempts = 0
        try await connectWithRetry(retry: true, wait: {}) {
            attempts += 1
            if attempts == 1 { throw AirError.connection }
        }
        precondition(attempts == 2)
        attempts = 0
        do {
            try await connectWithRetry(retry: true, wait: {}) {
                attempts += 1
                throw AirError.authentication
            }
            preconditionFailure("Authentication failure must surface")
        } catch AirError.authentication {}
        precondition(attempts == 1)
    }
}

@MainActor
private final class TestLink: HapticLink {
    var value: UInt64 = 2
    var writes: [UInt64] = []
    var reads = 0
    var failAfterWrite = false
    var beforeWrite: () -> Void = {}

    func capabilities() async throws -> BandCapabilities {
        try BandCapabilities(data: Proto.integer(1, 1) + Proto.integer(2, 1) + Proto.integer(2, 2) + Proto.integer(2, 3))
    }

    func intensity() async throws -> HapticSetting {
        reads += 1
        return try HapticSetting(data: Proto.message(1, Proto.message(1, Proto.integer(1, value))))
    }

    func setIntensity(_ setting: HapticSetting) async throws {
        beforeWrite()
        writes.append(setting.intensity)
        value = setting.intensity
        if failAfterWrite { throw AirError.timeout }
    }
}
