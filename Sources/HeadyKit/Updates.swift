import CryptoKit
import Foundation
import os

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

public struct AppBuild: Equatable, Comparable, Sendable {
    public let version: ReleaseVersion
    public let number: Int
    public var label: String { "\(version.label) (build \(number))" }

    public init?(version: String, build: String) {
        guard let version = ReleaseVersion(version), let n = Int(build),
              n > 0, build.count <= 9, String(n) == build else { return nil }
        self.version = version
        number = n
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.version == rhs.version ? lhs.number < rhs.number : lhs.version < rhs.version
    }
}

public enum UpdateError: LocalizedError {
    case invalidRelease, missingInstaller, limit, verification, unavailable, rateLimit

    public var errorDescription: String? {
        switch self {
        case .invalidRelease: return "Couldn’t read a stable Heady release from GitHub."
        case .missingInstaller: return "This release has no signed installer for this Mac."
        case .limit: return "The download exceeded Heady’s size limit."
        case .verification: return "Heady couldn’t verify this download. Your app hasn’t changed."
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
    public let update: UpdatePackage?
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
              !release.draft, !release.prerelease, release.author.login == "icode100"
        else { throw UpdateError.invalidRelease }
        let components = release.tag_name.components(separatedBy: "-build.")
        guard let v = ReleaseVersion(components[0]), components.count == 1 || (components.count == 2 &&
            AppBuild(version: components[0], build: components[1]) != nil)
        else { throw UpdateError.invalidRelease }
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

        // Build numbers live in the signed filename. Notes and arbitrary download URLs are untrusted.
        let prefix = "Heady-\(release.tag_name)-b"
        let suffix = "-macOS-arm64.zip"
        let archives = files.filter { $0.name.hasPrefix(prefix) && $0.name.hasSuffix(suffix) }
        if release.immutable == true, archives.count == 1, let archive = archives.first,
           archive.size <= 64*1024*1024,
           let build = AppBuild(version: components[0],
                                build: String(archive.name.dropFirst(prefix.count).dropLast(suffix.count))),
           components.count == 1 || String(build.number) == components[1],
           [archive.name + ".sig", "UPDATE-SHA256SUMS", "UPDATE-SHA256SUMS.sig"].allSatisfy({ expected in
               files.filter { $0.name == expected && $0.size <= 16384 }.count == 1
           }) {
            update = UpdatePackage(build: build, filename: archive.name, size: archive.size, tag: release.tag_name)
        } else { update = nil }
    }

    // Never follow URLs embedded in the release description.
    public var assetURLs: [URL] {
        guard size != nil else { return [] }
        return ["SHA256SUMS","SHA256SUMS.sig",filename + ".sig",filename].map {
            Self.releases.appendingPathComponent("download/\(tag)/\($0)")
        }
    }
}

public struct UpdatePackage: Sendable, Equatable {
    public let build: AppBuild
    public let filename: String
    public let size: Int
    fileprivate let tag: String
    public var urls: [URL] {
        ["UPDATE-SHA256SUMS", "UPDATE-SHA256SUMS.sig", filename + ".sig", filename].map {
            HeadyRelease.releases.appendingPathComponent("download/\(tag)/\($0)")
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

/// One task per session. URLSession serializes delegate callbacks on its default
/// delegate queue. After resume, only that queue touches the mutable state.
private final class LimitedTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maximum: Int
    private var body = Data()
    private var failure: UpdateError?
    private var accepted = false
    private var continuation: CheckedContinuation<Data, Error>?

    init(maximum: Int) { self.maximum = maximum }

    private func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host,
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return ["github.com","api.github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"].contains(host)
    }

    func run(_ url: URL, protocolClasses: [AnyClass]?) async throws -> Data {
        guard allowed(url) else { throw UpdateError.unavailable }
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        if let protocolClasses { config.protocolClasses = protocolClasses }
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Heady-macOS", forHTTPHeaderField: "User-Agent")
        // Cancellation can race continuation setup. Publish only a started task
        // and catch any earlier cancellation immediately after registration.
        let active = OSAllocatedUnfairLock<URLSessionDataTask?>(initialState: nil)
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let task = session.dataTask(with: request)
                task.resume()
                active.withLock { $0 = task }
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: { active.withLock { $0 }?.cancel() }
        try Task.checkCancellation()
        return result
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard allowed(request.url) else {
            failure = .unavailable
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if failure == nil, !accepted, let http = response as? HTTPURLResponse, allowed(http.url) {
            switch http.statusCode {
            case 403, 429: failure = .rateLimit
            case 200 where http.expectedContentLength > Int64(maximum) ||
                (http.value(forHTTPHeaderField: "Content-Length").flatMap(UInt64.init) ?? 0) > UInt64(maximum):
                failure = .limit
            case 200: accepted = true
            default: failure = .unavailable
            }
        } else { failure = .unavailable }
        if failure != nil { dataTask.cancel() }
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, accepted else { return }
        // Enforce the real, decoded length even for missing or inaccurate headers.
        guard data.count <= maximum - body.count else {
            failure = .limit
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        if let failure { continuation.resume(throwing: failure) }
        else if let error { continuation.resume(throwing: error) }
        else if !accepted { continuation.resume(throwing: UpdateError.unavailable) }
        else { continuation.resume(returning: body) }
    }
}

public struct UpdateClient: Sendable {
    public init() {}

    package func fetch(_ url: URL, maximum: Int, protocolClasses: [AnyClass]? = nil) async throws -> Data {
        guard (1...64*1024*1024).contains(maximum) else { throw UpdateError.limit }
        return try await LimitedTransfer(maximum: maximum).run(url, protocolClasses: protocolClasses)
    }

    /// This request fetches metadata only. The separate installer action is opt-in.
    public func check() async throws -> HeadyRelease {
        try await HeadyRelease(data: fetch(HeadyRelease.latest, maximum: 1024*1024))
    }

    public func installer(for release: HeadyRelease, signers: URL) async throws -> Data {
        let urls = release.assetURLs
        guard let expected = release.size, urls.count == 4 else { throw UpdateError.missingInstaller }
        let (data, sig, manifest, signed) = try await downloadFiles(urls, expected: expected)
        try ReleaseVerifier.verify(data, name: release.filename, signature: sig,
                                   manifest: manifest, manifestSignature: signed, signers: signers)
        return data
    }

    public func download(_ package: UpdatePackage, signers: URL) async throws -> VerifiedUpdate {
        let (data, sig, manifest, signed) = try await downloadFiles(package.urls, expected: package.size)
        return try VerifiedUpdate(package: package, archive: data, signature: sig, manifest: manifest,
                                  manifestSignature: signed, signers: signers)
    }

    private func downloadFiles(_ urls: [URL], expected: Int) async throws -> (Data, Data, Data, Data) {
        let manifest = try await fetch(urls[0], maximum: 16384)
        let manifestSignature = try await fetch(urls[1], maximum: 16384)
        let signature = try await fetch(urls[2], maximum: 16384)
        let payload = try await fetch(urls[3], maximum: expected)
        guard payload.count == expected else { throw UpdateError.verification }
        return (payload, signature, manifest, manifestSignature)
    }
}
