import AVFoundation
import CoreImage

class CameraManager: ObservableObject {
    // MARK: - Published Properties
    @Published var session = AVCaptureSession()
    @Published var isAuthorized = false
    @Published var authorizationStatus: AVAuthorizationStatus = .notDetermined
    @Published var captureError: Error?
    @Published var isFlashOn = false
    @Published var isCapturing = false
    @Published var lastCapturedPhoto: UIImage?

    // MARK: - Private Properties
    private let sessionQueue = DispatchQueue(label: "com.mnemclaw.clapcam.session")
    private var videoDeviceInput: AVCaptureDeviceInput?
    private let photoOutput = AVCapturePhotoOutput()
    private var currentCamera: AVCaptureDevice?
    private var photoCaptureCompletion: ((Result<UIImage, Error>) -> Void)?

    // MARK: - Permissions
    func requestAuthorization() async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        await MainActor.run {
            self.authorizationStatus = status
        }

        if status == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            await MainActor.run {
                self.isAuthorized = granted
                self.authorizationStatus = granted ? .authorized : .denied
            }
        } else {
            await MainActor.run {
                self.isAuthorized = status == .authorized
            }
        }

        if await MainActor.run(body: { isAuthorized }) {
            await setupCamera()
        }
    }

    // MARK: - Session Setup
    @MainActor
    func setupCamera() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                self?.configureSession()
                continuation.resume()
            }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Video Input
        guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            print("Failed to get video device")
            return
        }

        do {
            let videoInput = try AVCaptureDeviceInput(device: videoDevice)
            if session.canAddInput(videoInput) {
                session.addInput(videoInput)
                self.videoDeviceInput = videoInput
                self.currentCamera = videoDevice
            }
        } catch {
            print("Failed to create video input: \(error)")
            return
        }

        // Photo Output
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.isHighResolutionCaptureEnabled = true
            photoOutput.maxPhotoQualityPrioritization = .quality
        }

        // Start running on background queue
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.session.startRunning()
        }
    }

    // MARK: - Camera Controls
    func toggleCamera() {
        sessionQueue.async { [weak self] in
            guard let self = self,
                  let currentInput = self.videoDeviceInput else { return }

            let currentPosition = currentInput.device.position
            let newPosition: AVCaptureDevice.Position = currentPosition == .back ? .front : .back

            guard let newDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: newPosition) else { return }

            do {
                let newInput = try AVCaptureDeviceInput(device: newDevice)

                self.session.beginConfiguration()
                self.session.removeInput(currentInput)

                if self.session.canAddInput(newInput) {
                    self.session.addInput(newInput)
                    self.videoDeviceInput = newInput
                    self.currentCamera = newDevice
                } else {
                    self.session.addInput(currentInput)
                }

                self.session.commitConfiguration()
            } catch {
                print("Failed to toggle camera: \(error)")
            }
        }
    }

    func toggleFlash() {
        isFlashOn.toggle()
    }

    // MARK: - Photo Capture
    func capturePhoto(completion: @escaping (Result<UIImage, Error>) -> Void) {
        guard !isCapturing else { return }

        isCapturing = true
        self.photoCaptureCompletion = completion

        sessionQueue.async { [weak self] in
            guard let self = self else { return }

            let settings = AVCapturePhotoSettings()
            settings.isHighResolutionPhotoEnabled = true
            settings.photoQualityPrioritization = .quality

            if self.photoOutput.supportedFlashModes.contains(.auto) {
                settings.flashMode = self.isFlashOn ? .on : .off
            }

            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: - Cleanup
    func stopSession() {
        sessionQueue.async { [weak self] in
            self?.session.stopRunning()
        }
    }

    func startSession() {
        sessionQueue.async { [weak self] in
            if let session = self?.session, !session.isRunning {
                session.startRunning()
            }
        }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate
extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        defer { isCapturing = false }

        if let error = error {
            photoCaptureCompletion?(.failure(error))
            return
        }

        guard let photoData = photo.fileDataRepresentation(),
              let image = UIImage(data: photoData) else {
            photoCaptureCompletion?(.failure(CameraError.invalidPhotoData))
            return
        }

        lastCapturedPhoto = image
        photoCaptureCompletion?(.success(image))
    }
}

// MARK: - Errors
enum CameraError: Error {
    case invalidPhotoData
    case sessionSetupFailed
    case deviceNotAvailable

    var localizedDescription: String {
        switch self {
        case .invalidPhotoData:
            return "Could not process photo data"
        case .sessionSetupFailed:
            return "Failed to set up camera session"
        case .deviceNotAvailable:
            return "Camera device not available"
        }
    }
}
