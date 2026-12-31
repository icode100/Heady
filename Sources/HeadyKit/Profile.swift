import Foundation

public enum Mode: UInt8, CaseIterable, Sendable {
    case off, anc, ambient, adaptive
    public var name: String {
        switch self {
        case .off: return "Off"
        case .anc: return "ANC"
        case .ambient: return "Ambient"
        case .adaptive: return "Adaptive"
        }
    }
}

public struct Preset: Identifiable, Equatable, Sendable {
    public let id: UInt8
    public let name: String
    init(_ id: UInt8, _ name: String) { self.id = id; self.name = name }
}

public enum Galaxy: String, CaseIterable, Sendable {
    case original = "Buds", plus = "Buds+", live = "Buds Live", pro = "Buds Pro"
    case two = "Buds2", twoPro = "Buds2 Pro", fe = "Buds FE", core = "Buds Core"
    case three = "Buds3", threePro = "Buds3 Pro", threeFE = "Buds3 FE"
    case four = "Buds4", fourPro = "Buds4 Pro"

    var fourthGen: Bool { self == .four || self == .fourPro }
    func gestureBits(revision: UInt8) -> [Int] {
        switch self {
        case .original, .plus, .live, .pro: return []
        case .two where revision < 4: return []
        case .two where revision < 7, .twoPro where revision < 1: return [3, 2, 1, 0]
        case .four, .fourPro: return [3, 2, 1, 0, 4, 5, 6]
        default: return [3, 2, 1, 0, 4, 5]
        }
    }
}

public enum Nothing: Sendable {
    case ear, earOne, earOpen, earStick, headphone, headphonePro, neckband
    case cmfPro, cmfBuds, cmfPlus, cmf2a, cmfHeadphone, clip

    var listening: Bool { [.cmfBuds, .cmfPlus, .cmf2a, .cmfHeadphone, .clip].contains(self) }
    var eqQuery: UInt16 { listening ? 0xc050 : 0xc01f }

    func accepts(_ g: Gesture) -> Bool {
        // Only change slots with a documented "No action" choice.
        switch self {
        case .cmfBuds, .cmfPlus, .cmf2a, .clip:
            return (g.side == 2 || g.side == 3) && g.group == 1 && [2,3,7,9].contains(g.kind)
        case .cmfHeadphone, .headphone, .headphonePro:
            return g.side == 6 && g.group == 10 && [1,7].contains(g.kind)
        default: return false
        }
    }
}

public enum Profile: Equatable, Sendable {
    case galaxy(Galaxy), nothing(Nothing), noise, generic

    public static func identify(_ name: String) -> Profile? {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" }
        if key.hasPrefix("noise") || key.hasPrefix("masterbuds") || key.hasPrefix("altbuds") {
            return .noise
        }
        if key.hasPrefix("budscore") { return .galaxy(.core) }
        if key.contains("galaxybuds") || key.hasPrefix("samsungbuds") {
            let normalized = key.replacingOccurrences(of: "budsplus", with: "buds+")
            for model in Galaxy.allCases.reversed() {
                let token = model.rawValue.lowercased().replacingOccurrences(of: " ", with: "")
                if normalized.contains(token) {
                    if model == .original, let end = normalized.range(of: "buds")?.upperBound,
                       normalized[end...].first?.isNumber == true, !name.contains("(") { return .generic }
                    return .galaxy(model)
                }
            }
        }
        if key.contains("cmf") || key.contains("bynothing") {
            if key.contains("headphone") { return .nothing(.cmfHeadphone) }
            if key.contains("neckband") { return .nothing(.neckband) }
            if key.contains("clip") { return .nothing(.clip) }
            if key.contains("buds2plus") { return .nothing(.cmfPlus) }
            if key.contains("buds2a") { return .nothing(.cmf2a) }
            if key.contains("budspro") && !key.contains("budspro2") { return .nothing(.cmfPro) }
            if key.contains("buds") { return .nothing(.cmfBuds) }
        }
        if key.contains("headphone1pro") || key.contains("headphones1pro") { return .nothing(.headphonePro) }
        if key.hasPrefix("nothingheadphone") || ["headphone1", "headphonea", "headphone1pro"].contains(key) {
            return .nothing(.headphone)
        }
        if key.contains("neckbandpro") { return .nothing(.neckband) }
        if key.contains("nothingear") || ["ear1","ear2","ear3","ear3a","eara","earopen","earstick"].contains(key) {
            if key.contains("ear1") { return .nothing(.earOne) }
            if key.contains("open") { return .nothing(.earOpen) }
            if key.contains("stick") { return .nothing(.earStick) }
            return .nothing(.ear)
        }
        // Unbranded aliases must also advertise Nothing's private service before we write.
        if key == "budspro" { return .nothing(.cmfPro) }
        if ["buds","buds2","buds2plus","budspro2"].contains(key) { return .nothing(.cmfBuds) }
        if key == "buds2a" { return .nothing(.cmf2a) }
        return nil
    }

