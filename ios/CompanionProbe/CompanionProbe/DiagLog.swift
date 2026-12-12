// Persistent diagnostics log (no audio, no transcripts): app lifecycle, mic arming,
// watch link and timing lines, so armed-mode problems can be investigated after the
// fact. Kept in Application Support/diagnostics.log, capped at ~2000 lines.
// Developer retrieval over USB:
//   xcrun devicectl device copy from --device <udid> --domain-type appDataContainer \
//     --domain-identifier dev.agentflow.companionprobe \
//     --source "Library/Application Support/diagnostics.log" --destination <file>
import Foundation
import UIKit

enum DiagLog {
    private static let maxLines = 2000
    private static let q = DispatchQueue(label: "agentflow.diaglog")
    private static let url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("diagnostics.log")
    }()
    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func write(_ line: String) {
        let entry = "\(stamp.string(from: Date())) \(line)\n"
        q.async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(entry.utf8))
                try? h.close()
            } else {
                try? Data(entry.utf8).write(to: url, options: .completeFileProtectionUntilFirstUserAuthentication)
            }
            trimIfNeeded()
        }
    }

    private static var writes = 0
    private static func trimIfNeeded() {
        writes += 1
        guard writes % 100 == 0, let s = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > maxLines else { return }
        try? lines.suffix(maxLines).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// Lifecycle events that explain why the app stopped answering the watch.
    static func observeLifecycle() {
        let nc = NotificationCenter.default
        let events: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "app: background"),
            (UIApplication.willEnterForegroundNotification, "app: foreground"),
            (UIApplication.didBecomeActiveNotification, "app: active"),
            (UIApplication.willTerminateNotification, "app: will terminate"),
            (UIApplication.didReceiveMemoryWarningNotification, "app: memory warning"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "device: locked"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "device: unlocked"),
        ]
        for (name, text) in events {
            nc.addObserver(forName: name, object: nil, queue: nil) { _ in write(text) }
        }
        let state = UIApplication.shared.applicationState
        write("app: launched (state \(state == .active ? "active" : state == .background ? "background" : "inactive"))")
    }
}
