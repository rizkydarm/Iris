import CoreGraphics
import Testing
@testable import Iris

@Suite("WindowGeometry")
struct WindowGeometryTests {

    @Test(
        "dimensions computes expected size per shape and aspect ratio",
        arguments: [
            (PreviewShape.circle, CGFloat(200), CGFloat(16.0 / 9.0), CGSize(width: 200, height: 200)),
            (PreviewShape.circle, CGFloat(200), CGFloat(0.1), CGSize(width: 200, height: 200)),
            (PreviewShape.rectangle, CGFloat(180), CGFloat(16.0 / 9.0), CGSize(width: 320, height: 180)),
            (PreviewShape.rectangle, CGFloat(300), CGFloat(4.0 / 3.0), CGSize(width: 400, height: 300)),
            (PreviewShape.rectangle, CGFloat(200), CGFloat(0.1), CGSize(width: 50, height: 200)),
        ]
    )
    func dimensionsCalculation(
        shape: PreviewShape, baseSize: CGFloat, aspectRatio: CGFloat, expected: CGSize
    ) {
        let actual = WindowGeometry.dimensions(
            for: shape, baseSize: baseSize, aspectRatio: aspectRatio
        )
        #expect(actual == expected)
    }

    @Test("maxBaseSize fits both landscape and portrait screens")
    func maxBaseSizeForScreens() {
        let landscape = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(
            WindowGeometry.maxBaseSize(for: .circle, aspectRatio: 16.0 / 9.0, visibleFrame: landscape)
                == 900
        )
        #expect(
            WindowGeometry.maxBaseSize(for: .rectangle, aspectRatio: 2.0, visibleFrame: landscape)
                == 720
        )

