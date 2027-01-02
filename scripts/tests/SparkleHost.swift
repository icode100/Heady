// Only compiled by the local integration test. It has its own bundle identifier,
// temporary signing key and loopback feed. It never opens Bluetooth or audio.
import AppKit
import Sparkle

@main @MainActor final class SparkleHost: NSObject, NSApplicationDelegate {
    let controller = UpdateController()
    let directory = Bundle.main.bundleURL.deletingLastPathComponent()
    enum Step { case tampered, missingNotes, dismiss, largeHeader, excessBytes, finalChunk, install, relaunch, waiting }
    var step = Step.tampered
    var last = ""

    static func main() {
        let host = SparkleHost()
        let app = NSApplication.shared
        app.delegate = host
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(host) { app.run() }
    }

    func log(_ value: String) {
        let file = directory.appendingPathComponent("events.txt")
        let previous = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try! (previous + value + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier?.hasPrefix("app.heady.UpdateTest.") == true else { exit(1) }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
        log("Started " + build)
        if build == "8" {
            log("Reopened updated app")
            NSApp.terminate(nil)
            return
        }
        for name in ["updater:mayPerformUpdateCheck:error:",
                     "updater:shouldProceedWithUpdate:updateCheck:error:",
                     "updaterShouldPromptForPermissionToCheckForUpdates:", "feedURLStringForUpdater:"] {
            precondition(controller.responds(to: NSSelectorFromString(name)), "Missing Sparkle delegate " + name)
        }
        // A server request before the first explicit check is a test failure.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.check() }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.inspect() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        let timeout = Timer(timeInterval: 65, repeats: false) { _ in exit(2) }
        RunLoop.main.add(timeout, forMode: .common)
        RunLoop.main.add(timeout, forMode: .modalPanel)
    }

    func check() {
        log("Manual check")
        controller.checkForUpdates()
    }

    func recheck(_ next: Step) {
        step = .waiting
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.step = next
            self.check()
        }
    }

    func children(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(children)
    }

    // Render only this test app's own release notes window.
    func preview(_ window: NSWindow) {
        guard let view = window.contentView?.superview,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?
            .write(to: directory.appendingPathComponent("notes.png"))
    }

    func inspect() {
        let views = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(children)
            .filter { !$0.isHiddenOrHasHiddenAncestor }
        let buttons = views.compactMap { $0 as? NSButton }.filter { $0.isEnabled && !$0.title.isEmpty }
        let texts = views.compactMap { ($0 as? NSTextView)?.string ?? ($0 as? NSTextField)?.stringValue }
        let titles = buttons.map(\.title).joined(separator: ",")
        if last != titles && !titles.isEmpty {
            log("Controls " + titles + " " + texts.joined(separator: " ").prefix(250))
            last = titles
        }
        if step != .tampered && step != .missingNotes,
           let cancel = buttons.first(where: { $0.title == "Cancel Update" }) {
            log("Unexpected Sparkle error")
            cancel.performClick(nil)
            exit(3)
        }
        switch step {
        case .tampered, .missingNotes:
            guard let cancel = buttons.first(where: { $0.title == "Cancel Update" }) else { return }
            if step == .missingNotes && !texts.contains(where: { $0.contains("no signed plain-text release notes") }) { return }
            log(step == .tampered ? "Rejected tampered feed" : "Rejected missing notes")
            recheck(step == .tampered ? .missingNotes : .dismiss)
            cancel.performClick(nil)
        case .dismiss, .largeHeader, .excessBytes, .finalChunk, .install:
            if texts.contains(where: { $0.contains("exceeds its download limit") }),
               let ok = buttons.first(where: { $0.title == "OK" }) {
                switch step {
                case .largeHeader: log("Rejected oversized header"); recheck(.excessBytes)
                case .excessBytes: log("Rejected excess bytes"); recheck(.finalChunk)
                case .finalChunk: log("Rejected oversized final chunk"); recheck(.install)
                default: exit(3)
                }
                ok.performClick(nil)
                return
            }
            guard texts.contains(where: { $0.contains("Heady now uses Sparkle 2") }),
                  let install = buttons.first(where: { $0.title == "Install Update" }),
                  let window = install.window else { return }
            log("Notes visible")
            if step == .dismiss {
                preview(window)
                log("Dismissed")
                recheck(.largeHeader)
                window.performClose(nil)
            } else {
                if step == .install { step = .relaunch }
                log("User approved download")
                install.performClick(nil)
            }
        case .relaunch:
            guard let restart = buttons.first(where: { $0.title == "Install and Relaunch" }) else { return }
            step = .waiting
            log("User approved restart")
            restart.performClick(nil)
        case .waiting:
            break
        }
    }
}
