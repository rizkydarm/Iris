import Cocoa
import Sparkle
import os.log

class AppDelegate: NSObject, NSApplicationDelegate {

    private static let logger = Logger(subsystem: "com.iris.app", category: "AppDelegate")

    private var cameraManager: CameraManager!
    private var circularWindow: CircularWindow?
    private var menuBarController: MenuBarController!

    // Sparkle updater: starts on init, performs scheduled checks, and backs
    // the "Check for Updates…" menu item.
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        Self.logger.debug("applicationDidFinishLaunching started")

        // Initialize camera manager
        cameraManager = CameraManager()
        Self.logger.debug("CameraManager initialized")

        // Initialize menu bar controller immediately (so user sees the icon)
        menuBarController = MenuBarController(cameraManager: cameraManager)
        menuBarController.updaterController = updaterController
        menuBarController.onRequestSetup = { [weak self] in
            Task { [weak self] in
                await self?.setupCameraAndWindow(showAlertOnFailure: true)
            }
        }
        Self.logger.debug("MenuBarController initialized")
        menuBarController.setupMenuBar()
        Self.logger.debug("Menu bar setup complete")

        cameraManager.onCameraBecameAvailable = { [weak self] in
            Task { [weak self] in
                await self?.setupCameraAndWindow(showAlertOnFailure: false)
            }
        }

        HotkeyManager.shared.setToggleAction { [weak self] in
            self?.menuBarController.toggleWindow()
        }
        HotkeyManager.shared.setRegistrationFailedCallback { [weak self] message in
            Self.logger.error("Hotkey registration failed: \(message)")
            DispatchQueue.main.async {
                self?.showHotkeyError(message)
            }
        }
        HotkeyManager.shared.startMonitoring()
        Self.logger.debug("HotkeyManager initialized")

        // Request camera permission and setup
        Task {
            await setupCameraAndWindow(showAlertOnFailure: true)
        }
    }

    private var isSettingUpCamera = false

    @MainActor
    private func setupCameraAndWindow(showAlertOnFailure: Bool) async {
        guard circularWindow == nil, !isSettingUpCamera else { return }
        isSettingUpCamera = true
        defer { isSettingUpCamera = false }

        do {
            try await cameraManager.setup(with: nil)

            // Restore or use default size
            let size = PreferencesManager.shared.windowSize
            let window = CircularWindow(
                cameraManager: cameraManager,
                size: size
            )
            circularWindow = window

            // Set up right-click menu on window
            window.menuProvider = { [weak self] in
                self?.menuBarController.createMenu()
            }

            // Give the window to the menu bar controller
            menuBarController.setWindow(window)

            // Keep rectangle aspect ratio synced when switching cameras
            cameraManager.onCameraDidChange = { [weak self] in
                self?.circularWindow?.updateAspectRatio()
            }

            // Show window if it was visible last time (or user explicitly requested it)
            if PreferencesManager.shared.windowVisible || !showAlertOnFailure {
                window.show()
            }
        } catch {
            Self.logger.error("Camera setup failed: \(error.localizedDescription)")
            if showAlertOnFailure {
                showPermissionError(error)
            }
        }
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        // Save window state
        if let window = circularWindow {
            PreferencesManager.shared.windowVisible = window.isVisible
            PreferencesManager.shared.windowPosition = window.frame.origin
        }

        // Cleanup hotkey handler
        HotkeyManager.shared.stopMonitoring()

        // Cleanup camera resources
        cameraManager?.stopSession()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Return false - app lives in menu bar even when window closed
        return false
    }

    private func showPermissionError(_ error: Error) {
        let alert = NSAlert()
        let isPermissionDenied = (error as? CameraError) == .permissionDenied
        alert.messageText = isPermissionDenied ? "Camera Access Required" : "Camera Unavailable"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning

        if isPermissionDenied {
            alert.addButton(withTitle: "Open System Settings")
        }
        alert.addButton(withTitle: "OK")

        let response = alert.runModal()
        if isPermissionDenied && response == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showHotkeyError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Global Hotkey Unavailable"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
