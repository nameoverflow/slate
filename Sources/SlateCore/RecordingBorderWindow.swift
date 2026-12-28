import AppKit
import Foundation

/// Minimal 1px dashed recording region border rendered outside the captured rect.
/// Click-through (`ignoresMouseEvents = true`) and excluded from ScreenCaptureKit (`sharingType = .none` + filter exclusion).
public final class RecordingBorderWindow: NSWindow {
    public let recordingRectInScreen: CGRect

    public init(recordingGlobalRect: CGRect, on screen: NSScreen) {
        self.recordingRectInScreen = recordingGlobalRect

        let outset: CGFloat = 2.0
        let screenFrame = screen.frame
        let expanded = recordingGlobalRect.insetBy(dx: -outset, dy: -outset)
        let windowFrame = expanded.intersection(screenFrame)

        super.init(
            contentRect: windowFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        sharingType = .none

        let localRecordingRect = CGRect(
            x: recordingGlobalRect.origin.x - windowFrame.origin.x,
            y: recordingGlobalRect.origin.y - windowFrame.origin.y,
            width: recordingGlobalRect.width,
            height: recordingGlobalRect.height
        )
        let borderView = RecordingBorderView(
            frame: NSRect(origin: .zero, size: windowFrame.size),
            localRecordingRect: localRecordingRect
        )
        contentView = borderView
        setFrame(windowFrame, display: true)
    }
}

private final class RecordingBorderView: NSView {
    private let localRecordingRect: CGRect

    init(frame: NSRect, localRecordingRect: CGRect) {
        self.localRecordingRect = localRecordingRect
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let px = 1.0 / max(scale, 1.0)

        // Place the 1px hairline immediately outside the recorded region, clamped inside view bounds
        // when the recording touches a screen edge.
        let desired = localRecordingRect.insetBy(dx: -px, dy: -px)
        let minX = max(bounds.minX + px * 0.5, desired.minX)
        let minY = max(bounds.minY + px * 0.5, desired.minY)
        let maxX = min(bounds.maxX - px * 0.5, desired.maxX)
        let maxY = min(bounds.maxY - px * 0.5, desired.maxY)
        let strokeRect = CGRect(
            x: minX,
            y: minY,
            width: max(1, maxX - minX),
            height: max(1, maxY - minY)
        )

        ctx.saveGState()
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.setStrokeColor(NSColor(srgbRed: 0.92, green: 0.24, blue: 0.22, alpha: 0.90).cgColor)
        ctx.stroke(strokeRect)
        ctx.restoreGState()
    }
}
