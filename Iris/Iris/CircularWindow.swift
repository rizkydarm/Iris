import Cocoa
import AVFoundation

class CircularWindow: NSWindow {

    private let circularView: ResizableCircularView
    private var cameraManager: CameraManager

    // Menu provider for right-click context menu
    var menuProvider: (() -> NSMenu?)?

    init(cameraManager: CameraManager, size: CGFloat = 200) {
        self.cameraManager = cameraManager

        let initialShape = PreferencesManager.shared.previewShape
        let aspectRatio = cameraManager.currentAspectRatio
        let requestedDimensions = WindowGeometry.dimensions(
            for: initialShape, baseSize: size, aspectRatio: aspectRatio
        )

        // Restore the saved position only if it is still on a connected screen.
        var targetScreen = NSScreen.main
        var restoredOrigin: CGPoint?
        if let savedPosition = PreferencesManager.shared.windowPosition {
            let savedRect = CGRect(origin: savedPosition, size: requestedDimensions)
            if let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(savedRect) }) {
                targetScreen = screen
                restoredOrigin = savedPosition
            }
        }
        let visibleFrame = targetScreen?.visibleFrame

        // Clamp the saved size so the window fits the screen it lands on
        // (e.g. a size saved on a large external monitor, opened on a laptop).
        let maxSize = WindowGeometry.maxBaseSize(
            for: initialShape, aspectRatio: aspectRatio, visibleFrame: visibleFrame
        )
        let baseSize = WindowGeometry.clampedBaseSize(size, maxSize: maxSize)
        let windowDimensions = WindowGeometry.dimensions(
            for: initialShape, baseSize: baseSize, aspectRatio: aspectRatio
        )

        let origin: CGPoint
        if let restoredOrigin {
            if baseSize != size, let visibleFrame {
                origin = WindowGeometry.clampedOrigin(
                    restoredOrigin, size: windowDimensions, in: visibleFrame
                )
            } else {
                origin = restoredOrigin
            }
        } else {
            origin = WindowGeometry.centeredOrigin(
                for: windowDimensions, in: visibleFrame ?? .zero
            )
        }

        let rect = CGRect(origin: origin, size: windowDimensions)
        self.circularView = ResizableCircularView(frame: NSRect(origin: .zero, size: rect.size))
        self.circularView.shape = initialShape
        self.circularView.aspectRatio = aspectRatio

        super.init(
            contentRect: rect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        configureWindow()
        setupVideoPreview()
    }

    private func configureWindow() {
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        // NOT using isMovableByWindowBackground - we'll handle dragging manually
        self.isMovableByWindowBackground = false
        self.acceptsMouseMovedEvents = true
        self.contentView = circularView

        // Set up right-click menu provider
        circularView.menuProvider = { [weak self] in
            self?.menuProvider?()
        }
    }

    private func setupVideoPreview() {
        guard let previewLayer = cameraManager.previewLayer else { return }
        circularView.setPreviewLayer(previewLayer)
    }

    func show() {
        self.orderFrontRegardless()
        cameraManager.startSession()
        PreferencesManager.shared.windowVisible = true

        // Apply mirror setting
        circularView.setMirrored(PreferencesManager.shared.mirrorView)
    }

    func hide() {
        self.orderOut(nil)
        cameraManager.stopSession()
        PreferencesManager.shared.windowVisible = false
    }

    func setMirrored(_ mirrored: Bool) {
        circularView.setMirrored(mirrored)
    }

    func setShape(_ newShape: PreviewShape) {
        let aspectRatio = cameraManager.currentAspectRatio
        circularView.aspectRatio = aspectRatio
        circularView.shape = newShape
        applyLayoutForCurrentShape()
    }

    func updateAspectRatio() {
        let aspectRatio = cameraManager.currentAspectRatio
        circularView.aspectRatio = aspectRatio
        if circularView.shape == .rectangle {
            applyLayoutForCurrentShape()
        }
    }

    private func applyLayoutForCurrentShape() {
        let currentFrame = self.frame
        let center = CGPoint(x: currentFrame.midX, y: currentFrame.midY)
        let currentBaseSize = WindowGeometry.clampedBaseSize(
            PreferencesManager.shared.windowSize, maxSize: circularView.maxBaseSize
        )
        let newSize = WindowGeometry.dimensions(
            for: circularView.shape,
            baseSize: currentBaseSize,
            aspectRatio: circularView.aspectRatio
        )

        var newOrigin = CGPoint(
            x: round(center.x - newSize.width / 2),
            y: round(center.y - newSize.height / 2)
        )

        if let visibleFrame = (self.screen ?? NSScreen.main)?.visibleFrame {
            newOrigin = WindowGeometry.clampedOrigin(newOrigin, size: newSize, in: visibleFrame)
        }

        let newFrame = NSRect(origin: newOrigin, size: newSize)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.setFrame(newFrame, display: true, animate: false)
        self.invalidateShadow()
        CATransaction.commit()

        PreferencesManager.shared.windowSize = newSize.height
        PreferencesManager.shared.windowPosition = newFrame.origin
    }
}

