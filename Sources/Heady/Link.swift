import Foundation
import HeadyKit
import IOBluetooth

/// One RFCOMM channel per selection. Let macOS own pairing and the audio connection.
@MainActor final class Link: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let device: IOBluetoothDevice
    private var frames: Frames
    private let services: [IOBluetoothSDPUUID]
    private var channel: IOBluetoothRFCOMMChannel?
    private var opening: Task<Void,Never>?
    private var writer: Task<Void,Never>?
    private var queue = [Packet]()
    private var waiting: Packet?
    private(set) var ready = false
    var onOpen: (() -> Void)?
    var onError: ((String) -> Void)?
    var onPacket: ((Packet) -> Void)?
    var onWriteTimeout: (() -> Void)?

    init(device: IOBluetoothDevice, profile: Profile) {
        self.device = device
        frames = Frames(profile)
        services = profile.services.compactMap { raw in
            guard var uuid = UUID(uuidString: raw)?.uuid else { return nil }
            return withUnsafeBytes(of: &uuid) { IOBluetoothSDPUUID(bytes: $0.baseAddress!, length: $0.count) }
        }
    }

    private func port() -> BluetoothRFCOMMChannelID? {
        for service in services {
            var id: BluetoothRFCOMMChannelID = 0
            if let record = device.getServiceRecord(for: service),
               record.getRFCOMMChannelID(&id) == kIOReturnSuccess, id > 0 { return id }
        }
        return nil
    }

    func start() {
        opening = Task { [weak self] in
            guard let self else { return }
            if port() == nil { _ = device.performSDPQuery(nil) }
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

    private func opened() {
        guard !ready, channel != nil else { return }
        ready = true
        onOpen?()
    }

    func stop() {
        ready = false
        opening?.cancel()
        writer?.cancel()
        writer = nil
        waiting = nil
        queue.removeAll()
        let old = channel
        channel = nil
        old?.setDelegate(nil)
        old?.close()
    }

    func send(_ requests: [Packet]) {
        guard ready, !requests.isEmpty else { return }
        queue.append(contentsOf: requests)
        guard writer == nil else { return }
        writer = Task { [weak self] in
            guard let self else { return }
            defer { writer = nil }
            while !queue.isEmpty && !Task.isCancelled {
                guard let channel, var encoded = frames.encode(queue.removeFirst()) else { return }
                if encoded.packet.needsAck { waiting = encoded.packet }
                let result = encoded.bytes.withUnsafeMutableBytes { ptr in
                    channel.writeSync(ptr.baseAddress!.assumingMemoryBound(to: UInt8.self), length: UInt16(ptr.count))
                }
                if result != kIOReturnSuccess {
                    onError?("Bluetooth write failed. Reconnect your headphones and retry.")
                    return
                }
                if encoded.packet.needsAck {
                    for _ in 0..<40 {
                        if waiting == nil || Task.isCancelled { break }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    if waiting != nil && !Task.isCancelled {
                        waiting = nil
                        queue.removeAll()
                        onWriteTimeout?()
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    nonisolated func rfcommChannelData(_ source: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length count: Int) {
        guard let source, let pointer, count > 0 else { return }
        let bytes = Array(UnsafeRawBufferPointer(start: pointer, count: count))
        let id = ObjectIdentifier(source)
        Task { @MainActor in
            guard let channel, ObjectIdentifier(channel) == id else { return }
            opened()
            for packet in frames.receive(bytes) {
                if let waiting, packet.acknowledges(waiting) { self.waiting = nil }
                onPacket?(packet)
            }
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
