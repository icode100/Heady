import AppKit
import Darwin
import Foundation

public enum InstallError: LocalizedError {
    case location, changed, invalidApp, swap, relaunch, recovery(URL)

    public var errorDescription: String? {
        switch self {
        case .location: return "Open Heady from a writable Applications folder, then try again."
        case .changed: return "Heady has already changed on disk. Reopen it and check again."
        case .invalidApp: return "The downloaded app didn’t match this update or failed macOS signature checks."
        case .swap: return "macOS couldn’t replace Heady in this folder. The original app is still installed."
        case .relaunch: return "macOS couldn’t open the update. Heady restored the previous build."
        case .recovery(let url): return "Heady couldn’t restart. Your previous app is saved at \(url.path)."
        }
    }
}

extension AppBuild {
    // Read the file directly. Bundle caches info dictionaries even after a swap at the same path.
    public init(at app: URL) throws {
        guard app.pathExtension == "app", !app.isSymlink,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == "app.heady.Headphones",
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleExecutable"] as? String == "Heady",
              let version = info["CFBundleShortVersionString"] as? String,
              let number = info["CFBundleVersion"] as? String,
              let build = AppBuild(version: version, build: number) else { throw InstallError.invalidApp }
        self = build
    }
}

private extension URL {
    var isSymlink: Bool { (try? resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != false }
}

public struct VerifiedUpdate: Sendable {
    public let build: AppBuild
    let archive: Data

    public init(package: UpdatePackage, archive: Data, signature: Data, manifest: Data,
                manifestSignature: Data, signers: URL) throws {
        guard archive.count == package.size else { throw UpdateError.verification }
        try ReleaseVerifier.verify(archive, name: package.filename, signature: signature,
                                   manifest: manifest, manifestSignature: manifestSignature, signers: signers)
        self.archive = archive
        build = package.build
    }

    private func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw InstallError.invalidApp }
    }

    private func validate(_ staged: URL, replacing app: URL) throws {
        let fm = FileManager.default
        guard try AppBuild(at: staged) == build,
              fm.isExecutableFile(atPath: staged.appendingPathComponent("Contents/MacOS/Heady").path),
              let entries = fm.enumerator(at: staged, includingPropertiesForKeys: [.isSymbolicLinkKey])
        else { throw InstallError.invalidApp }
        for case let entry as URL in entries where entry.isSymlink { throw InstallError.invalidApp }
        let key = "Contents/Resources/allowed_signers"
        guard try Data(contentsOf: staged.appendingPathComponent(key)) == Data(contentsOf: app.appendingPathComponent(key))
        else { throw InstallError.invalidApp }
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", staged.path])
    }

    /// Stage on the destination volume. No elevation or permanent installer service is needed.
    public func install(over app: URL, current: AppBuild,
                        willReplace: @MainActor () throws -> Void,
                        relaunch: @MainActor (URL) async throws -> Void) async throws {
        try Task.checkCancellation()
        guard build > current, try AppBuild(at: app) == current else { throw InstallError.changed }
        let fm = FileManager.default
        let parent = app.deletingLastPathComponent()
        guard !app.pathComponents.contains("AppTranslocation"), fm.isWritableFile(atPath: parent.path)
        else { throw InstallError.location }
        let work = parent.appendingPathComponent(".Heady-update-\(UUID().uuidString)", isDirectory: true)
        do { try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { throw InstallError.location }
        var keepBackup = false
        defer { if !keepBackup { try? fm.removeItem(at: work) } }

        let zip = work.appendingPathComponent("update.zip")
        let staged = work.appendingPathComponent("Heady.app", isDirectory: true)
        try archive.write(to: zip, options: .withoutOverwriting)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        try fm.removeItem(at: zip)
        try Task.checkCancellation()
        try validate(staged, replacing: app)

        // Finish the cancellable phase before the first change to the installed copy.
        try await willReplace()
        try Task.checkCancellation()
        guard try AppBuild(at: app) == current else { throw InstallError.changed }
        guard renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0 else { throw InstallError.swap }
        do {
            try await relaunch(app)
        } catch {
            guard renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
                keepBackup = true
                throw InstallError.recovery(staged)
            }
            throw InstallError.relaunch
        }
    }

    @MainActor
    public static func launch(_ app: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.arguments = ["--heady-update-from", String(getpid())]
        let newApp = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        guard newApp.processIdentifier != getpid(), !newApp.isTerminated,
              newApp.bundleIdentifier == "app.heady.Headphones" else { throw InstallError.relaunch }
    }
}
