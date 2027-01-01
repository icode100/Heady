import Foundation

public struct Status: Equatable {
    public var battery = Battery()
    public var mode: Mode?
    public var preset: UInt8?
    public var touch: Bool?
    public var lowLatency: Bool?
    public var advanced = false
    public var flat = false
    var buds3Bold = false
    public init() {}
}

public enum Change: Equatable {
    case mode(Mode), preset(UInt8), touch(Bool), latency(Bool)
    public func confirmed(by s: Status) -> Bool {
        switch self {
        case .mode(let m): return s.mode == m
        case .preset(let p): return s.preset == p && !s.advanced
        case .touch(let b): return s.touch == b
        case .latency(let b): return s.lowLatency == b
        }
    }
}

public struct Session {
    public private(set) var profile: Profile
    public private(set) var status = Status()
    public private(set) var gestures = [Gesture]()
    private var flags: UInt8 = 0
    private var revision: UInt8 = 0
    private var quickLaunch: UInt8?
    private var ancStrength: UInt8 = 1
    private var onePlus = OnePlusState()
    public private(set) var galaxyBasic = false
    public private(set) var galaxyExtended = false
    public var presets: [Preset] {
        if profile == .onePlus(.three) && status.buds3Bold { return profile.presets + [Preset(3,"Bold")] }
        return profile.presets
    }

    public var needsGalaxySettings: Bool {
        profile.isGalaxy && (!galaxyExtended || status.mode == nil || status.preset == nil || status.touch == nil)
    }
    public var needsOnePlusSettings: Bool {
        guard case .onePlus(let model) = profile else { return false }
        return !onePlus.identified ||
            (onePlus.supports(8) && !model.modes.isEmpty && status.mode == nil) ||
            (onePlus.supports(10) && !model.presets.isEmpty && status.preset == nil) ||
            (onePlus.supports(3) && model.supportsTaps && status.touch == nil)
    }

    // A valid basic status proves this is the Samsung control channel. The Core
    // mode and EQ writes are self-contained. Touch always needs the full flags.
    public var canSetGalaxyDefaults: Bool {
        galaxyBasic && (profile == .galaxy(.core) || profile == .galaxy(.fe))
    }

    public init(_ profile: Profile) { self.profile = profile }

    public var handshake: [Packet] {
        if case .galaxy = profile {
            return [Packet(81,[0]), Packet(136,[1,1,0,1])] + queries
        }
        if profile.isOnePlus { return [Packet(0x0100), Packet(0x0103), Packet(0x0200), Packet(0x0106)] }
        return queries
    }

    public var queries: [Packet] {
        switch profile {
        case .galaxy: return [Packet(97)]
        case .onePlus(let kind): return onePlus.identified ? onePlus.reads(kind) : handshake
        case .nothing(let kind):
            var list = [Packet(0xc007), Packet(kind.eqQuery)]
            if !profile.modes.isEmpty { list.append(Packet(0xc01e)) }
            if profile.mapsGestures { list.append(Packet(0xc018)) }
            if [.ear,.headphone,.headphonePro,.earStick,.earOpen].contains(kind) { list.append(Packet(0xc04c)) }
            if kind == .headphonePro { list.append(Packet(0xc068)) }
            list.append(Packet(0xc041))
            return list
        default: return []
        }
    }

    public func writes(_ change: Change, restoring saved: [Gesture] = []) -> [Packet] {
        if case .mode(let m) = change, !profile.modes.contains(m) || (status.mode == nil && !canSetGalaxyDefaults) { return [] }
        if case .preset(let p) = change, !presets.contains(where: { $0.id == p }) || (status.preset == nil && !canSetGalaxyDefaults) { return [] }
        switch profile {
        case .onePlus(let kind):
            return onePlus.writes(change, model: kind, gestures: gestures, saved: saved)
        case .galaxy(let model):
            switch change {
            case .mode(let m):
                switch model {
                case .original, .plus: return [Packet(128, [m == .ambient ? 1 : 0])]
                case .live: return [Packet(152, [m == .anc ? 1 : 0])]
                default: return [Packet(120, [m.rawValue])]
                }
            case .preset(let p):
                let bytes: [UInt8] = model == .original ? [p == 0 ? 0 : 1, max(1,p)+4] : [p]
                return [Packet(134, bytes)]
            case .touch(let on):
                guard status.touch != nil else { return [] }
                let bits = model.gestureBits(revision: revision)
                if bits.isEmpty { return [Packet(144, [on ? 0 : 1])] }
                if model.fourthGen {
                    guard let quickLaunch else { return [] }
                    return [Packet(144, [1] + [UInt8](repeating: on ? 1 : 0, count: 7) + [quickLaunch, 1])]
                }
                // Keep individual tap and call preferences when flipping the master bit.
                let individual = bits.map { (flags >> $0) & 1 }
                return [Packet(144, [on ? 1 : 0] + individual)]
            default: return []
            }
        case .nothing(let kind):
            switch change {
            case .mode(let m):
                guard !status.flat || m != .ambient else { return [] }
                let value: UInt8 = m == .off ? 5 : m == .ambient ? 7 : ancStrength
                return [Packet(0xf00f, [1,value,0])]
            case .preset(let p):
                guard !status.flat else { return [] }
                let disableAdvanced = status.advanced ? [Packet(0xf04f,[0,0])] : []
                return disableAdvanced + [Packet(kind.listening ? 0xf01d : 0xf010, [p,0])]
            case .touch(let on):
                return gestures.compactMap { g in
                    let old = saved.first { g.matches($0) }
                    guard let action = on ? old?.action : 1, action != g.action else { return nil }
                    return Packet(0xf003, [1, g.side, g.group, g.kind, action])
                }
            case .latency(let on):
                return status.lowLatency == nil ? [] : [Packet(0xf040, [on ? 1 : 2, 0])]
            }
        default: return []
        }
    }

