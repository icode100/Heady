import Foundation

/// HeyMelody product codes, shared across units of the same model.
/// These are not Bluetooth addresses. Unknown products get battery reads only.
public enum OnePlus: UInt32, CaseIterable, Sendable {
    case unknown = 0
    case pro = 0x060c14, z2 = 0x061014, nord = 0x061414, budsN = 0x061814
    case pro2 = 0x062014, nord2 = 0x062414, ace = 0x062814, nord2r = 0x062c14
    case pro2Lite = 0x063014, pro2r = 0x063414, three = 0x063c14, pro3 = 0x064014
    case nord3Pro = 0x064414, budsV = 0x064814, ace2 = 0x064c14, nord3 = 0x065014
    case four = 0x065414, nord3r = 0x065854, threeV = 0x066054, ace3 = 0x066414
    case nord4Pro = 0x066814, nord4 = 0x067014, flow = 0x067414, pro4 = 0x067814

    static func named(_ key: String) -> OnePlus {
        guard let start = key.range(of: "oneplus")?.upperBound else { return .unknown }
        let suffix = String(key[start...])
        let models: [String: OnePlus] = [
            "budspro": .pro, "budsz2": .z2, "nordbuds": .nord, "budsn": .budsN,
            "budspro2": .pro2, "nordbuds2": .nord2, "budsace": .ace, "nordbuds2r": .nord2r,
            "budspro2r": .pro2r, "buds3": .three, "budspro3": .pro3, "buds3pro": .pro3,
            "nordbuds3pro": .nord3Pro, "budsv": .budsV, "budsace2": .ace2,
            "nordbuds3": .nord3, "buds4": .four, "nordbuds3r": .nord3r,
            "buds3v": .threeV, "budsace3": .ace3, "nordbuds4pro": .nord4Pro,
            "nordbuds4": .nord4, "flowbuds": .flow, "budspro4": .pro4, "buds4pro": .pro4
        ]
        return models[suffix] ?? .unknown
    }

    private enum Layout { case none, legacy, earlyPro, modern }
    private var layout: Layout {
        switch self {
        case .unknown, .nord, .budsN, .nord2r, .budsV, .nord3r, .threeV: return .none
        case .ace, .ace2, .nord2, .nord3: return .legacy
        case .pro, .z2: return .earlyPro
        default: return .modern
        }
    }

    var supportsTaps: Bool { self != .unknown && self != .pro }
    var modes: [Mode] {
        if layout == .none { return [] }
        return self == .four || self == .pro4 ? [.off, .ambient, .anc, .adaptive] : [.off, .ambient, .anc]
    }

    var presets: [Preset] {
        func basic(_ balanced: UInt8, _ voice: UInt8, _ bass: UInt8) -> [Preset] {
            [Preset(balanced, "Balanced"), Preset(voice, "Serenade"), Preset(bass, "Bass")]
        }
        switch self {
        case .unknown: return []
        case .pro3, .pro4:
            return [Preset(0,"Balanced"), Preset(1,"Bold"), Preset(2,"Serenade"), Preset(3,"Bass")]
        case .four, .nord4: return basic(0,1,2)
        case .nord3Pro, .nord3, .ace2: return basic(3,4,5)
        case .nord2: return basic(0,3,1) + [Preset(2,"Bold")]
        case .ace: return [Preset(0,"Balanced"),Preset(2,"Bold"),Preset(1,"Bass")]
        case .nord2r, .budsV: return [Preset(0,"Balanced"),Preset(1,"Bold"),Preset(2,"Bass")]
        case .three, .nord3r, .threeV, .ace3, .nord4Pro, .flow: return basic(0,2,1)
        default: return basic(0,2,1) + [Preset(3,"Bold")]
        }
    }

