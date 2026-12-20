import Cocoa
import Testing
@testable import Iris

@Suite("PreferencesManager")
struct PreferencesManagerTests {

    /// Creates a `PreferencesManager` backed by an isolated suite so tests can
    /// run safely in parallel without touching `UserDefaults.standard`.
    private func makeIsolatedManager() throws -> (PreferencesManager, UserDefaults, String) {
        let suiteName = "com.iris.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let manager = PreferencesManager(defaults: defaults)
        return (manager, defaults, suiteName)
    }

    @Test("Default values on fresh suite")
    func defaultValues() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(manager.windowSize == 200.0)
        #expect(manager.windowPosition == nil)
        #expect(manager.windowVisible == true)
        #expect(manager.selectedCameraID == nil)
        #expect(manager.launchAtLogin == false)
        #expect(manager.mirrorView == true)
        #expect(manager.previewShape == .circle)
        #expect(manager.iconStyle == MenuBarIconStyle.almondEye.rawValue)
        #expect(manager.isFirstLaunch == false)
        #expect(manager.toggleHotkeyEnabled == false)
        #expect(manager.toggleHotkeyKeyCode == 34)
        let defaultModifiers = UInt(
            NSEvent.ModifierFlags.option.rawValue | NSEvent.ModifierFlags.shift.rawValue
        )
        #expect(manager.toggleHotkeyModifiers == defaultModifiers)
    }

    @Test("PreviewShape round-trips", arguments: PreviewShape.allCases)
    func previewShapeRoundTrip(shape: PreviewShape) throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        manager.previewShape = shape
        #expect(manager.previewShape == shape)
    }

    @Test("Invalid stored previewShape falls back to circle")
    func invalidPreviewShapeFallsBack() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("triangle", forKey: "com.iris.app.previewShape")
        #expect(manager.previewShape == .circle)
    }

    @Test("Window position round-trips and clears on nil")
    func windowPositionRoundTrip() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let point = CGPoint(x: 120.5, y: 340.25)
        manager.windowPosition = point
        #expect(manager.windowPosition == point)

        manager.windowPosition = nil
        #expect(manager.windowPosition == nil)
    }

    @Test("Partial stored window position returns nil")
    func partialWindowPositionReturnsNil() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(100.0, forKey: "com.iris.app.windowX")
        #expect(manager.windowPosition == nil)
    }

    @Test("Window size falls back to default when non-positive", arguments: [0.0, -50.0])
    func nonPositiveWindowSizeFallsBack(size: CGFloat) throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        manager.windowSize = size
        #expect(manager.windowSize == 200.0)
    }

    @Test("Hotkey keyCode 0 ('A') persists instead of reverting to default 'I'")
    func hotkeyKeyCodeZeroPersists() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        manager.toggleHotkeyKeyCode = 0
        #expect(manager.toggleHotkeyKeyCode == 0)
    }

    @Test("Hotkey modifiers 0 persists instead of reverting to default")
    func hotkeyModifiersZeroPersists() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        manager.toggleHotkeyModifiers = 0
        #expect(manager.toggleHotkeyModifiers == 0)
    }

    @Test("Boolean preferences persist across updates")
    func booleanPreferencesPersist() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        manager.windowVisible = false
        manager.mirrorView = false
        manager.launchAtLogin = true
        manager.toggleHotkeyEnabled = true

        #expect(manager.windowVisible == false)
        #expect(manager.mirrorView == false)
        #expect(manager.launchAtLogin == true)
        #expect(manager.toggleHotkeyEnabled == true)
    }

    @Test("Selected camera ID round-trips and clears")
    func selectedCameraIDRoundTrip() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        manager.selectedCameraID = "camera-123"
        #expect(manager.selectedCameraID == "camera-123")

        manager.selectedCameraID = nil
        #expect(manager.selectedCameraID == nil)
    }

    @Test("First launch flag defaults windowVisible to true when unset")
    func firstLaunchFlagSemantics() throws {
        let (manager, defaults, suiteName) = try makeIsolatedManager()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(manager.isFirstLaunch == false)

        manager.windowVisible = false
        manager.isFirstLaunch = true
        #expect(manager.isFirstLaunch == true)
        #expect(manager.windowVisible == true)
    }
}
