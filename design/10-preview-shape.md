# 10 - Preview Shape (Circle & Native-Aspect Rectangle)

## Overview
Allow users to switch the camera preview window between the classic **Circle** shape and a **Rectangle** that automatically matches the active camera's native aspect ratio (e.g., 16:9 or 4:3).

## Requirements
- Two preview shapes:
  - **Circle** (default): 1:1 circular mask.
  - **Rectangle (Native Aspect)**: Rounded rectangle (`cornerRadius` scaled subtly to window size, capped at 16pt) whose width/height ratio matches `CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)`.
- Persist selected shape in `UserDefaults` (`com.iris.app.previewShape`).
- Accessible from the menu bar and window right-click menu under **Window Shape**.
- Switching shapes preserves the window's center point and updates window shadow cleanly (`invalidateShadow()`).
- Resizing in Rectangle mode locks to the camera's native aspect ratio and clamps both width and height within the current screen's `visibleFrame`.
- Switching cameras automatically updates the window's aspect ratio when in Rectangle mode.

## Architecture
- `PreviewShape` enum (`circle`, `rectangle`) defined in `PreferencesManager.swift` and persisted via `PreferencesManager.shared.previewShape`.
- `CameraManager`:
  - Exposes `currentAspectRatio: CGFloat` from `videoDevice.activeFormat.formatDescription` (fallback `16.0 / 9.0`).
  - Exposes `onCameraDidChange: (() -> Void)?` invoked on the main thread whenever the active capture device changes.
- `CircularContentView`:
  - Tracks `shape: PreviewShape` and updates `maskLayer.path` (ellipse vs. rounded rect).
- `CircularWindow` & `ResizableCircularView`:
  - Uses `windowSize` as diameter (Circle) or height (Rectangle, with `width = round(height * aspectRatio)`).
  - Adapts edge hit-testing, edge highlight path, and aspect-locked resize math per shape.
  - Exposes `setShape(_:)` and `updateAspectRatio()`.
- `MenuBarController`:
  - Adds **Window Shape** submenu with checkmarks and delegates selection to `CircularWindow.setShape(_:)`.

## Edge Cases
- **Multi-monitor & screen bounds**: Switching from Circle to wider Rectangle could extend past screen edges; clamp `maxBaseSize` against both `visibleFrame.height` and `visibleFrame.width / aspectRatio`.
- **Camera hot-plug / switch**: Different cameras (e.g., built-in 16:9 vs. external 4:3) trigger `onCameraDidChange` to adjust the Rectangle dimensions around the existing center point.
- **Invalid format dimensions**: Fall back safely to `16.0 / 9.0` if width or height is `<= 0`.
