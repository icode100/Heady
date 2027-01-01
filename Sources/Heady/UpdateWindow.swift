import AppKit
import SwiftUI
import HeadyKit

@MainActor
final class UpdateController: NSObject, ObservableObject, NSWindowDelegate {
    enum Phase {
        case checking, release(HeadyRelease), downloading, preparing, installing, failed(String)
    }

    let installed = AppBuild(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
                             build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")!
    var installing: Bool {
        if case .installing = phase { return operation != nil }
        return false
    }
    @Published var phase: Phase = .checking
    private var window: NSWindow?
    private var operation: Task<Void, Never>?

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSWindow(contentViewController: NSHostingController(rootView: UpdateView(controller: self)))
        panel.styleMask = [.titled, .closable, .miniaturizable]
        panel.title = "Heady Updates"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        window = panel
        check()
    }

    func close() { if !installing { window?.close() } }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !installing }

    func windowWillClose(_ notification: Notification) {
        operation?.cancel()
        operation = nil
        window = nil
    }

    func check() {
        operation?.cancel()
        phase = .checking
        operation = Task {
            do {
                let release = try await UpdateClient().check()
                try Task.checkCancellation()
                phase = .release(release)
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
            }
        }
    }

    func install(_ package: UpdatePackage) {
        guard case .release(let release) = phase, release.update == package,
              package.build > installed else { return }
        phase = .downloading
        operation = Task {
            do {
                guard let key = Bundle.main.url(forResource: "allowed_signers", withExtension: nil) else {
                    throw UpdateError.verification
                }
                let update = try await UpdateClient().download(package, signers: key)
                try Task.checkCancellation()
                phase = .preparing
                try await update.install(over: Bundle.main.bundleURL, current: installed, willReplace: {
                    try Task.checkCancellation()
                    self.phase = .installing
                    self.window?.standardWindowButton(.closeButton)?.isEnabled = false
                }, relaunch: VerifiedUpdate.launch)
                operation = nil
                NSApp.terminate(nil)
            } catch {
                if !Task.isCancelled {
                    window?.standardWindowButton(.closeButton)?.isEnabled = true
                    phase = .failed(error.localizedDescription)
                }
            }
        }
    }
}

struct UpdateView: View {
    @ObservedObject var controller: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Mark()
                Text("Heady").font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                Text("Installed \(controller.installed.label)").foregroundStyle(.secondary)
            }
            Divider()
            switch controller.phase {
            case .checking:
                progress("Checking for updates…", "Only release information is requested from GitHub.")
            case .downloading:
                progress("Downloading and verifying…", "Heady checks the app and its signed checksum.")
            case .preparing:
                progress("Preparing the update…", "Checking the app’s identity, version and macOS signature.")
            case .installing:
                progress("Updating Heady…", "Heady will reopen in the menu bar.", canCancel: false)
            case .release(let release):
                details(release)
            case .failed(let reason):
                message("Couldn’t complete the update", reason, icon: "exclamationmark.triangle")
                HStack {
                    SwiftUI.Link("GitHub Releases", destination: HeadyRelease.releases)
                    Spacer()
                    Button("Close", action: controller.close)
                    Button("Try Again", action: controller.check).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22)
        .frame(width: 470, height: 410)
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand { controller.close() }
    }

    @ViewBuilder private func progress(_ title: String, _ text: String, canCancel: Bool = true) -> some View {
        Spacer()
        VStack(spacing: 12) {
            ProgressView().controlSize(.regular)
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
        Spacer()
        if canCancel { HStack { Spacer(); Button("Cancel", action: controller.close) } }
    }

    @ViewBuilder private func message(_ title: String, _ text: String, icon: String) -> some View {
        Spacer()
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 38)).foregroundStyle(Color.sea)
            Text(title).font(.title2.bold())
            Text(text).multilineTextAlignment(.center).lineSpacing(3).textSelection(.enabled)
        }.frame(maxWidth: .infinity)
        Spacer()
    }

    @ViewBuilder private func details(_ release: HeadyRelease) -> some View {
        let newer = release.update.map { $0.build > controller.installed } ?? (release.version > controller.installed.version)
        let available = newer && release.update != nil
        let label = release.update?.build.label ?? release.version.label
        HStack {
            Text(newer ? "Update available" : "You’re up to date")
                .font(.system(size: 21, weight: .bold, design: .rounded))
            Spacer()
            if available, let size = release.update?.size {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .foregroundStyle(.secondary)
            }
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("What’s new in \(label)").font(.headline)
                ForEach(Array(release.notes.split(whereSeparator: \.isNewline).enumerated()), id: \.offset) { _, line in
                    let text = String(line).replacingOccurrences(of: #"^#+\s+"#, with: "", options: .regularExpression)
                        .replacingOccurrences(of: #"^[-*] "#, with: "•  ", options: .regularExpression)
                        .replacingOccurrences(of: "**", with: "")
                        .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
                    Text(verbatim: text).fontWeight(line.hasPrefix("#") ? .semibold : .regular)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                }
            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }.background(Color.subtle, in: RoundedRectangle(cornerRadius: 12))
        if newer {
            Text(available ? "Heady will restart and keep your settings. Mac EQ will stop." : "No verified installer is available for this release.")
                .font(.callout).foregroundStyle(.secondary)
        }
        HStack {
            SwiftUI.Link("View on GitHub", destination: release.page)
            Spacer()
            Button(available ? "Later" : "Close", action: controller.close)
            if available, let package = release.update {
                Button("Update & Relaunch") { controller.install(package) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