    // On recent models the buds report a child setting (e.g. transparency
    // at bit 8) but accept the parent (bit 2) to restore the last strength.
    func decodeMode(_ mask: UInt16) -> Mode? {
        switch (layout, mask) {
        case (.legacy,1): return .anc
        case (.legacy,2): return .off
        case (.legacy,4), (.modern,4), (.earlyPro,2): return .ambient
        case (.earlyPro,1), (.modern,1), (.modern,8): return .off
        case (.earlyPro,4), (.earlyPro,8), (.earlyPro,16), (.modern,2), (.modern,16),
             (.modern,32), (.modern,64), (.modern,128): return .anc
        case (.modern,256), (.modern,512): return .ambient
        case (.modern,2048) where self == .four || self == .pro4: return .adaptive
        case (.modern,4096), (.modern,8192), (.modern,16384): return self == .pro4 ? .adaptive : nil
        default: return nil
        }
    }

    func modeBytes(_ mode: Mode, lastANC: UInt16?) -> [UInt8]? {
        guard modes.contains(mode) else { return nil }
        let mask: UInt16
        switch layout {
        case .none: return nil
        case .legacy: mask = mode == .anc ? 1 : mode == .off ? 2 : 4
        case .earlyPro: mask = mode == .anc ? (lastANC ?? 8) : mode == .off ? 1 : 2
        case .modern:
            switch mode {
            case .adaptive: mask = 2048
            case .anc: mask = lastANC ?? 2
            case .ambient: mask = 4
            case .off: mask = 1
            }
        }
        return [1,1,UInt8(truncatingIfNeeded: mask)] + (mask > 255 ? [UInt8(mask >> 8)] : [])
    }
}

struct OnePlusState {
    private var capabilityBits: [UInt8]?
    private var lastANC: UInt16?
    private(set) var identified = false
    private var receivedProduct = false

    func supports(_ bit: Int) -> Bool {
        guard let bytes = capabilityBits else { return true }
        return bytes.count > bit/8 && bytes[bit/8] & (1 << (bit%8)) != 0
    }

    func reads(_ model: OnePlus) -> [Packet] {
        var list = [Packet(0x0106)]
        guard identified else { return list }
        if !model.modes.isEmpty && supports(8) { list.append(Packet(0x010c, [1,1])) }
        if !model.presets.isEmpty && supports(10) { list.append(Packet(0x010f)) }
        if model.supportsTaps && supports(3) { list.append(Packet(0x0108)) }
        if model == .three && supports(0) { list.append(Packet(0x0105)) }
        return list
    }

    func writes(_ change: Change, model: OnePlus, gestures: [Gesture], saved: [Gesture]) -> [Packet] {
        guard identified else { return [] }
        switch change {
        case .mode(let m) where supports(8):
            guard let bytes = model.modeBytes(m, lastANC: lastANC) else { return [] }
            return [Packet(0x0404, bytes)]
        case .preset(let p) where supports(10): return [Packet(0x0406, [p])]
        case .touch(let on) where model.supportsTaps && supports(3):
            // Only the media taps. Never clear holds, call bindings or slide controls.
            var changes = [Packet]()
            for g in gestures {
                let old = saved.first { g.matches($0) }
                guard let action = on ? old?.action : 0, action != g.action else { continue }
                changes.append(Packet(0x0401,[1,g.side,g.group,g.kind,action]))
            }
            return changes
        default: return []
        }
    }

