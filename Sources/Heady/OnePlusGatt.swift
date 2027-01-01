import CoreBluetooth
import Foundation
import HeadyKit

/// A second path for models that expose the HeyMelody service over GATT.
/// Only use an already connected, uniquely named peripheral. No background scan.
@MainActor final class OnePlusGatt: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let service = CBUUID(string: ControlService.onePlus.identifiers[0])
    private let output = CBUUID(string: "0100079A-D102-11E1-9B23-00025B00A5A5")
    private let input = CBUUID(string: "0200079A-D102-11E1-9B23-00025B00A5A5")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var outbound: [Data] = []
    private var deadline: Task<Void,Never>?
    private let name: String
    var onOpen: (() -> Void)?
    var onBytes: (([UInt8]) -> Void)?
    var onError: (() -> Void)?

    init(name: String) { self.name = name }

    func start() {
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey:false])
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.onError?() }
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
        outbound = []
    }

    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager === central, peripheral == nil, manager.state == .poweredOn, !name.isEmpty else { return }
        let peers = manager.retrieveConnectedPeripherals(withServices: [service]).filter { $0.name == name }
        guard peers.count == 1, let peer = peers.first else { onError?(); return }
        peripheral = peer
        peer.delegate = self
        manager.connect(peer)
    }
    func centralManager(_ manager: CBCentralManager, didConnect peer: CBPeripheral) {
        if peer === peripheral { peer.discoverServices([service]) }
    }
    func centralManager(_ manager: CBCentralManager, didFailToConnect peer: CBPeripheral, error: Error?) {
        if peer === peripheral { onError?() }
    }
    func centralManager(_ manager: CBCentralManager, didDisconnectPeripheral peer: CBPeripheral, error: Error?) {
        if peer === peripheral { onError?() }
    }
    func peripheral(_ peer: CBPeripheral, didDiscoverServices error: Error?) {
        guard peer === peripheral else { return }
        guard error == nil, let item = peer.services?.first(where: { $0.uuid == service }) else { onError?(); return }
        peer.discoverCharacteristics([output,input], for: item)
    }
    func peripheral(_ peer: CBPeripheral, didDiscoverCharacteristicsFor item: CBService, error: Error?) {
        guard peer === peripheral else { return }
        guard error == nil, let chars = item.characteristics,
              let tx = chars.first(where: { $0.uuid == output && $0.properties.contains(.writeWithoutResponse) }),
              let rx = chars.first(where: { $0.uuid == input }) else { onError?(); return }
        characteristic = tx
        peer.setNotifyValue(true, for: rx)
    }
    func peripheral(_ peer: CBPeripheral, didUpdateNotificationStateFor item: CBCharacteristic, error: Error?) {
        guard peer === peripheral, item.uuid == input else { return }
        guard error == nil, item.isNotifying else { onError?(); return }
        deadline?.cancel()
        onOpen?()
    }
    func peripheral(_ peer: CBPeripheral, didUpdateValueFor item: CBCharacteristic, error: Error?) {
        guard peer === peripheral, item.uuid == input, error == nil, let data = item.value else { return }
        onBytes?(Array(data))
    }

    func write(_ bytes: [UInt8]) {
        guard let peripheral, characteristic != nil else { return }
        let size = peripheral.maximumWriteValueLength(for: .withoutResponse)
        guard size > 0 else { onError?(); return }
        for offset in stride(from: 0, to: bytes.count, by: size) {
            outbound.append(Data(bytes[offset...].prefix(size)))
        }
        flush()
    }
    func peripheralIsReady(toSendWriteWithoutResponse peer: CBPeripheral) {
        if peer === peripheral { flush() }
    }
    private func flush() {
        guard let peripheral, let characteristic else { return }
        while !outbound.isEmpty && peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(outbound.removeFirst(), for: characteristic, type: .withoutResponse)
        }
    }
}
