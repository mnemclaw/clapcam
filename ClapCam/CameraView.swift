import SwiftUI
import AVFoundation
import Photos

struct CameraView: View {
    @StateObject private var cameraManager = CameraManager()
    @StateObject private var audioManager = AudioManager()
    @State private var showAlert = false
    @State private var alertMessage = ""
    @State private var isShowingPhotoReview = false
    @State private var showTriggerFlash = false

    var body: some View {
        ZStack {
            // Camera Preview
            CameraPreviewView(session: cameraManager.session)
                .ignoresSafeArea()

            // Trigger feedback flash
            if showTriggerFlash {
                Color.white
                    .ignoresSafeArea()
                    .opacity(0.5)
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.1), value: showTriggerFlash)
            }

            // Permission Denied UI
            if cameraManager.authorizationStatus == .denied || cameraManager.authorizationStatus == .restricted {
                PermissionDeniedView(permissionType: .camera)
            } else if audioManager.micPermissionStatus == .denied {
                PermissionDeniedView(permissionType: .microphone)
            }

            // Authorization Check UI
            if cameraManager.authorizationStatus == .notDetermined ||
               (cameraManager.isAuthorized && audioManager.micPermissionStatus == .notDetermined) {
                Color.black
                    .ignoresSafeArea()
                ProgressView("Checking permissions...")
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .foregroundColor(.white)
            }

            // Camera Controls Overlay
            if cameraManager.isAuthorized {
                cameraControlsOverlay
            }
        }
        .task {
            // Request camera permission
            await cameraManager.requestAuthorization()

            if cameraManager.authorizationStatus == .denied {
                alertMessage = "Camera access is required. Please enable it in Settings."
                showAlert = true
                return
            }

            // Request microphone permission for clap detection
            _ = await audioManager.requestMicrophonePermission()

            if audioManager.micPermissionStatus == .denied {
                alertMessage = "Microphone access is required for clap detection. Please enable it in Settings."
                showAlert = true
            } else {
                // Start listening for claps
                setupAudioTrigger()
            }
        }
        .onDisappear {
            cameraManager.stopSession()
            audioManager.stopListening()
        }
        .onAppear {
            cameraManager.startSession()
            if audioManager.micPermissionStatus == .authorized {
                try? audioManager.startListening()
            }
        }
        .alert(isPresented: $showAlert) {
            Alert(
                title: Text("Permissions"),
                message: Text(alertMessage),
                dismissButton: .default(Text("OK"))
            )
        }
        .sheet(isPresented: $isShowingPhotoReview) {
            if let photo = cameraManager.lastCapturedPhoto {
                PhotoReviewView(photo: photo, isPresented: $isShowingPhotoReview)
            }
        }
    }

    // MARK: - Setup Audio Trigger
    private func setupAudioTrigger() {
        audioManager.onTriggerDetected = {
            self.triggerPhotoCapture()
        }

        do {
            try audioManager.startListening()
        } catch {
            print("Failed to start audio listening: \(error)")
        }
    }

    // MARK: - Trigger Photo Capture
    private func triggerPhotoCapture() {
        // Haptic feedback
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)

        // Visual feedback - flash white
        withAnimation(.easeInOut(duration: 0.05)) {
            showTriggerFlash = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation(.easeInOut(duration: 0.15)) {
                showTriggerFlash = false
            }
        }

        // Capture photo
        capturePhoto()
    }

    // MARK: - Camera Controls Overlay
    private var cameraControlsOverlay: some View {
        VStack {
            // Top Controls
            topControls

            Spacer()

            // Audio Level Indicator
            if audioManager.isListening {
                audioLevelIndicator
            }

            // Bottom Controls
            bottomControls
        }
    }

    // MARK: - Top Controls
    private var topControls: some View {
        HStack {
            Button(action: { cameraManager.toggleFlash() }) {
                Image(systemName: cameraManager.isFlashOn ? "bolt.fill" : "bolt.slash.fill")
                    .font(.system(size: 24))
                    .foregroundColor(.white)
            }
            .frame(width: 44, height: 44)

            Spacer()

            // Audio Listening Indicator
            HStack(spacing: 6) {
                Image(systemName: audioManager.isListening ? "mic.fill" : "mic.slash.fill")
                    .font(.system(size: 14))
                Text(audioManager.isListening ? "Listening" : "Muted")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(audioManager.isListening ? Color.green : Color.gray)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.6))
            .cornerRadius(12)

            Spacer()

            Button(action: { cameraManager.toggleCamera() }) {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 24))
                    .foregroundColor(.white)
            }
            .frame(width: 44, height: 44)
        }
        .padding(.horizontal, 20)
        .padding(.top, 60)
    }

    // MARK: - Audio Level Indicator
    private var audioLevelIndicator: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<10) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(
                            audioManager.currentLevel > Float(index) / 10.0
                            ? Color.green
                            : Color.white.opacity(0.3)
                        )
                        .frame(width: 4, height: CGFloat.random(in: 12...20))
                        .animation(.easeInOut(duration: 0.05), value: audioManager.currentLevel)
                }
            }
            .frame(height: 20)

            // Sensitivity Slider
            VStack(spacing: 4) {
                HStack {
                    Text("Sensitivity")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(Int(audioManager.sensitivity * 100))%")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.8))
                }
                .padding(.horizontal, 20)

                Slider(value: $audioManager.sensitivity, in: 0.0...1.0)
                    .tint(Color.green)
                    .padding(.horizontal, 20)
            }
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.6))
            .cornerRadius(12)
            .padding(.horizontal, 40)
        }
        .padding(.bottom, 20)
    }

    // MARK: - Bottom Controls
    private var bottomControls: some View {
        VStack(spacing: 30) {
            // Capture Mode Selector (placeholder)
            HStack(spacing: 30) {
                Text("VIDEO")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))

                Text("PHOTO")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.yellow)

                Text("PORTRAIT")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
            }

            // Shutter Controls
            HStack {
                // Gallery Thumbnail (placeholder)
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.5))
                        .frame(width: 60, height: 60)

                    if let thumbnail = cameraManager.lastCapturedPhoto {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 50, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    } else {
                        Image(systemName: "photo.on.rectangle.angled")
                            .foregroundColor(.white)
                            .font(.system(size: 24))
                    }
                }
                .onTapGesture {
                    if cameraManager.lastCapturedPhoto != nil {
                        isShowingPhotoReview = true
                    }
                }

                Spacer()

                // Shutter Button
                ShutterButton(isFlashOn: cameraManager.isFlashOn, isCapturing: cameraManager.isCapturing) {
                    capturePhoto()
                }

                Spacer()

                // Flip Camera Button
                Button(action: { cameraManager.toggleCamera() }) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.white.opacity(0.9))
                }
                .frame(width: 60, height: 60)
            }
            .padding(.horizontal, 40)
        }
        .padding(.bottom, 50)
    }

    // MARK: - Photo Capture
    private func capturePhoto() {
        cameraManager.capturePhoto { result in
            switch result {
            case .success:
                if let photo = cameraManager.lastCapturedPhoto {
                    savePhotoToLibrary(photo)
                }
            case .failure(let error):
                alertMessage = "Failed to capture photo: \(error.localizedDescription)"
                showAlert = true
            }
        }
    }

    private func savePhotoToLibrary(_ photo: UIImage) {
        PHPhotoLibrary.requestAuthorization { status in
            guard status == .authorized else { return }

            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: photo)
            }) { success, error in
                if let error = error {
                    print("Error saving photo: \(error)")
                }
            }
        }
    }
}

