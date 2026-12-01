import Foundation

@MainActor
final class MockBandLink: BandLink {
    static let testKeys = DeviceKeys(keys: [:])
    let device = BandDevice(id: UUID(uuidString: "A1111111-1111-1111-1111-111111111111")!, name: "Fitbit Air · Preview")
    let bluetoothStatus = "Simulated Bluetooth"
    private var setting: UInt64 = 2
    private var connected = false
    private var failure: AirError?

    func discover() async throws -> [BandDevice] { [device] }
    func open(device: BandDevice, keys: DeviceKeys, timeout: Duration) async throws {
        failure = nil
        connected = true
    }
    func battery() async throws -> Int { try requireConnection(); return 74 }
    func capabilities() async throws -> BandCapabilities {
        try requireConnection()
        return try BandCapabilities(data: Proto.integer(1, 1) + Proto.integer(2, 1) + Proto.integer(2, 2) + Proto.integer(2, 3))
    }
    func intensity() async throws -> HapticSetting {
        try requireConnection()
        return try HapticSetting(data: Proto.message(1, Proto.message(1, Proto.integer(1, setting))))
    }
    func setIntensity(_ setting: HapticSetting) async throws {
        try requireConnection()
        self.setting = setting.intensity
    }
    func close() { connected = false }
    func abort(_ error: AirError) { failure = error; close() }

    private func requireConnection() throws {
        guard connected else { throw failure ?? AirError.connection }
    }
}
