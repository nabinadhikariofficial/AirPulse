import Foundation

struct BandDeviceInfo: Codable {
    let readAt: Date
    let batteryPercent: Int?
    init(data: Data) throws {
        let body = try Proto(data)
        let battery = try body.oneInt(13)
        guard battery <= 100 else { throw Proto.Failure.invalid }
        readAt = Date()
        batteryPercent = body.fields[13] == nil ? nil : Int(battery)
    }
}

struct BandCapabilities {
    let settings: Set<UInt64>
    let hapticIntensities: Set<UInt64>
    let goalTypes: Set<UInt64>
    init(data: Data) throws {
        let body = try Proto(data)
        settings = Set(try body.integers(1))
        hapticIntensities = Set(try body.integers(2))
        goalTypes = Set(try body.integers(3))
    }
    var hapticSummary: String {
        guard settings.contains(1) else { return "Not advertised by your band" }
        let labels: [UInt64: String] = [1: "Off", 2: "Low", 3: "High"]
        return hapticIntensities.sorted().compactMap { labels[$0] }.joined(separator: ", ")
    }
}

struct HapticSetting: Codable {
    let intensity: UInt64
    let configuration: Data
    init(data: Data) throws {
        let response = try Proto(data)
        let settings = try response.bytes(1).map(Proto.init)
        let haptics = try settings.filter { $0.fields[1] != nil }.map { try $0.oneBytes(1, required: true) }
        guard haptics.count == 1 else { throw Proto.Failure.invalid }
        configuration = haptics[0]
        intensity = try Proto(configuration).oneInt(1)
        guard (1...3).contains(intensity) else { throw Proto.Failure.invalid }
    }
    func response(changingTo value: UInt64) throws -> Data {
        guard (1...3).contains(value) else { throw Proto.Failure.invalid }
        let updated = try Proto(configuration).replacing(1, with: Proto.integer(1, value))
        return Proto.message(1, Proto.message(1, updated))
    }
    static func name(_ value: UInt64) -> String { [1: "Off", 2: "Low", 3: "High"][value] ?? "Unknown" }
    func matches(_ other: HapticSetting) -> Bool {
        guard let first = try? Proto(configuration).fields, let second = try? Proto(other.configuration).fields else { return false }
        return first == second
    }
}

/// A short feedback group uses the band's normal intensity preview. It is not
/// an arbitrary motor waveform. Persist this before the first setting write.
struct HapticPulseTransaction: Codable {
    let original: HapticSetting
    let alternate: HapticSetting
    let createdAt: Date
    enum Recovery: Equatable { case alreadyRestored, restore, conflict }
    init(original: HapticSetting, supported: Set<UInt64>, overrideDisabled: Bool = false) throws {
        if original.intensity == 1 && !overrideDisabled { throw AirError.disabled }
        let alternateIntensity: UInt64 = original.intensity == 2 ? 3 : 2
        guard supported.contains(original.intensity), supported.contains(alternateIntensity) else { throw AirError.unsupported }
        self.original = original
        alternate = try HapticSetting(data: original.response(changingTo: alternateIntensity))
        createdAt = Date()
    }
    func recovery(for current: HapticSetting) -> Recovery {
        if current.matches(original) { return .alreadyRestored }
        if current.matches(alternate) { return .restore }
        return .conflict // Another app/user may have changed it; never overwrite.
    }
}
