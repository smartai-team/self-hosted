import AVFoundation
import Foundation

@MainActor
final class SATTalkAudioSession {
    enum Cue: String {
        case ready = "voice-ready"
        case waiting = "voice-waiting"
    }

    enum Route: Equatable {
        case receiver
        case speaker
        case bluetooth
        case headphones

        var label: String {
            switch self {
            case .receiver: "iPhone"
            case .speaker: "Speaker"
            case .bluetooth: "Bluetooth"
            case .headphones: "Headphones"
            }
        }
    }

    var route: Route = .receiver
    var interruptionHandler: ((Bool) -> Void)?
    var routeChangeHandler: ((Route) -> Void)?

    private let audioSession = AVAudioSession.sharedInstance()
    private var activated = false
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []

    init() {
        observers.append(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: audioSession,
                queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.handleInterruption(notification)
                }
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: audioSession,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshRoute()
                }
            }
        )
        refreshRoute()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func playCue(_ cue: Cue) {
        stopCue()
        guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"),
              let cuePlayer = try? AVAudioPlayer(contentsOf: url) else { return }
        cuePlayer.numberOfLoops = cue == .waiting ? -1 : 0
        cuePlayer.volume = cue == .waiting ? 0.24 : 0.45
        player = cuePlayer
        cuePlayer.play()
    }

    func stopCue() {
        player?.stop()
        player = nil
    }

    func requestPermission() async -> Bool {
        let application = AVAudioApplication.shared
        if application.recordPermission == .granted { return true }
        if application.recordPermission == .denied { return false }
        return await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { allowed in
                continuation.resume(returning: allowed)
            }
        }
    }

    func activate() throws {
        try audioSession.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
        )
        try audioSession.setPreferredIOBufferDuration(0.02)
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        activated = true
        refreshRoute()
    }

    func deactivate() {
        guard activated else { return }
        do {
            try audioSession.setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        } catch { /* A later retirement can retry releasing this session. */ }
    }

    func useSpeaker(_ enabled: Bool) throws {
        try audioSession.overrideOutputAudioPort(enabled ? .speaker : .none)
        refreshRoute()
    }

    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            interruptionHandler?(true)
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
            // The call controller offers explicit recovery; never reopen the microphone here.
            _ = shouldResume
            interruptionHandler?(false)
        @unknown default:
            break
        }
    }

    private func refreshRoute() {
        let outputs = audioSession.currentRoute.outputs
        let next: Route
        if outputs.contains(where: { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }) {
            next = .bluetooth
        } else if outputs.contains(where: { [.headphones, .headsetMic, .airPlay].contains($0.portType) }) {
            next = .headphones
        } else if outputs.contains(where: { $0.portType == .builtInSpeaker }) {
            next = .speaker
        } else {
            next = .receiver
        }
        route = next
        routeChangeHandler?(next)
    }
}