// MARK: - ResizableCircularView

class ResizableCircularView: CircularContentView {

    // MARK: - Interaction Mode
    private enum InteractionMode {
        case none
        case dragging
        case resizing
    }

    private var mode: InteractionMode = .none

    // MARK: - Aspect Ratio
    var aspectRatio: CGFloat = 16.0 / 9.0

    override var shape: PreviewShape {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            updateEdgeHighlightPath()
            CATransaction.commit()
        }
    }

    // MARK: - Drag State
    private var dragStartMouseLocation: CGPoint = .zero
    private var dragStartWindowOrigin: CGPoint = .zero

    // MARK: - Resize State
    private var anchorCorner: CGPoint = .zero
    private var resizeQuadrant: WindowGeometry.Quadrant = .bottomRight

    // MARK: - Hover State
    private var isHoveringEdge = false
    private var isHoveringInside = false

    // MARK: - Constants
    private let edgeThreshold: CGFloat = 18
    private let minSize: CGFloat = WindowGeometry.minBaseSize

    var maxBaseSize: CGFloat {
        // Ensure both width and height fit inside the current screen's visible frame
        WindowGeometry.maxBaseSize(
            for: shape,
            aspectRatio: aspectRatio,
            visibleFrame: (window?.screen ?? NSScreen.main)?.visibleFrame
        )
    }

    private var edgeHighlightLayer: CAShapeLayer?

    // MARK: - Context Menu
    var menuProvider: (() -> NSMenu?)?

    // MARK: - Init
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupEdgeHighlight()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupEdgeHighlight() {
        edgeHighlightLayer = CAShapeLayer()
        edgeHighlightLayer?.fillColor = nil
        edgeHighlightLayer?.strokeColor = NSColor.white.withAlphaComponent(0.5).cgColor
        edgeHighlightLayer?.lineWidth = 2
        edgeHighlightLayer?.opacity = 0
        layer?.addSublayer(edgeHighlightLayer!)
    }

    // MARK: - Tracking
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateEdgeHighlightPath()
        CATransaction.commit()
    }

    private func updateEdgeHighlightPath() {
        let inset: CGFloat = 1
        switch shape {
        case .circle:
            let diameter = min(bounds.width, bounds.height)
            let rect = CGRect(
                x: (bounds.width - diameter) / 2 + inset,
                y: (bounds.height - diameter) / 2 + inset,
                width: diameter - inset * 2,
                height: diameter - inset * 2
            )
            edgeHighlightLayer?.path = CGPath(ellipseIn: rect, transform: nil)
        case .rectangle:
            let rect = bounds.insetBy(dx: inset, dy: inset)
            let radius = max(0, rectangleCornerRadius - inset)
            edgeHighlightLayer?.path = CGPath(
                roundedRect: rect,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
        }
        edgeHighlightLayer?.frame = bounds
    }

    // MARK: - Hit Testing
    private func isPointNearEdge(_ localPoint: CGPoint) -> Bool {
        WindowGeometry.isNearEdge(localPoint, in: bounds, shape: shape, threshold: edgeThreshold)
    }

    private func isPointInsideContent(_ localPoint: CGPoint) -> Bool {
        WindowGeometry.isInsideContent(
            localPoint, in: bounds, shape: shape, threshold: edgeThreshold
        )
    }

    // MARK: - Mouse Events
    override func mouseMoved(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        let nearEdge = isPointNearEdge(localPoint)
        let insideContent = isPointInsideContent(localPoint)

        let changed = (nearEdge != isHoveringEdge) || (insideContent != isHoveringInside)

        isHoveringEdge = nearEdge
        isHoveringInside = insideContent

        if changed {
            updateCursor()
            updateEdgeHighlight()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if isHoveringEdge || isHoveringInside {
            isHoveringEdge = false
            isHoveringInside = false
            updateCursor()
            updateEdgeHighlight()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        // Show context menu on right-click
        if let menu = menuProvider?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        guard let window = window else { return }

        if isPointNearEdge(localPoint) {
            // Start RESIZE
            mode = .resizing
            resizeQuadrant = WindowGeometry.quadrant(for: localPoint, in: bounds)
            // Anchor the opposite corner
            anchorCorner = WindowGeometry.anchorCorner(
                for: resizeQuadrant, windowFrame: window.frame
            )
        } else if isPointInsideContent(localPoint) {
            // Start DRAG
            mode = .dragging
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartWindowOrigin = window.frame.origin
        }

        updateCursor()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }

        switch mode {
        case .none:
            break

        case .dragging:
            // Simple drag: new position = start position + mouse delta
            let currentMouse = NSEvent.mouseLocation
            let deltaX = currentMouse.x - dragStartMouseLocation.x
            let deltaY = currentMouse.y - dragStartMouseLocation.y

            let newOrigin = CGPoint(
                x: dragStartWindowOrigin.x + deltaX,
                y: dragStartWindowOrigin.y + deltaY
            )

            window.setFrameOrigin(newOrigin)

        case .resizing:
            let newFrame = WindowGeometry.resizedFrame(
                anchor: anchorCorner,
                quadrant: resizeQuadrant,
                mouse: NSEvent.mouseLocation,
                shape: shape,
                aspectRatio: aspectRatio,
                minSize: minSize,
                maxSize: maxBaseSize
            )

            // Set frame without any animation
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setAnimationDuration(0)
            window.setFrame(newFrame, display: false, animate: false)
            CATransaction.commit()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if mode == .resizing || mode == .dragging {
            if let window = window {
                PreferencesManager.shared.windowSize = window.frame.height
                PreferencesManager.shared.windowPosition = window.frame.origin
                if mode == .resizing {
                    window.invalidateShadow()
                }
            }
        }

        mode = .none

        // Update hover state after releasing
        let localPoint = convert(event.locationInWindow, from: nil)
        isHoveringEdge = isPointNearEdge(localPoint)
        isHoveringInside = isPointInsideContent(localPoint)
        updateCursor()
    }

    // MARK: - Cursor & Visual
    private func updateCursor() {
        if mode == .resizing || isHoveringEdge {
            NSCursor.resizeLeftRight.set()
        } else if mode == .dragging {
            NSCursor.closedHand.set()
        } else if isHoveringInside {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func updateEdgeHighlight() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        edgeHighlightLayer?.opacity = isHoveringEdge ? 1.0 : 0.0
        CATransaction.commit()
    }
}

// MARK: - WindowGeometry

/// Pure geometry helpers for window sizing, hit testing, and resizing.
/// Kept free of AppKit state so they can be unit tested.
enum WindowGeometry {

    enum Quadrant: CaseIterable {
        case topRight, topLeft, bottomRight, bottomLeft
    }

    static let minAspectRatio: CGFloat = 0.25
    static let minBaseSize: CGFloat = 100
    static let fallbackMaxBaseSize: CGFloat = 800

    /// Width/height ratio actually applied for a shape (circle is always 1:1).
    static func effectiveRatio(for shape: PreviewShape, aspectRatio: CGFloat) -> CGFloat {
        shape == .rectangle ? max(aspectRatio, minAspectRatio) : 1.0
    }

    /// Window size for a shape. `baseSize` is always the height.
    static func dimensions(
        for shape: PreviewShape, baseSize: CGFloat, aspectRatio: CGFloat
    ) -> CGSize {
        switch shape {
        case .circle:
            return CGSize(width: baseSize, height: baseSize)
        case .rectangle:
            let ratio = effectiveRatio(for: shape, aspectRatio: aspectRatio)
            return CGSize(width: round(baseSize * ratio), height: baseSize)
        }
    }

    /// Largest base size whose window still fits inside `visibleFrame`.
    static func maxBaseSize(
        for shape: PreviewShape, aspectRatio: CGFloat, visibleFrame: CGRect?
    ) -> CGFloat {
        guard let frame = visibleFrame else { return fallbackMaxBaseSize }
        let ratio = effectiveRatio(for: shape, aspectRatio: aspectRatio)
        return min(frame.height, frame.width / ratio)
    }

    /// Clamps to `[minSize, maxSize]`; `minSize` wins if the range is inverted.
    static func clampedBaseSize(
        _ size: CGFloat,
        minSize: CGFloat = WindowGeometry.minBaseSize,
        maxSize: CGFloat
    ) -> CGFloat {
        max(minSize, min(maxSize, size))
    }

    static func centeredOrigin(for size: CGSize, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
    }

    /// Moves `origin` so a window of `size` stays inside `visibleFrame`
    /// (per axis, only when the window fits on that axis).
    static func clampedOrigin(
        _ origin: CGPoint, size: CGSize, in visibleFrame: CGRect
    ) -> CGPoint {
        var result = origin
        let maxX = visibleFrame.maxX - size.width
        let maxY = visibleFrame.maxY - size.height
        if maxX >= visibleFrame.minX {
            result.x = max(visibleFrame.minX, min(maxX, result.x))
        }
        if maxY >= visibleFrame.minY {
            result.y = max(visibleFrame.minY, min(maxY, result.y))
        }
        return result
    }

    // MARK: Hit testing

    private static func distanceFromCenter(_ point: CGPoint, in bounds: CGRect) -> CGFloat {
        let dx = point.x - bounds.midX
        let dy = point.y - bounds.midY
        return sqrt(dx * dx + dy * dy)
    }

    static func isNearEdge(
        _ point: CGPoint, in bounds: CGRect, shape: PreviewShape, threshold: CGFloat
    ) -> Bool {
        switch shape {
        case .circle:
            let radius = min(bounds.width, bounds.height) / 2
            let distance = distanceFromCenter(point, in: bounds)
            return distance >= (radius - threshold) && distance <= radius
        case .rectangle:
            guard bounds.contains(point) else { return false }
            return !bounds.insetBy(dx: threshold, dy: threshold).contains(point)
        }
    }

    static func isInsideContent(
        _ point: CGPoint, in bounds: CGRect, shape: PreviewShape, threshold: CGFloat
    ) -> Bool {
        switch shape {
        case .circle:
            let radius = min(bounds.width, bounds.height) / 2
            return distanceFromCenter(point, in: bounds) < (radius - threshold)
        case .rectangle:
            return bounds.insetBy(dx: threshold, dy: threshold).contains(point)
        }
    }

    static func quadrant(for point: CGPoint, in bounds: CGRect) -> Quadrant {
        let isRight = point.x >= bounds.midX
        let isTop = point.y >= bounds.midY
        switch (isTop, isRight) {
        case (true, true): return .topRight
        case (true, false): return .topLeft
        case (false, true): return .bottomRight
        case (false, false): return .bottomLeft
        }
    }

    // MARK: Resizing

    /// The window corner opposite to the grabbed quadrant; it stays fixed.
    static func anchorCorner(for quadrant: Quadrant, windowFrame: CGRect) -> CGPoint {
        switch quadrant {
        case .topRight: return CGPoint(x: windowFrame.minX, y: windowFrame.minY)
        case .topLeft: return CGPoint(x: windowFrame.maxX, y: windowFrame.minY)
        case .bottomRight: return CGPoint(x: windowFrame.minX, y: windowFrame.maxY)
        case .bottomLeft: return CGPoint(x: windowFrame.maxX, y: windowFrame.maxY)
        }
    }

    /// New window frame while resizing from `quadrant` with the mouse at `mouse`.
    /// Uses signed distance from the anchor so dragging past it clamps to
    /// `minSize` instead of growing again.
    static func resizedFrame(
        anchor: CGPoint,
        quadrant: Quadrant,
        mouse: CGPoint,
        shape: PreviewShape,
        aspectRatio: CGFloat,
        minSize: CGFloat,
        maxSize: CGFloat
    ) -> CGRect {
        let dx: CGFloat
        let dy: CGFloat
        switch quadrant {
        case .topRight:
            dx = mouse.x - anchor.x
            dy = mouse.y - anchor.y
        case .topLeft:
            dx = anchor.x - mouse.x
            dy = mouse.y - anchor.y
        case .bottomRight:
            dx = mouse.x - anchor.x
            dy = anchor.y - mouse.y
        case .bottomLeft:
            dx = anchor.x - mouse.x
            dy = anchor.y - mouse.y
        }

        let ratio = effectiveRatio(for: shape, aspectRatio: aspectRatio)
        let candidateHeight = max(dy, dx / ratio)
        let height = clampedBaseSize(candidateHeight, minSize: minSize, maxSize: maxSize)
        let width = (shape == .rectangle) ? round(height * ratio) : height

        let origin: CGPoint
        switch quadrant {
        case .topRight:
            origin = anchor
        case .topLeft:
            origin = CGPoint(x: anchor.x - width, y: anchor.y)
        case .bottomRight:
            origin = CGPoint(x: anchor.x, y: anchor.y - height)
        case .bottomLeft:
            origin = CGPoint(x: anchor.x - width, y: anchor.y - height)
        }
        return CGRect(origin: origin, size: CGSize(width: width, height: height))
    }
}