        let portrait = CGRect(x: 0, y: 0, width: 800, height: 1200)
        #expect(
            WindowGeometry.maxBaseSize(for: .circle, aspectRatio: 16.0 / 9.0, visibleFrame: portrait)
                == 800
        )
        #expect(
            WindowGeometry.maxBaseSize(for: .rectangle, aspectRatio: 2.0, visibleFrame: portrait)
                == 400
        )

        #expect(
            WindowGeometry.maxBaseSize(for: .circle, aspectRatio: 1.0, visibleFrame: nil)
                == WindowGeometry.fallbackMaxBaseSize
        )
    }

    @Test("Saved oversized baseSize clamps to screen max (B4 regression)")
    func clampedBaseSizeRegression() {
        let maxOnLaptop = WindowGeometry.maxBaseSize(
            for: .circle, aspectRatio: 1.0, visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 800)
        )
        #expect(WindowGeometry.clampedBaseSize(1200, maxSize: maxOnLaptop) == 800)
        #expect(WindowGeometry.clampedBaseSize(40, maxSize: maxOnLaptop) == 100)
        #expect(WindowGeometry.clampedBaseSize(250, maxSize: maxOnLaptop) == 250)
        #expect(WindowGeometry.clampedBaseSize(50, minSize: 100, maxSize: 80) == 100)
    }

    @Test("clampedOrigin keeps window inside visible frame per axis")
    func clampedOrigin() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 200, height: 200)

        #expect(
            WindowGeometry.clampedOrigin(CGPoint(x: -50, y: 900), size: size, in: screen)
                == CGPoint(x: 0, y: 600)
        )
        #expect(
            WindowGeometry.clampedOrigin(CGPoint(x: 950, y: -20), size: size, in: screen)
                == CGPoint(x: 800, y: 0)
        )
        #expect(
            WindowGeometry.clampedOrigin(CGPoint(x: 100, y: 100), size: size, in: screen)
                == CGPoint(x: 100, y: 100)
        )
    }

    @Test(
        "Hit testing classifies circle points accurately",
        arguments: [
            (CGPoint(x: 100, y: 100), false, true),   // center
            (CGPoint(x: 190, y: 100), true, false),   // near edge
            (CGPoint(x: 200, y: 100), true, false),   // on edge
            (CGPoint(x: 10, y: 10), false, false),    // square corner outside circle
        ]
    )
    func circleHitTesting(point: CGPoint, expectEdge: Bool, expectInside: Bool) {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        #expect(
            WindowGeometry.isNearEdge(point, in: bounds, shape: .circle, threshold: 18) == expectEdge
        )
        #expect(
            WindowGeometry.isInsideContent(point, in: bounds, shape: .circle, threshold: 18)
                == expectInside
        )
    }

    @Test(
        "Hit testing classifies rectangle points accurately",
        arguments: [
            (CGPoint(x: 160, y: 90), false, true),    // center
            (CGPoint(x: 5, y: 5), true, false),       // corner inside rect edge
            (CGPoint(x: 315, y: 90), true, false),    // right edge
            (CGPoint(x: -5, y: 90), false, false),    // outside bounds
        ]
    )
    func rectangleHitTesting(point: CGPoint, expectEdge: Bool, expectInside: Bool) {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        #expect(
            WindowGeometry.isNearEdge(point, in: bounds, shape: .rectangle, threshold: 18)
                == expectEdge
        )
        #expect(
            WindowGeometry.isInsideContent(point, in: bounds, shape: .rectangle, threshold: 18)
                == expectInside
        )
    }

    @Test(
        "quadrant maps points into all four quadrants",
        arguments: [
            (CGPoint(x: 150, y: 150), WindowGeometry.Quadrant.topRight),
            (CGPoint(x: 50, y: 150), WindowGeometry.Quadrant.topLeft),
            (CGPoint(x: 150, y: 50), WindowGeometry.Quadrant.bottomRight),
            (CGPoint(x: 50, y: 50), WindowGeometry.Quadrant.bottomLeft),
            (CGPoint(x: 100, y: 100), WindowGeometry.Quadrant.topRight),
        ]
    )
    func quadrantMapping(point: CGPoint, expected: WindowGeometry.Quadrant) {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        #expect(WindowGeometry.quadrant(for: point, in: bounds) == expected)
    }

    @Test("resizedFrame preserves anchor corner across all quadrants", arguments: WindowGeometry.Quadrant.allCases)
    func resizedFramePreservesAnchor(quadrant: WindowGeometry.Quadrant) {
        let original = CGRect(x: 100, y: 100, width: 200, height: 200)
        let anchor = WindowGeometry.anchorCorner(for: quadrant, windowFrame: original)

        let mouse: CGPoint
        switch quadrant {
        case .topRight: mouse = CGPoint(x: anchor.x + 300, y: anchor.y + 250)
        case .topLeft: mouse = CGPoint(x: anchor.x - 300, y: anchor.y + 250)
        case .bottomRight: mouse = CGPoint(x: anchor.x + 300, y: anchor.y - 250)
        case .bottomLeft: mouse = CGPoint(x: anchor.x - 300, y: anchor.y - 250)
        }

        let resized = WindowGeometry.resizedFrame(
            anchor: anchor,
            quadrant: quadrant,
            mouse: mouse,
            shape: .circle,
            aspectRatio: 1.0,
            minSize: 100,
            maxSize: 800
        )

        #expect(resized.size == CGSize(width: 300, height: 300))
        #expect(WindowGeometry.anchorCorner(for: quadrant, windowFrame: resized) == anchor)
    }

    @Test("resizedFrame clamps dragging past anchor to minSize and caps at maxSize")
    func resizedFrameClamping() {
        let anchor = CGPoint(x: 200, y: 200)
        let pastAnchor = WindowGeometry.resizedFrame(
            anchor: anchor,
            quadrant: .topRight,
            mouse: CGPoint(x: 50, y: 50),
            shape: .circle,
            aspectRatio: 1.0,
            minSize: 100,
            maxSize: 500
        )
        #expect(pastAnchor == CGRect(x: 200, y: 200, width: 100, height: 100))

        let oversized = WindowGeometry.resizedFrame(
            anchor: anchor,
            quadrant: .topRight,
            mouse: CGPoint(x: 2000, y: 2000),
            shape: .rectangle,
            aspectRatio: 16.0 / 9.0,
            minSize: 100,
            maxSize: 450
        )
        #expect(oversized.height == 450)
        #expect(oversized.width == 800)
    }
}