// MARK: - Shutter Button Component
struct ShutterButton: View {
    let isFlashOn: Bool
    let isCapturing: Bool
    let action: () -> Void

    var body: some View {
        ZStack {
            // Outer ring
            Circle()
                .stroke(Color.white, lineWidth: 4)
                .frame(width: 80, height: 80)

            // Inner circle
            Circle()
                .fill(isCapturing ? Color.red : Color.white)
                .frame(width: 65, height: 65)
                .scaleEffect(isCapturing ? 0.9 : 1.0)
                .animation(.easeInOut(duration: 0.1), value: isCapturing)
        }
        .onTapGesture(perform: action)
    }
}

// MARK: - Photo Review View
struct PhotoReviewView: View {
    let photo: UIImage
    @Binding var isPresented: Bool

    var body: some View {
        NavigationView {
            VStack {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.black)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Close") {
                        isPresented = false
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    ShareLink(item: Image(uiImage: photo), preview: SharePreview("Photo", image: Image(uiImage: photo))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}

// MARK: - Permission Denied View
enum PermissionType {
    case camera
    case microphone
}

struct PermissionDeniedView: View {
    let permissionType: PermissionType

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: permissionType == .camera ? "camera.fill.badge.xmark" : "mic.fill.badge.xmark")
                .font(.system(size: 80))
                .foregroundColor(.gray)

            Text(permissionType == .camera ? "Camera Access Required" : "Microphone Access Required")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(.white)

            Text(permissionType == .camera
                 ? "Clap Cam needs access to your camera to take photos.\nPlease enable camera access in Settings."
                 : "Clap Cam needs microphone access to detect clap sounds for hands-free photo capture.\nPlease enable microphone access in Settings.")
                .font(.body)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Button(action: openSettings) {
                Text("Open Settings")
                    .fontWeight(.medium)
                    .foregroundColor(.white)
                    .padding(.horizontal, 30)
                    .padding(.vertical, 12)
                    .background(Color.accentColor)
                    .cornerRadius(8)
            }
            .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

#Preview {
    CameraView()
}
