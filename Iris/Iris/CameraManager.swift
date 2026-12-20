import Foundation
@preconcurrency import AVFoundation
import AppKit

enum CameraError: Error, LocalizedError {
    case noDeviceAvailable
    case permissionDenied
    case cannotAddInput
    case sessionConfigurationFailed

    var errorDescription: String? {
        switch self {
        case .noDeviceAvailable:
            return "No camera device found. Please connect a camera."
        case .permissionDenied:
            return "Iris needs camera access. Enable it in System Settings > Privacy & Security > Camera."
        case .cannotAddInput:
            return "Cannot configure camera."
        case .sessionConfigurationFailed:
            return "Failed to configure camera session."
        }
    }
}

class CameraManager: NSObject, @unchecked Sendable {

    // MARK: - Properties
    private let sessionQueue = DispatchQueue(label: "com.iris.app.camera.session", qos: .userInitiated)
    private let stateLock = NSLock()
    private var _captureSession: AVCaptureSession?
    private var _videoDevice: AVCaptureDevice?
    private var videoInput: AVCaptureDeviceInput?

    private var captureSession: AVCaptureSession? {
        get { stateLock.withLock { _captureSession } }
        set { stateLock.withLock { _captureSession = newValue } }
    }

    private var videoDevice: AVCaptureDevice? {
        get { stateLock.withLock { _videoDevice } }
        set { stateLock.withLock { _videoDevice = newValue } }
    }

    var previewLayer: AVCaptureVideoPreviewLayer?
    var isConfigured: Bool { captureSession != nil }
    var isSessionRunning: Bool { captureSession?.isRunning ?? false }
    var currentDevice: AVCaptureDevice? { videoDevice }
    var onCameraDidChange: (() -> Void)?
    var onCameraBecameAvailable: (() -> Void)?

    /// Native width/height aspect ratio of the active camera's video format.
    var currentAspectRatio: CGFloat {
        guard let device = videoDevice else { return 16.0 / 9.0 }
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        guard dimensions.width > 0, dimensions.height > 0 else { return 16.0 / 9.0 }
        return CGFloat(dimensions.width) / CGFloat(dimensions.height)
    }

    // MARK: - Init
    override init() {
        super.init()
        // After system sleep the AVCaptureDeviceInput is left in a dead state —
        // session may still report running, but no frames flow. Rebuild the
        // input on wake so the camera recovers without the user having to
        // reselect it from the menu.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        // If the user's preferred camera comes back at runtime (e.g. plugging
        // in an external camera), switch back to it from the fallback.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceWasConnected(_:)),
            name: .AVCaptureDeviceWasConnected,
            object: nil
        )
        // If the currently active device is unplugged, fall back to whatever
        // is still available so the window doesn't go permanently black.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(deviceWasDisconnected(_:)),
            name: .AVCaptureDeviceWasDisconnected,
            object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func systemDidWake() {
        guard let device = videoDevice else { return }
        Task { [weak self] in
            try? await self?.rebuildInput(for: device)
        }
    }

    @objc private func deviceWasConnected(_ notification: Notification) {
        guard let device = notification.object as? AVCaptureDevice else { return }

        // If the app launched without a camera (or setup previously failed),
        // let the delegate run full setup now that a camera is available.
        if !isConfigured {
            DispatchQueue.main.async { [weak self] in
                self?.onCameraBecameAvailable?()
            }
            return
        }

        guard let savedID = PreferencesManager.shared.selectedCameraID,
              device.uniqueID == savedID else { return }
        // Always rebuild when our preferred camera (re)connects: covers both
        // "we were on a fallback" and "we're nominally on it but the input
        // is stale because the device was just plugged in".
        Task { [weak self] in
            try? await self?.rebuildInput(for: device)
        }
    }

    @objc private func deviceWasDisconnected(_ notification: Notification) {
        guard let device = notification.object as? AVCaptureDevice,
              videoDevice?.uniqueID == device.uniqueID else { return }

        // Pick a still-available fallback. Don't touch the saved preference —
        // we want to switch back automatically if the original camera returns.
        let fallback: AVCaptureDevice? = {
            if let defaultDev = AVCaptureDevice.default(for: .video),
               defaultDev.uniqueID != device.uniqueID {
                return defaultDev
            }
            return Self.availableCameras().first { $0.uniqueID != device.uniqueID }
        }()

        guard let fallback else { return }

        Task { [weak self] in
            try? await self?.rebuildInput(for: fallback)
        }
    }

    // MARK: - Setup
    func setup(with device: AVCaptureDevice?) async throws {
        // Check permissions first
        let status = AVCaptureDevice.authorizationStatus(for: .video)

        switch status {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted {
                throw CameraError.permissionDenied
            }
        case .denied, .restricted:
            throw CameraError.permissionDenied
        @unknown default:
            throw CameraError.permissionDenied
        }

        // Configure session on dedicated serial queue
        let savedDeviceID = PreferencesManager.shared.selectedCameraID
        let configuredDevice: AVCaptureDevice = try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(throwing: CameraError.sessionConfigurationFailed)
                    return
                }

