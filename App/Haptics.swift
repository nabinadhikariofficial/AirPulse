import Foundation

@MainActor
protocol HapticLink {
    func capabilities() async throws -> BandCapabilities
    func intensity() async throws -> HapticSetting
    func setIntensity(_ setting: HapticSetting) async throws
}

@MainActor
protocol RecoveryStoring {
    func load() throws -> HapticPulseTransaction?
    func save(_ transaction: HapticPulseTransaction) throws
    func clear() throws
}

@MainActor
struct Haptics {
    var link: any HapticLink
    var journal: any RecoveryStoring
    var pause: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    func recover() async throws -> Bool {
        guard let pending = try journal.load() else { return false }
        let current = try await link.intensity()
        switch pending.recovery(for: current) {
        case .alreadyRestored:
            break
        case .restore:
            try await link.setIntensity(pending.original)
            try await verify(pending)
        case .conflict:
            throw AirError.conflict
        }
        try journal.clear()
        return true
    }

    func play(_ plan: PulsePlan, overrideDisabled: Bool, onVerified: () -> Void) async throws {
        let capabilities = try await link.capabilities()
        guard capabilities.settings.contains(1) else { throw AirError.unsupported }
        let original = try await link.intensity()
        let transaction = try HapticPulseTransaction(original: original, supported: capabilities.hapticIntensities,
                                                     overrideDisabled: overrideDisabled)
        try Task.checkCancellation()
        try journal.save(transaction)
        for index in 0..<plan.pulses {
            if index > 0 { try await pause(plan.gap) }
            try Task.checkCancellation()
            try await link.setIntensity(transaction.alternate)
            do {
                try await pause(plan.hold)
            } catch is CancellationError {
                // Acknowledged preview. Complete the restore before honoring cancellation.
                try await Task { @MainActor in
                    try await link.setIntensity(original)
                    try await verify(transaction)
                    try journal.clear()
                }.value
                onVerified()
                throw CancellationError()
            }
            try await link.setIntensity(original)
        }
        try await verify(transaction)
        try journal.clear()
        onVerified()
    }

    private func verify(_ transaction: HapticPulseTransaction) async throws {
        let current = try await link.intensity()
        guard transaction.recovery(for: current) == .alreadyRestored else { throw AirError.recovery }
    }
}

@MainActor
final class SessionGate {
    private var occupied = false
    private let maxWait: Duration

    init(maxWait: Duration = .seconds(5)) {
        self.maxWait = maxWait
    }

    func withSession<T>(_ operation: () async throws -> T) async throws -> T {
        let deadline = ContinuousClock.now + maxWait
        while occupied {
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { throw AirError.busy }
            try await Task.sleep(for: min(.milliseconds(100), remaining))
        }
        try Task.checkCancellation()
        occupied = true
        defer { occupied = false }
        return try await operation()
    }
}

@MainActor
func connectWithRetry(retry: Bool, wait: () async throws -> Void, connect: () async throws -> Void) async throws {
    do { try await connect() }
    catch let error as AirError where retry && [.connection, .notFound].contains(error) {
        try await wait()
        try Task.checkCancellation()
        try await connect()
    }
}
