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
        let windowDimensions = Self.dimensions(for: initialShape, baseSize: size, aspectRatio: aspectRatio)
        let screenRect = NSScreen.main?.visibleFrame ?? .zero

        let origin: CGPoint
        if let savedPosition = PreferencesManager.shared.windowPosition {
            let savedRect = CGRect(origin: savedPosition, size: windowDimensions)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(savedRect) }) {
                origin = savedPosition
            } else {
                origin = CGPoint(
                    x: screenRect.midX - windowDimensions.width / 2,
                    y: screenRect.midY - windowDimensions.height / 2
                )
            }
        } else {
            origin = CGPoint(
                x: screenRect.midX - windowDimensions.width / 2,
                y: screenRect.midY - windowDimensions.height / 2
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

    private static func dimensions(for shape: PreviewShape, baseSize: CGFloat, aspectRatio: CGFloat) -> CGSize {
        switch shape {
        case .circle:
            return CGSize(width: baseSize, height: baseSize)
        case .rectangle:
            let ratio = max(aspectRatio, 0.25)
            return CGSize(width: round(baseSize * ratio), height: baseSize)
        }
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
        let currentBaseSize = max(100, min(circularView.maxBaseSize, PreferencesManager.shared.windowSize))
        let newSize = Self.dimensions(
            for: circularView.shape,
            baseSize: currentBaseSize,
            aspectRatio: circularView.aspectRatio
        )

        var newOrigin = CGPoint(
            x: round(center.x - newSize.width / 2),
            y: round(center.y - newSize.height / 2)
        )

        if let visibleFrame = (self.screen ?? NSScreen.main)?.visibleFrame {
            let maxX = visibleFrame.maxX - newSize.width
            let maxY = visibleFrame.maxY - newSize.height
            if maxX >= visibleFrame.minX {
                newOrigin.x = max(visibleFrame.minX, min(maxX, newOrigin.x))
            }
            if maxY >= visibleFrame.minY {
                newOrigin.y = max(visibleFrame.minY, min(maxY, newOrigin.y))
            }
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
    private var resizeQuadrant: Quadrant = .bottomRight

    // MARK: - Hover State
    private var isHoveringEdge = false
    private var isHoveringInside = false

    // MARK: - Constants
    private let edgeThreshold: CGFloat = 18
    private let minSize: CGFloat = 100

    var maxBaseSize: CGFloat {
        // Ensure both width and height fit inside the current screen's visible frame
        guard let screen = window?.screen ?? NSScreen.main else { return 800 }
        let frame = screen.visibleFrame
        switch shape {
        case .circle:
            return min(frame.width, frame.height)
        case .rectangle:
            let ratio = max(aspectRatio, 0.25)
            return min(frame.height, frame.width / ratio)
        }
    }

    private var edgeHighlightLayer: CAShapeLayer?

    // MARK: - Context Menu
    var menuProvider: (() -> NSMenu?)?

    enum Quadrant {
        case topRight, topLeft, bottomRight, bottomLeft
    }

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
        switch shape {
        case .circle:
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = min(bounds.width, bounds.height) / 2
            let dx = localPoint.x - center.x
            let dy = localPoint.y - center.y
            let distance = sqrt(dx * dx + dy * dy)
            return distance >= (radius - edgeThreshold) && distance <= radius
        case .rectangle:
            guard bounds.contains(localPoint) else { return false }
            let innerRect = bounds.insetBy(dx: edgeThreshold, dy: edgeThreshold)
            return !innerRect.contains(localPoint)
        }
    }

    private func isPointInsideContent(_ localPoint: CGPoint) -> Bool {
        switch shape {
        case .circle:
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = min(bounds.width, bounds.height) / 2
            let dx = localPoint.x - center.x
            let dy = localPoint.y - center.y
            let distance = sqrt(dx * dx + dy * dy)
            return distance < (radius - edgeThreshold)
        case .rectangle:
            let innerRect = bounds.insetBy(dx: edgeThreshold, dy: edgeThreshold)
            return innerRect.contains(localPoint)
        }
    }

    private func quadrant(for localPoint: CGPoint) -> Quadrant {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let isRight = localPoint.x >= center.x
        let isTop = localPoint.y >= center.y

        if isTop && isRight { return .topRight }
        if isTop && !isRight { return .topLeft }
        if !isTop && isRight { return .bottomRight }
        return .bottomLeft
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
            resizeQuadrant = quadrant(for: localPoint)

            // Anchor the opposite corner
            let windowFrame = window.frame
            switch resizeQuadrant {
            case .topRight:
                anchorCorner = CGPoint(x: windowFrame.minX, y: windowFrame.minY)
            case .topLeft:
                anchorCorner = CGPoint(x: windowFrame.maxX, y: windowFrame.minY)
            case .bottomRight:
                anchorCorner = CGPoint(x: windowFrame.minX, y: windowFrame.maxY)
            case .bottomLeft:
                anchorCorner = CGPoint(x: windowFrame.maxX, y: windowFrame.maxY)
            }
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
            let currentMouse = NSEvent.mouseLocation

            // Calculate signed distance from anchor corner so dragging past
            // the anchor clamps cleanly to minSize instead of bouncing larger.
            let dx: CGFloat
            let dy: CGFloat
            switch resizeQuadrant {
            case .topRight:
                dx = currentMouse.x - anchorCorner.x
                dy = currentMouse.y - anchorCorner.y
            case .topLeft:
                dx = anchorCorner.x - currentMouse.x
                dy = currentMouse.y - anchorCorner.y
            case .bottomRight:
                dx = currentMouse.x - anchorCorner.x
                dy = anchorCorner.y - currentMouse.y
            case .bottomLeft:
                dx = anchorCorner.x - currentMouse.x
                dy = anchorCorner.y - currentMouse.y
            }

            let ratio: CGFloat = (shape == .rectangle) ? max(aspectRatio, 0.25) : 1.0
            let candidateHeight = max(dy, dx / ratio)
            let newHeight = max(minSize, min(maxBaseSize, candidateHeight))
            let newWidth = (shape == .rectangle) ? round(newHeight * ratio) : newHeight

            // Calculate origin based on anchor position
            let newOrigin: CGPoint
            switch resizeQuadrant {
            case .topRight:
                newOrigin = anchorCorner
            case .topLeft:
                newOrigin = CGPoint(x: anchorCorner.x - newWidth, y: anchorCorner.y)
            case .bottomRight:
                newOrigin = CGPoint(x: anchorCorner.x, y: anchorCorner.y - newHeight)
            case .bottomLeft:
                newOrigin = CGPoint(x: anchorCorner.x - newWidth, y: anchorCorner.y - newHeight)
            }

            let newFrame = NSRect(origin: newOrigin, size: NSSize(width: newWidth, height: newHeight))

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