                let session = AVCaptureSession()
                session.beginConfiguration()

                // Get video device
                let selectedDevice: AVCaptureDevice?
                if let device = device {
                    selectedDevice = device
                } else if let savedDeviceID = savedDeviceID {
                    // Try to restore saved camera
                    selectedDevice = Self.availableCameras().first { $0.uniqueID == savedDeviceID }
                        ?? AVCaptureDevice.default(for: .video)
                } else {
                    selectedDevice = AVCaptureDevice.default(for: .video)
                }

                guard let videoDevice = selectedDevice else {
                    session.commitConfiguration()
                    continuation.resume(throwing: CameraError.noDeviceAvailable)
                    return
                }

                do {
                    let input = try AVCaptureDeviceInput(device: videoDevice)
                    guard session.canAddInput(input) else {
                        session.commitConfiguration()
                        continuation.resume(throwing: CameraError.cannotAddInput)
                        return
                    }
                    session.addInput(input)

                    if session.canSetSessionPreset(.high) {
                        session.sessionPreset = .high
                    }

                    session.commitConfiguration()

                    self.videoInput = input
                    self.stateLock.withLock {
                        self._captureSession = session
                        self._videoDevice = videoDevice
                    }

                    continuation.resume(returning: videoDevice)
                } catch {
                    session.commitConfiguration()
                    continuation.resume(throwing: error)
                }
            }
        }

        // Don't persist here: if the saved camera was unavailable and we fell
        // back to the default, we want to keep the user's original choice so
        // it can be restored when that camera reconnects. The preference is
        // only updated when the user explicitly picks a camera via
        // switchToCamera().

        // Create the preview layer on the main thread (CALayer is main-thread UI state).
        await MainActor.run {
            if let session = self.captureSession {
                self.makePreviewLayer(for: session)
            }
        }

        // Defensive: if the device was hot-replugged shortly before launch,
        // a freshly created AVCaptureDeviceInput sometimes attaches but
        // produces no frames until the input is cycled. Rebuild once on
        // sessionQueue before returning so startSession() runs cleanly after it.
        if let savedID = savedDeviceID, configuredDevice.uniqueID == savedID {
            try? await rebuildInput(for: configuredDevice)
        }
    }

    @MainActor
    @discardableResult
    func makePreviewLayer(for session: AVCaptureSession) -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        self.previewLayer = layer
        return layer
    }

    // MARK: - Session Control
    func startSession() {
        sessionQueue.async { [weak self] in
            guard let session = self?.captureSession, !session.isRunning else { return }
            session.startRunning()
        }
    }

    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let session = self?.captureSession, session.isRunning else { return }
            session.stopRunning()
        }
    }

    // MARK: - Device Enumeration
    static func availableCameras() -> [AVCaptureDevice] {
        let deviceTypes: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            deviceTypes = [.builtInWideAngleCamera, .external, .continuityCamera]
        } else {
            deviceTypes = [.builtInWideAngleCamera, .externalUnknown]
        }
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        return discoverySession.devices
    }

    // MARK: - Device Switching

    /// User-driven camera switch. Persists the choice as the preferred camera.
    func switchToCamera(_ device: AVCaptureDevice) async throws {
        try await rebuildInput(for: device)
        PreferencesManager.shared.selectedCameraID = device.uniqueID
    }

    /// Rebuilds the capture input for `device` atomically on `sessionQueue`
    /// without touching the saved preference. Used for non-user-initiated
    /// switches (wake recovery, preferred-camera reconnect) so a transient
    /// fallback never overwrites the user's actual choice.
    private func rebuildInput(for device: AVCaptureDevice) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [weak self] in
                guard let self = self, let session = self.captureSession else {
                    continuation.resume()
                    return
                }

                let wasRunning = session.isRunning
                if wasRunning {
                    session.stopRunning()
                }

                session.beginConfiguration()

                let oldInput = self.videoInput
                if let oldInput = oldInput {
                    session.removeInput(oldInput)
                }

                do {
                    let newInput = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(newInput) else {
                        if let oldInput = oldInput, session.canAddInput(oldInput) {
                            session.addInput(oldInput)
                        }
                        session.commitConfiguration()
                        if wasRunning {
                            session.startRunning()
                        }
                        continuation.resume(throwing: CameraError.cannotAddInput)
                        return
                    }
                    session.addInput(newInput)
                    session.commitConfiguration()

                    self.videoDevice = device
                    self.videoInput = newInput

                    if wasRunning {
                        session.startRunning()
                    }
                    DispatchQueue.main.async { [weak self] in
                        self?.onCameraDidChange?()
                    }
                    continuation.resume()
                } catch {
                    if let oldInput = oldInput, session.canAddInput(oldInput) {
                        session.addInput(oldInput)
                    }
                    session.commitConfiguration()
                    if wasRunning {
                        session.startRunning()
                    }
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
