// AgentFlow Companion Probe — Phase 0, Track B.
// The Forerunner 265 (no Audio.Capture) is a push-to-talk remote; this app
// records with the iPhone microphone, uploads through the same /v0/recordings
// protocol as the watch, and sends the transcript back to the watch.
import ConnectIQ
import SwiftUI

/// The URL scheme Garmin Connect uses to return the device-selection result.
/// Must match CFBundleURLSchemes in Info.plist.
let returnURLScheme = "agentflow-ciq"

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        ConnectIQ.sharedInstance().initialize(
            withUrlScheme: returnURLScheme,
            uiOverrideDelegate: nil,
            stateRestorationIdentifier: "AgentFlowCompanionProbe"
        )
        return true
    }
}

@main
struct CompanionProbeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var coordinator = Coordinator()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(coordinator)
                .onOpenURL { url in coordinator.handleOpenURL(url) }
        }
    }
}
