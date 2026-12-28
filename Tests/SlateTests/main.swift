import AppKit
import AVFoundation
import Carbon.HIToolbox
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import SlateCore

private var failureCount = 0

private func check(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if !condition {
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
        failureCount += 1
    }
}

private func checkEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: String = #file, line: Int = #line) {
    if a != b {
        fputs("FAIL [\(file):\(line)]: \(message) expected \(b), got \(a)\n", stderr)
        failureCount += 1
    }
}

private func makeDummyCGImage(pxW: Int, pxH: Int) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: pxW,
        height: pxH,
        bitsPerComponent: 8,
        bytesPerRow: pxW * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    )!
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
    return ctx.makeImage()!
}

// MARK: - Tests

func testCGRectToAppKitConversion() {
    let primaryHeight: CGFloat = 1000
    let topLeftCG = CGRect(x: 100, y: 50, width: 400, height: 300)
    let appKit = WindowCoordinateHelper.cgRectToAppKit(topLeftCG, primaryScreenHeight: primaryHeight)
    checkEqual(appKit, CGRect(x: 100, y: 650, width: 400, height: 300), "Primary conversion")

    let upperMonitorWin = CGRect(x: 0, y: -1080, width: 500, height: 200)
    let upperAppKit = WindowCoordinateHelper.cgRectToAppKit(upperMonitorWin, primaryScreenHeight: primaryHeight)
    checkEqual(upperAppKit, CGRect(x: 0, y: 1880, width: 500, height: 200), "Upper monitor conversion")
}

func testFilterAndHitTestWindowsFrontToBack() {
    let ownPID: pid_t = 999
    let primaryH: CGFloat = 900
    let raw: [[String: Any]] = [
        [
            kCGWindowOwnerPID as String: ownPID,
            kCGWindowOwnerName as String: "Slate",
            kCGWindowLayer as String: 0,
            kCGWindowAlpha as String: 1.0,
            kCGWindowNumber as String: CGWindowID(1),
            kCGWindowBounds as String: ["X": 0.0, "Y": 0.0, "Width": 500.0, "Height": 500.0]
        ],
        [
            kCGWindowOwnerPID as String: pid_t(10),
            kCGWindowOwnerName as String: "Window Server",
            kCGWindowLayer as String: 24,
            kCGWindowAlpha as String: 1.0,
            kCGWindowNumber as String: CGWindowID(2),
            kCGWindowBounds as String: ["X": 0.0, "Y": 0.0, "Width": 1440.0, "Height": 32.0]
        ],
        [
            kCGWindowOwnerPID as String: pid_t(200),
            kCGWindowOwnerName as String: "Notes",
            kCGWindowLayer as String: 0,
            kCGWindowAlpha as String: 1.0,
            kCGWindowNumber as String: CGWindowID(3),
            kCGWindowBounds as String: ["X": 100.0, "Y": 100.0, "Width": 400.0, "Height": 300.0]
        ],
        [
            kCGWindowOwnerPID as String: pid_t(201),
            kCGWindowOwnerName as String: "Safari",
            kCGWindowLayer as String: 0,
            kCGWindowAlpha as String: 1.0,
            kCGWindowNumber as String: CGWindowID(4),
            kCGWindowBounds as String: ["X": 50.0, "Y": 50.0, "Width": 800.0, "Height": 600.0]
        ]
    ]

    let filtered = WindowCoordinateHelper.filterWindowDictionaries(
        raw,
        ownPID: ownPID,
        primaryScreenHeight: primaryH
    )
    checkEqual(filtered.count, 2, "Filtered count")
    checkEqual(filtered[0].ownerName, "Notes", "Frontmost owner")
    checkEqual(filtered[1].ownerName, "Safari", "Back owner")

    let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let localWins = WindowCoordinateHelper.localWindows(from: filtered, forScreenFrame: screenFrame)

    let hitFront = WindowCoordinateHelper.hitTestLocalWindow(
        atLocalPoint: CGPoint(x: 200, y: 600),
        localWindows: localWins
    )
    checkEqual(hitFront, CGRect(x: 100, y: 500, width: 400, height: 300), "Front hit")

    let hitBack = WindowCoordinateHelper.hitTestLocalWindow(
        atLocalPoint: CGPoint(x: 70, y: 600),
        localWindows: localWins
    )
    checkEqual(hitBack, CGRect(x: 50, y: 250, width: 800, height: 600), "Back hit")

    let hitNone = WindowCoordinateHelper.hitTestLocalWindow(
        atLocalPoint: CGPoint(x: 1200, y: 100),
        localWindows: localWins
    )
    check(hitNone == nil, "Miss returns nil")
}

func testSelectionGeometryResizeAndClamp() {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let initial = CGRect(x: 200, y: 200, width: 300, height: 200)

    let resized = SelectionGeometry.resizedRect(
        from: initial,
        handle: .topRight,
        to: CGPoint(x: 1200, y: 900),
        bounds: bounds
    )
    checkEqual(resized, CGRect(x: 200, y: 200, width: 800, height: 600), "Clamped resize")

    let minClamped = SelectionGeometry.resizedRect(
        from: initial,
        handle: .bottomLeft,
        to: CGPoint(x: 600, y: 600),
        bounds: bounds,
        minSize: 20
    )
    checkEqual(minClamped.width, 20, "Min width")
    checkEqual(minClamped.height, 20, "Min height")
}

func testToolbarPlacementFallbacks() {
    let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let size = CGSize(width: 398, height: 40)

    let midSel = CGRect(x: 300, y: 300, width: 500, height: 300)
    let belowFrame = FloatingToolbarView.preferredFrame(forSize: size, selectionRect: midSel, bounds: bounds)
    check(belowFrame.maxY < midSel.minY, "Normal selection puts toolbar below")

    let bottomSel = CGRect(x: 300, y: 5, width: 500, height: 200)
    let aboveFrame = FloatingToolbarView.preferredFrame(forSize: size, selectionRect: bottomSel, bounds: bounds)
    check(aboveFrame.minY > bottomSel.maxY, "Bottom-edge selection puts toolbar above")

    let fullFrame = FloatingToolbarView.preferredFrame(forSize: size, selectionRect: bounds, bounds: bounds)
    check(fullFrame.minY >= bounds.minY + 10 && fullFrame.maxY <= bounds.maxY, "Fullscreen places inside bottom")
}

