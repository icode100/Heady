import Foundation

/// Only manufacturer-specific records are evidence of the device family.
/// A standard serial port, audio or Fast Pair service tells us nothing about the model.
public enum ControlService: CaseIterable, Sendable {
    case samsung, onePlus, nothing

    public var identifiers: [String] {
        switch self {
        case .samsung: return ["2e73a4ad-332d-41fc-90e2-16bef06523f2", "f8620674-a1ed-41ab-a8b9-de9ad655729d"]
        case .onePlus: return ["0000079a-d102-11e1-9b23-00025b00a5a5","00001107-d102-11e1-9b23-00025b00a5a5"]
        case .nothing: return ["aeac4a03-dff5-498f-843a-34487cf133eb"]
        }
    }
}

private extension String {
    var modelKey: String {
        lowercased().replacingOccurrences(of: #"\s*\([0-9a-f]{2,6}\)\s*$"#, with: "", options: .regularExpression)
            .filter { $0.isLetter || $0.isNumber || $0 == "+" }
    }
}

extension Galaxy {
    static let models: [String: Galaxy] = [
        "smr170": .original, "smr175": .plus, "smr180": .live, "smr190": .pro,
        "smr177": .two, "smr510": .twoPro, "smr400": .fe, "smr410": .core,
        "smr530": .three, "smr630": .threePro, "smr420": .threeFE, "smr540": .four, "smr640": .fourPro
    ]

    static func match(_ key: String, samsung: Bool) -> Galaxy? {
        if let code = models.first(where: { key.contains($0.key) }) { return code.value }
        let clean = key.replacingOccurrences(of: "budsplus", with: "buds+")
            .replacingOccurrences(of: "galaxybudcore", with: "galaxybudscore")
        let branded = samsung || clean.contains("galaxybuds") || clean.contains("samsungbuds")
        for model in allCases.reversed() {
            let token = model.rawValue.lowercased().replacingOccurrences(of: " ", with: "")
            guard let end = clean.range(of: token, options: .backwards)?.upperBound else { continue }
            if clean[end...].first?.isNumber == true { continue }
            if branded || [.core, .fe, .live, .plus, .threeFE].contains(model) { return model }
        }
        return nil
    }
}

extension Profile {
    static func modelKey(_ name: String) -> String { name.modelKey }
    public static let modelGroups: [(String,[String])] = [
        ("Samsung", Galaxy.allCases.map { "Galaxy " + $0.rawValue }),
        ("OnePlus", ["OnePlus Buds 3", "OnePlus Buds Pro 3", "OnePlus Buds 4", "OnePlus Buds Pro 4",
                      "OnePlus Nord Buds", "OnePlus Nord Buds 2", "OnePlus Nord Buds 2r", "OnePlus Nord Buds 3",
                      "OnePlus Nord Buds 3 Pro", "OnePlus Nord Buds 3r", "OnePlus Nord Buds 4", "OnePlus Nord Buds 4 Pro",
                      "OnePlus Buds Pro", "OnePlus Buds Pro 2", "OnePlus Buds Pro 2R", "OnePlus Buds Z2"]),
        ("CMF", ["CMF Headphone Pro", "CMF Buds", "CMF Buds Pro", "CMF Buds Pro 2", "CMF Buds 2", "CMF Buds 2a",
                 "CMF Buds 2 Plus", "CMF Neckband Pro"]),
        ("Nothing", ["Nothing Ear", "Nothing Ear (1)", "Nothing Ear (open)", "Nothing Ear (stick)", "Nothing Headphone (1)",
                     "Nothing Headphone (1) Pro", "Nothing Ear (a)"]),
        ("Noise", ["Noise ALT Buds", "Noise Master Buds", "Noise Master Buds Open"])
    ]

    public var family: ControlService? {
        switch self {
        case .onePlus: return .onePlus
        case .galaxy: return .samsung
        case .nothing: return .nothing
        default: return nil
        }
    }

    /// Use the saved model for this particular paired device only. A conflicting
    /// private service takes precedence over the name and prevents wrong writes.
    public static func resolve(_ name: String, service: ControlService?, override: String? = nil) -> Profile? {
        let chosen = override.flatMap { identify($0) }
        let key = name.modelKey
        let detected = identify(name)
        if let chosen, service == nil || chosen.family == service { return chosen }
        guard let service else { return detected }
        if detected?.family == service { return detected }
        switch service {
        case .onePlus:
            if key.contains("realme") || key.contains("oppo") || key.contains("enco") { return .generic }
            if key.hasSuffix("buds2r") { return .onePlus(.nord2r) }
            if key.hasSuffix("buds3r") { return .onePlus(.nord3r) }
            return .onePlus(.unknown)
        case .samsung: return Galaxy.match(key, samsung: true).map { .galaxy($0) } ?? .generic
        case .nothing: return identify("Nothing " + name).flatMap { $0.family == .nothing ? $0 : nil } ?? .generic
        }
    }
}
