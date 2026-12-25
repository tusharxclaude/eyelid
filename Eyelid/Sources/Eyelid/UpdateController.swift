import AppKit
import Combine
import Sparkle

/// Checks GitHub Releases for a newer Eyelid and installs it, through Sparkle.
/// See docs/adr/0007.
final class UpdateController: NSObject, SPUStandardUserDriverDelegate {
    /// build.sh leaves the feed out of builds that aren't signed for release:
    /// an update would replace them with an app of another identity, and
    /// macOS would drop the Input Monitoring grant.
    let isAvailable: Bool
    /// The version waiting for the user, while Sparkle hasn't shown it itself.
    private(set) var pendingVersion: String?
    /// Called when anything above, or the automatic setting, changes.
    var onChange: () -> Void = {}

    private var controller: SPUStandardUpdaterController?
    private var automaticObserver: AnyCancellable?

    init(bundle: Bundle = .main) {
        isAvailable = bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil
        super.init()
    }

    func start() {
        guard isAvailable, controller == nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self
        )
        self.controller = controller
        // Sparkle asks about automatic checks in a window of its own.
        automaticObserver = controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.onChange() }
    }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Also brings up an update that is already waiting.
    func check() {
        controller?.checkForUpdates(nil)
    }

    private func setPending(_ version: String?) {
        guard pendingVersion != version else { return }
        pendingVersion = version
        onChange()
    }

    // MARK: - SPUStandardUserDriverDelegate

    // Without a Dock icon, Sparkle's window for a scheduled update can open
    // behind other apps and go unnoticed. The menu bar icon and the panel
    // announce it instead.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        setPending(handleShowingUpdate ? nil : update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        setPending(nil)
    }

    func standardUserDriverWillFinishUpdateSession() {
        setPending(nil)
    }
}
