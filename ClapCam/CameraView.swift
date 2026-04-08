import SwiftUI
import AVFoundation
import Photos

struct CameraView: View {
    @StateObject private var cameraManager = CameraManager()
    @State private var showAlert = false
    @State private var alertMessage = ""
    @State private var isShowingPhotoReview = false

    var body: some View {
        ZStack {
            // Camera Preview
            CameraPreviewView(session: cameraManager.session)
                .ignoresSafeArea()

            // Permission Denied UI
            if cameraManager.authorizationStatus == .denied || cameraManager.authorizationStatus == .restricted {
                PermissionDeniedView()
            }

            // Authorization Check UI
            if cameraManager.authorizationStatus == .notDetermined {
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
            await cameraManager.requestAuthorization()

            if cameraManager.authorizationStatus == .denied {
                alertMessage = "Camera access is required. Please enable it in Settings."
                showAlert = true
            }
        }
        .onDisappear {
            cameraManager.stopSession()
        }
        .onAppear {
            cameraManager.startSession()
        }
        .alert(isPresented: $showAlert) {
            Alert(
                title: Text("Camera Access"),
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

    // MARK: - Camera Controls Overlay
    private var cameraControlsOverlay: some View {
        VStack {
            // Top Controls
            HStack {
                Button(action: {}) {
                    Image(systemName: "bolt.slash.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.white)
                }
                .frame(width: 44, height: 44)

                Spacer()

                Button(action: {}) {
                    Image(systemName: "livephoto")
                        .font(.system(size: 24))
                        .foregroundColor(.white)
                }
                .frame(width: 44, height: 44)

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

            Spacer()

            // Bottom Controls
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
    }

    // MARK: - Photo Capture
    private func capturePhoto() {
        cameraManager.capturePhoto { result in
            switch result {
            case .success:
                // Photo captured successfully - save to photo library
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
                    .scaledToFit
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
struct PermissionDeniedView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "camera.fill.badge.xmark")
                .font(.system(size: 80))
                .foregroundColor(.gray)

            Text("Camera Access Required")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(.white)

            Text("Clap Cam needs access to your camera to take photos.\nPlease enable camera access in Settings.")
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
