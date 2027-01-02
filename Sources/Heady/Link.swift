import Foundation
import HeadyKit
import IOBluetooth

/// One control link per selection. Let macOS own pairing and the audio connection.
@MainActor final class Link: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let device: IOBluetoothDevice
    private var frames: Frames
    private let profile: Profile
    private var gatt: OnePlusGatt?
    var viaGatt: Bool { gatt != nil }
    private let services: [IOBluetoothSDPUUID]
    private var channel: IOBluetoothRFCOMMChannel?
    private var opening: Task<Void,Never>?
    private var writer: Task<Void,Never>?
    private var queue = ControlQueue()
    private(set) var overloaded = false
    private var waiting: Packet?
    private(set) var ready = false
    var onOpen: (() -> Void)?
    var onConfirmation: ((LinkConfirmation) -> Void)?
    var onError: ((String) -> Void)?
    var onPacket: ((Packet) -> Void)?
    var onWriteTimeout: (() -> Void)?

    init(device: IOBluetoothDevice, profile: Profile) {
        self.device = device
        self.profile = profile
        frames = Frames(profile)
        services = profile.services.compactMap(Self.uuid)
    }

    private static func uuid(_ value: String) -> IOBluetoothSDPUUID? {
        guard var uuid = UUID(uuidString: value)?.uuid else { return nil }
        return withUnsafeBytes(of: &uuid) { IOBluetoothSDPUUID(bytes: $0.baseAddress!, length: $0.count) }
    }

    private static let known = ControlService.allCases.map { ($0, $0.identifiers.compactMap(uuid)) }
    static func family(of device: IOBluetoothDevice) -> ControlService? {
        guard let records = device.services as? [IOBluetoothSDPServiceRecord] else { return nil }
        for (family, ids) in known {
            if records.contains(where: { record in ids.contains { record.matchesUUIDArray([$0]) } }) {
                return family
            }
        }
        return nil
    }

    private func port() -> BluetoothRFCOMMChannelID? {
        let records = device.services as? [IOBluetoothSDPServiceRecord] ?? []
        for (index, service) in services.enumerated() {
            if profile.isOnePlus && index == 2 && (profile == .onePlus(.unknown) || Self.family(of: device) != nil) { continue }
            var id: BluetoothRFCOMMChannelID = 0
            if let record = device.getServiceRecord(for: service),
               record.getRFCOMMChannelID(&id) == kIOReturnSuccess, id > 0 { return id }
            for record in records where record.matchesUUIDArray([service]) {
                if record.getRFCOMMChannelID(&id) == kIOReturnSuccess, id > 0 { return id }
            }
        }
        return nil
    }

    func start(fresh: Bool = false, useGatt: Bool = false) {
        if profile.isOnePlus && useGatt {
            let fallback = OnePlusGatt(device: device)
            gatt = fallback
            fallback.onOpen = { [weak self] in self?.opened() }
            fallback.onBytes = { [weak self] bytes in self?.consume(bytes) }
            fallback.onConfirmation = { [weak self] in self?.onConfirmation?($0) }
            fallback.onError = { [weak self] reason in
                self?.onError?(reason ?? "Couldn’t reach the OnePlus controls. Close HeyMelody, wear the buds and click Refresh.")
            }
            fallback.start()
            return
        }
        opening = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if fresh || port() == nil {
                _ = device.performSDPQuery(nil)
                try? await Task.sleep(for: .milliseconds(400))
            }
            for _ in 0..<40 {
                if Task.isCancelled { return }
                if let id = port() {
                    var result: IOBluetoothRFCOMMChannel?
                    _ = device.openRFCOMMChannelAsync(&result, withChannelID: id, delegate: self)
                    channel = result
                    for _ in 0..<100 {
                        if Task.isCancelled || ready { return }
                        if channel?.isOpen() == true { opened(); return }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    onError?("Device controls didn’t connect. Close other companion apps and retry.")
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled { onError?("No compatible control service found. Reconnect in Bluetooth Settings and retry.") }
        }
    }

    func confirm(_ request: LinkConfirmation) { gatt?.confirm(request) }

    private func opened() {
        guard !ready, channel != nil || gatt != nil else { return }
        ready = true
        onOpen?()
    }

    func stop() {
        ready = false
        gatt?.stop()
        gatt = nil
        opening?.cancel()
        writer?.cancel()
        writer = nil
        waiting = nil
        queue = ControlQueue()
        let old = channel
        channel = nil
        old?.setDelegate(nil)
        old?.close()
    }

    private func overflow() {
        overloaded = true
        stop()
        onError?("Too many pending Bluetooth messages. Controls paused. Click Refresh to reconnect and verify settings.")
    }

    func send(_ requests: [Packet], priority: Bool = false) {
        guard ready, !requests.isEmpty else { return }
        guard queue.enqueue(requests, priority: priority) else { overflow(); return }
        guard writer == nil else { return }
        writer = Task { [weak self] in
            guard let self else { return }
            defer { writer = nil }
            while !Task.isCancelled, let packet = queue.next() {
                guard var encoded = frames.encode(packet) else { return }
                if encoded.packet.needsAck { waiting = encoded.packet }
                if let gatt {
                    guard gatt.write(encoded.bytes) else { overflow(); return }
                }
                else if let channel {
                    let result = encoded.bytes.withUnsafeMutableBytes { ptr in
                        channel.writeSync(ptr.baseAddress!.assumingMemoryBound(to: UInt8.self), length: UInt16(ptr.count))
                    }
                    if result != kIOReturnSuccess {
                        onError?("Bluetooth write failed. Reconnect your headphones and retry.")
                        return
                    }
                } else { return }
                if encoded.packet.needsAck {
                    for _ in 0..<(profile.isOnePlus ? 60 : 40) {
                        if waiting == nil || Task.isCancelled { break }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    if waiting != nil && !Task.isCancelled {
                        waiting = nil
                        // Some Nord firmware stores the tap without acknowledging.
                        // Finish the queued writes and verify by reading the table.
                        if !profile.isOnePlus {
                            queue = ControlQueue()
                            onWriteTimeout?()
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(profile.isOnePlus ? 180 : 100))
            }
        }
    }

    nonisolated func rfcommChannelData(_ source: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length count: Int) {
        guard let source, let pointer, count > 0 else { return }
        let bytes = Array(UnsafeRawBufferPointer(start: pointer, count: count))
        let id = ObjectIdentifier(source)
        Task { @MainActor in
            guard let channel, ObjectIdentifier(channel) == id else { return }
            consume(bytes)
        }
    }

    private func consume(_ bytes: [UInt8]) {
        if channel != nil { opened() }
        for packet in frames.receive(bytes) {
            guard ready else { break }
            if let waiting, packet.acknowledges(waiting) { self.waiting = nil }
            onPacket?(packet)
        }
    }

    nonisolated func rfcommChannelOpenComplete(_ source: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard let source else { return }
        let id = ObjectIdentifier(source)
        Task { @MainActor in
            if let channel, ObjectIdentifier(channel) == id, error == kIOReturnSuccess || channel.isOpen() { opened() }
        }
    }

    nonisolated func rfcommChannelClosed(_ source: IOBluetoothRFCOMMChannel!) {
        guard let source else { return }
        let id = ObjectIdentifier(source)
        Task { @MainActor in
            if let channel, ObjectIdentifier(channel) == id { onError?("Control connection closed. Click Refresh to reconnect.") }
        }
    }
}
