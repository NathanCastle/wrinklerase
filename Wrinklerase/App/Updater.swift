// Only the DMG build updates itself. The App Store target doesn't define SPARKLE
// or link the framework, because App Store apps may not include an updater.
#if SPARKLE
import Observation
import Sparkle

@MainActor
@Observable
final class Updater: NSObject {
    /// The version found by a scheduled check, until the user has looked at it.
    private(set) var availableVersion: String?
    private(set) var checksAutomatically = false

    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)

    func start() {
        controller.startUpdater()
        refresh()
    }

    /// Picks up the answer to Sparkle's own permission prompt.
    func refresh() {
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
    }

    func setChecksAutomatically(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
        refresh()
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}

/// A menu bar app is rarely in focus, so an update found in the background is
/// mentioned in the menu instead of opening a window behind everything else.
extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate { availableVersion = update.displayVersionString }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
#endif
