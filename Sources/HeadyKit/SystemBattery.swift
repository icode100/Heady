import Foundation

public enum SystemBattery {
    public static func read(_ json: Data, address: String, name: String) -> Battery {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let nodes = object["SPBluetoothDataType"] as? [[String: Any]] else { return Battery() }
        let normalized = { (s: String) in s.uppercased().filter(\.isHexDigit) }
        var matches = [Battery]()
        for node in nodes {
            for row in node["device_connected"] as? [[String: Any]] ?? [] {
                for (key, value) in row {
                    guard let info = value as? [String: Any] else { continue }
                    if let mac = info["device_address"] as? String, !address.isEmpty {
                        guard normalized(mac) == normalized(address) else { continue }
                    } else if key != name { continue }
                    func level(_ key: String) -> Charge? {
                        guard let raw = info["device_batteryLevel\(key)"] else { return nil }
                        let number = String(describing: raw).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "%")))
                        return Int(number).flatMap { Charge($0) }
                    }
                    matches.append(Battery(left: level("Left"), right: level("Right"), box: level("Case"),
                                           device: level("Main") ?? level("") ?? level("Combined")))
                }
            }
        }
        return matches.count == 1 ? matches[0] : Battery()
    }
}