func testRetinaRenderFinalImageWithAnnotations() {
    let baseImage = makeDummyCGImage(pxW: 400, pxH: 200)
    let viewBounds = CGRect(x: 0, y: 0, width: 200, height: 100)
    let selectionRect = CGRect(x: 50, y: 25, width: 100, height: 50)
    let annotations: [AnnotationItem] = [
        AnnotationItem(
            kind: .rectangle(CGRect(x: 60, y: 35, width: 80, height: 30)),
            color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            lineWidth: 4
        ),
        AnnotationItem(
            kind: .ellipse(CGRect(x: 70, y: 40, width: 40, height: 20)),
            color: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1),
            lineWidth: 3
        ),
        AnnotationItem(
            kind: .arrow(start: CGPoint(x: 55, y: 30), end: CGPoint(x: 140, y: 70)),
            color: NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1),
            lineWidth: 3
        ),
        AnnotationItem(
            kind: .brush([CGPoint(x: 60, y: 50), CGPoint(x: 80, y: 55), CGPoint(x: 100, y: 45)]),
            color: NSColor.white,
            lineWidth: 3
        ),
        AnnotationItem(
            kind: .text(rect: CGRect(x: 65, y: 38, width: 70, height: 24), string: "测试", fontSize: 16),
            color: NSColor.yellow,
            lineWidth: 3
        )
    ]

    guard let output = AnnotationRenderer.renderFinalImage(
        baseImage: baseImage,
        viewBounds: viewBounds,
        selectionRect: selectionRect,
        annotations: annotations
    ) else {
        check(false, "renderFinalImage returned nil")
        return
    }
    checkEqual(output.width, 200, "Output pixel width")
    checkEqual(output.height, 100, "Output pixel height")

    let png = AnnotationRenderer.pngData(from: output)
    check((png?.count ?? 0) > 100, "PNG data generated")
    let jpeg = AnnotationRenderer.jpegData(from: output)
    check((jpeg?.count ?? 0) > 100, "JPEG data generated")
}

func testHotkeyComboDisplayString() {
    let combo = HotkeyCombo(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(controlKey | shiftKey))
    checkEqual(combo.displayString, "⌃⇧A", "Hotkey display string")
    checkEqual(HotkeyCombo.defaultRecordCombo.displayString, "⌃⇧R", "Default record hotkey display string")
}

func testCanvasClickWindowAndDoubleClickCopy() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for canvas test")
        return
    }
    let boundsSize = NSSize(width: 800, height: 600)
    let winRect = CGRect(x: 100, y: 100, width: 300, height: 200)
    let captured = CapturedScreen(
        screen: screen,
        displayID: CGMainDisplayID(),
        image: makeDummyCGImage(pxW: 1600, pxH: 1200),
        localWindows: [winRect]
    )

    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: boundsSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let canvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize))
    window.contentView = canvas

    var copiedImage: CGImage?
    canvas.onCompleteWithCopy = { img in copiedImage = img }

    // Simulate mouse moved into winRect -> click -> should enter editing phase
    let moveEvt = NSEvent.mouseEvent(
        with: .mouseMoved, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0
    )!
    canvas.mouseMoved(with: moveEvt)

    let downEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0.1, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
    )!
    let upEvt = NSEvent.mouseEvent(
        with: .leftMouseUp, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0.15, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
    )!
    canvas.mouseDown(with: downEvt)
    canvas.mouseUp(with: upEvt)
    check(canvas.phase == .editing, "Click inside hovered window enters editing phase")

    // Double-click inside selected window -> should trigger copy with exact 2x pixel dimensions (600x400)
    let dblClickEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 210, y: 210), modifierFlags: [],
        timestamp: 0.3, windowNumber: window.windowNumber, context: nil, eventNumber: 4, clickCount: 2, pressure: 1
    )!
    canvas.mouseDown(with: dblClickEvt)
    check(copiedImage != nil, "Double-click triggers copy")
    checkEqual(copiedImage?.width, 600, "Copied window width in 2x pixels")
    checkEqual(copiedImage?.height, 400, "Copied window height in 2x pixels")
}

func testCanvasDragCustomRectAndEnterCopy() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for canvas test")
        return
    }
    let boundsSize = NSSize(width: 800, height: 600)
    let captured = CapturedScreen(
        screen: screen,
        displayID: CGMainDisplayID(),
        image: makeDummyCGImage(pxW: 1600, pxH: 1200),
        localWindows: [CGRect(x: 0, y: 0, width: 800, height: 600)]
    )

    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: boundsSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let canvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize))
    window.contentView = canvas

    var copiedImage: CGImage?
    canvas.onCompleteWithCopy = { img in copiedImage = img }

    let downEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 50, y: 50), modifierFlags: [],
        timestamp: 0.1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
    )!
    let dragEvt = NSEvent.mouseEvent(
        with: .leftMouseDragged, location: CGPoint(x: 250, y: 150), modifierFlags: [],
        timestamp: 0.2, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
    )!
    let upEvt = NSEvent.mouseEvent(
        with: .leftMouseUp, location: CGPoint(x: 250, y: 150), modifierFlags: [],
        timestamp: 0.25, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
    )!
    canvas.mouseDown(with: downEvt)
    canvas.mouseDragged(with: dragEvt)
    canvas.mouseUp(with: upEvt)
    check(canvas.phase == .editing, "Drag draws custom rect and enters editing phase")

    let enterEvt = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0.3,
        windowNumber: window.windowNumber, context: nil, characters: "\r",
        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)
    )!
    canvas.keyDown(with: enterEvt)
    check(copiedImage != nil, "Enter triggers copy")
    checkEqual(copiedImage?.width, 400, "Dragged rect width in 2x pixels (200pt * 2)")
    checkEqual(copiedImage?.height, 200, "Dragged rect height in 2x pixels (100pt * 2)")
}

