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
        model.start()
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
        model.simulate(Accessory.previews.last!)
        save("noise")
        let sample = #"{"tag_name":"0.1.0","author":{"login":"icode100"},"body":"- A new shortcut for switching listening modes.\n- Improved case battery readings when you reconnect.\n- Better keyboard navigation in the equalizer.","draft":false,"prerelease":false,"immutable":true,"assets":[{"name":"Heady-0.1.0-macOS-arm64.dmg","size":842100,"state":"uploaded"},{"name":"Heady-0.1.0-macOS-arm64.dmg.sig","size":300,"state":"uploaded"},{"name":"SHA256SUMS","size":90,"state":"uploaded"},{"name":"SHA256SUMS.sig","size":300,"state":"uploaded"}]}"#
        updater.phase = .release(try! HeadyRelease(data: Data(sample.utf8)))
        capture(UpdateView(controller: updater), "update")
        updater.phase = .saved(URL(fileURLWithPath: "/tmp/Heady-0.1.0-macOS-arm64.dmg"))
        capture(UpdateView(controller: updater), "saved", dark: true)
    }
    #endif
}
