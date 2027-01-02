import Foundation

/// Admission is atomic for a whole command batch. Keep sequence-sensitive replies
/// in order, but give a waiting user command a turn after three urgent replies.
package struct ControlQueue {
    private var urgent: [Packet] = []
    private var normal: [Packet] = []
    private var burst = 0
    package private(set) var bytes = 0
    package var count: Int { urgent.count + normal.count }
    package init() {}

    package mutating func enqueue(_ packets: [Packet], priority: Bool = false) -> Bool {
        guard packets.count <= 64 - count else { return false }
        var total = bytes
        for packet in packets {
            guard packet.data.count <= 32 * 1024 - total else { return false }
            total += packet.data.count
        }
        bytes = total
        if priority { urgent.append(contentsOf: packets) }
        else { normal.append(contentsOf: packets) }
        return true
    }

    package mutating func next() -> Packet? {
        guard count > 0 else { return nil }
        let packet: Packet
        if !urgent.isEmpty && (normal.isEmpty || burst < 3) {
            burst = min(3, burst + 1)
            packet = urgent.removeFirst()
        } else {
            burst = 0
            packet = normal.removeFirst()
        }
        bytes -= packet.data.count
        return packet
    }
}

/// Core Bluetooth can stop accepting writes even when the link is ready.
package struct FragmentQueue {
    private var parts: [Data] = []
    package private(set) var bytes = 0
    package init() {}

    package mutating func enqueue(_ frame: [UInt8], size: Int) -> Bool {
        guard size > 0, !frame.isEmpty, frame.count <= 16 * 1024 - bytes,
              1 + (frame.count - 1) / size <= 128 - parts.count else { return false }
        for offset in stride(from: 0, to: frame.count, by: size) {
            parts.append(Data(frame[offset...].prefix(size)))
        }
        bytes += frame.count
        return true
    }

    package mutating func next() -> Data? {
        guard !parts.isEmpty else { return nil }
        let data = parts.removeFirst()
        bytes -= data.count
        return data
    }
}

package struct LinkConfirmation: Equatable {
    package let address: String
    package let peripheral: UUID
    package init(address: String, peripheral: UUID) {
        self.address = address
        self.peripheral = peripheral
    }
}

/// The classic Bluetooth address and Core Bluetooth UUID are different identifiers.
/// Names constrain discovery only. Never infer or replace a binding from a name.
package enum PeripheralMatch: Equatable {
    case unavailable, conflict, confirm(LinkConfirmation), trusted(UUID)

    package static func resolve(address: String, connected: [String], candidates: [UUID],
                                bindings: [String: String]) -> Self {
        guard !address.isEmpty, connected == [address], candidates.count == 1,
              let id = candidates.first else { return .unavailable }
        if bindings.contains(where: { $0.key != address && UUID(uuidString: $0.value) == id }) {
            return .conflict
        }
        if let saved = bindings[address] {
            return UUID(uuidString: saved) == id ? .trusted(id) : .conflict
        }
        return .confirm(LinkConfirmation(address: address, peripheral: id))
    }
}
