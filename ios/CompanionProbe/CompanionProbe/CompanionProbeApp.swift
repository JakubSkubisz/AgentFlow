// AgentFlow Companion Probe — Phase 0, Track B.
// The Forerunner 265 (no Audio.Capture) is a push-to-talk remote; this app
// records with the iPhone microphone, uploads through the same /v0/recordings
// protocol as the watch, and sends the transcript back to the watch.
import ConnectIQ
import SwiftData
import SwiftUI

/// The URL scheme Garmin Connect uses to return the device-selection result.
/// Must match CFBundleURLSchemes in Info.plist.
let returnURLScheme = "agentflow-ciq"

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        DiagLog.observeLifecycle()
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
    private let container: ModelContainer
    @StateObject private var coordinator: Coordinator

    init() {
        // On-device store for the Thoughts library; falls back to memory only if the store can't open.
        let memory = ModelConfiguration(isStoredInMemoryOnly: true)
        let c = DemoMode.active
            ? try! ModelContainer(for: Thought.self, configurations: memory)   // sample data only
            : (try? ModelContainer(for: Thought.self)) ?? (try! ModelContainer(for: Thought.self, configurations: memory))
        DemoMode.seed(c.mainContext)
        container = c
        _coordinator = StateObject(wrappedValue: Coordinator(thoughts: c.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                ThoughtsView()
                    .tabItem { Label("Thoughts", systemImage: "text.bubble") }
                ContentView()
                    .tabItem { Label("Setup", systemImage: "gearshape") }
            }
            .environmentObject(coordinator)
            .fullScreenCover(isPresented: Binding(
                get: { (coordinator.accountID == nil || coordinator.claudeAccess == nil) && !DemoMode.active },
                set: { _ in })) {
                Group {
                    if coordinator.accountID == nil {   // Phase 5: sign in first
                        NavigationStack { SignInView() }
                    } else {
                        ClaudeOnboardingView { }
                    }
                }
                .environmentObject(coordinator)
            }
            .onOpenURL { url in coordinator.handleOpenURL(url) }
        }
        .modelContainer(container)
    }
}
