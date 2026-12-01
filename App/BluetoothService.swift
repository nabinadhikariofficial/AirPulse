import Foundation
import CoreBluetooth

@MainActor
protocol BandLink: HapticLink {
    var bluetoothStatus: String { get }
    func discover() async throws -> [BandDevice]
    func open(device: BandDevice, keys: DeviceKeys, timeout: Duration) async throws
    func battery() async throws -> Int
    func close()
    func abort(_ error: AirError)
}

@MainActor
final class BluetoothService: NSObject, BandLink, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let service = CBUUID(string: "FD62")
    private let legacy = CBUUID(string: "ABBAFF00-E56A-484C-B832-8B17CF6CBFE8")
    private let txID = CBUUID(string: "ABBAFF01-E56A-484C-B832-8B17CF6CBFE8")
    private let rxID = CBUUID(string: "ABBAFF02-E56A-484C-B832-8B17CF6CBFE8")
    private var central: CBCentralManager?
    private var band: CBPeripheral?
    private var closing: [UUID: CBPeripheral] = [:]
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var transport: OpaquePointer?
    private var outgoing: [Data] = []
    private var pump: Timer?
    private var deadlineTask: Task<Void, Never>?
    private var opening: CheckedContinuation<Void, Error>?
    private var response: CheckedContinuation<(Int32, Data), Error>?
    private var keyMaterial: DeviceKeys?
    private var desired: BandDevice?
    private var discoveries: [UUID: BandDevice]?
    private var generation = UUID()
    private var ready = false
    private var operationDeadline: ContinuousClock.Instant?
    private var abortReason: AirError?

    var bluetoothStatus: String {
        switch central?.state {
        case .poweredOn: return "Bluetooth on"
        case .poweredOff: return "Bluetooth off"
        case .unauthorized: return "Bluetooth permission denied"
        case .unsupported: return "Bluetooth unavailable"
        default: return "Bluetooth status pending"
        }
    }

    func activate() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionRestoreIdentifierKey: "AirHaptics.central"])
        }
    }

    func discover() async throws -> [BandDevice] {
        abortReason = nil
        activate()
        defer { discoveries = nil; central?.stopScan() }
        for _ in 0..<30 {
            if central?.state == .poweredOn { break }
            if let error = radioError { throw error }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let central, central.state == .poweredOn else { throw AirError.bluetoothUnavailable }
        let connected = central.retrieveConnectedPeripherals(withServices: [service, legacy])
        discoveries = [:]
        for peripheral in connected { remember(peripheral, name: peripheral.name) }
        central.scanForPeripherals(withServices: [service, legacy])
        try await Task.sleep(for: .seconds(4))
        if let radioError { throw radioError }
        if let abortReason { throw abortReason }
        guard let values = discoveries?.values, !values.isEmpty else { throw AirError.notFound }
        return values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func open(device: BandDevice, keys: DeviceKeys, timeout: Duration) async throws {
        close()
        abortReason = nil
        activate()
        for _ in 0..<12 where !closing.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard closing.isEmpty else { throw AirError.connection }
        desired = device
        keyMaterial = keys
        operationDeadline = ContinuousClock.now + .seconds(28)
        let requestGeneration = generation
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                opening = continuation
                schedule(timeout) { [weak self] in
                    guard let self else { return }
                    self.abort(self.transport != nil ? .authentication : self.band != nil ? .timeout : .notFound)
                }
                if let central { centralManagerDidUpdateState(central) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration, self.opening != nil else { return }
                self.abort(.connection)
            }
        }
    }

    func capabilities() async throws -> BandCapabilities {
        try BandCapabilities(data: await read(1))
    }
    func intensity() async throws -> HapticSetting {
        try HapticSetting(data: await read(3))
    }
    func battery() async throws -> Int {
        guard let battery = try BandDeviceInfo(data: await read(4)).batteryPercent else { throw AirError.command }
        return battery
    }
    func setIntensity(_ setting: HapticSetting) async throws {
        let payload = try setting.response(changingTo: setting.intensity)
        let (code, _) = try await request { transport in
            payload.withUnsafeBytes { air_transport_set_haptics(transport, $0.bindMemory(to: UInt8.self).baseAddress, payload.count) }
        }
        guard code == 68 else { throw AirError.command }
    }

    private func read(_ resource: UInt32) async throws -> Data {
        let (code, data) = try await request { air_transport_read($0, resource) }
        guard code == 69 else { throw AirError.command }
        return data
    }
    private func request(_ submit: (OpaquePointer) -> Int32) async throws -> (Int32, Data) {
        guard let transport, ready, let end = operationDeadline else { throw abortReason ?? AirError.connection }
        let remaining = ContinuousClock.now.duration(to: end)
        guard remaining > .zero else { throw AirError.timeout }
        return try await withCheckedThrowingContinuation { continuation in
            response = continuation
            guard submit(transport) == 0 else { abort(.command); return }
            schedule(min(.seconds(4), remaining)) { [weak self] in self?.abort(.timeout) }
            work()
        }
    }

    private func schedule(_ duration: Duration, _ onTimeout: @escaping @MainActor () -> Void) {
        deadlineTask?.cancel()
        deadlineTask = Task {
            do { try await Task.sleep(for: duration) } catch { return }
            onTimeout()
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        central.stopScan()
        for peripheral in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] {
            guard peripheral.state != .disconnected else { continue }
            closing[peripheral.identifier] = peripheral
            central.cancelPeripheralConnection(peripheral)
        }
    }

    private var radioError: AirError? {
        switch central?.state {
        case .poweredOff: return .bluetoothOff
        case .unauthorized: return .bluetoothDenied
        case .unsupported: return .bluetoothUnavailable
        default: return nil
        }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if let error = radioError {
            if desired != nil { abort(error) }
            if central.state == .poweredOff { closing.removeAll() }
            return
        }
        guard central.state == .poweredOn, closing.isEmpty, band == nil, let desired, opening != nil else { return }
        let connected = central.retrieveConnectedPeripherals(withServices: [service, legacy])
        let candidate = connected.first { $0.identifier == desired.id }
            ?? central.retrievePeripherals(withIdentifiers: [desired.id]).first
        if let candidate { connect(candidate) }
        else { central.scanForPeripherals(withServices: [service, legacy]) }
    }
    private func remember(_ peripheral: CBPeripheral, name: String?) {
        guard let name, name.localizedCaseInsensitiveContains("air") else { return }
        discoveries?[peripheral.identifier] = BandDevice(id: peripheral.identifier, name: name)
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        remember(peripheral, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name)
        if peripheral.identifier == desired?.id { connect(peripheral) }
    }
    private func connect(_ peripheral: CBPeripheral) {
        guard opening != nil, band == nil, closing.isEmpty else { return }
        central?.stopScan()
        band = peripheral
        peripheral.delegate = self
        central?.connect(peripheral, options: nil)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard band === peripheral, opening != nil else { central.cancelPeripheralConnection(peripheral); return }
        peripheral.discoverServices([service, legacy])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        ended(peripheral)
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        ended(peripheral)
    }
    private func ended(_ peripheral: CBPeripheral) {
        if closing.removeValue(forKey: peripheral.identifier) != nil {
            if let central { centralManagerDidUpdateState(central) }
            return
        }
        if band === peripheral { abort(.connection) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard band === peripheral else { return }
        guard error == nil, let services = peripheral.services, !services.isEmpty else { abort(.connection); return }
        for found in services where found.uuid == service || found.uuid == legacy {
            peripheral.discoverCharacteristics([txID, rxID], for: found)
        }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard band === peripheral, rx == nil else { return }
        guard error == nil else { abort(.connection); return }
        guard let write = service.characteristics?.first(where: { $0.uuid == txID }),
              let notify = service.characteristics?.first(where: { $0.uuid == rxID }),
              write.properties.contains(.writeWithoutResponse), notify.properties.contains(.notify) else { return }
        tx = write
        rx = notify
        peripheral.setNotifyValue(true, for: notify)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard band === peripheral, characteristic === rx, transport == nil, let keyMaterial else { return }
        guard error == nil, characteristic.isNotifying else { abort(.connection); return }
        let ids = keyMaterial.ordered.map(\.keyId)
        let bytes = keyMaterial.ordered.flatMap { [UInt8](Data(base64Encoded: $0.key) ?? Data()) }
        guard ids.count == 2, bytes.count == 32 else { abort(.invalidKeys); return }
        let mtu = UInt16(min(512, peripheral.maximumWriteValueLength(for: .withoutResponse)))
        transport = ids.withUnsafeBufferPointer { ids in
            bytes.withUnsafeBufferPointer { bytes in
                air_transport_create(mtu, ids.baseAddress, bytes.baseAddress, { context, bytes, count in
                    guard let context, let bytes else { return -1 }
                    let owner = Unmanaged<BluetoothService>.fromOpaque(context).takeUnretainedValue()
                    return MainActor.assumeIsolated {
                        guard owner.outgoing.count < 64 else { return 1 }
                        owner.outgoing.append(Data(bytes: bytes, count: count))
                        owner.flush()
                        return 0
                    }
                }, { context, code, bytes, count in
                    guard let context else { return }
                    let owner = Unmanaged<BluetoothService>.fromOpaque(context).takeUnretainedValue()
                    let body = bytes.map { Data(bytes: $0, count: count) } ?? Data()
                    MainActor.assumeIsolated {
                        let generation = owner.generation
                        DispatchQueue.main.async { owner.received(code, body, generation: generation) }
                    }
                }, Unmanaged.passUnretained(self).toOpaque())
            }
        }
        self.keyMaterial = nil
        guard let transport, air_transport_start(transport) == 0 else { abort(.authentication); return }
        work()
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard band === peripheral, characteristic === rx, let transport else { return }
        guard error == nil, let data = characteristic.value else { abort(.connection); return }
        let result = data.withUnsafeBytes { air_transport_receive(transport, $0.bindMemory(to: UInt8.self).baseAddress, data.count) }
        guard result == 0 else { abort(ready ? .connection : .authentication); return }
        work()
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard band === peripheral, let transport else { return }
        flush()
        air_transport_writable(transport)
        work()
    }
    private func flush() {
        guard let band, let tx else { return }
        while band.canSendWriteWithoutResponse, !outgoing.isEmpty {
            band.writeValue(outgoing.removeFirst(), for: tx, type: .withoutResponse)
        }
    }
    private func work() {
        guard let transport else { return }
        pump?.invalidate()
        pump = nil
        var delay = UInt32.max
        guard air_transport_work(transport, &delay) == 0 else { abort(ready ? .connection : .authentication); return }
        let state = air_transport_state(transport)
        if state == 3 || state < 0 { abort(ready ? .connection : .authentication); return }
        if state == 2, let continuation = opening {
            ready = true
            opening = nil
            deadlineTask?.cancel()
            continuation.resume()
        }
        if delay != UInt32.max {
            let timer = Timer(timeInterval: max(0.001, Double(delay) / 1000), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.work() }
            }
            pump = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    private func received(_ code: Int32, _ body: Data, generation: UUID) {
        guard self.generation == generation, let continuation = response else { return }
        response = nil
        deadlineTask?.cancel()
        continuation.resume(returning: (code, body))
    }

    func close() { abort(.connection) }
    func abort(_ error: AirError) {
        abortReason = error
        generation = UUID()
        deadlineTask?.cancel()
        pump?.invalidate()
        pump = nil
        central?.stopScan()
        if let transport { air_transport_destroy(transport) }
        transport = nil
        if let band, band.state != .disconnected {
            closing[band.identifier] = band
            central?.cancelPeripheralConnection(band)
        }
        band?.delegate = nil
        band = nil
        tx = nil
        rx = nil
        desired = nil
        keyMaterial = nil
        ready = false
        outgoing.removeAll()
        let connectWaiter = opening
        let requestWaiter = response
        opening = nil
        response = nil
        connectWaiter?.resume(throwing: error)
        requestWaiter?.resume(throwing: error)
    }
}
