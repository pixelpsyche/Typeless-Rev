import Cocoa
import InputMethodKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?
    private let statusMenu = StatusMenu.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard
            let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
        else {
            Log.app.fault("InputMethodConnectionName is missing from Info.plist")
            NSApp.terminate(nil)
            return
        }
        server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier)
        MLXCrashGuard.shared.recoverFromPreviousRun()
        statusMenu.install()
        RimeEngine.shared.start(.app)
        MemoryGovernor.shared.start()
        DictationKeyRemap.sync()
        UpdateStore.shared.start()
        Task { await AgentRefiner.shared.refreshAvailability() }
        Log.app.info("input method server \(connectionName, privacy: .public) is up")
    }

    func applicationWillTerminate(_ notification: Notification) {
        UpdateStore.shared.stop()
        RimeEngine.shared.finalize()
    }
}
