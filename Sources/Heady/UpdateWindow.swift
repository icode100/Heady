import AppKit
import SwiftUI
import HeadyKit
import UniformTypeIdentifiers

@MainActor
final class UpdateController: NSObject, ObservableObject, NSWindowDelegate {
    enum Phase {
        case checking, release(HeadyRelease), downloading, saved(URL), failed(String)
    }

    let installed = ReleaseVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0")!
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

    func close() { window?.close() }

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

    func chooseDestination(_ release: HeadyRelease) {
        guard let window, release.version > installed, release.size != nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = release.filename
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.allowedContentTypes = [.diskImage]
        panel.prompt = "Download"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.download(release, to: url)
        }
    }

    private func download(_ release: HeadyRelease, to destination: URL) {
        phase = .downloading
        operation = Task {
            do {
                guard let key = Bundle.main.url(forResource: "allowed_signers", withExtension: nil) else {
                    throw UpdateError.verification
                }
                let data = try await UpdateClient().installer(for: release, signers: key)
                try Task.checkCancellation()
                try data.write(to: destination, options: .atomic)
                phase = .saved(destination)
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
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
                progress("Downloading and verifying…", "Heady checks the signature before saving your disk image.")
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
            case .saved(let url):
                message("Your installer is ready", "Quit Heady and open \(url.lastPathComponent). Drag Heady to Applications and choose Replace.", icon: "checkmark.seal")
                HStack {
                    Spacer()
                    Button("Close", action: controller.close)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22)
        .frame(width: 470, height: 410)
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand { controller.close() }
    }

    @ViewBuilder private func progress(_ title: String, _ text: String) -> some View {
        Spacer()
        VStack(spacing: 12) {
            ProgressView().controlSize(.regular)
            Text(title).font(.headline)
            Text(text).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
        Spacer()
        HStack { Spacer(); Button("Cancel", action: controller.close) }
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
        let newer = release.version > controller.installed
        let available = newer && release.size != nil
        HStack {
            Text(newer ? "Heady \(release.version.label) is available" : "You’re up to date")
                .font(.system(size: 21, weight: .bold, design: .rounded))
            Spacer()
            if available, let size = release.size {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .foregroundStyle(.secondary)
            }
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("What’s new in \(release.version.label)").font(.headline)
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
            Text(available ? "You choose when to download and install the update." : "No verified installer is available for this release.")
                .font(.callout).foregroundStyle(.secondary)
        }
        HStack {
            SwiftUI.Link("View on GitHub", destination: release.page)
            Spacer()
            Button(available ? "Later" : "Close", action: controller.close)
            if available {
                Button("Download DMG…") { controller.chooseDestination(release) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
