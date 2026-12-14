// Connect IQ Mobile SDK wrapper. Uses only calls declared in the SDK headers
// (ConnectIQ.h, IQApp.h, IQDevice.h, IQConstants.h).
import ConnectIQ
import Foundation

/// Watch apps this phone app talks to (manifest.xml application ids, dashed form).
/// garmin/agentflow is the product app; garmin/remote-probe is the Phase 0 tool.
let agentflowAppUUID = UUID(uuidString: "7f629b48-7584-4026-bd35-222fea5e8b20")!
let remoteProbeAppUUID = UUID(uuidString: "f3b55b71-a001-4ef9-be45-8319e234db68")!

final class WatchLink: NSObject, IQDeviceEventDelegate, IQAppMessageDelegate {
    private let ciq = ConnectIQ.sharedInstance()!
    private(set) var device: IQDevice?
    private var apps: [IQApp] = []
    /// Replies go to whichever watch app sent the last message.
    private var app: IQApp?

    var onStatus: ((String) -> Void)?
    var onMessage: (([String: Any]) -> Void)?

    private static let storeKey = "selectedDevice"

    func showDeviceSelection() {
        ciq.showDeviceSelection()
    }

    /// Garmin Connect returns here via the URL scheme after device selection.
    func handleOpenURL(_ url: URL) {
        guard url.scheme == returnURLScheme,
              let devices = ciq.parseDeviceSelectionResponse(from: url) as? [IQDevice],
              let first = devices.first else {
            onStatus?("No device returned from Garmin Connect")
            return
        }
        attach(first)
        persist(first)
    }

    func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.storeKey),
              let dev = try? NSKeyedUnarchiver.unarchivedObject(ofClass: IQDevice.self, from: data) else { return }
        attach(dev)
    }

    private func persist(_ dev: IQDevice) {
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: dev, requiringSecureCoding: true) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    private func attach(_ dev: IQDevice) {
        if device != nil { ciq.unregister(forAllDeviceEvents: self); ciq.unregister(forAllAppMessages: self) }
        device = dev
        // Device events must be registered before status queries or sending.
        ciq.register(forDeviceEvents: dev, delegate: self)
        apps = [agentflowAppUUID, remoteProbeAppUUID].map { IQApp(uuid: $0, store: UUID(), device: dev)! }
        apps.forEach { ciq.register(forAppMessages: $0, delegate: self) }
        app = apps.first
        onStatus?("Watch: \(dev.friendlyName ?? "?") — \(Self.describe(ciq.getDeviceStatus(dev)))")
    }

    func send(_ message: [String: Any], completion: ((String) -> Void)? = nil) {
        guard let app else { completion?("no watch selected"); return }
        let started = Date()
        // Type and length only: answers, steps and commands are private (review 2026-12-12, F7).
        let what = "\(message["type"] ?? "?")/\((message["text"] as? String)?.count ?? 0) chars"
        ciq.sendMessage(message, to: app, progress: { _, _ in }, completion: { result in
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            DiagLog.write("→watch \(what): \(NSStringFromSendMessageResult(result)) in \(ms) ms")
            completion?(NSStringFromSendMessageResult(result))
        })
    }

    /// ADR 0027: asks the watch to open AgentFlow. Garmin shows a prompt on the watch; one press
    /// opens the app, which then asks the phone what it missed (an approval or an answer).
    func openApp(completion: ((String) -> Void)? = nil) {
        guard let app else { completion?("no watch selected"); return }
        ciq.openAppRequest(app) { result in
            DiagLog.write("→watch open app: \(NSStringFromSendMessageResult(result))")
            completion?(NSStringFromSendMessageResult(result))
        }
    }

    // MARK: IQDeviceEventDelegate
    func deviceStatusChanged(_ device: IQDevice!, status: IQDeviceStatus) {
        onStatus?("Watch: \(device.friendlyName ?? "?") — \(Self.describe(status))")
    }

    // MARK: IQAppMessageDelegate
    func receivedMessage(_ message: Any!, from app: IQApp!) {
        if let sender = app { self.app = sender }
        if let dict = message as? [String: Any] { onMessage?(dict) }
    }

    static func describe(_ status: IQDeviceStatus) -> String {
        switch status {
        case .connected: return "connected"
        case .notConnected: return "not connected"
        case .notFound: return "not found"
        case .bluetoothNotReady: return "Bluetooth not ready"
        case .invalidDevice: return "invalid device"
        @unknown default: return "unknown"
        }
    }
}