func testToolbarButtonDimensionsAndSnapshot(outputPath: String? = nil) {
    let toolbar = FloatingToolbarView(frame: .zero)
    toolbar.setTool(.rectangle)
    let size = toolbar.requiredSize()
    let win = NSWindow(
        contentRect: NSRect(origin: .zero, size: CGSize(width: size.width + 40, height: size.height + 40)),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    win.backgroundColor = NSColor(srgbRed: 0.2, green: 0.22, blue: 0.25, alpha: 1.0)
    toolbar.frame = NSRect(origin: CGPoint(x: 20, y: 20), size: size)
    win.contentView?.addSubview(toolbar)
    win.layoutIfNeeded()
    toolbar.layoutSubtreeIfNeeded()

    // Verify all icon buttons inside the main stack remain exact 28x28 and copy/record buttons 64x28.
    let frames = toolbar.mainButtonFramesForTesting
    checkEqual(frames.count, 11, "Main screenshot toolbar has 11 buttons (6 tools + undo + save + cancel + copy + record)")
    for (name, btnSize) in frames {
        if name == "copy" || name == "record" {
            checkEqual(btnSize, CGSize(width: 64, height: 28), "Action pill button \(name) size")
        } else {
            checkEqual(btnSize, CGSize(width: 28, height: 28), "Icon button \(name) size")
        }
    }

    toolbar.setTool(.none)
    toolbar.setHasSelectedAnnotation(false)
    checkEqual(toolbar.requiredSize().height, 40, "Toolbar collapses style panel when none selected")
    toolbar.setHasSelectedAnnotation(true)
    check(toolbar.requiredSize().height > 40, "Toolbar reveals style panel when an annotation is selected")

    // Verify recording mode hides screenshot-only tools and shows compact side-by-side screenshot/record actions.
    toolbar.setCaptureMode(.recording)
    let recSize = toolbar.requiredSize()
    checkEqual(recSize.height, 40, "Recording toolbar has single row without style panel")
    check(recSize.width < size.width, "Recording toolbar is more compact than full screenshot toolbar")
    checkEqual(toolbar.mainButtonFramesForTesting.count, 3, "Recording toolbar has 3 buttons (cancel + copy + record)")
    toolbar.setCaptureMode(.screenshot)
    toolbar.setTool(.rectangle)

    if let path = outputPath, let view = win.contentView,
       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}

func testLaunchAtLoginManagerEnableDisable() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("slate_test_\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let plistURL = tempDir.appendingPathComponent("LaunchAgents/com.slate.screenshot.plist")
    let manager = LaunchAtLoginManager(plistURL: plistURL)
    check(!manager.isEnabled, "Initially disabled")

    try manager.setEnabled(true, executablePath: "/Applications/Slate.app/Contents/MacOS/Slate")
    check(manager.isEnabled, "Enabled after setEnabled(true)")
    check(FileManager.default.fileExists(atPath: plistURL.path), "Plist written")

    let data = try Data(contentsOf: plistURL)
    let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    checkEqual(dict?["Label"] as? String, "com.slate.screenshot", "Plist label")
    checkEqual(dict?["ProgramArguments"] as? [String], ["/Applications/Slate.app/Contents/MacOS/Slate"], "Plist exec")
    checkEqual(dict?["RunAtLoad"] as? Bool, true, "Plist RunAtLoad")
    checkEqual(dict?["KeepAlive"] as? Bool, false, "Plist KeepAlive")

    try manager.setEnabled(false)
    check(!manager.isEnabled, "Disabled after setEnabled(false)")
    check(!FileManager.default.fileExists(atPath: plistURL.path), "Plist removed")
}

func testCanvasEscapeCancelsInSelectingAndEditing() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for Escape test")
        return
    }
    let boundsSize = NSSize(width: 800, height: 600)
    let winRect = CGRect(x: 100, y: 100, width: 300, height: 200)
    let captured = CapturedScreen(
        screen: screen,
        displayID: CGMainDisplayID(),
        image: makeDummyCGImage(pxW: 1600, pxH: 1200),
        localWindows: [winRect]
    )

    let window = CaptureOverlayWindow(
        contentRect: NSRect(origin: .zero, size: boundsSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let canvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize))
    window.contentView = canvas

    var cancelCount = 0
    canvas.onCancel = { cancelCount += 1 }
    window.onCancel = { cancelCount += 1 }

    // 1. Esc via keyDown during .selecting
    let escEvt = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0.1,
        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: UInt16(kVK_Escape)
    )!
    canvas.keyDown(with: escEvt)
    checkEqual(cancelCount, 1, "Esc keyDown cancels in selecting phase")

    // 2. Esc via cancelOperation during .editing
    let moveEvt = NSEvent.mouseEvent(
        with: .mouseMoved, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0.2, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0
    )!
    let downEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0.25, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
    )!
    let upEvt = NSEvent.mouseEvent(
        with: .leftMouseUp, location: CGPoint(x: 200, y: 200), modifierFlags: [],
        timestamp: 0.3, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
    )!
    canvas.mouseMoved(with: moveEvt)
    canvas.mouseDown(with: downEvt)
    canvas.mouseUp(with: upEvt)
    check(canvas.phase == .editing, "Entered editing phase")

    canvas.cancelOperation(nil)
    checkEqual(cancelCount, 2, "cancelOperation cancels in editing phase")
}