    mutating func receive(_ packet: Packet, profile: inout Profile, status: inout Status,
                          gestures: inout [Gesture]) -> [Packet] {
        guard case .onePlus(let model) = profile else { return [] }
        let b = packet.data
        func answer(_ data: [UInt8]) -> [Packet] {
            [Packet(packet.code | 0x8000, data, sequence: packet.sequence)]
        }
        switch packet.code {
        case 0x0500:
            let seconds = UInt32(truncatingIfNeeded: Int64(Date().timeIntervalSince1970))
            return answer([0] + (0..<4).map { UInt8(truncatingIfNeeded: seconds >> (8*$0)) })
        case 0x050c: return answer([0,1,0])
        case 0x051c: return answer([0,0,0])
        case 0x051d: return answer([1])
        case 0x8100 where b.count > 1 && b[0] == 0:
            capabilityBits = Array(b.dropFirst())
            if !supports(8) { status.mode = nil }
            if !supports(10) { status.preset = nil }
            if !supports(3) { gestures = []; status.touch = nil }
            // These two firmwares may never reply to 0103. Only allow their
            // advertised capabilities when the paired model name matched.
            if !receivedProduct && (model == .nord2r || model == .nord3r) {
                identified = true
                return Array(reads(model).dropFirst())
            }
        case 0x8103 where b.count >= 4 && b[0] == 0:
            receivedProduct = true
            let code = UInt32(b[1]) | UInt32(b[2]) << 8 | UInt32(b[3]) << 16
            let resolved = OnePlus(rawValue: code) ?? .unknown
            if resolved != model {
                profile = .onePlus(resolved)
                let battery = status.battery
                status = Status()
                status.battery = battery
                lastANC = nil
                gestures = []
            }
            identified = resolved != .unknown
            return Array(reads(resolved).dropFirst())
        case 0x8105 where model == .three && identified && b.count > 2 && b[0] == 0:
            let fields = String(decoding: b.dropFirst(2), as: UTF8.self).split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == Int(b[1])*3 else { break }
            var versions = [Int]()
            for i in stride(from: 0, to: fields.count, by: 3) {
                if (fields[i] == "1" || fields[i] == "2"), fields[i+1] == "2",
                   let version = Int(fields[i+2]), version > 0 { versions.append(version) }
            }
            status.buds3Bold = (versions.min() ?? 0) >= 119
        case 0x8200 where b.count >= 2 && b[0] == 0 && b.count == Int(b[1])+2:
            let ids = [UInt8(1),3].filter { b.dropFirst(2).contains($0) }
            guard !ids.isEmpty else { return [] }
            if supports(22) { return [Packet(0x0205, [UInt8(ids.count)] + ids)] }
            return ids.map { Packet(0x0201, [$0]) }
        case 0x8106 where b.first == 0, 0x0204 where b.first == 1:
            guard b.count >= 2, b[1] > 0, b.count == 2+2*Int(b[1]) else { break }
            var battery = packet.code == 0x8106 ? Battery() : status.battery
            for i in stride(from: 2, to: b.count, by: 2) {
                let level = b[i+1] & 127 == 0 ? nil : Charge(packed: b[i+1])
                switch b[i] {
                case 1: battery.left = level
                case 2: battery.right = level
                case 3: battery.box = level
                default: break
                }
            }
            status.battery = battery
        case 0x810c where b.first == 0, 0x0204 where b.first == 3:
            guard identified, supports(8), (4...5).contains(b.count), packet.code == 0x0204 || b[0] == 0,
                  b[1] == 1 && b[2] == 1 else { break }
            let mask = UInt16(b[3]) | (b.count == 5 ? UInt16(b[4]) << 8 : 0)
            if let mode = model.decodeMode(mask) {
                status.mode = mode
                if mode == .anc { lastANC = mask }
            }
        case 0x810f where b.count >= 2 && b[0] == 0:
            if identified && supports(10) { status.preset = b[1] }
        case 0x0504 where b.count == 1:
            if identified && supports(10) { status.preset = b[0] }
        case 0x8108 where b.count >= 2 && b[0] == 0:
            guard identified, supports(3), model.supportsTaps, b[1] > 0, b.count == 2 + 4*Int(b[1]) else { break }
            var slots = [Gesture]()
            for i in stride(from: 2, to: b.count, by: 4) {
                guard [1,2].contains(b[i]), (1...3).contains(b[i+1]), (1...3).contains(b[i+2]) else { continue }
                let entry = Gesture(side: b[i], group: b[i+1], kind: b[i+2], action: b[i+3])
                guard !slots.contains(where: { entry.matches($0) }) else { return [] }
                slots.append(entry)
            }
            gestures = slots
            status.touch = slots.isEmpty ? nil : slots.contains { $0.action != 0 }
        default: break
        }
        return []
    }
}
