import CryptoKit
import Foundation

/// Stable releases only. v0, v0.0 and v0.0.0 all compare equal.
public struct ReleaseVersion: Comparable, Sendable {
    private let parts: [Int]
    public init?(_ source: String) {
        let body = source.hasPrefix("v") ? source.dropFirst() : source[...]
        let fields = body.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count) else { return nil }
        var numbers = [Int]()
        for field in fields {
            guard field.utf8.count <= 9, let n = Int(field), n >= 0, String(n) == field else { return nil }
            numbers.append(n)
        }
        parts = numbers + Array(repeating: 0, count: 3 - numbers.count)
    }
    public var label: String {
        parts == [0,0,0] ? "v0" : "v" + parts.map(String.init).joined(separator: ".")
    }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

public enum UpdateError: LocalizedError {
    case invalidRelease, missingInstaller, limit, verification, unavailable, rateLimit

    public var errorDescription: String? {
        switch self {
        case .invalidRelease: return "Couldn’t read a stable Heady release from GitHub."
        case .missingInstaller: return "This release has no signed installer for this Mac."
        case .limit: return "The download exceeded Heady’s size limit."
        case .verification: return "The installer didn’t pass signature verification. Nothing was saved."
        case .unavailable: return "GitHub couldn’t provide the requested file. Try again later."
        case .rateLimit: return "GitHub is limiting requests. Try again later."
        }
    }
}

public struct HeadyRelease: Sendable, Equatable {
    public static let repo = "icode100/Heady"
    public static let latest = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    public static let releases = URL(string: "https://github.com/\(repo)/releases")!
    public let version: ReleaseVersion
    public let tag: String
    public let notes: String
    public let size: Int?
    public var filename: String { "Heady-\(tag)-macOS-arm64.dmg" }
    public var page: URL { Self.releases.appendingPathComponent("tag/\(tag)") }

    private struct Payload: Decodable {
        struct Author: Decodable { let login: String }
        struct Asset: Decodable { let name: String; let size: Int; let state: String }
        let tag_name: String
        let body: String?
        let draft, prerelease: Bool
        let immutable: Bool?
        let author: Author
        let assets: [Asset]
    }

    public init(data: Data) throws {
        guard let release = try? JSONDecoder().decode(Payload.self, from: data),
              !release.draft, !release.prerelease, release.author.login == "icode100",
              let v = ReleaseVersion(release.tag_name) else { throw UpdateError.invalidRelease }
        version = v
        tag = release.tag_name
        let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        notes = body.isEmpty ? "The publisher didn’t include release notes." : body
        let name = "Heady-\(release.tag_name)-macOS-arm64.dmg"
        let files = release.assets.filter { $0.state == "uploaded" && $0.size > 0 }
        if release.immutable == true,
           let dmg = files.first(where: { $0.name == name && $0.size <= 64*1024*1024 }),
           [name + ".sig", "SHA256SUMS", "SHA256SUMS.sig"].allSatisfy({ expected in
               files.contains { $0.name == expected && $0.size <= 16384 }
           }) { size = dmg.size }
        else { size = nil }
    }

    // Never follow URLs embedded in the release description.
    public var assetURLs: [URL] {
        guard size != nil else { return [] }
        return ["SHA256SUMS","SHA256SUMS.sig",filename + ".sig",filename].map {
            Self.releases.appendingPathComponent("download/\(tag)/\($0)")
        }
    }
}

public enum ReleaseVerifier {
    // The signed manifest binds the installer bytes to the requested version and platform.
    public static func verify(_ payload: Data, name: String, signature: Data, manifest: Data,
                              manifestSignature: Data, signers: URL) throws {
        guard !payload.isEmpty, !signature.isEmpty, !manifestSignature.isEmpty,
              signature.count <= 16384, manifest.count <= 16384, manifestSignature.count <= 16384 else {
            throw UpdateError.verification
        }
        let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        guard manifest == Data("\(hash)  \(name)\n".utf8) else { throw UpdateError.verification }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("Heady-" + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        for (contents, sig) in [(manifest,manifestSignature),(payload,signature)] {
            try Task.checkCancellation()
            let file = directory.appendingPathComponent("data")
            let detached = directory.appendingPathComponent("data.sig")
            try contents.write(to: file)
            try sig.write(to: detached)
            let verifier = Process()
            verifier.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            verifier.arguments = ["-Y","verify","-f",signers.path,"-I","icode100","-n","heady-release","-s",detached.path]
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            verifier.standardInput = input
            verifier.standardOutput = FileHandle.nullDevice
            verifier.standardError = FileHandle.nullDevice
            do { try verifier.run() } catch { throw UpdateError.verification }
            verifier.waitUntilExit()
            guard verifier.terminationStatus == 0 else { throw UpdateError.verification }
        }
    }
}

public struct UpdateClient: Sendable {
    public init() {}

    private func fetch(_ url: URL, maximum: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Heady-macOS", forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https",
              let host = http.url?.host,
              ["github.com","api.github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"].contains(host)
        else { throw UpdateError.unavailable }
        if [403,429].contains(http.statusCode) { throw UpdateError.rateLimit }
        guard http.statusCode == 200 else { throw UpdateError.unavailable }
        guard let size = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maximum else {
            throw UpdateError.limit
        }
        return try Data(contentsOf: temp)
    }

    /// This request fetches metadata only. The separate installer action is opt-in.
    public func check() async throws -> HeadyRelease {
        try await HeadyRelease(data: fetch(HeadyRelease.latest, maximum: 1024*1024))
    }

    public func installer(for release: HeadyRelease, signers: URL) async throws -> Data {
        let urls = release.assetURLs
        guard let expected = release.size, urls.count == 4 else { throw UpdateError.missingInstaller }
        let manifest = try await fetch(urls[0], maximum: 16384)
        let manifestSignature = try await fetch(urls[1], maximum: 16384)
        let signature = try await fetch(urls[2], maximum: 16384)
        let payload = try await fetch(urls[3], maximum: expected)
        guard payload.count == expected else { throw UpdateError.verification }
        try ReleaseVerifier.verify(payload, name: release.filename, signature: signature,
                                    manifest: manifest, manifestSignature: manifestSignature, signers: signers)
        return payload
    }
}
