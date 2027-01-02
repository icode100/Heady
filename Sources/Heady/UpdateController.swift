import AppKit
import HeadyKit
import Sparkle

@MainActor
final class UpdateController: NSObject, SPUUpdaterDelegate {
    private var sparkle: SPUUpdater?
    private var driver = HeadyUpdateDriver(hostBundle: .main, delegate: nil)

    // The first explicit menu action is the only place the updater starts.
    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        do {
            // Sparkle may retain a cancelled download for resumption if the
            // final chunk and cancellation race. Never resume a rejected file.
            if driver.rejectedSize {
                guard sparkle?.sessionInProgress != true else { return }
                sparkle = nil
                driver = HeadyUpdateDriver(hostBundle: .main, delegate: nil)
            }
            if sparkle == nil {
                guard let info = Bundle.main.infoDictionary, UpdatePolicy.configured(info),
                      let feed = info["SUFeedURL"] as? String, feed == channel else {
                    throw UpdateProblem.configuration
                }
                let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                         userDriver: driver, delegate: self)
                try updater.start()
                if updater.automaticallyChecksForUpdates { updater.automaticallyChecksForUpdates = false }
                if updater.sendsSystemProfile { updater.sendsSystemProfile = false }
                sparkle = updater
            }
            if let sparkle, sparkle.canCheckForUpdates { sparkle.checkForUpdates() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private var channel: String {
        #if HEADY_SPARKLE_TEST
        return Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        #else
        return UpdatePolicy.feed
        #endif
    }

    func feedURLString(for updater: SPUUpdater) -> String? { channel }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates else { throw UpdateProblem.manualOnly }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        guard updateCheck == .updates else { throw UpdateProblem.manualOnly }
        guard item.releaseNotesURL == nil,
              UpdatePolicy.hasNotes(item.itemDescription, format: item.itemDescriptionFormat) else {
            throw UpdateProblem.noNotes
        }
        guard let url = item.fileURL, item.installationType == "application" else {
            throw UpdateProblem.archive
        }
        #if HEADY_SPARKLE_TEST
        guard url.host == "127.0.0.1" else { throw UpdateProblem.archive }
        #else
        guard UpdatePolicy.trustedArchive(url) else { throw UpdateProblem.archive }
        #endif
        guard let budget = UpdateBudget(size: item.contentLength) else { throw UpdateProblem.size }
        driver.budget = budget
    }
}

private enum UpdateProblem: LocalizedError {
    case configuration, manualOnly, noNotes, archive, size
    var errorDescription: String? {
        switch self {
        case .configuration: return "This build is missing its signed update configuration."
        case .manualOnly: return "Use Check for Updates to start an update."
        case .noNotes: return "This update has no signed plain-text release notes. Installation is unavailable."
        case .archive: return "The update doesn’t point to a Heady disk image."
        case .size: return "The update exceeds its download limit. Your copy of Heady hasn’t changed."
        }
    }
}

/// Sparkle owns the native notes window, user choices, verification, replacement
/// and relaunch. Retain Heady's archive size guard using Sparkle's progress callbacks.
@MainActor
private final class HeadyUpdateDriver: SPUStandardUserDriver {
    var budget: UpdateBudget?
    private var cancelTransfer: (() -> Void)?
    private(set) var rejectedSize = false
    private var sizeAlertShown = false

    override func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelTransfer = cancellation
        super.showDownloadInitiated(cancellation: cancellation)
    }

    override func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        guard let budget, length <= budget.size else { stopTransfer(); return }
        super.showDownloadDidReceiveExpectedContentLength(length)
    }

    override func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard budget?.accept(length) == true else { stopTransfer(); return }
        super.showDownloadDidReceiveData(ofLength: length)
    }

    private func stopTransfer() {
        guard !rejectedSize else { return }
        rejectedSize = true
        // URLSession can deliver the last progress report and completion
        // together. Never cancel a completed download during verification.
        DispatchQueue.main.async { [weak self] in
            guard let self, let cancel = self.cancelTransfer, self.rejectedSize else { return }
            self.cancelTransfer = nil
            cancel()
        }
    }

    override func showDownloadDidStartExtractingUpdate() {
        cancelTransfer = nil
        super.showDownloadDidStartExtractingUpdate()
    }

    override func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        // For an oversized final chunk Sparkle rejects the signature and clears
        // the file. Present the size error once when the driver dismisses.
        if rejectedSize { acknowledgement(); return }
        super.showUpdaterError(error, acknowledgement: acknowledgement)
    }

    override func dismissUpdateInstallation() {
        cancelTransfer = nil
        budget = nil
        super.dismissUpdateInstallation()
        if rejectedSize && !sizeAlertShown {
            sizeAlertShown = true
            DispatchQueue.main.async { NSAlert(error: UpdateProblem.size).runModal() }
        }
    }
}
