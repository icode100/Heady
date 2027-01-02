import CoreBluetooth
import Foundation
import HeadyKit
import IOBluetooth

/// A second path for models that expose the HeyMelody service over GATT.
/// Require a user-confirmed, one-to-one association before opening the service.
@MainActor final class OnePlusGatt: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let service = CBUUID(string: ControlService.onePlus.identifiers[0])
    private let output = CBUUID(string: "0100079A-D102-11E1-9B23-00025B00A5A5")
    private let input = CBUUID(string: "0200079A-D102-11E1-9B23-00025B00A5A5")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var outbound = FragmentQueue()
    private var deadline: Task<Void,Never>?
    private let name: String
    private let address: String
    private var pending: LinkConfirmation?
    private var authorized: UUID?
    static var bindings: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "onePlusLinks") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "onePlusLinks") }
    }
    var onOpen: (() -> Void)?
    var onBytes: (([UInt8]) -> Void)?
    var onConfirmation: ((LinkConfirmation) -> Void)?
    var onError: ((String?) -> Void)?

    init(device: IOBluetoothDevice) {
        name = device.name ?? ""
        address = device.addressString ?? ""
    }

    func start() {
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey:false])
        startDeadline()
    }

    private func startDeadline() {
        deadline?.cancel()
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.onError?(nil) }
        }
    }

    func stop() {
        deadline?.cancel()
        peripheral?.delegate = nil
        central?.delegate = nil
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        central = nil
        characteristic = nil
        pending = nil
        authorized = nil
        outbound = FragmentQueue()
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager === central else { return }
        guard manager.state == .poweredOn else {
            if peripheral != nil || pending != nil { onError?(nil) }
            return
        }
        if peripheral == nil && pending == nil { resolve(manager) }
    }

    func confirm(_ request: LinkConfirmation) {
        guard pending == request, let central, peripheral == nil else { return }
        pending = nil
        resolve(central, approving: request)
    }

    private func resolve(_ manager: CBCentralManager, approving request: LinkConfirmation? = nil) {
        guard manager.state == .poweredOn, !name.isEmpty else { onError?(nil); return }
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        let connected = paired.filter { $0.isConnected() && $0.name == name }.compactMap(\.addressString)
        let peers = manager.retrieveConnectedPeripherals(withServices: [service]).filter { $0.name == name }
        let match = PeripheralMatch.resolve(address: address, connected: connected,
            candidates: peers.map(\.identifier), bindings: Self.bindings)
        switch match {
        case .unavailable:
            onError?("Connect only the selected OnePlus pair, then click Refresh.")
            return
        case .conflict:
            onError?("The connected buds don’t match the saved link. Check Devices → Forget OnePlus Link before pairing again.")
            return
        case .confirm(let candidate):
            guard let request else {
                deadline?.cancel()
                pending = candidate
                onConfirmation?(candidate)
                return
            }
            guard request == candidate else { onError?("Device changed. Click Refresh and confirm again."); return }
            Self.bindings[address] = candidate.peripheral.uuidString
            authorized = candidate.peripheral
        case .trusted(let id):
            authorized = id
        }
        guard let peer = peers.first, peer.identifier == authorized else { onError?(nil); return }
        startDeadline()
        peripheral = peer
        peer.delegate = self
        manager.connect(peer)
    }
    func centralManager(_ manager: CBCentralManager, didConnect peer: CBPeripheral) {
        if peer === peripheral { peer.discoverServices([service]) }
    }
    func centralManager(_ manager: CBCentralManager, didFailToConnect peer: CBPeripheral, error: Error?) {
        if peer === peripheral { onError?(nil) }
    }
    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral peer: CBPeripheral, error: Error?) {
        if peer === peripheral { onError?(nil) }
    }
    func peripheral(_ peer: CBPeripheral, didDiscoverServices error: Error?) {
        guard peer === peripheral else { return }
        guard error == nil, let item = peer.services?.first(where: { $0.uuid == service }) else { onError?(nil); return }
        peer.discoverCharacteristics([output,input], for: item)
    }
    func peripheral(_ peer: CBPeripheral, didDiscoverCharacteristicsFor item: CBService, error: Error?) {
        guard peer === peripheral else { return }
        guard error == nil, let chars = item.characteristics,
              let tx = chars.first(where: { $0.uuid == output && $0.properties.contains(.writeWithoutResponse) }),
              let rx = chars.first(where: { $0.uuid == input }) else { onError?(nil); return }
        characteristic = tx
        peer.setNotifyValue(true, for: rx)
    }
    func peripheral(_ peer: CBPeripheral, didUpdateNotificationStateFor item: CBCharacteristic, error: Error?) {
        guard peer === peripheral, item.uuid == input else { return }
        guard error == nil, item.isNotifying else { onError?(nil); return }
        deadline?.cancel()
        onOpen?()
    }
    func peripheral(_ peer: CBPeripheral, didUpdateValueFor item: CBCharacteristic, error: Error?) {
        guard peer === peripheral, item.uuid == input, error == nil, let data = item.value else { return }
        onBytes?(Array(data))
    }

    func write(_ bytes: [UInt8]) -> Bool {
        guard let peripheral, peripheral.identifier == authorized, characteristic != nil else { return false }
        let size = peripheral.maximumWriteValueLength(for: .withoutResponse)
        guard outbound.enqueue(bytes, size: size) else { return false }
        flush()
        return true
    }
    func peripheralIsReady(toSendWriteWithoutResponse peer: CBPeripheral) {
        if peer === peripheral { flush() }
    }
    private func flush() {
        guard let peripheral, peripheral.identifier == authorized, let characteristic else { return }
        while peripheral.canSendWriteWithoutResponse, let part = outbound.next() {
            peripheral.writeValue(part, for: characteristic, type: .withoutResponse)
        }
    }
}
