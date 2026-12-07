@preconcurrency import CoreBluetooth
import Foundation

/// A Bluetooth connection to a real button.
///
/// All state belongs to `queue`, which is also the queue for Core Bluetooth's
/// callbacks.
public final class BluetoothTransport: NSObject, ButtonTransport, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Lapel.Bluetooth")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristics: [Characteristic: CBCharacteristic] = [:]
    private var servicesLeft = 0
    private var isOver = false

    private var connecting: CheckedContinuation<Void, any Error>?
    private var reading: (Characteristic, CheckedContinuation<Data, any Error>)?
    private var writing: CheckedContinuation<Void, any Error>?
    private var readyToSend: CheckedContinuation<Void, any Error>?
    private var replies: [Data] = []
    private var replyWaiter: (number: Int, CheckedContinuation<Void, Never>)?
    private var operation = 0

    private let end = AsyncStream.makeStream(of: Never.self)
    public var connectionEnd: AsyncStream<Never> { end.stream }

    /// Searches until it finds a button and connects to it, or until the task is
    /// canceled. The first use asks for permission to use Bluetooth.
    public static func connect() async throws -> BluetoothTransport {
        let transport = BluetoothTransport()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                transport.queue.async {
                    guard !transport.isOver else {
                        continuation.resume(throwing: ButtonError.canceled)
                        return
                    }
                    transport.connecting = continuation
                    transport.central = CBCentralManager(
                        delegate: transport, queue: transport.queue,
                        options: [CBCentralManagerOptionShowPowerAlertKey: false])
                }
            }
        } onCancel: {
            transport.queue.async { transport.finish(.canceled) }
        }
        return transport
    }

    private override init() { super.init() }

    // MARK: ButtonTransport

    public func read(_ characteristic: Characteristic) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !isOver, let peripheral, let target = characteristics[characteristic] else {
                    return continuation.resume(throwing: ButtonError.disconnected)
                }
                reading = (characteristic, continuation)
                limitTime()
                peripheral.readValue(for: target)
            }
        }
    }

    public func write(_ request: WriteRequest) async throws {
        if request.characteristic == .transferData { return try await send(request) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !isOver, let peripheral, let target = characteristics[request.characteristic] else {
                    return continuation.resume(throwing: ButtonError.disconnected)
                }
                writing = continuation
                limitTime()
                peripheral.writeValue(request.data, for: target, type: .withResponse)
            }
        }
    }

    /// Picture data goes out without a response, as in the official app.
    private func send(_ request: WriteRequest) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !isOver, let peripheral else {
                    return continuation.resume(throwing: ButtonError.disconnected)
                }
                if peripheral.canSendWriteWithoutResponse {
                    continuation.resume()
                } else {
                    readyToSend = continuation
                    limitTime()
                }
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !isOver, let peripheral, let target = characteristics[request.characteristic] else {
                    return continuation.resume(throwing: ButtonError.disconnected)
                }
                peripheral.writeValue(request.data, for: target, type: .withoutResponse)
                continuation.resume()
            }
        }
    }

    public func startTransferReplies() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !isOver, let peripheral, let target = characteristics[.transferControl] else {
                    return continuation.resume(throwing: ButtonError.disconnected)
                }
                replies = []
                if target.isNotifying { return continuation.resume() }
                writing = continuation
                limitTime()
                peripheral.setNotifyValue(true, for: target)
            }
        }
    }

    public func transferReplies(waitingUpTo milliseconds: Int) async -> [Data] {
        if milliseconds > 0 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                queue.async { [self] in
                    guard replies.isEmpty, !isOver else { return continuation.resume() }
                    operation += 1
                    let number = operation
                    replyWaiter = (number, continuation)
                    queue.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) { [self] in
                        if replyWaiter?.number == number { resumeReplyWaiter() }
                    }
                }
            }
        }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                let received = replies
                replies = []
                continuation.resume(returning: received)
            }
        }
    }

    public func pause(milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    public func disconnect() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                finish(.disconnected)
                continuation.resume()
            }
        }
    }

    // MARK: State, on the queue

    /// Ends the connection if the current operation takes too long. Erasing a
    /// slot takes a few seconds, and a long GIF takes about 10.
    private func limitTime() {
        operation += 1
        let number = operation
        queue.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, operation == number,
                  reading != nil || writing != nil || readyToSend != nil else { return }
            finish(.notResponding)
        }
    }

    private func resumeReplyWaiter() {
        let waiter = replyWaiter
        replyWaiter = nil
        waiter?.1.resume()
    }

    private func finish(_ error: ButtonError) {
        guard !isOver else { return }
        isOver = true
        if central?.state == .poweredOn {
            central?.stopScan()
            if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        }
        connecting?.resume(throwing: error)
        reading?.1.resume(throwing: error)
        writing?.resume(throwing: error)
        readyToSend?.resume(throwing: error)
        (connecting, reading, writing, readyToSend) = (nil, nil, nil, nil)
        resumeReplyWaiter()
        end.continuation.finish()
    }
}

extension BluetoothTransport: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if peripheral == nil, !isOver { central.scanForPeripherals(withServices: nil) }
        case .poweredOff: finish(.bluetoothOff)
        case .unauthorized: finish(.bluetoothNotAllowed)
        case .unsupported: finish(.bluetoothUnavailable)
        case .resetting: if peripheral != nil { finish(.disconnected) }
        case .unknown: break
        @unknown default: break
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                               advertisementData: [String: Any], rssi: NSNumber) {
        let name = found.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? ""
        guard peripheral == nil, !isOver, name.uppercased().hasPrefix("BEAM") else { return }
        central.stopScan()
        peripheral = found
        found.delegate = self
        central.connect(found)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                               error: (any Error)?) {
        guard !isOver else { return }
        self.peripheral = nil
        central.scanForPeripherals(withServices: nil)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                               error: (any Error)?) {
        finish(.disconnected)
    }
}

extension BluetoothTransport: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else { return finish(.unsupportedButton) }
        servicesLeft = services.count
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                           error: (any Error)?) {
        for found in service.characteristics ?? [] {
            if let known = Characteristic.allCases.first(where: { CBUUID(string: $0.uuidString) == found.uuid }) {
                characteristics[known] = found
            }
        }
        servicesLeft -= 1
        guard servicesLeft == 0 else { return }
        guard characteristics.count == Characteristic.allCases.count else { return finish(.unsupportedButton) }
        connecting?.resume()
        connecting = nil
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                           error: (any Error)?) {
        if characteristic == characteristics[.transferControl] {
            if let value = characteristic.value { replies.append(value) }
            return resumeReplyWaiter()
        }
        guard let (expected, continuation) = reading, characteristic == characteristics[expected] else { return }
        reading = nil
        if error != nil {
            continuation.resume(throwing: ButtonError.notResponding)
        } else {
            continuation.resume(returning: characteristic.value ?? Data())
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                           error: (any Error)?) {
        finishWrite(error)
    }

    public func peripheral(_ peripheral: CBPeripheral,
                           didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?) {
        finishWrite(error)
    }

    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        readyToSend?.resume()
        readyToSend = nil
    }

    private func finishWrite(_ error: (any Error)?) {
        let continuation = writing
        writing = nil
        if error != nil {
            continuation?.resume(throwing: ButtonError.notResponding)
        } else {
            continuation?.resume()
        }
    }
}
