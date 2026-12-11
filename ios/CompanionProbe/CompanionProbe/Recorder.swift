import AVFoundation
import Foundation

/// iPhone-microphone recorder: AAC in an .m4a container, 16 kHz mono, 24 kbps.
/// Phase 0 note: iOS only lets this start while the app is in the foreground.
final class Recorder: NSObject, AVAudioRecorderDelegate {
    static let maxSeconds: TimeInterval = 30

    private var recorder: AVAudioRecorder?
    private(set) var startedAt: Date?
    private let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("agentflow-clip.m4a")

    var isRecording: Bool { recorder?.isRecording ?? false }

    func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async { done(granted) }
        }
    }

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        try? FileManager.default.removeItem(at: fileURL)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let rec = try AVAudioRecorder(url: fileURL, settings: settings)
        rec.delegate = self
        guard rec.record(forDuration: Self.maxSeconds) else { throw RecorderError.startFailed }
        recorder = rec
        startedAt = Date()
    }

    /// Stops and returns the recorded bytes plus the client-measured duration.
    func stop() throws -> (Data, TimeInterval) {
        guard let rec = recorder else { throw RecorderError.notRecording }
        let duration = rec.currentTime
        rec.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let data = try Data(contentsOf: fileURL)
        try? FileManager.default.removeItem(at: fileURL)  // never keep raw audio on the phone
        return (data, duration)
    }

    enum RecorderError: LocalizedError {
        case startFailed, notRecording
        var errorDescription: String? {
            self == .startFailed ? "Recorder failed to start" : "Not recording"
        }
    }
}