    public var services: [String] {
        let legacy = "00001102-0000-1000-8000-00805f9b34fd"
        let serial = "00001101-0000-1000-8000-00805f9b34fb"
        let modern = "2e73a4ad-332d-41fc-90e2-16bef06523f2"
        let alternate = "f8620674-a1ed-41ab-a8b9-de9ad655729d"
        switch self {
        case .nothing: return ["aeac4a03-dff5-498f-843a-34487cf133eb"]
        case .galaxy(.original): return [legacy, serial]
        case .galaxy(.plus), .galaxy(.live), .galaxy(.pro): return [serial, modern, alternate]
        case .galaxy: return [modern, alternate, serial]
        case .noise, .generic: return ["df21fe2c-2515-4fdb-8886-f12c4d67927c"]
        }
    }

    public var batteryOnly: Bool { self == .noise || self == .generic }
    public var single: Bool {
        switch self {
        case .nothing(.headphone), .nothing(.headphonePro), .nothing(.cmfHeadphone), .nothing(.neckband): return true
        default: return false
        }
    }
    public var modes: [Mode] {
        switch self {
        case .noise, .generic, .nothing(.earOpen), .nothing(.clip): return []
        case .galaxy(.original), .galaxy(.plus): return [.off, .ambient]
        case .galaxy(.live), .galaxy(.three), .nothing(.earStick): return [.off, .anc]
        case .galaxy(.threePro), .galaxy(.fourPro), .galaxy(.four): return [.off, .ambient, .anc, .adaptive]
        default: return [.off, .ambient, .anc]
        }
    }
    public var presets: [Preset] {
        switch self {
        case .galaxy: return [Preset(0,"Normal"), Preset(1,"Bass boost"), Preset(2,"Soft"),
                               Preset(3,"Dynamic"), Preset(4,"Clear"), Preset(5,"Treble boost")]
        case .nothing(let kind) where kind.listening:
            let dirac = ([.clip, .cmfPlus, .cmfHeadphone].contains(kind)) ? [] : [Preset(kind == .cmf2a ? 7 : 0,"Dirac")]
            return dirac + [Preset(3,"Pop"), Preset(1,"Rock"), Preset(5,"Classical"),
                            Preset(2,"Electronic"), Preset(4,"Vocals")]
        case .nothing(.headphonePro): return [Preset(0,"Balanced"), Preset(3,"More bass"), Preset(2,"More treble"), Preset(1,"Vocals"), Preset(7,"More detail")]
        case .nothing: return [Preset(0,"Balanced"), Preset(3,"More bass"), Preset(2,"More treble"), Preset(1,"Voice")]
        default: return []
        }
    }
    public var touchName: String {
        single ? "Shortcut button" : "Touch controls"
    }
    public var mapsGestures: Bool {
        switch self {
        case .nothing(.headphone), .nothing(.headphonePro), .nothing(.cmfBuds), .nothing(.cmfPlus), .nothing(.cmf2a), .nothing(.cmfHeadphone), .nothing(.clip): return true
        default: return false
        }
    }
}

public struct Charge: Equatable, Sendable {
    public let percent: Int
    public let charging: Bool
    public init?(_ percent: Int, charging: Bool = false) {
        guard (0...100).contains(percent) else { return nil }
        self.percent = percent
        self.charging = charging
    }
    init?(packed: UInt8) { self.init(Int(packed & 127), charging: packed & 128 != 0) }
}

public struct Battery: Equatable, Sendable {
    public var left, right, box, device: Charge?
    public init(left: Charge? = nil, right: Charge? = nil, box: Charge? = nil, device: Charge? = nil) {
        self.left = left; self.right = right; self.box = box; self.device = device
    }
    public var minimum: Int? { [left, right].compactMap { $0?.percent }.min() ?? device?.percent }
    public var empty: Bool { minimum == nil && box == nil }
}

public struct Gesture: Equatable, Codable, Sendable {
    public let side, group, kind, action: UInt8
    func matches(_ g: Gesture) -> Bool { side == g.side && group == g.group && kind == g.kind }
}
