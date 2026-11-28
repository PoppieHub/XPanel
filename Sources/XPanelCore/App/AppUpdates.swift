import Foundation
import Observation
import Sparkle

@MainActor
@Observable
final class AppUpdates: NSObject, @preconcurrency SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    let version: String
    let configured: Bool
    private(set) var updateAvailable = false
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var started = false

    init(bundle: Bundle = .main) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        configured =
            !DemoServers.enabled
            && bundle.object(forInfoDictionaryKey: "SUFeedURL") is String
            && bundle.object(forInfoDictionaryKey: "SUPublicEDKey") is String
        super.init()
        if configured {
            controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
        }
    }

    func start() {
        guard let controller, !started else { return }
        started = true
        controller.startUpdater()
        let updater = controller.updater
        if updater.automaticallyChecksForUpdates, updater.canCheckForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    func check() { controller?.checkForUpdates(nil) }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState)
    {
        updateAvailable = true
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { updateAvailable = false }
}
