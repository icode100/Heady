import AppKit
import Combine
import SwiftUI
import HeadyKit

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Companion()
    private let panel = NSPopover()
    private lazy var updater = UpdateController()
    private var item: NSStatusItem!
    private var updates: AnyCancellable?
    private var defaults: AnyCancellable?

    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if CommandLine.arguments.contains("--render") {
            renderPreviews()
            NSApp.terminate(nil)
            return
        }
        #endif
        UserDefaults.standard.register(defaults: ["percent": true])
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "Heady")
            button.imagePosition = .imageLeading
            button.action = #selector(toggle)
            button.target = self
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.toolTip = "Heady"
        }
        panel.behavior = .transient
        panel.delegate = self
        let host = NSHostingController(rootView: Panel(app: model, checkForUpdates: { [weak self] in
            self?.panel.performClose(nil)
            self?.updater.show()
        }))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        updates = model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateIcon() }
        defaults = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateIcon() }
        // Let the outgoing instance release Bluetooth and the audio tap before reconnecting.
        if let i = CommandLine.arguments.firstIndex(of: "--heady-update-from"),
           let value = CommandLine.arguments.dropFirst(i + 1).first, let pid = pid_t(value),
           let old = NSRunningApplication(processIdentifier: pid), old.bundleIdentifier == Bundle.main.bundleIdentifier {
            Task {
                for _ in 0..<50 where !old.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
                model.start()
            }
        } else { model.start() }
        if !UserDefaults.standard.bool(forKey: "opened") {
            UserDefaults.standard.set(true, forKey: "opened")
            toggle()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isShown { toggle() }
        return true
    }

    private func updateIcon() {
        let charge = UserDefaults.standard.bool(forKey: "percent") ? model.powerText : nil
        item?.button?.title = charge.map { " " + $0 } ?? ""
        item?.button?.toolTip = model.active && !model.preview ? model.current?.name : "Heady"
    }

    @objc private func toggle() {
        guard let button = item?.button else { return }
        if panel.isShown { panel.performClose(nil); return }
        model.show(true)
        NSApp.activate(ignoringOtherApps: true)
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        panel.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) { model.show(false) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        updater.installing ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { model.detach() }

    #if DEBUG
    private func renderPreviews() {
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/previews")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func save(_ file: String, dark: Bool = false, editor: Bool = false) {
            let body = Panel(app: model, editing: editor).environment(\.colorScheme, dark ? .dark : .light)
            capture(body, file, dark: dark)
        }
        func capture<V: View>(_ body: V, _ file: String, dark: Bool = false) {
            let window = NSWindow(contentRect: .init(x:0,y:0,width:366,height:480),styleMask:.borderless,backing:.buffered,defer:false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let view = NSHostingView(rootView: body)
            window.contentView = view
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No bitmap") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(file + ".png"))
        }
        save("start")
        model.simulate(Accessory.previews[0])
        save("cmf")
        save("editor",editor:true)
        model.simulate(Accessory.previews[1])
        save("galaxy", dark: true)
        model.simulate(Accessory.previews.first { $0.name == "OnePlus Buds 4" }!)
        save("oneplus")
        model.simulate(Accessory.previews.first { $0.name == "OnePlus Nord Buds 3 Pro" }!)
        save("nord", dark: true)
        model.simulate(Accessory.previews.first { $0.name == "OnePlus Nord Buds 3r" }!)
        save("nord-r")
        let testName = ProcessInfo.processInfo.environment["HEADY_TEST_NAME"] ?? "Alex’s Buds Core"
        let basic = Packet(96,[1,88,84,1,0,0,63,0])
        model.replay(name: testName, service: nil, packets: [basic])
        precondition(model.profile == .galaxy(.core) && model.status.touch == nil)
        save("personalized-waiting", dark: true)
        model.replay(name: testName, service: nil, packets: [basic, Packet(97,[2,6,88,84,1,0,0x11,63,0,3,0x8f,0x33,1,0])])
        precondition(model.status.mode == .anc && model.status.preset == 3 && model.status.touch == true)
        save("personalized-core", dark: true)
        model.replay(name: "Alex’s Nord Buds 2", service: .onePlus, packets: [
            Packet(0x8103,[0,0x14,0x24,6]), Packet(0x8106,[0,3,1,90,2,76,3,66]),
            Packet(0x810c,[0,1,1,4]), Packet(0x810f,[0,2]), Packet(0x8108,[0,1,1,1,2,5])
        ])
        precondition(model.profile == .onePlus(.nord2) && model.status.mode == .ambient &&
                     model.status.preset == 2 && model.status.touch == true)
        save("personalized-nord", dark: true)
        model.simulate(Accessory.previews.last!)
        save("noise")
        let sample = #"{"tag_name":"0.0.1","author":{"login":"icode100"},"body":"- A new shortcut for switching listening modes.\n- Improved case battery readings when you reconnect.\n- Better keyboard navigation in the equalizer.","draft":false,"prerelease":false,"immutable":true,"assets":[{"name":"Heady-0.0.1-b5-macOS-arm64.zip","size":842100,"state":"uploaded"},{"name":"Heady-0.0.1-b5-macOS-arm64.zip.sig","size":300,"state":"uploaded"},{"name":"UPDATE-SHA256SUMS","size":90,"state":"uploaded"},{"name":"UPDATE-SHA256SUMS.sig","size":300,"state":"uploaded"}]}"#
        updater.phase = .release(try! HeadyRelease(data: Data(sample.utf8)))
        capture(UpdateView(controller: updater), "update")
        updater.phase = .installing
        capture(UpdateView(controller: updater), "installing", dark: true)
    }
    #endif
}
