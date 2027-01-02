import Foundation
import HeadyKit

private func updateRelease(tag: String = "0.0.1", build: String = "5", bytes: Int = 1024,
                           immutable: Bool = true, count: Int = 4, extra: [String] = []) throws -> HeadyRelease {
    let name = "Heady-\(tag)-b\(build)-macOS-arm64.zip"
    let names = Array([name, name + ".sig", "UPDATE-SHA256SUMS", "UPDATE-SHA256SUMS.sig"].prefix(count)) + extra
    let payload: [String: Any] = [
        "tag_name": tag, "author": ["login": "icode100"], "body": "New build",
        "prerelease": false, "draft": false, "immutable": immutable,
        "assets": names.map { ["name": $0, "state": "uploaded", "size": $0 == name ? bytes : 120] }
    ]
    return try HeadyRelease(data: JSONSerialization.data(withJSONObject: payload))
}

func updateChecks() throws {
    let v4 = AppBuild(version: "0.0.1", build: "4")!
    let v5 = AppBuild(version: "0.0.1", build: "5")!
    let release = try updateRelease()
    let next = try updateRelease(tag: "v0.0.2", build: "6")
    let v6 = AppBuild(version: "0.0.2", build: "6")!
    check(next.update?.build == v6 && v6 > v5, "build 5 offers v0.0.2 build 6")
    check(next.update?.filename == "Heady-v0.0.2-b6-macOS-arm64.zip", "signed v0.0.2 update name")
    check(release.update?.build == v5 && v5 > v4, "new build of the same version")
    check(v5 == AppBuild(version: "v0.0.1", build: "5") && !(v4 > v5), "no repeat update or downgrade")
    check(AppBuild(version: "0.0.2", build: "1")! > v5, "version before build")
    check(AppBuild(version: "v0", build: "99")! < v5, "reject an older version with a higher build")
    check(release.update?.urls.last?.absoluteString ==
          "https://github.com/icode100/Heady/releases/download/0.0.1/Heady-0.0.1-b5-macOS-arm64.zip", "app-only download")
    check(release.update?.urls.count == 4 && release.assetURLs.isEmpty, "independent update package")
    check((try? updateRelease(tag: "v0.0.1-build.6", build: "6").update?.build.number) == 6, "later rebuild")
    check((try? updateRelease(tag: "v0.0.1-build.6").update) == nil, "conflicting build")
    for invalid in ["", "0", "-1", "01", "5a", "5/other", "9999999999"] {
        check((try? updateRelease(build: invalid).update) == nil, "invalid package build")
        check((try? updateRelease(tag: "v0.0.1-build." + invalid)) == nil, "invalid tag build")
    }
    check((try? updateRelease(bytes: 70_000_000).update) == nil, "reject oversized update")
    check((try? updateRelease(immutable: false).update) == nil, "immutable updates only")
    check((try? updateRelease(count: 3).update) == nil, "require both update signatures")
    check((try? updateRelease(extra: ["Heady-0.0.1-b6-macOS-arm64.zip"]).update) == nil, "ambiguous updates")
}

@MainActor
func installChecks(_ update: VerifiedUpdate, expected: URL) async throws {
    // All replacement tests run on copies. Never target the user's Applications folder.
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("Heady checks \(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: root) }
    let app = root.appendingPathComponent("My Heady.app")
    try fm.copyItem(at: expected, to: app)
    let info = app.appendingPathComponent("Contents/Info.plist")
    let plist = NSMutableDictionary(contentsOf: info)!
    plist["CFBundleVersion"] = String(update.build.number - 1)
    check(plist.write(to: info, atomically: true), "prepare previous build")
    let previous = try AppBuild(at: app)
    let original = try Data(contentsOf: info)
    let key = app.appendingPathComponent("Contents/Resources/allowed_signers")
    let trusted = try Data(contentsOf: key)
    try Data("different".utf8).write(to: key)
    do {
        try await update.install(over: app, current: previous, willReplace: { fatalError("unexpected signer") },
                                 relaunch: { _ in fatalError("unexpected launch") })
        fatalError("accepted signer change")
    } catch InstallError.invalidApp { check(true, "signer pinning") }
    try trusted.write(to: key)
    do {
        try await update.install(over: app, current: previous, willReplace: { throw CancellationError() },
                                 relaunch: { _ in fatalError("cancelled update launched") })
        fatalError("ignored cancellation")
    } catch is CancellationError {
        check((try? Data(contentsOf: info)) == original, "cancellation leaves original in place")
    }
    do {
        try await update.install(over: app, current: previous, willReplace: {}, relaunch: { path in
            check((try? AppBuild(at: path)) == update.build, "replacement ready for launch")
            throw InstallError.relaunch
        })
        fatalError("ignored launch failure")
    } catch InstallError.relaunch {
        check((try? Data(contentsOf: info)) == original, "roll back after launch failure")
    }
    var launched = false
    try await update.install(over: app, current: previous, willReplace: {}, relaunch: { path in
        launched = true
        check(path.path == app.path, "relaunch in the original location")
    })
    check(launched && (try? AppBuild(at: app)) == update.build, "successful same-version replacement")
    check(fm.contentsEqual(atPath: app.path, andPath: expected.path), "updated app matches the packaged app")
    do {
        try await update.install(over: app, current: update.build, willReplace: {}, relaunch: { _ in fatalError() })
        fatalError("allowed repeat installation")
    } catch InstallError.changed { check(true, "reject reinstall") }
    let files = try fm.contentsOfDirectory(atPath: root.path)
    check(files == ["My Heady.app"], "no leftover app, ZIP or DMG")
}

func packageChecks(url: URL, tag: String, app: URL, signers: URL) async throws {
    let archive = try Data(contentsOf: url)
    let build = try AppBuild(at: app)
    let release = try updateRelease(tag: tag, build: String(build.number), bytes: archive.count)
    guard let package = release.update, package.filename == url.lastPathComponent, package.build == build
    else { fatalError("Update filename or build differs") }
    let manifest = url.deletingLastPathComponent().appendingPathComponent("UPDATE-SHA256SUMS")
    let sig = try Data(contentsOf: url.appendingPathExtension("sig"))
    let sums = try Data(contentsOf: manifest)
    let signed = try Data(contentsOf: manifest.appendingPathExtension("sig"))
    func verify(_ bytes: Data, _ signature: Data, _ signedSums: Data) throws -> VerifiedUpdate {
        try VerifiedUpdate(package: package, archive: bytes, signature: signature,
                           manifest: sums, manifestSignature: signedSums, signers: signers)
    }
    var changed = archive
    changed[0] ^= 1
    check((try? verify(changed, sig, signed)) == nil, "tampered ZIP")
    check((try? verify(archive, signed, signed)) == nil, "wrong ZIP signature")
    check((try? verify(archive, sig, sig)) == nil, "wrong update manifest signature")
    try await installChecks(verify(archive, sig, signed), expected: app)
}
