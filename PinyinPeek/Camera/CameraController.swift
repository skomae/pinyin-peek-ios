import AVFoundation
import Observation
import UIKit

/// The camera: session lifecycle, lens choice, and photo capture.
///
/// Ported from skomae/pinyin-peek's CameraX controller: the preview runs at
/// the session's preset, a shot is taken at full quality, and the photo comes
/// back turned upright — every later coordinate lives in those pixels.
@MainActor
@Observable
final class CameraController: NSObject, AVCapturePhotoCaptureDelegate {

    struct Lens: Identifiable {
        let device: AVCaptureDevice
        var id: String { device.uniqueID }
        var label: String {
            switch device.position {
            case .back:
                return device.deviceType == .builtInUltraWideCamera ? "Ultra wide" : "Back"
            case .front: return "Front"
            default: return "Camera"
            }
        }
    }

    let previewLayer = AVCaptureVideoPreviewLayer()
    private(set) var lenses: [Lens] = []
    private(set) var currentLens: Lens?
    private(set) var isRunning = false

    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "com.skomae.pinyinpeek.camera")
    private var videoInput: AVCaptureDeviceInput?
    private var captureCompletion: ((UIImage?) -> Void)?

    override init() {
        super.init()
        // Device discovery waits for camera access: before the user answers the
        // permission prompt there are no devices to find, and configuring then
        // would leave the session input-less forever.
        session.beginConfiguration()
        session.sessionPreset = .photo
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            // The per-shot settings ask for .quality; an output whose ceiling
            // stays at the .balanced default throws on the shutter — that was
            // the first device build's crash.
            photoOutput.maxPhotoQualityPrioritization = .quality
        }
        session.commitConfiguration()
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspect
    }

    /// Finds the cameras and connects one. Called from `start()`, which runs
    /// after the permission ask; safe to call repeatedly — the first
    /// pre-permission attempt legitimately finds nothing, and the grant has to
    /// trigger another one, so it retries whenever no input is connected.
    private func configureDevicesIfNeeded() {
        guard videoInput == nil else { return }
        // The front camera is a builtInWideAngleCamera too — position filters
        // it, the type list does not name it.
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera],
            mediaType: .video, position: .unspecified)
        lenses = discovery.devices.map { Lens(device: $0) }
        // A read starts on the back wide camera, the way it does on Android.
        let preferred = lenses.first { $0.device.position == .back && $0.device.deviceType == .builtInWideAngleCamera }
            ?? lenses.first
        if let preferred { setInput(preferred.device) }
    }

    private func setInput(_ device: AVCaptureDevice) {
        session.beginConfiguration()
        if let input = videoInput { session.removeInput(input) }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
                videoInput = input
                currentLens = Lens(device: device)
            }
        } catch {
            // A lens that cannot be opened is simply not offered.
        }
        session.commitConfiguration()
    }

    /// Switches the live camera. The preview follows without a restart.
    func select(_ lens: Lens) {
        guard lens.device != currentLens?.device else { return }
        setInput(lens.device)
    }

    func start() {
        // Runs after the permission ask; connects the cameras when access
        // allows it, and retries on every later call until an input exists.
        configureDevicesIfNeeded()
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
        isRunning = true
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        isRunning = false
    }

    /// Whether a shot can actually be taken: a camera is connected and the
    /// session is live. Handing the shutter to a session with no input is what
    /// crashed the first device build.
    var canCapture: Bool { videoInput != nil && session.isRunning }

    /// Takes one shot at full quality. The photo comes back turned upright.
    func capturePhoto(completion: @escaping (UIImage?) -> Void) {
        guard canCapture else {
            completion(nil)
            return
        }
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .quality
        captureCompletion = completion
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput,
                                 didFinishProcessingPhoto photo: AVCapturePhoto,
                                 error: (any Error)?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        Task { @MainActor in
            let completion = self.captureCompletion
            self.captureCompletion = nil
            guard let data, let image = UIImage(data: data) else {
                completion?(nil)
                return
            }
            completion?(Self.upright(image))
        }
    }

    /// Asks for camera access. The app is useless without it, but the photo
    /// picker still works without permission.
    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Turns a photo upright at full resolution, the way the Android pipeline
    /// rotates the ImageProxy: one point per pixel, so every later coordinate
    /// lives in photo pixels.
    static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }
    }
}