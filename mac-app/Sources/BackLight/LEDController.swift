import CoreBluetooth
import Foundation

struct RGB: Equatable {
    var r: UInt8, g: UInt8, b: UInt8

    init(r: Double, g: Double, b: Double) {
        func clamp(_ v: Double) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }
        self.r = clamp(r); self.g = clamp(g); self.b = clamp(b)
    }
}

/// Talks to the ELK-BLEDOM style strip. All CoreBluetooth work happens on the main queue.
final class LEDController: NSObject, ObservableObject {
    enum State: Equatable {
        case idle, bluetoothOff, unauthorized, scanning, notFound, connecting, connected

        var label: String {
            switch self {
            case .idle: "Disconnected"
            case .bluetoothOff: "Bluetooth is off"
            case .unauthorized: "Bluetooth not allowed"
            case .scanning: "Searching…"
            case .notFound: "Strip not found"
            case .connecting: "Connecting…"
            case .connected: "Connected"
            }
        }
    }

    // Same values as main.py (the address is the CoreBluetooth identifier bleak reported on this Mac).
    static let deviceID = UUID(uuidString: "D94A91E0-582F-D309-9FB2-C9E21F381D8B")!
    static let charUUID = CBUUID(string: "FFF3")

    @Published private(set) var state: State = .idle

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var wantsConnection = false
    private var scanTimeout: DispatchWorkItem?

    /// Latest color we want on the strip, and what we last wrote. Writes are coalesced so dragging
    /// the color wheel never floods the radio: only the newest color is sent when the link is ready.
    private var desired: RGB?
    private var lastSent: RGB?
    private var writeInFlight = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func connect() {
        wantsConnection = true
        guard central.state == .poweredOn else { return } // resumes in centralManagerDidUpdateState
        if peripheral != nil, state == .connected || state == .connecting { return }

        if let known = central.retrievePeripherals(withIdentifiers: [Self.deviceID]).first {
            attach(known)
        } else {
            state = .scanning
            central.scanForPeripherals(withServices: nil)
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.state == .scanning else { return }
                self.central.stopScan()
                self.state = .notFound
            }
            scanTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
        }
    }

    func disconnect() {
        wantsConnection = false
        scanTimeout?.cancel()
        central.stopScan()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        characteristic = nil
        state = .idle
    }

    func send(_ color: RGB) {
        desired = color
        flush()
    }

    private func attach(_ p: CBPeripheral) {
        scanTimeout?.cancel()
        central.stopScan()
        peripheral = p
        p.delegate = self
        state = .connecting
        central.connect(p)
    }

    private func flush() {
        guard let p = peripheral, let c = characteristic, let color = desired, color != lastSent else { return }
        let packet = Data([0x7E, 0x00, 0x05, 0x03, color.r, color.g, color.b, 0x00, 0xEF])

        if c.properties.contains(.writeWithoutResponse) {
            guard p.canSendWriteWithoutResponse else { return } // resumes in peripheralIsReady
            p.writeValue(packet, for: c, type: .withoutResponse)
        } else {
            guard !writeInFlight else { return } // resumes in didWriteValueFor
            writeInFlight = true
            p.writeValue(packet, for: c, type: .withResponse)
        }
        lastSent = color
    }

    private func linkLost() {
        characteristic = nil
        lastSent = nil
        writeInFlight = false
        if wantsConnection, let peripheral {
            state = .connecting
            central.connect(peripheral) // CoreBluetooth waits until the strip is reachable again
        } else {
            state = .idle
        }
    }
}

extension LEDController: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if wantsConnection { connect() }
        case .unauthorized:
            state = .unauthorized
        default:
            characteristic = nil
            peripheral = nil
            state = .bluetoothOff
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if peripheral.identifier == Self.deviceID { attach(peripheral) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        linkLost()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        linkLost()
    }
}

extension LEDController: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics([Self.charUUID], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard characteristic == nil,
              let c = service.characteristics?.first(where: { $0.uuid == Self.charUUID }) else { return }
        characteristic = c
        lastSent = nil
        state = .connected
        flush() // push the current color as soon as we're connected
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        flush()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        writeInFlight = false
        flush()
    }
}
