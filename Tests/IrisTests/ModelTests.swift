import AppKit
import ServiceManagement
import Testing
@testable import Iris

@Suite("Models")
struct ModelTests {

    @Test("MenuBarIconStyle.next cycles through all cases and wraps")
    func iconStyleCyclesAndWraps() {
        var current = MenuBarIconStyle.allCases[0]
        var visited: [MenuBarIconStyle] = [current]

        for _ in 1..<MenuBarIconStyle.allCases.count {
            current = current.next
            visited.append(current)
        }

        #expect(visited == MenuBarIconStyle.allCases)
        #expect(current.next == MenuBarIconStyle.allCases[0])
    }

    @Test("MenuBarIconStyle rawValue round-trips", arguments: MenuBarIconStyle.allCases)
    func iconStyleRawValueRoundTrip(style: MenuBarIconStyle) {
        #expect(MenuBarIconStyle(rawValue: style.rawValue) == style)
        #expect(!style.displayName.isEmpty)
    }

    @Test("PreviewShape displayName is non-empty", arguments: PreviewShape.allCases)
    func previewShapeDisplayName(shape: PreviewShape) {
        #expect(!shape.displayName.isEmpty)
    }

    @Test(
        "CameraError provides non-empty localized description",
        arguments: [
            CameraError.noDeviceAvailable,
            CameraError.permissionDenied,
            CameraError.cannotAddInput,
            CameraError.sessionConfigurationFailed,
        ]
    )
    func cameraErrorDescription(error: CameraError) throws {
        let description = try #require(error.errorDescription)
        #expect(!description.isEmpty)
    }

    @Test(
        "launchAtLoginMenuItemConfiguration maps SMAppService statuses",
        arguments: [
            (SMAppService.Status.enabled, "Launch at Login", NSControl.StateValue.on),
            (
                SMAppService.Status.requiresApproval,
                "Launch at Login (Requires Approval)",
                NSControl.StateValue.mixed,
            ),
            (SMAppService.Status.notRegistered, "Launch at Login", NSControl.StateValue.off),
            (SMAppService.Status.notFound, "Launch at Login", NSControl.StateValue.off),
        ]
    )
    func launchAtLoginMenuItemConfiguration(
        status: SMAppService.Status,
        expectedTitle: String,
        expectedState: NSControl.StateValue
    ) {
        let config = MenuBarController.launchAtLoginMenuItemConfiguration(for: status)
        #expect(config.title == expectedTitle)
        #expect(config.state == expectedState)
    }
}
