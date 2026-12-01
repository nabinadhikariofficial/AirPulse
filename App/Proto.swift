import Foundation

struct Proto {
    enum Failure: Error { case invalid }
    enum Value: Equatable { case integer(UInt64), bytes(Data), fixed(Data) }
    var fields: [Int: [Value]] = [:]
    private var encodedFields: [(Int, Data)] = []
    init(_ data: Data) throws {
        guard data.count <= 4096 else { throw Failure.invalid }
        let source = [UInt8](data); var position = 0
        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for index in 0..<10 {
                guard position < source.count else { throw Failure.invalid }
                let byte = source[position]; position += 1
                guard index < 9 || byte <= 1 else { throw Failure.invalid }
                value |= UInt64(byte & 127) << (index * 7)
                if byte < 128 { return value }
            }
            throw Failure.invalid
        }
        while position < source.count {
            let start = position
            let tag = try varint(), number = Int(tag >> 3), wire = tag & 7
            guard number > 0, number < (1 << 29) else { throw Failure.invalid }
            if wire == 0 { fields[number, default: []].append(.integer(try varint())) }
            else {
                let size: Int
                if wire == 2 { let raw = try varint(); guard raw <= 4096 else { throw Failure.invalid }; size = Int(raw) }
                else if wire == 1 { size = 8 }
                else if wire == 5 { size = 4 }
                else { throw Failure.invalid }
                guard size <= source.count - position else { throw Failure.invalid }
                let value = Data(source[position..<position + size])
                fields[number, default: []].append(wire == 2 ? .bytes(value) : .fixed(value))
                position += size
            }
            encodedFields.append((number, Data(source[start..<position])))
        }
    }
    func oneInt(_ field: Int) throws -> UInt64 {
        guard let values = fields[field] else { return 0 }
        guard values.count == 1, case .integer(let value) = values[0] else { throw Failure.invalid }
        return value
    }
    func oneBool(_ field: Int) throws -> Bool {
        let value = try oneInt(field)
        guard value <= 1 else { throw Failure.invalid }
        return value == 1
    }
    func bytes(_ field: Int) throws -> [Data] {
        try (fields[field] ?? []).map { guard case .bytes(let bytes) = $0 else { throw Failure.invalid }; return bytes }
    }
    func oneBytes(_ field: Int, required: Bool = false) throws -> Data {
        let values = try bytes(field)
        guard values.count <= 1, !required || values.count == 1 else { throw Failure.invalid }
        return values.first ?? Data()
    }
    func replacing(_ field: Int, with replacement: Data) -> Data {
        var output = Data(), inserted = false
        for (number, data) in encodedFields {
            if number == field {
                if !inserted { output += replacement; inserted = true }
            } else { output += data }
        }
        if !inserted { output += replacement }
        return output
    }
    static func varint(_ input: UInt64) -> Data {
        var value = input, result = Data()
        repeat { var byte = UInt8(value & 127); value >>= 7; if value > 0 { byte |= 128 }; result.append(byte) } while value > 0
        return result
    }
    static func integer(_ field: UInt64, _ value: UInt64) -> Data { varint(field << 3) + varint(value) }
    static func message(_ field: UInt64, _ data: Data) -> Data { varint((field << 3) | 2) + varint(UInt64(data.count)) + data }
    func integers(_ field: Int) throws -> [UInt64] {
        var result: [UInt64] = []
        for value in fields[field] ?? [] {
            switch value {
            case .integer(let number): result.append(number)
            case .bytes(let packed):
                var number: UInt64 = 0, shift = 0
                for byte in packed {
                    guard shift < 64, shift < 63 || byte <= 1 else { throw Failure.invalid }
                    number |= UInt64(byte & 127) << shift
                    if byte < 128 { result.append(number); number = 0; shift = 0 }
                    else { shift += 7 }
                }
                guard shift == 0 else { throw Failure.invalid }
            case .fixed: throw Failure.invalid
            }
        }
        return result
    }
}

/// A new alarm uses the documented configuration fields. Existing alarms retain
/// all unrecognized fields, including the separate repeating/snooze flag.
