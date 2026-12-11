import AVFoundation
import Foundation

/// Armed mode (docs/adr/0003-mic-source-by-device.md).
///
/// iOS will not *start* recording while an app is in the background, but it lets a
/// recording session that was started in the foreground keep running (`audio`
/// background mode). So the user arms the mic once with the app open; afterwards a
/// watch START works with the phone locked or another app in front.
///
/// Privacy: nothing is stored while armed. Only the last 0.5 s is held in memory
/// (the pre-roll, so the first word isn't clipped) and is overwritten continuously.
/// Audio is written to a file only between the watch's START and stop, and that file
/// is deleted once it has been read for upload.
final class ArmedMic {
    static let preRollSeconds = 0.5
    static let maxSeconds: TimeInterval = 30
    static let sampleRate = 16_000.0

    /// Main queue: the 30 s cap ended a capture by itself.
    var onAutoStop: (() -> Void)?
    /// Main queue: armed state changed without being asked (a call, Siri or another
    /// recording app took the mic, or it came back). Arguments: armed now, reason.
    var onStateChange: ((Bool, String) -> Void)?

    /// The engine is running and a START can be served.
    private(set) var isArmed = false
    /// The user wants it armed; kept through interruptions so it can come back.
    private var wanted = false

    private let engine = AVAudioEngine()
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                          channels: 1, interleaved: false)!
    private let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("agentflow-armed.m4a")
    private var converter: AVAudioConverter?
    private var observers: [NSObjectProtocol] = []

    // Everything below is touched only on `q`.
    private let q = DispatchQueue(label: "agentflow.armedmic")
    private var preRoll: [AVAudioPCMBuffer] = []
    private var preRollFrames: AVAudioFrameCount = 0
    private var file: AVAudioFile?
    private var capturedFrames: AVAudioFramePosition = 0
    private var capped = false

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: Arm / disarm (call from the main thread)

    /// Must be called while the app is in the foreground.
    func arm() throws {
        guard !isArmed else { return }
        let session = AVAudioSession.sharedInstance()
        // mixWithOthers: arming doesn't stop the user's music or podcasts.
        try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)
        try startEngine()
        isArmed = true
        wanted = true
        if observers.isEmpty { observe() }
    }

    func disarm() {
        wanted = false
        cancelCapture()
        stopEngine()
        isArmed = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { throw ArmedError.noInput }
        guard let conv = AVAudioConverter(from: inFormat, to: outFormat) else { throw ArmedError.noInput }
        converter = conv
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buf, _ in
            self?.ingest(buf)
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
    }

    private func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    // MARK: Capture (call from the main thread)

    var isCapturing: Bool { q.sync { file != nil } }

    /// Starts writing: the pre-roll first, then live audio.
    func beginCapture() throws {
        guard isArmed else { throw ArmedError.notArmed }
        try q.sync {
            try? FileManager.default.removeItem(at: fileURL)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 24_000,
            ]
            let f = try AVAudioFile(forWriting: fileURL, settings: settings,
                                    commonFormat: .pcmFormatFloat32, interleaved: false)
            capturedFrames = 0
            capped = false
            for b in preRoll { try f.write(from: b); capturedFrames += AVAudioFramePosition(b.frameLength) }
            preRoll.removeAll(); preRollFrames = 0
            file = f
        }
    }

    /// Stops writing and returns the clip (pre-roll included) and its length.
    func endCapture() throws -> (Data, TimeInterval) {
        let frames: AVAudioFramePosition = try q.sync {
            guard file != nil else { throw ArmedError.notCapturing }
            file = nil   // releasing the AVAudioFile finishes the .m4a
            return capturedFrames
        }
        defer { try? FileManager.default.removeItem(at: fileURL) }  // never keep raw audio on the phone
        let data = try Data(contentsOf: fileURL)
        return (data, Double(frames) / Self.sampleRate)
    }

    /// Stops writing and throws the audio away.
    func cancelCapture() {
        q.sync { file = nil }
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: Audio thread

    private func ingest(_ buf: AVAudioPCMBuffer) {
        guard let conv = converter else { return }
        let ratio = outFormat.sampleRate / buf.format.sampleRate
        let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        // .noDataNow (not .endOfStream) keeps the resampler's state continuous across taps.
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard err == nil, out.frameLength > 0 else { return }
        q.async { [weak self] in self?.store(out) }
    }

    private func store(_ b: AVAudioPCMBuffer) {
        if let f = file {
            if capped { return }
            do { try f.write(from: b) } catch { return }
            capturedFrames += AVAudioFramePosition(b.frameLength)
            if Double(capturedFrames) >= Self.maxSeconds * Self.sampleRate {
                capped = true
                DispatchQueue.main.async { [weak self] in self?.onAutoStop?() }
            }
            return
        }
        // Not capturing: keep only the most recent preRollSeconds, in memory.
        preRoll.append(b)
        preRollFrames += b.frameLength
        let keep = AVAudioFrameCount(Self.preRollSeconds * Self.sampleRate)
        while let first = preRoll.first, preRollFrames - first.frameLength >= keep {
            preRoll.removeFirst()
            preRollFrames -= first.frameLength
        }
    }

    // MARK: Interruptions

    private func observe() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                        queue: .main) { [weak self] n in self?.interrupted(n) })
        // Route or hardware changes (e.g. headphones) stop the engine; restart it.
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                        queue: .main) { [weak self] _ in self?.restart(reason: "Audio route changed") })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil,
                                        queue: .main) { [weak self] _ in self?.restart(reason: "Audio system reset") })
    }

    private func interrupted(_ n: Notification) {
        guard wanted,
              let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            // The system has already stopped our audio.
            cancelCapture()
            stopEngine()
            if isArmed { isArmed = false; onStateChange?(false, "Interrupted (call, Siri or another app)") }
        } else {
            restart(reason: "Interruption ended")
        }
    }

    /// Tries to bring the engine back. From the background iOS usually refuses
    /// (`cannotStartRecording`); then the user has to open the app to re-arm.
    private func restart(reason: String) {
        guard wanted else { return }
        cancelCapture()
        stopEngine()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try startEngine()
            if !isArmed { isArmed = true; onStateChange?(true, "\(reason): re-armed") }
        } catch {
            let was = isArmed
            isArmed = false
            if was || reason == "Interruption ended" {
                onStateChange?(false, "\(reason): couldn't restart (\(error.localizedDescription))")
            }
        }
    }

    /// The app came to the foreground: if the user wants it armed but it isn't, try again.
    func rearmIfWanted() {
        guard wanted, !isArmed else { return }
        restart(reason: "App opened")
    }

    enum ArmedError: LocalizedError {
        case noInput, notArmed, notCapturing
        var errorDescription: String? {
            switch self {
            case .noInput: return "No microphone input available"
            case .notArmed: return "Mic not armed"
            case .notCapturing: return "Not recording"
            }
        }
    }
}