func testCanvasTopEdgeSelectionAndFirstMouse() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for top-edge test")
        return
    }
    let boundsSize = NSSize(width: 800, height: 600)
    let fullWinRect = CGRect(x: 0, y: 0, width: 800, height: 600)
    let captured = CapturedScreen(
        screen: screen,
        displayID: CGMainDisplayID(),
        image: makeDummyCGImage(pxW: 1600, pxH: 1200),
        localWindows: [fullWinRect]
    )

    let window = CaptureOverlayWindow(
        contentRect: NSRect(origin: .zero, size: boundsSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let canvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize))
    window.contentView = canvas

    check(canvas.acceptsFirstMouse(for: nil), "Canvas accepts first mouse click immediately")
    check(canvas.hitTest(NSPoint(x: 400, y: 600)) === canvas, "hitTest at exact top edge y=maxY hits canvas")
    check(canvas.hitTest(NSPoint(x: 800, y: 600)) === canvas, "hitTest at exact top-right corner hits canvas")

    // Dragging starting from exact top edge y=600 down to y=450 should enter editing phase and copy 200x150 (400x300 px)
    var copiedImage: CGImage?
    canvas.onCompleteWithCopy = { img in copiedImage = img }

    let downEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 100, y: 600), modifierFlags: [],
        timestamp: 0.1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
    )!
    let dragEvt = NSEvent.mouseEvent(
        with: .leftMouseDragged, location: CGPoint(x: 300, y: 450), modifierFlags: [],
        timestamp: 0.2, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
    )!
    let upEvt = NSEvent.mouseEvent(
        with: .leftMouseUp, location: CGPoint(x: 300, y: 450), modifierFlags: [],
        timestamp: 0.25, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
    )!
    canvas.mouseDown(with: downEvt)
    canvas.mouseDragged(with: dragEvt)
    canvas.mouseUp(with: upEvt)
    check(canvas.phase == .editing, "Drag starting at top edge y=maxY enters editing phase")

    let enterEvt = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0.3,
        windowNumber: window.windowNumber, context: nil, characters: "\r",
        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)
    )!
    canvas.keyDown(with: enterEvt)
    checkEqual(copiedImage?.width, 400, "Top-edge drag width in 2x pixels")
    checkEqual(copiedImage?.height, 300, "Top-edge drag height in 2x pixels")
}

func testAnnotationGeometryHitTestMoveResize() {
    let bounds = CGRect(x: 0, y: 0, width: 500, height: 400)

    let rectItem = AnnotationItem(
        kind: .rectangle(CGRect(x: 100, y: 100, width: 120, height: 80)),
        color: AnnotationColorPalette.colors[0],
        lineWidth: 4
    )
    check(AnnotationGeometry.hitTest(rectItem, at: CGPoint(x: 100, y: 140)), "Rect border hits")
    check(!AnnotationGeometry.hitTest(rectItem, at: CGPoint(x: 160, y: 140)), "Rect hollow interior does not hit")
    checkEqual(
        AnnotationGeometry.hitTestHandle(at: CGPoint(x: 221, y: 181), for: rectItem),
        .corner(.topRight),
        "Rect topRight handle hits"
    )

    let movedRect = AnnotationGeometry.moving(rectItem, by: CGPoint(x: 400, y: 400), within: bounds)
    if case .rectangle(let r) = movedRect.kind {
        checkEqual(r, CGRect(x: 380, y: 320, width: 120, height: 80), "Moved rect clamps inside bounds")
    } else {
        check(false, "Expected rectangle kind")
    }

    let resizedRect = AnnotationGeometry.resizing(
        rectItem,
        handle: .corner(.topRight),
        to: CGPoint(x: 260, y: 220),
        within: bounds
    )
    if case .rectangle(let r) = resizedRect.kind {
        checkEqual(r, CGRect(x: 100, y: 100, width: 160, height: 120), "Resized rect updates corner")
    } else {
        check(false, "Expected rectangle kind")
    }

    let ellipseItem = AnnotationItem(
        kind: .ellipse(CGRect(x: 100, y: 100, width: 100, height: 60)),
        color: AnnotationColorPalette.colors[1],
        lineWidth: 3
    )
    check(AnnotationGeometry.hitTest(ellipseItem, at: CGPoint(x: 150, y: 160)), "Ellipse top perimeter hits")
    check(!AnnotationGeometry.hitTest(ellipseItem, at: CGPoint(x: 150, y: 130)), "Ellipse center does not hit")

    let arrowItem = AnnotationItem(
        kind: .arrow(start: CGPoint(x: 50, y: 50), end: CGPoint(x: 150, y: 50)),
        color: AnnotationColorPalette.colors[4],
        lineWidth: 4.5
    )
    check(AnnotationGeometry.hitTest(arrowItem, at: CGPoint(x: 100, y: 52)), "Arrow shaft hits")
    checkEqual(
        AnnotationGeometry.hitTestHandle(at: CGPoint(x: 151, y: 49), for: arrowItem),
        .arrowEnd,
        "Arrow end handle hits"
    )
    let reshapedArrow = AnnotationGeometry.resizing(
        arrowItem,
        handle: .arrowEnd,
        to: CGPoint(x: 150, y: 150),
        within: bounds
    )
    if case .arrow(let s, let e) = reshapedArrow.kind {
        checkEqual(s, CGPoint(x: 50, y: 50), "Arrow start unchanged")
        checkEqual(e, CGPoint(x: 150, y: 150), "Arrow end updated")
    } else {
        check(false, "Expected arrow kind")
    }
}

