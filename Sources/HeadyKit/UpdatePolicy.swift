import Foundation

/// The release feed is bundled with Heady. Sparkle verifies its signature and
/// the archive's signature with the same Ed25519 public key.
public enum UpdatePolicy {
    public static let feed = "https://github.com/icode100/Heady/releases/latest/download/appcast.xml"
    public static let maximum: UInt64 = 64 * 1024 * 1024

    public static func configured(_ info: [String: Any]) -> Bool {
        guard let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              info["SUSignedFeedFailureExpirationInterval"] as? Int == 0 else { return false }
        return ["SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUAllowsAutomaticUpdates",
                "SUEnableSystemProfiling", "SUSendProfileInfo"].allSatisfy { info[$0] as? Bool == false } &&
            ["SUShowReleaseNotes", "SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed"]
                .allSatisfy { info[$0] as? Bool == true }
    }

    public static func trustedArchive(_ url: URL) -> Bool {
        // The tag and filename must describe the same release, including rebuilds.
        let pattern = #"^https://github\.com/icode100/Heady/releases/download/(v?[0-9]+\.[0-9]+\.[0-9]+(?:-build\.[0-9]+)?)/Heady-\1-macOS-arm64\.dmg$"#
        return url.absoluteString.range(of: pattern, options: .regularExpression) != nil
    }

    public static func hasNotes(_ description: String?, format: String?) -> Bool {
        guard format == "plain-text", let text = description,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return text.utf8.count <= 16 * 1024
    }
}

/// Count actual transfer progress as well as the signed appcast's stated length.
public struct UpdateBudget {
    public let size: UInt64
    public private(set) var received: UInt64 = 0
    public init?(size: UInt64) {
        guard size > 0, size <= UpdatePolicy.maximum else { return nil }
        self.size = size
    }

    public mutating func accept(_ count: UInt64) -> Bool {
        guard count <= size - received else { return false }
        received += count
        return true
    }
}
