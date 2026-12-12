import AppKit
import SwiftUI

// AgentFlow for Mac (ADR 0017): a menu-bar app that sets up and runs the helper (the
// desktop bridge, ADR 0009) with the user's own Claude Code. No Dock icon (LSUIElement).
@main
struct AgentFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(helper: Helper.shared)
        } label: {
            MenuIcon(helper: Helper.shared)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuIcon: View {
    @ObservedObject var helper: Helper
    var body: some View { Image(systemName: helper.iconName) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await Helper.shared.boot()
            if !Helper.shared.isReady { SetupWindow.show() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Helper.shared.stopBridge() }
    }
}

/// A normal window for first-run setup, so people don't have to find the menu-bar icon first.
@MainActor
enum SetupWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "AgentFlow"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SetupWindowView(helper: Helper.shared).frame(width: 420))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close() }
}