func testCanvasAnnotationEditAndUndoFlow() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for canvas edit test")
        return
    }
    let boundsSize = NSSize(width: 800, height: 600)
    let winRect = CGRect(x: 100, y: 100, width: 500, height: 400)
    let captured = CapturedScreen(
        screen: screen,
        displayID: CGMainDisplayID(),
        image: makeDummyCGImage(pxW: 1600, pxH: 1200),
        localWindows: [winRect]
    )

    let window = CaptureOverlayWindow(
        contentRect: NSRect(origin: .zero, size: boundsSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let canvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize))
    window.contentView = canvas

    func mouse(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: CGPoint(x: x, y: y),
            modifierFlags: [],
            timestamp: 0.1,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: clicks,
            pressure: type == .leftMouseUp ? 0 : 1
        )!
    }

    // Enter editing phase on winRect (100, 100, 500, 400)
    canvas.mouseMoved(with: mouse(.mouseMoved, x: 200, y: 200, clicks: 0))
    canvas.mouseDown(with: mouse(.leftMouseDown, x: 200, y: 200))
    canvas.mouseUp(with: mouse(.leftMouseUp, x: 200, y: 200))
    check(canvas.phase == .editing, "Entered editing phase")
    check(!canvas.canUndoForTesting, "Undo disabled initially")
    check(!canvas.toolbarForTesting.isUndoEnabledForTesting, "Undo button disabled initially")

    // 1. Draw a rectangle from (150, 150) to (250, 250)
    canvas.setToolForTesting(.rectangle)
    canvas.mouseDown(with: mouse(.leftMouseDown, x: 150, y: 150))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, x: 250, y: 250))
    canvas.mouseUp(with: mouse(.leftMouseUp, x: 250, y: 250))
    checkEqual(canvas.annotationsForTesting.count, 1, "Rectangle added")
    check(canvas.selectedAnnotationIDForTesting == canvas.annotationsForTesting[0].id, "New rectangle auto-selected")
    check(canvas.toolbarForTesting.isUndoEnabledForTesting, "Undo button enabled after draw")

    // 2. Resize rectangle topRight handle from (250, 250) to (300, 280)
    canvas.mouseDown(with: mouse(.leftMouseDown, x: 250, y: 250))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, x: 300, y: 280))
    canvas.mouseUp(with: mouse(.leftMouseUp, x: 300, y: 280))
    if case .rectangle(let r) = canvas.annotationsForTesting[0].kind {
        checkEqual(r, CGRect(x: 150, y: 150, width: 150, height: 130), "Rectangle resized via handle")
    } else {
        check(false, "Expected rectangle")
    }

    // 3. Move rectangle by dragging its left edge (150, 200) -> (180, 220)
    canvas.mouseDown(with: mouse(.leftMouseDown, x: 150, y: 200))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, x: 180, y: 220))
    canvas.mouseUp(with: mouse(.leftMouseUp, x: 180, y: 220))
    if case .rectangle(let r) = canvas.annotationsForTesting[0].kind {
        checkEqual(r, CGRect(x: 180, y: 170, width: 150, height: 130), "Rectangle moved via border drag")
    } else {
        check(false, "Expected rectangle")
    }

    // 4. Draw an arrow from (350, 200) to (450, 260)
    canvas.setToolForTesting(.arrow)
    canvas.mouseDown(with: mouse(.leftMouseDown, x: 350, y: 200))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, x: 450, y: 260))
    canvas.mouseUp(with: mouse(.leftMouseUp, x: 450, y: 260))
    checkEqual(canvas.annotationsForTesting.count, 2, "Arrow added")

    // 5. Drag arrow end handle from (450, 260) to (480, 320)
    canvas.mouseDown(with: mouse(.leftMouseDown, x: 450, y: 260))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, x: 480, y: 320))
    canvas.mouseUp(with: mouse(.leftMouseUp, x: 480, y: 320))
    if case .arrow(let s, let e) = canvas.annotationsForTesting[1].kind {
        checkEqual(s, CGPoint(x: 350, y: 200), "Arrow start kept")
        checkEqual(e, CGPoint(x: 480, y: 320), "Arrow end adjusted")
    } else {
        check(false, "Expected arrow")
    }

    // 6. Change selected arrow color and thickness
    let greenColor = AnnotationColorPalette.colors[3]
    canvas.toolbarForTesting.onSelectColor?(greenColor)
    canvas.toolbarForTesting.onSelectThickness?(.thick)
    check(AnnotationColorPalette.colorsMatch(canvas.annotationsForTesting[1].color, greenColor), "Arrow color updated")
    checkEqual(canvas.annotationsForTesting[1].lineWidth, StrokeThickness.thick.lineWidth, "Arrow thickness updated")

    // 7. Delete selected arrow with Delete key, then undo step-by-step via toolbar Undo button
    let delEvt = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0.5,
        windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
        charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: UInt16(kVK_Delete)
    )!
    canvas.keyDown(with: delEvt)
    checkEqual(canvas.annotationsForTesting.count, 1, "Delete key removes selected arrow")

    // Undo #1: restore deleted arrow
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    checkEqual(canvas.annotationsForTesting.count, 2, "Undo #1 restores deleted arrow")

    // Undo #2: revert thickness -> medium
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    checkEqual(canvas.annotationsForTesting[1].lineWidth, StrokeThickness.medium.lineWidth, "Undo #2 reverts thickness")

    // Undo #3: revert color -> red
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    check(AnnotationColorPalette.colorsMatch(canvas.annotationsForTesting[1].color, AnnotationColorPalette.colors[0]), "Undo #3 reverts color")

    // Undo #4: revert arrow endpoint adjustment
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    if case .arrow(_, let e) = canvas.annotationsForTesting[1].kind {
        checkEqual(e, CGPoint(x: 450, y: 260), "Undo #4 reverts arrow endpoint")
    } else {
        check(false, "Expected arrow")
    }

    // Undo #5: remove arrow
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    checkEqual(canvas.annotationsForTesting.count, 1, "Undo #5 removes arrow")

    // Undo #6: revert rectangle move
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    if case .rectangle(let r) = canvas.annotationsForTesting[0].kind {
        checkEqual(r, CGRect(x: 150, y: 150, width: 150, height: 130), "Undo #6 reverts rectangle move")
    } else {
        check(false, "Expected rectangle")
    }

    // Undo #7: revert rectangle resize
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    if case .rectangle(let r) = canvas.annotationsForTesting[0].kind {
        checkEqual(r, CGRect(x: 150, y: 150, width: 100, height: 100), "Undo #7 reverts rectangle resize")
    } else {
        check(false, "Expected rectangle")
    }

    // Undo #8: remove rectangle
    canvas.toolbarForTesting.simulateUndoClickForTesting()
    checkEqual(canvas.annotationsForTesting.count, 0, "Undo #8 removes rectangle")
    check(!canvas.toolbarForTesting.isUndoEnabledForTesting, "Undo button disabled when history is empty")
}

