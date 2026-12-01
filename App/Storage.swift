import Foundation

@MainActor
struct LocalJournal: RecoveryStoring {
    let url: URL

    func load() throws -> HapticPulseTransaction? {
        do {
            let saved = try JSONDecoder().decode(HapticPulseTransaction.self, from: Data(contentsOf: url))
            let expected = try HapticPulseTransaction(original: saved.original, supported: [1, 2, 3], overrideDisabled: true)
            guard expected.alternate.matches(saved.alternate) else { throw AirError.recovery }
            return saved
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch { throw AirError.recovery }
    }

    func save(_ transaction: HapticPulseTransaction) throws {
        try writeProtected(JSONEncoder().encode(transaction), to: url)
    }

    func clear() throws { try FileManager.default.removeItem(at: url) }
}

func writeProtected(_ data: Data, to url: URL) throws {
    var directory = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
}

@MainActor
final class MemoryJournal: RecoveryStoring {
    var current: HapticPulseTransaction?
    func load() throws -> HapticPulseTransaction? { current }
    func save(_ transaction: HapticPulseTransaction) throws { current = transaction }
    func clear() throws { current = nil }
}

struct DiagnosticHistory {
    private(set) var entries: [Receipt]
    init(entries: [Receipt] = []) { self.entries = Array(entries.prefix(100)) }

    mutating func record(_ entry: Receipt) {
        entries.insert(entry, at: 0)
        if entries.count > 100 { entries.removeLast() }
    }

    func export() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(entries)
    }
}
