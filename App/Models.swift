import Foundation

enum AirError: String, Error, LocalizedError {
    case missingBand = "Select your Fitbit Air in Settings."
    case missingKeys = "Import your Fitbit Air device keys in Settings."
    case lockedKeys = "Unlock your iPhone once after restarting to access the keys."
    case invalidKeys = "Choose a Pebble device-key JSON with two valid keys."
    case storage = "AirHaptics could not access protected local storage."
    case bluetoothOff = "Enable Bluetooth in iPhone Settings."
    case bluetoothDenied = "Allow AirHaptics to use Bluetooth in iPhone Settings."
    case bluetoothUnavailable = "Bluetooth is unavailable."
    case notFound = "Fitbit Air was not found. Keep it close and try again."
    case connection = "Fitbit Air disconnected or is busy. If Google Health is syncing, let it finish."
    case authentication = "Secure connection failed. Check the device keys and let Google Health finish syncing."
    case timeout = "The Fitbit session timed out."
    case busy = "AirHaptics is finishing another request. Try again shortly."
    case background = "iOS ended the background execution window."
    case unsupported = "The Fitbit did not advertise the required haptic settings."
    case disabled = "Vibration is off on your Fitbit Air. Enable it or explicitly allow an override."
    case command = "The Fitbit did not confirm the requested operation."
    case recovery = "The original intensity is backed up. Reconnect to check and restore it."
    case conflict = "The Fitbit setting changed. Set the original intensity in Google Health, then run the connection check."
    case savedPattern = "The saved pattern name was not found in AirHaptics."
    case pattern = "Use 1–5 pulses and a gap of 1.2–3.4 seconds. Five pulses allow up to 1.8 seconds."
    var errorDescription: String? { rawValue }
}

enum PatternKind: String, Codable, CaseIterable, Identifiable {
    case single, double, triple, longGap, urgent, custom
    var id: String { rawValue }
    var title: String { self == .longGap ? "Long Gap" : rawValue.capitalized }
    var plan: PulsePlan {
        switch self {
        case .single: return .init(pulses: 1, gap: 0)
        case .double, .custom: return .init(pulses: 2, gap: 1.8)
        case .triple: return .init(pulses: 3, gap: 1.8)
        case .longGap: return .init(pulses: 2, gap: 3.4)
        case .urgent: return .init(pulses: 5, gap: 0.9, hold: 0.2)
        }
    }
}

struct PulsePlan: Codable, Equatable {
    let pulses: Int
    let gap: Double
    let hold: Double
    fileprivate init(pulses: Int, gap: Double, hold: Double = 0.3) {
        self.pulses = pulses
        self.gap = gap
        self.hold = hold
    }
    static func custom(pulses: Int, gap: Double) throws -> Self {
        guard (1...5).contains(pulses), (1.2...(pulses == 5 ? 1.8 : 3.4)).contains(gap) else { throw AirError.pattern }
        return .init(pulses: pulses, gap: gap)
    }
}

struct PatternChoice: Codable, Equatable {
    var kind: PatternKind = .single
    var pulses = 2
    var gap = 1.8
    func resolve() throws -> PulsePlan { try kind == .custom ? .custom(pulses: pulses, gap: gap) : kind.plan }
}

struct NamedPattern: Codable, Identifiable {
    var id = UUID()
    var name: String
    var choice: PatternChoice
}

struct BandDevice: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
}

struct Preferences: Codable {
    var device: BandDevice?
    var lowThreshold = 25
    var highThreshold = 85
    var low = PatternChoice(kind: .triple)
    var high = PatternChoice(kind: .double)
    var standard = PatternChoice(kind: .single)
    var saved: [NamedPattern] = []
    var fallback = false
    var overrideDisabled = false
    var timeout = 9
    var retry = false
}

enum AlertSource: String, Codable {
    case manual = "Manual vibration"
    case shortcut = "Vibrate Fitbit Air"
    case low = "Low Battery Alert"
    case high = "Charging Complete Alert"
    case test = "Test Fitbit Vibration"
    case battery = "Get Fitbit Battery Level"
    case check = "Check Fitbit Connection"
}

struct Receipt: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var source: AlertSource
    var pattern: String?
    var connectionSeconds: Double?
    var authentication = "Not attempted"
    var command = "Not attempted"
    var restoration = "Not needed"
    var failure: String?
    var duration: Double = 0
}

func shortcutChoice(kind: PatternKind?, pulses: Int?, interval: Double?,
                    savedName: String?, preferences: Preferences) throws -> PatternChoice {
    let choice: PatternChoice
    if let savedName = savedName?.trimmingCharacters(in: .whitespacesAndNewlines), !savedName.isEmpty {
        guard let saved = preferences.saved.first(where: { $0.name.caseInsensitiveCompare(savedName) == .orderedSame }) else {
            throw AirError.savedPattern
        }
        choice = saved.choice
    } else if let kind {
        choice = PatternChoice(kind: kind, pulses: pulses ?? 2, gap: interval ?? 1.8)
    } else if pulses != nil || interval != nil {
        choice = PatternChoice(kind: .custom, pulses: pulses ?? 2, gap: interval ?? 1.8)
    } else {
        choice = preferences.standard
    }
    _ = try choice.resolve()
    return choice
}