func testRecordingGeometryEvenAlignmentAndFormatting() {
    // 1x non-Retina odd dimensions should align down to even pixel dimensions with 1:1 sourceRect.
    let g1 = RecordingGeometry.computeStreamGeometry(
        selectionRect: CGRect(x: 10, y: 20, width: 301, height: 201),
        screenSize: CGSize(width: 1440, height: 900),
        scale: 1.0
    )
    checkEqual(g1.pixelWidth % 2, 0, "1x pixelWidth must be even")
    checkEqual(g1.pixelHeight % 2, 0, "1x pixelHeight must be even")
    checkEqual(g1.pixelWidth, 300, "1x odd width aligned to 300")
    checkEqual(g1.pixelHeight, 200, "1x odd height aligned to 200")
    checkEqual(g1.sourceRect.width, 300, "1x sourceRect width matches pixelWidth")
    checkEqual(g1.sourceRect.height, 200, "1x sourceRect height matches pixelHeight")
    // AppKit y=20..221 -> top-left y = 900 - 221 = 679
    checkEqual(g1.sourceRect.origin.y, 679, "1x top-left y coordinate flipped correctly")

    // 2x Retina fractional dimensions
    let g2 = RecordingGeometry.computeStreamGeometry(
        selectionRect: CGRect(x: 100.5, y: 50.5, width: 300.5, height: 200.5),
        screenSize: CGSize(width: 1512, height: 982),
        scale: 2.0
    )
    checkEqual(g2.pixelWidth % 2, 0, "2x pixelWidth even")
    checkEqual(g2.pixelHeight % 2, 0, "2x pixelHeight even")
    check(abs(g2.sourceRect.width * 2.0 - CGFloat(g2.pixelWidth)) < 0.001, "2x sourceRect width matches pixels 1:1")
    check(abs(g2.sourceRect.height * 2.0 - CGFloat(g2.pixelHeight)) < 0.001, "2x sourceRect height matches pixels 1:1")
    check(g2.sourceRect.maxX <= 1512 && g2.sourceRect.maxY <= 982, "2x sourceRect inside screen bounds")

    // Bitrate bounds
    let smallBR = RecordingGeometry.recommendedBitrate(pixelWidth: 320, pixelHeight: 200, fps: 60)
    let largeBR = RecordingGeometry.recommendedBitrate(pixelWidth: 3840, pixelHeight: 2160, fps: 60)
    check(smallBR >= 2_000_000, "Minimum bitrate >= 2 Mbps")
    check(largeBR <= 24_000_000, "Maximum bitrate <= 24 Mbps")
    check(largeBR > smallBR, "Larger resolution gets higher bitrate")

    // Formatters
    checkEqual(RecordingGeometry.formatDuration(0), "00:00", "Format 0s")
    checkEqual(RecordingGeometry.formatDuration(12.8), "00:12", "Format 12s")
    checkEqual(RecordingGeometry.formatDuration(3725), "1:02:05", "Format >1h")
    checkEqual(RecordingGeometry.formatFileSize(512), "512 B", "Format bytes")
    checkEqual(RecordingGeometry.formatFileSize(420 * 1024), "420 KB", "Format KB")
    checkEqual(RecordingGeometry.formatFileSize(1_572_864), "1.5 MB", "Format MB")
}

func testCanvasUnifiedRecordingAndScreenshotModeFlow() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for recording canvas test")
        return
    }
    let boundsSize = NSSize(width: 800, height: 600)
    let captured = CapturedScreen(
        screen: screen,
        displayID: CGMainDisplayID(),
        image: makeDummyCGImage(pxW: 1600, pxH: 1200),
        localWindows: [CGRect(x: 100, y: 100, width: 320, height: 220)]
    )

    // 1. Recording mode: Enter and double-click trigger onStartRecording, toolbar copy triggers screenshot.
    let recWindow = NSWindow(
        contentRect: NSRect(origin: .zero, size: boundsSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    let recCanvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize), mode: .recording)
    recWindow.contentView = recCanvas

    var recordedRects: [CGRect] = []
    var copiedImages: [CGImage] = []
    recCanvas.onStartRecording = { rect in recordedRects.append(rect) }
    recCanvas.onCompleteWithCopy = { img in copiedImages.append(img) }

    let moveEvt = NSEvent.mouseEvent(
        with: .mouseMoved, location: CGPoint(x: 150, y: 150), modifierFlags: [],
        timestamp: 0.1, windowNumber: recWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0
    )!
    let downEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 150, y: 150), modifierFlags: [],
        timestamp: 0.15, windowNumber: recWindow.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
    )!
    let upEvt = NSEvent.mouseEvent(
        with: .leftMouseUp, location: CGPoint(x: 150, y: 150), modifierFlags: [],
        timestamp: 0.2, windowNumber: recWindow.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
    )!
    recCanvas.mouseMoved(with: moveEvt)
    recCanvas.mouseDown(with: downEvt)
    recCanvas.mouseUp(with: upEvt)
    check(recCanvas.phase == .editing, "Recording mode enters editing phase on window click")

    let enterEvt = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0.3,
        windowNumber: recWindow.windowNumber, context: nil, characters: "\r",
        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)
    )!
    recCanvas.keyDown(with: enterEvt)
    checkEqual(recordedRects.count, 1, "Enter in recording mode triggers onStartRecording")
    checkEqual(recordedRects.first, CGRect(x: 100, y: 100, width: 320, height: 220), "Recorded rect matches selected window")
    checkEqual(copiedImages.count, 0, "Enter in recording mode does not copy screenshot")

    // Double-click in recording mode also triggers onStartRecording
    let dblEvt = NSEvent.mouseEvent(
        with: .leftMouseDown, location: CGPoint(x: 180, y: 180), modifierFlags: [],
        timestamp: 0.4, windowNumber: recWindow.windowNumber, context: nil, eventNumber: 4, clickCount: 2, pressure: 1
    )!
    recCanvas.mouseDown(with: dblEvt)
    checkEqual(recordedRects.count, 2, "Double-click in recording mode triggers onStartRecording")

    // Clicking screenshot button in recording mode still copies screenshot
    recCanvas.toolbarForTesting.onCopy?()
    checkEqual(copiedImages.count, 1, "Side-by-side screenshot button in recording mode copies image")

    // 2. Screenshot mode: clicking side-by-side record button starts recording directly
    let shotCanvas = CaptureCanvasView(capturedScreen: captured, frame: NSRect(origin: .zero, size: boundsSize), mode: .screenshot)
    recWindow.contentView = shotCanvas
    var shotRecordedRect: CGRect?
    shotCanvas.onStartRecording = { rect in shotRecordedRect = rect }
    shotCanvas.mouseMoved(with: moveEvt)
    shotCanvas.mouseDown(with: downEvt)
    shotCanvas.mouseUp(with: upEvt)
    shotCanvas.toolbarForTesting.simulateRecordClickForTesting()
    checkEqual(shotRecordedRect, CGRect(x: 100, y: 100, width: 320, height: 220), "Side-by-side record button in screenshot mode starts recording")
}