    @discardableResult
    public mutating func receive(_ packet: Packet) -> [Packet] {
        let b = packet.data
        switch profile {
        case .onePlus:
            return onePlus.receive(packet, profile: &profile, status: &status, gestures: &gestures)
        case .galaxy(let model): return galaxy(packet.code, b, model)
        case .nothing(let kind): nothing(packet.code | 0x8000, b, kind)
        case .noise, .generic:
            guard packet.code == 0x303 else { break }
            if b.count == 3 {
                status.battery = Battery(left: Charge(packed: b[0]), right: Charge(packed: b[1]), box: Charge(packed: b[2]))
            } else if b.count == 1 { status.battery = Battery(device: Charge(packed: b[0])) }
        }
        return []
    }

    private mutating func galaxy(_ code: UInt16, _ b: [UInt8], _ model: Galaxy) -> [Packet] {
        switch code {
        case 96, 97:
            let extended = code == 97
            let l = extended ? 2 : 1
            guard b.count > l+1 else { return [] }
            if !extended && b.count >= 7 { galaxyBasic = true }
            let charging: UInt8 = !extended && model != .original && b.count > 7 ? b[7] : 0
            status.battery.left = Charge(Int(b[l]), charging: charging & 16 != 0)
            status.battery.right = Charge(Int(b[l+1]), charging: charging & 4 != 0)
            if model != .original, b.count > l+5 {
                let level = Int(b[l+5])
                status.battery.box = level == 0 ? nil : Charge(level, charging: charging & 1 != 0)
            }
            guard extended, b.count >= 13 else { return [] }
            galaxyExtended = true
            revision = b[0]
            if model == .original || model == .plus {
                status.mode = b[model == .original ? 7 : 8] == 1 ? .ambient : .off
                status.preset = model == .original ? (b[10] == 0 ? 0 : b[11] % 5 + 1) : b[11]
                status.touch = b.count == 13 && model == .original ? b[12] & 0xf0 == 0 : b[12] == 0
            } else {
                status.preset = b[9]
                if let mode = Mode(rawValue: b[12]), profile.modes.contains(mode) { status.mode = mode }
                flags = b[10]
                if model.fourthGen {
                    quickLaunch = b.count > 51 ? b[51] : nil
                    status.touch = quickLaunch == nil ? nil : flags & 127 != 0
                } else {
                    status.touch = model.gestureBits(revision: revision).isEmpty ? flags == 0 : flags & 128 != 0
                }
            }
            return [Packet(81,[97,0])]
        case 119, 155, 129:
            guard let first = b.first else { break }
            if code == 119, let mode = Mode(rawValue: first), profile.modes.contains(mode) { status.mode = mode }
            if code == 155 && model == .live { status.mode = first == 1 ? .anc : .off }
            if code == 129 && (model == .plus || model == .original) { status.mode = first == 1 ? .ambient : .off }
        case 66 where b.count >= 2:
            switch b[0] {
            case 120: status.mode = Mode(rawValue: b[1])
            case 152 where model == .live: status.mode = b[1] == 1 ? .anc : .off
            case 128: status.mode = b[1] == 1 ? .ambient : .off
            case 134 where model != .original: status.preset = b[1]
            case 144 where !model.fourthGen && galaxyExtended:
                status.touch = model.gestureBits(revision: revision).isEmpty ? b[1] == 0 : b[1] == 1
            default: break
            }
        default: break
        }
        return []
    }

    private mutating func nothing(_ code: UInt16, _ b: [UInt8], _ kind: Nothing) {
        guard let first = b.first else { return }
        switch code {
        case 0xc007, 0xe001:
            guard b.count >= 1 + 2*Int(first) else { return }
            var battery = Battery()
            for index in 0..<Int(first) {
                let charge = Charge(packed: b[2+index*2])
                switch b[1+index*2] {
                case 2: battery.left = charge
                case 3: battery.right = charge
                case 4: battery.box = charge
                case 6: battery.device = charge
                default: break
                }
            }
            status.battery = battery
        case 0xc01e, 0xe003:
            for i in stride(from: 0, to: b.count-1, by: 3) {
                let value = b[i+1]
                if (1...4).contains(value) && (b[i] == 1 || b[i] == 2) { ancStrength = value }
                guard b[i] == 1 else { continue }
                switch value {
                case 1...4: status.mode = .anc
                case 5,0: status.mode = .off
                case 7,254: status.mode = .ambient
                default: break
                }
            }
        case kind.eqQuery: status.preset = first
        case 0xc068, 0xe01c: status.flat = first == 1
        case 0xc04c: status.advanced = first == 1
        case 0xc041 where first == 1 || first == 2: status.lowLatency = first == 1
        case 0xc018:
            guard b.count >= 1 + 4*Int(first) else { return }
            gestures = (0..<Int(first)).map { i in
                let j = 1+4*i
                return Gesture(side: b[j], group: b[j+1], kind: b[j+2], action: b[j+3])
            }.filter(kind.accepts)
            status.touch = gestures.isEmpty ? nil : gestures.contains { $0.action != 1 }
        default: break
        }
    }
}
