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
    case galaxy(Galaxy), nothing(Nothing), onePlus(OnePlus), noise, generic

    public static func identify(_ name: String) -> Profile? {
        let key = modelKey(name)
        let alias = name.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: "'s ").last ?? name
        let short = modelKey(alias)
        if short.hasPrefix("noise") || key.contains("masterbuds") || key.contains("altbuds") {
            return .noise
        }
        if key.contains("oneplus") || key.contains("nordbuds") || key.contains("1+buds") || key.contains("1+nord") {
            let base = name.split(separator: "(", maxSplits: 1).first.map(String.init) ?? name
            let product = base.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" }
                .replacingOccurrences(of: "1+", with: "oneplus")
            if let nord = product.range(of: "nordbuds") {
                return .onePlus(OnePlus.named("oneplus" + product[nord.lowerBound...]))
            }
            if product.contains("buds") { return .onePlus(OnePlus.named(product)) }
        }
        if let galaxy = Galaxy.match(key, samsung: false) { return .galaxy(galaxy) }
        if key.contains("galaxybuds") || key.contains("samsungbuds") { return .generic }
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
        if key.contains("nothingheadphone") || ["headphone1", "headphonea", "headphone1pro"].contains(short) {
            return .nothing(.headphone)
        }
        if key.contains("neckbandpro") { return .nothing(.neckband) }
        if key.contains("nothingear") || ["ear1","ear2","ear3","ear3a","eara","earopen","earstick"].contains(short) {
            if key.contains("ear1") { return .nothing(.earOne) }
            if key.contains("open") { return .nothing(.earOpen) }
            if key.contains("stick") { return .nothing(.earStick) }
            return .nothing(.ear)
        }
        // Unbranded aliases must also advertise Nothing's private service before we write.
        if short == "budspro" { return .nothing(.cmfPro) }
        if ["buds","buds2","buds2plus","budspro2"].contains(short) { return .nothing(.cmfBuds) }
        if short == "buds2a" { return .nothing(.cmf2a) }
        return nil
    }

    public var services: [String] {
        let legacy = "00001102-0000-1000-8000-00805f9b34fd"
        let serial = "00001101-0000-1000-8000-00805f9b34fb"
        let modern = ControlService.samsung.identifiers[0]
        let alternate = ControlService.samsung.identifiers[1]
        switch self {
        case .onePlus(.nord2), .onePlus(.nord2r), .onePlus(.z2):
            return Array(ControlService.onePlus.identifiers.reversed()) + [serial]
        case .onePlus: return ControlService.onePlus.identifiers + [serial]
        case .nothing: return ControlService.nothing.identifiers
        case .galaxy(.original): return [legacy, serial, modern, alternate]
        case .galaxy(.plus), .galaxy(.live), .galaxy(.pro): return [serial, modern, alternate, legacy]
        case .galaxy: return [modern, serial, alternate, legacy]
        case .noise, .generic: return ["df21fe2c-2515-4fdb-8886-f12c4d67927c"]
        }
    }

    public var batteryOnly: Bool { self == .noise || self == .generic }
    public var isGalaxy: Bool { if case .galaxy = self { return true }; return false }
    public var isOnePlus: Bool { if case .onePlus = self { return true }; return false }
    public var single: Bool {
        switch self {
        case .nothing(.headphone), .nothing(.headphonePro), .nothing(.cmfHeadphone), .nothing(.neckband): return true
        default: return false
        }
    }
    public var modes: [Mode] {
        switch self {
        case .onePlus(let kind): return kind.modes
        case .noise, .generic, .nothing(.earOpen), .nothing(.clip): return []
        case .galaxy(.original), .galaxy(.plus): return [.off, .ambient]
        case .galaxy(.live), .galaxy(.three), .nothing(.earStick): return [.off, .anc]
        case .galaxy(.threePro), .galaxy(.fourPro), .galaxy(.four): return [.off, .ambient, .anc, .adaptive]
        default: return [.off, .ambient, .anc]
        }
    }
    public var presets: [Preset] {
        switch self {
        case .onePlus(let kind): return kind.presets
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
        if isOnePlus { return "Tap controls" }
        return single ? "Shortcut button" : "Touch controls"
    }
    public var mapsGestures: Bool {
        switch self {
        case .onePlus(let kind): return kind.supportsTaps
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