func testCopyFileURLToPasteboard() {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("slate_pb_\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let fileURL = tempDir.appendingPathComponent("sample.mp4")
    try? Data("dummy".utf8).write(to: fileURL)

    let pb = NSPasteboard.withUniqueName()
    CaptureCoordinator.copyFileURLToPasteboard(fileURL, pasteboard: pb)

    let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
    checkEqual(urls?.count, 1, "Pasteboard holds one file URL")
    checkEqual(urls?.first?.standardizedFileURL, fileURL.standardizedFileURL, "Pasteboard file URL matches saved MP4")
}

func testRecordingBorderAndToastCardLayout() {
    guard let screen = NSScreen.screens.first else {
        check(false, "Need at least one NSScreen for border/toast test")
        return
    }
    let recRect = CGRect(
        x: screen.frame.minX + 100,
        y: screen.frame.minY + 100,
        width: 400,
        height: 260
    )
    let borderWin = RecordingBorderWindow(recordingGlobalRect: recRect, on: screen)
    check(borderWin.ignoresMouseEvents, "RecordingBorderWindow must be click-through")
    checkEqual(borderWin.sharingType, .none, "RecordingBorderWindow must set sharingType = .none")
    check(borderWin.frame.contains(recRect), "RecordingBorderWindow frame surrounds interior recording rect")

    let dummyURL = FileManager.default.temporaryDirectory.appendingPathComponent("Slate_test.mp4")
    let thumb = makeDummyCGImage(pxW: 320, pxH: 200)
    let result = RecordingResult(
        fileURL: dummyURL,
        duration: 8.4,
        pixelWidth: 1280,
        pixelHeight: 720,
        fileSize: 1_450_000,
        thumbnail: thumb
    )
    let card = RecordingToastCardView(frame: NSRect(origin: .zero, size: RecordingToastController.cardSize), result: result)
    card.layoutSubtreeIfNeeded()
    checkEqual(card.frame.size, RecordingToastController.cardSize, "Toast card keeps target compact dimensions")
    card.setGifConverting(true)
    card.markConvertedToGIF(gifURL: dummyURL.deletingPathExtension().appendingPathExtension("gif"), fileSize: 980_000)
}

func makeSyntheticTestMP4(at url: URL, width: Int = 320, height: Int = 200, frameCount: Int = 15, fps: Int32 = 15) throws {
    if FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
    }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 2_000_000,
            AVVideoAllowFrameReorderingKey: false
        ]
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
    )
    writer.add(input)
    guard writer.startWriting() else {
        throw writer.error ?? NSError(domain: "SlateTests", code: 1)
    }
    writer.startSession(atSourceTime: .zero)

    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    for i in 0..<frameCount {
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.005)
        }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
        guard let buffer = pb else { continue }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            ctx.setFillColor(NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let barX = CGFloat(i) * (CGFloat(width - 60) / CGFloat(max(1, frameCount - 1)))
            ctx.setFillColor(NSColor(srgbRed: 0.92, green: 0.25, blue: 0.25, alpha: 1).cgColor)
            ctx.fill(CGRect(x: barX, y: 60, width: 60, height: 80))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let pts = CMTime(value: CMTimeValue(i), timescale: fps)
        adaptor.append(buffer, withPresentationTime: pts)
    }

    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()
    if writer.status != .completed {
        throw writer.error ?? NSError(domain: "SlateTests", code: 2)
    }
}

