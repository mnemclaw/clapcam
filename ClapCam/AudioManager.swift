import AVFoundation
import Combine

class AudioManager: ObservableObject {
    // MARK: - Published Properties
    @Published var isListening: Bool = false
    @Published var sensitivity: Float = 0.5 {
        didSet {
            updateThreshold()
        }
    }
    @Published var currentLevel: Float = 0.0
    @Published var micPermissionStatus: AVAuthorizationStatus = .notDetermined

    // MARK: - Private Properties
    private let audioEngine = AVAudioEngine()
    private let audioSession = AVAudioSession.sharedInstance()
    private var detectionThreshold: Float = 0.05
    private var lastTriggerTime: Date = Date.distantPast
    private let debounceInterval: TimeInterval = 0.4 // 400ms debounce

    // MARK: - Callbacks
    var onTriggerDetected: (() -> Void)?

    // MARK: - Initialization
    init() {
        micPermissionStatus = audioSession.recordPermission
        updateThreshold()
        setupNotifications()
    }

    deinit {
        stopListening()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Permission Handling
    func requestMicrophonePermission() async -> Bool {
        return await withCheckedContinuation { continuation in
            audioSession.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    self?.micPermissionStatus = granted ? .authorized : .denied
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    @discardableResult
    func checkMicrophonePermission() -> AVAuthorizationStatus {
        let status = audioSession.recordPermission
        micPermissionStatus = status
        return status
    }

    // MARK: - Audio Session Management
    func startListening() throws {
        guard !isListening else { return }

        // Check permission
        guard micPermissionStatus == .authorized else {
            throw AudioManagerError.microphonePermissionNotGranted
        }

        // Configure audio session for camera + microphone
        do {
            try audioSession.setCategory(.playAndRecord,
                                         mode: .videoRecording,
                                         options: [.defaultToSpeaker, .mixWithOthers])
            try audioSession.setActive(true)
        } catch {
            throw AudioManagerError.sessionActivationFailed(error)
        }

        // Setup audio engine
        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        // Install tap for real-time audio processing (512 samples = ~11.6ms at 44.1kHz)
        inputNode.installTap(onBus: 0,
                             bufferSize: 512,
                             format: inputFormat) { [weak self] buffer, _ in
            self?.processAudioBuffer(buffer)
        }

        // Start engine
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw AudioManagerError.engineStartFailed(error)
        }

        await MainActor.run {
            self.isListening = true
            self.currentLevel = 0.0
        }
    }

    func stopListening() {
        guard isListening else { return }

        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        audioEngine.reset()

        do {
            try audioSession.setActive(false)
        } catch {
            print("Error deactivating audio session: \(error)")
        }

        isListening = false
        currentLevel = 0.0
    }

    // MARK: - Sensitivity Configuration
    /// Maps 0.0-1.0 slider to RMS threshold
    /// 0.0 = low sensitivity (needs loud clap, threshold = 0.1)
    /// 1.0 = high sensitivity (catches quiet claps, threshold = 0.001)
    private func updateThreshold() {
        let normalized = max(0.0, min(1.0, sensitivity))
        // Map to threshold range: 0.1 (low sensitivity) down to 0.001 (high sensitivity)
        // Using logarithmic-like scale for better control
        detectionThreshold = 0.001 + (1.0 - normalized) * 0.099
    }

    func setSensitivity(_ value: Float) {
        sensitivity = max(0.0, min(1.0, value))
    }

    // MARK: - Audio Processing
    private func processAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        // Calculate RMS energy
        var sum: Float = 0.0
        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameLength))

        // Update UI level (normalize roughly to 0-1 range)
        DispatchQueue.main.async { [weak self] in
            self?.currentLevel = min(1.0, rms * 20.0) // Scale for better visualization
        }

        // Detect clap: energy spike above threshold with debouncing
        if rms > detectionThreshold {
            let now = Date()
            let timeSinceLastTrigger = now.timeIntervalSince(lastTriggerTime)

            if timeSinceLastTrigger > debounceInterval {
                lastTriggerTime = now
                DispatchQueue.main.async { [weak self] in
                    self?.onTriggerDetected?()
                }
            }
        }
    }

    // MARK: - Notification Handling
    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }

        switch type {
        case .began:
            // Pause detection during interruption (phone call, Siri)
            if isListening {
                stopListening()
            }
        case .ended:
            // Attempt to resume if we were listening before
            if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume) {
                do {
                    try startListening()
                } catch {
                    print("Failed to restart audio after interruption: \(error)")
                }
            }
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        // Handle headphone/bluetooth changes
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }

        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            // Restart if device changed
            if isListening {
                stopListening()
                do {
                    try startListening()
                } catch {
                    print("Failed to restart audio after route change: \(error)")
                }
            }
        default:
            break
        }
    }
}

// MARK: - Errors
enum AudioManagerError: Error, LocalizedError {
    case microphonePermissionNotGranted
    case sessionActivationFailed(Error)
    case engineStartFailed(Error)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionNotGranted:
            return "Microphone permission not granted"
        case .sessionActivationFailed(let error):
            return "Failed to activate audio session: \(error.localizedDescription)"
        case .engineStartFailed(let error):
            return "Failed to start audio engine: \(error.localizedDescription)"
        }
    }
}
