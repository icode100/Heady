import Foundation

public struct Packet: Equatable, Sendable {
    public let code: UInt16
    public let data: [UInt8]
    public let sequence: UInt8
    public init(_ code: UInt16, _ data: [UInt8] = [], sequence: UInt8 = 0) {
        self.code = code; self.data = data; self.sequence = sequence
    }
    public var needsAck: Bool { code & 0xff00 == 0xf000 || code == 0x0401 }
    public func acknowledges(_ other: Packet) -> Bool {
        other.needsAck && code == (other.code ^ 0x8000) && sequence == other.sequence
    }
}

private func checksum(_ bytes: ArraySlice<UInt8>, galaxy: Bool) -> [UInt8] {
    var crc: UInt16 = galaxy ? 0 : 0xffff
    for byte in bytes {
        if galaxy {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc << 1 ^ (crc & 0x8000 == 0 ? 0 : 0x1021) }
        } else {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = crc >> 1 ^ (crc & 1 == 0 ? 0 : 0xa001) }
        }
    }
    return littleEndian(Int(crc))
}

private func littleEndian(_ n: Int) -> [UInt8] {
    [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
}

/// RFCOMM is a stream. A callback can start mid-frame or contain several replies.
public struct Frames {
    private let profile: Profile
    private var buffer = [UInt8]()
    private var sequence: UInt8 = 0
    private var slices = [UInt8]()
    private var expectedSlice: UInt8 = 0
    public init(_ profile: Profile) { self.profile = profile }

    public mutating func encode(_ request: Packet) -> (packet: Packet, bytes: [UInt8])? {
        let n = request.data.count
        switch profile {
        case .galaxy(let model):
            guard request.code < 256, n <= (model == .original ? 252 : 1020) else { return nil }
            let body = [UInt8(request.code)] + request.data
            var bytes: [UInt8] = model == .original ? [0xfe, 0, UInt8(n+3)] : [0xfd] + littleEndian(n+3)
            bytes += body
            bytes += checksum(body[...], galaxy: true)
            bytes.append(model == .original ? 0xee : 0xdd)
            return (request, bytes)
        case .onePlus:
            guard n <= 4096 else { return nil }
            var id = request.sequence
            if request.code & 0x8000 == 0 {
                sequence = sequence >= 254 ? 1 : sequence + 1
                id = sequence
            }
            let total = 7 + n
            var bytes: [UInt8] = [0xaa]
            if total < 128 { bytes.append(UInt8(total)) }
            else { bytes += [UInt8(total & 127) | 128, UInt8(total >> 7)] }
            bytes += [0,0] + littleEndian(Int(request.code))
            bytes.append(id)
            bytes += littleEndian(n)
            bytes += request.data
            return (Packet(request.code, request.data, sequence: id), bytes)
        case .nothing:
            guard n <= 4096 else { return nil }
            sequence = sequence == 255 ? 1 : sequence+1
            var bytes: [UInt8] = [0x55, 0x60, 1]
            bytes += littleEndian(Int(request.code))
            bytes += littleEndian(n)
            bytes.append(sequence)
            bytes += request.data
            bytes += checksum(bytes[...], galaxy: false)
            return (Packet(request.code, request.data, sequence: sequence), bytes)
        case .noise, .generic: return nil // Fast Pair is strictly receive-only.
        }
    }

    public mutating func receive(_ chunk: [UInt8]) -> [Packet] {
        buffer += chunk
        var output = [Packet]()
        var i = 0
        defer { buffer.removeFirst(i) }
        while buffer.count - i >= 4 {
            let remaining = buffer.count - i
            let b = buffer[i...]
            switch profile {
            case .galaxy:
                let sync = buffer[i]
                guard [0xfe, 0xfd, 0xfc].contains(sync) else { i += 1; continue }
                let n = sync == 0xfe ? Int(buffer[i+2]) : Int(buffer[i+1]) + Int(buffer[i+2] & 3) * 256
                guard n >= 3 else { i += 1; continue }
                guard remaining >= n+4 else { return output }
                let end = i+n+1
                let footer: UInt8 = sync == 0xfe ? 0xee : (sync == 0xfd ? 0xdd : 0xcc)
                guard buffer[end+2] == footer,
                      checksum(b[i+3..<end], galaxy: true) == Array(b[end..<end+2]) else { i += 1; continue }
                output.append(Packet(UInt16(buffer[i+3]), Array(b[i+4..<end])))
                i += n+4
            case .onePlus:
                guard b[i] == 0xaa else { i += 1; continue }
                let wide = b[i+1] & 128 != 0
                let start = i + (wide ? 3 : 2)
                let length = Int(b[i+1] & 127) + (wide ? Int(b[i+2]) << 7 : 0)
                guard (4...4105).contains(length), !wide || length >= 128 else { i += 1; continue }
                guard buffer.count >= start+2 else { return output }
                let flag = b[start]
                guard [0,1,2,3,8].contains(flag), b[start+1] == 0 else { i += 1; continue }
                if flag == 0 || flag == 8 {
                    guard length >= 7 else { i += 1; continue }
                    guard buffer.count >= start+7 else { return output }
                    let size = Int(b[start+5]) + Int(b[start+6])*256
                    // Nord Buds 2 can understate the capability bitmap by 1–2
                    // bytes. Keep the strict inner length check for other commands.
                    let bitmap = b[start+2] == 0 && b[start+3] == 0x81 && size == 5 && (13...14).contains(length)
                    guard length == size+7 || (flag == 8 && length == size+9) || bitmap else { i += 1; continue }
                }
                guard buffer.count >= start+length else { return output }
                i = start+length
                let message: [UInt8]
                if (1...3).contains(flag) {
                    if flag == 1 { slices = []; expectedSlice = 0 }
                    guard flag == 1 || !slices.isEmpty, b[start+2] == expectedSlice,
                          slices.count + length - 3 <= 4101 else { slices = []; continue }
                    expectedSlice &+= 1
                    slices += b[start+3..<i]
                    guard flag == 3 else { continue }
                    message = slices
                    slices = []
                } else { message = Array(b[start+2..<i]) }
                guard message.count >= 5 else { continue }
                let command = UInt16(message[0]) | UInt16(message[1]) << 8
                var end = 5 + Int(message[3]) + Int(message[4])*256
                if command == 0x8100 && flag == 0 && end == 10 && (11...12).contains(message.count) {
                    end = message.count
                }
                guard end == message.count || (flag == 8 && end+2 == message.count), end <= 4101 else { continue }
                output.append(Packet(command, Array(message[5..<end]), sequence: message[2]))
            case .nothing:
                guard buffer[i] == 0x55 else { i += 1; continue }
                guard remaining >= 8 else { return output }
                let n = Int(buffer[i+5]) + Int(buffer[i+6])*256
                let extra = buffer[i+1] & 0x20 == 0 ? 0 : 2
                guard n <= 4096 else { i += 1; continue }
                guard remaining >= 8+n+extra else { return output }
                let end = i+8+n
                if extra != 0 && checksum(b[i..<end], galaxy: false) != Array(b[end..<end+2]) {
                    i += 1; continue
                }
                let code = UInt16(buffer[i+3]) + UInt16(buffer[i+4])*256
                output.append(Packet(code, Array(b[i+8..<end]), sequence: buffer[i+7]))
                i = end+extra
            case .noise, .generic:
                let n = Int(buffer[i+2])*256 + Int(buffer[i+3])
                guard remaining >= n+4 else { return output }
                if buffer[i] == 3 && buffer[i+1] == 3 {
                    output.append(Packet(0x303, Array(b[i+4..<i+4+n])))
                }
                i += n+4
            }
        }
        return output
    }
}