func testMP4ToGifConversionBothPaths() throws {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("slate_gif_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let mp4URL = tempDir.appendingPathComponent("clip.mp4")
    try makeSyntheticTestMP4(at: mp4URL)
    check(FileManager.default.fileExists(atPath: mp4URL.path), "Synthetic H.264 MP4 created")

    let sem = DispatchSemaphore(value: 0)
    var ffmpegGifURL: URL?
    var nativeGifURL: URL?
    var conversionError: Error?

    Task.detached {
        do {
            if GifConverter.findFFmpegExecutable() != nil {
                ffmpegGifURL = try await GifConverter.convertMP4ToGIF(
                    sourceURL: mp4URL,
                    destinationURL: tempDir.appendingPathComponent("out_ffmpeg.gif"),
                    fps: 12,
                    maxWidth: 320,
                    preferFFmpeg: true
                )
            }
            nativeGifURL = try await GifConverter.convertMP4ToGIF(
                sourceURL: mp4URL,
                destinationURL: tempDir.appendingPathComponent("out_native.gif"),
                fps: 12,
                maxWidth: 320,
                preferFFmpeg: false
            )
        } catch {
            conversionError = error
        }
        sem.signal()
    }
    while sem.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }

    if let err = conversionError {
        check(false, "GIF conversion failed: \(err)")
        return
    }

    func verifyGif(at url: URL, label: String) {
        let data = (try? Data(contentsOf: url)) ?? Data()
        check(data.count > 200, "\(label): GIF file non-empty")
        let header = String(data: data.prefix(6), encoding: .ascii)
        check(header == "GIF89a" || header == "GIF87a", "\(label): valid GIF magic header")
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let count = CGImageSourceGetCount(src)
            check(count >= 2, "\(label): animated GIF contains multiple frames (got \(count))")
        } else {
            check(false, "\(label): CGImageSource failed to read GIF")
        }
    }

    if let ffURL = ffmpegGifURL {
        verifyGif(at: ffURL, label: "FFmpeg palette GIF")
    }
    if let natURL = nativeGifURL {
        verifyGif(at: natURL, label: "Native ImageIO GIF")
    } else {
        check(false, "Native GIF URL missing")
    }
}

func runLiveRecordingE2ECheck(outputDir: URL) -> Bool {
    guard let screen = NSScreen.screens.first,
          let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
        fputs("E2E FAIL: No screen available\n", stderr)
        return false
    }
    let displayID = CGDirectDisplayID(screenNumber.uint32Value)
    let localRect = CGRect(x: 120, y: 120, width: 321, height: 201)
    let globalRect = CGRect(
        x: screen.frame.origin.x + localRect.origin.x,
        y: screen.frame.origin.y + localRect.origin.y,
        width: localRect.width,
        height: localRect.height
    )

    let borderWin = RecordingBorderWindow(recordingGlobalRect: globalRect, on: screen)
    borderWin.orderFrontRegardless()
    CATransaction.flush()
    defer {
        borderWin.orderOut(nil)
        borderWin.close()
    }

    let mp4URL = outputDir.appendingPathComponent("e2e_live.mp4")
    let gifURL = outputDir.appendingPathComponent("e2e_live.gif")
    let engine = ScreenRecordingEngine()

    let sem = DispatchSemaphore(value: 0)
    var ok = false

    Task.detached {
        do {
            try await engine.startRecording(
                displayID: displayID,
                screenSize: screen.frame.size,
                scale: screen.backingScaleFactor,
                selectionRect: localRect,
                outputURL: mp4URL,
                excludedWindowIDs: borderWin.windowNumber > 0 ? [CGWindowID(borderWin.windowNumber)] : [],
                fps: 60
            )
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let result = try await engine.stopRecording()
            let convertedGif = try await GifConverter.convertMP4ToGIF(sourceURL: result.fileURL, destinationURL: gifURL)
            let gifAttrs = (try? FileManager.default.attributesOfItem(atPath: convertedGif.path)) ?? [:]
            let gifSize = (gifAttrs[.size] as? NSNumber)?.int64Value ?? 0

            print("E2E LIVE RECORD OK: mp4=\(result.fileURL.path) size=\(result.fileSize)B dim=\(result.pixelWidth)x\(result.pixelHeight) dur=\(String(format: "%.2f", result.duration))s thumb=\(result.thumbnail != nil) gif=\(convertedGif.path) gifSize=\(gifSize)B")
            ok = result.fileSize > 0
                && result.pixelWidth % 2 == 0
                && result.pixelHeight % 2 == 0
                && result.duration > 0.3
                && gifSize > 200
        } catch {
            fputs("E2E LIVE RECORD FAIL: \(error.localizedDescription)\n", stderr)
            ok = false
        }
        sem.signal()
    }

    // Pump run loop while waiting so NSWindow & timers process cleanly.
    while sem.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    return ok
}

// Initialize NSApplication for AppKit view tests
_ = NSApplication.shared

var renderPath: String?
if let idx = CommandLine.arguments.firstIndex(of: "--render-toolbar"), idx + 1 < CommandLine.arguments.count {
    renderPath = CommandLine.arguments[idx + 1]
}
if let idx = CommandLine.arguments.firstIndex(of: "--e2e-live-record"), idx + 1 < CommandLine.arguments.count {
    let dir = URL(fileURLWithPath: CommandLine.arguments[idx + 1], isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    exit(runLiveRecordingE2ECheck(outputDir: dir) ? 0 : 1)
}

testCGRectToAppKitConversion()
testFilterAndHitTestWindowsFrontToBack()
testSelectionGeometryResizeAndClamp()
testToolbarPlacementFallbacks()
testRetinaRenderFinalImageWithAnnotations()
testHotkeyComboDisplayString()
testCanvasClickWindowAndDoubleClickCopy()
testCanvasDragCustomRectAndEnterCopy()
testToolbarButtonDimensionsAndSnapshot(outputPath: renderPath)
testCanvasEscapeCancelsInSelectingAndEditing()
testCanvasTopEdgeSelectionAndFirstMouse()
testAnnotationGeometryHitTestMoveResize()
testCanvasAnnotationEditAndUndoFlow()
testRecordingGeometryEvenAlignmentAndFormatting()
testCanvasUnifiedRecordingAndScreenshotModeFlow()
testCopyFileURLToPasteboard()
testRecordingBorderAndToastCardLayout()
do {
    try testLaunchAtLoginManagerEnableDisable()
    try testMP4ToGifConversionBothPaths()
} catch {
    check(false, "Throwing test failed: \(error)")
}

if failureCount == 0 {
    print("All 19 SlateTests passed.")
    exit(0)
} else {
    fputs("\(failureCount) assertion(s) failed.\n", stderr)
    exit(1)
}
