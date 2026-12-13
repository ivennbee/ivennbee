// Voice input: records 16 kHz mono WAV with the Mac's microphone and hands it to the chat as base64.
// The AI model listens to the audio itself, so Telugu, English and mixed speech all work.
import AVFoundation

enum Voice {
    static var recorder: AVAudioRecorder?
    static var file: URL?

    static func handle(_ cmd: String, reply: @escaping ([String: Any]) -> Void) {
        switch cmd {
        case "start":
            withMic { granted in
                guard granted else {
                    return reply(["error": "Ivennbee needs microphone access. Allow it in System Settings → Privacy & Security → Microphone, then try again."])
                }
                reply(start() ? ["ok": true] : ["error": "Couldn't start the microphone."])
            }
        case "stop":
            guard let r = recorder, let f = file else { return reply(["error": "Not recording."]) }
            let secs = r.currentTime
            r.stop(); recorder = nil
            defer { try? FileManager.default.removeItem(at: f) }
            guard let d = try? Data(contentsOf: f), d.count > 1000 else { return reply(["error": "Didn't catch any sound. Try again."]) }
            reply(["data": d.base64EncodedString(), "seconds": secs])
        default: // cancel
            recorder?.stop(); recorder = nil
            if let f = file { try? FileManager.default.removeItem(at: f) }
            reply(["ok": true])
        }
    }

    static func withMic(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    static func start() -> Bool {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("ivb-voice-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        guard let r = try? AVAudioRecorder(url: f, settings: settings) else { return false }
        r.record(forDuration: 61)
        recorder = r; file = f
        return r.isRecording
    }
}
