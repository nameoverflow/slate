import AppKit
import Foundation

/// Minimal flat adaptive bottom-right floating card shown immediately after a screen recording finishes.
/// Supports mini preview, native drag-out of the MP4/GIF file, one-click GIF conversion, and Finder reveal.
public final class RecordingToastController: NSObject {
    public static let autoDismissInterval: TimeInterval = 4.5
    public static let cardSize = CGSize(width: 296, height: 122)

    private var panel: NSPanel?
    private var contentCard: RecordingToastCardView?
    private var dismissTimer: Timer?
    private var isMouseInside = false
    private var isBusyConverting = false
    private var isDraggingFile = false

    private var currentResult: RecordingResult?
    private var currentFileURL: URL?
    private var convertedGifURL: URL?

    public var onCopyFileURL: ((URL) -> Void)?
    public var onError: ((Error) -> Void)?

    public override init() {
        super.init()
    }

    @MainActor
    public func show(result: RecordingResult, on screen: NSScreen) {
        dismiss(animated: false)

        currentResult = result
        currentFileURL = result.fileURL
        convertedGifURL = nil
        isMouseInside = false
        isBusyConverting = false
        isDraggingFile = false

        let shadowPadding: CGFloat = 18
        let panelSize = CGSize(
            width: Self.cardSize.width + shadowPadding * 2,
            height: Self.cardSize.height + shadowPadding * 2
        )
        let visible = screen.visibleFrame
        let margin: CGFloat = 18
        let targetOrigin = NSPoint(
            x: round(visible.maxX - Self.cardSize.width - margin - shadowPadding),
            y: round(visible.minY + margin - shadowPadding)
        )

        let toastPanel = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: targetOrigin.x, y: targetOrigin.y - 10), size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        toastPanel.level = .floating
        toastPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        toastPanel.isOpaque = false
        toastPanel.backgroundColor = .clear
        toastPanel.hasShadow = false
        toastPanel.hidesOnDeactivate = false
        toastPanel.isReleasedWhenClosed = false

        let container = NSView(frame: NSRect(origin: .zero, size: panelSize))
        container.wantsLayer = true

        let card = RecordingToastCardView(
            frame: NSRect(origin: NSPoint(x: shadowPadding, y: shadowPadding), size: Self.cardSize),
            result: result
        )
        card.onHoverChanged = { [weak self] inside in
            self?.handleHoverChanged(inside)
        }
        card.onDragStateChanged = { [weak self] dragging in
            self?.handleDragStateChanged(dragging)
        }
        card.onOpenPreview = { [weak self] in
            guard let url = self?.currentFileURL else { return }
            NSWorkspace.shared.open(url)
        }
        card.onRevealInFinder = { [weak self] in
            guard let url = self?.currentFileURL else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        card.onCopyFile = { [weak self] in
            guard let self = self, let url = self.currentFileURL else { return }
            self.onCopyFileURL?(url)
            self.contentCard?.flashCopiedFeedback()
            self.rescheduleDismissIfIdle()
        }
        card.onConvertGIF = { [weak self] in
            self?.handleConvertGIF()
        }
        card.onClose = { [weak self] in
            self?.dismiss(animated: true)
        }

        container.addSubview(card)
        toastPanel.contentView = container
        toastPanel.alphaValue = 0
        toastPanel.orderFrontRegardless()

        panel = toastPanel
        contentCard = card

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toastPanel.animator().alphaValue = 1.0
            toastPanel.animator().setFrameOrigin(targetOrigin)
        }

        scheduleDismissTimer()
    }

    @MainActor
    public func dismiss(animated: Bool = true) {
        invalidateTimer()
        guard let activePanel = panel else { return }
        panel = nil
        contentCard = nil

        if !animated {
            activePanel.orderOut(nil)
            activePanel.close()
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            activePanel.animator().alphaValue = 0.0
        }, completionHandler: {
            activePanel.orderOut(nil)
            activePanel.close()
        })
    }

    @MainActor
    private func handleHoverChanged(_ inside: Bool) {
        isMouseInside = inside
        if inside {
            invalidateTimer()
        } else {
            rescheduleDismissIfIdle()
        }
    }

    @MainActor
    private func handleDragStateChanged(_ dragging: Bool) {
        isDraggingFile = dragging
        if dragging {
            invalidateTimer()
        } else {
            rescheduleDismissIfIdle()
        }
    }

    @MainActor
    private func handleConvertGIF() {
        guard !isBusyConverting, let result = currentResult else { return }
        if let existingGIF = convertedGifURL, FileManager.default.fileExists(atPath: existingGIF.path) {
            onCopyFileURL?(existingGIF)
            contentCard?.flashCopiedFeedback()
            rescheduleDismissIfIdle()
            return
        }

        isBusyConverting = true
        invalidateTimer()
        contentCard?.setGifConverting(true)

        let sourceURL = result.fileURL
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let gifURL = try await GifConverter.convertMP4ToGIF(sourceURL: sourceURL)
                let attrs = (try? FileManager.default.attributesOfItem(atPath: gifURL.path)) ?? [:]
                let gifSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

                self.convertedGifURL = gifURL
                self.currentFileURL = gifURL
                self.isBusyConverting = false
                self.onCopyFileURL?(gifURL)
                self.contentCard?.markConvertedToGIF(gifURL: gifURL, fileSize: gifSize)
                self.rescheduleDismissIfIdle()
            } catch {
                self.isBusyConverting = false
                self.contentCard?.setGifConverting(false)
                self.onError?(error)
                self.rescheduleDismissIfIdle()
            }
        }
    }

    @MainActor
    private func scheduleDismissTimer() {
        invalidateTimer()
        let timer = Timer(
            timeInterval: Self.autoDismissInterval,
            target: self,
            selector: #selector(handleDismissTimerFired),
            userInfo: nil,
            repeats: false
        )
        RunLoop.main.add(timer, forMode: .common)
        dismissTimer = timer
    }

    @objc private func handleDismissTimerFired() {
        MainActor.assumeIsolated {
            if !self.isMouseInside && !self.isBusyConverting && !self.isDraggingFile {
                self.dismiss(animated: true)
            }
        }
    }

    @MainActor
    private func rescheduleDismissIfIdle() {
        guard !isMouseInside && !isBusyConverting && !isDraggingFile else { return }
        scheduleDismissTimer()
    }

    private func invalidateTimer() {
        dismissTimer?.invalidate()
        dismissTimer = nil
    }
}

// MARK: - Minimal Flat Adaptive Card View

public final class RecordingToastCardView: NSView, NSDraggingSource {
    public var onHoverChanged: ((Bool) -> Void)?
    public var onDragStateChanged: ((Bool) -> Void)?
    public var onOpenPreview: (() -> Void)?
    public var onRevealInFinder: (() -> Void)?
    public var onCopyFile: (() -> Void)?
    public var onConvertGIF: (() -> Void)?
    public var onClose: (() -> Void)?

    private var fileURL: URL
    private let pixelWidth: Int
    private let pixelHeight: Int
    private let durationText: String
    private let thumbnailImage: NSImage?

    private let surfaceView = NSView()
    private let previewBox = DraggableThumbnailView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let closeButton = FlatToastIconButton(symbolName: "xmark", tooltip: "关闭", size: 20)
    private let dividerView = NSView()
    private let gifButton = FlatToastActionButton(symbolName: "sparkles.rectangle.stack", title: "转 GIF")
    private let folderButton = FlatToastActionButton(symbolName: "folder", title: "打开目录")
    private let copyButton = FlatToastActionButton(symbolName: "doc.on.doc", title: "复制")

    private var trackingAreaRef: NSTrackingArea?
    private var mouseDownPoint: CGPoint?
    private var didStartDrag = false

    public init(frame: NSRect, result: RecordingResult) {
        self.fileURL = result.fileURL
        self.pixelWidth = result.pixelWidth
        self.pixelHeight = result.pixelHeight
        self.durationText = RecordingGeometry.formatDuration(result.duration)
        if let cg = result.thumbnail {
            self.thumbnailImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        } else {
            self.thumbnailImage = nil
        }

        super.init(frame: frame)
        wantsLayer = true
        setupLayout(fileSize: result.fileSize)
        applyAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    public override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    public func setGifConverting(_ converting: Bool) {
        gifButton.isEnabledState = !converting
        gifButton.setTitle(converting ? "转换中…" : "转 GIF")
    }

    public func markConvertedToGIF(gifURL: URL, fileSize: Int64) {
        fileURL = gifURL
        previewBox.fileURL = gifURL
        titleLabel.stringValue = "已复制 GIF"
        subtitleLabel.stringValue = "\(pixelWidth) × \(pixelHeight) · \(RecordingGeometry.formatFileSize(fileSize)) · 可拖拽"
        gifButton.isEnabledState = true
        gifButton.setTitle("✓ 已转 GIF")
        gifButton.setHighlightedSuccess(true)
    }

    public func flashCopiedFeedback() {
        copyButton.setTitle("✓ 已复制")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            self?.copyButton.setTitle("复制")
        }
    }

    private func setupLayout(fileSize: Int64) {
        // Outer shadow container (unclipped) + inner crisp rounded surface.
        layer?.masksToBounds = false

        surfaceView.frame = bounds
        surfaceView.autoresizingMask = [.width, .height]
        surfaceView.wantsLayer = true
        surfaceView.layer?.cornerRadius = 11
        surfaceView.layer?.masksToBounds = true
        addSubview(surfaceView)

        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewBox.fileURL = fileURL
        previewBox.configure(image: thumbnailImage, durationText: durationText)
        previewBox.onOpen = { [weak self] in self?.onOpenPreview?() }
        previewBox.onDragStateChanged = { [weak self] dragging in self?.onDragStateChanged?(dragging) }
        surfaceView.addSubview(previewBox)

        titleLabel.stringValue = "已复制 MP4"
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        surfaceView.addSubview(titleLabel)

        subtitleLabel.stringValue = "\(pixelWidth) × \(pixelHeight) · \(RecordingGeometry.formatFileSize(fileSize)) · 可拖拽"
        subtitleLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        surfaceView.addSubview(subtitleLabel)

        closeButton.onClick = { [weak self] in self?.onClose?() }
        surfaceView.addSubview(closeButton)

        dividerView.wantsLayer = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        surfaceView.addSubview(dividerView)

        gifButton.onClick = { [weak self] in self?.onConvertGIF?() }
        folderButton.onClick = { [weak self] in self?.onRevealInFinder?() }
        copyButton.onClick = { [weak self] in self?.onCopyFile?() }

        let actionRow = NSStackView(views: [gifButton, folderButton, copyButton])
        actionRow.orientation = .horizontal
        actionRow.alignment = .centerY
        actionRow.distribution = .fillProportionally
        actionRow.spacing = 6
        actionRow.translatesAutoresizingMaskIntoConstraints = false
        surfaceView.addSubview(actionRow)

        NSLayoutConstraint.activate([
            previewBox.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor, constant: 12),
            previewBox.topAnchor.constraint(equalTo: surfaceView.topAnchor, constant: 12),
            previewBox.widthAnchor.constraint(equalToConstant: 84),
            previewBox.heightAnchor.constraint(equalToConstant: 54),

            closeButton.topAnchor.constraint(equalTo: surfaceView.topAnchor, constant: 10),
            closeButton.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor, constant: -10),

            titleLabel.leadingAnchor.constraint(equalTo: previewBox.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -6),
            titleLabel.topAnchor.constraint(equalTo: previewBox.topAnchor, constant: 6),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor, constant: -12),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),

            dividerView.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor, constant: 12),
            dividerView.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor, constant: -12),
            dividerView.topAnchor.constraint(equalTo: previewBox.bottomAnchor, constant: 11),
            dividerView.heightAnchor.constraint(equalToConstant: 0.5),

            actionRow.leadingAnchor.constraint(equalTo: surfaceView.leadingAnchor, constant: 12),
            actionRow.trailingAnchor.constraint(equalTo: surfaceView.trailingAnchor, constant: -12),
            actionRow.topAnchor.constraint(equalTo: dividerView.bottomAnchor, constant: 8),
            actionRow.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func applyAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // Restrained diffuse shadow (no harsh drop shadow).
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = isDark ? 0.34 : 0.14
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)

        // Flat solid surface + hairline border (zero gradient).
        surfaceView.layer?.backgroundColor = isDark
            ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.98).cgColor
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.98).cgColor
        surfaceView.layer?.borderWidth = 0.75
        surfaceView.layer?.borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.12).cgColor
            : NSColor.black.withAlphaComponent(0.09).cgColor

        titleLabel.textColor = isDark
            ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
            : NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)
        subtitleLabel.textColor = isDark
            ? NSColor(srgbRed: 0.63, green: 0.63, blue: 0.67, alpha: 1.0)
            : NSColor(srgbRed: 0.44, green: 0.44, blue: 0.48, alpha: 1.0)
        dividerView.layer?.backgroundColor = isDark
            ? NSColor.white.withAlphaComponent(0.09).cgColor
            : NSColor.black.withAlphaComponent(0.07).cgColor

        previewBox.applyAppearance(isDark: isDark)
        closeButton.applyAppearance(isDark: isDark)
        gifButton.applyAppearance(isDark: isDark)
        folderButton.applyAppearance(isDark: isDark)
        copyButton.applyAppearance(isDark: isDark)
    }

    // Allow dragging the recording file from the card header area too.
    public override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let pt = convert(event.locationInWindow, from: nil)
        guard hypot(pt.x - start.x, pt.y - start.y) >= 4 else { return }
        didStartDrag = true
        beginFileDrag(with: event)
    }

    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragStateChanged?(false)
    }

    private func beginFileDrag(with event: NSEvent) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        onDragStateChanged?(true)
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        let icon = thumbnailImage ?? NSWorkspace.shared.icon(forFile: fileURL.path)
        let dragRect = NSRect(origin: convert(event.locationInWindow, from: nil), size: NSSize(width: 72, height: 48))
        item.setDraggingFrame(dragRect, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
}

private final class DraggableThumbnailView: NSView, NSDraggingSource {
    var fileURL: URL?
    var onOpen: (() -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?

    private let imageView = NSImageView()
    private let badgeView = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private var mouseDownPoint: CGPoint?
    private var didStartDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 3
        badgeView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badgeView)

        badgeLabel.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        badgeLabel.textColor = .white
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            badgeView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            badgeView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),

            badgeLabel.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 4),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -4),
            badgeLabel.topAnchor.constraint(equalTo: badgeView.topAnchor, constant: 1),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: -1)
        ])

        toolTip = "拖动即可发送文件，点击预览"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(image: NSImage?, durationText: String) {
        imageView.image = image
        badgeLabel.stringValue = durationText
    }

    func applyAppearance(isDark: Bool) {
        layer?.backgroundColor = isDark
            ? NSColor.white.withAlphaComponent(0.06).cgColor
            : NSColor.black.withAlphaComponent(0.05).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.12).cgColor
            : NSColor.black.withAlphaComponent(0.09).cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint, let url = fileURL else { return }
        let pt = convert(event.locationInWindow, from: nil)
        guard hypot(pt.x - start.x, pt.y - start.y) >= 3 else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        didStartDrag = true
        onDragStateChanged?(true)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = imageView.image ?? NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(bounds, contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didStartDrag {
            let local = convert(event.locationInWindow, from: nil)
            if bounds.contains(local) {
                onOpen?()
            }
        }
        mouseDownPoint = nil
        didStartDrag = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragStateChanged?(false)
    }
}

private final class FlatToastActionButton: NSView {
    var onClick: (() -> Void)?
    var isEnabledState = true {
        didSet {
            alphaValue = isEnabledState ? 1.0 : 0.5
            updateColors()
        }
    }

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var isDark = false
    private var isHighlightedSuccess = false
    private var trackingAreaRef: NSTrackingArea?

    init(symbolName: String, title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        translatesAutoresizingMaskIntoConstraints = false

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            iconView.image = img.withSymbolConfiguration(cfg)
        }
        iconView.imageScaling = .scaleProportionallyDown

        label.stringValue = title
        label.font = .systemFont(ofSize: 11.5, weight: .medium)

        let stack = NSStackView(views: [iconView, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 7),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -7)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTitle(_ title: String) {
        label.stringValue = title
    }

    func setHighlightedSuccess(_ highlighted: Bool) {
        isHighlightedSuccess = highlighted
        updateColors()
    }

    func applyAppearance(isDark: Bool) {
        self.isDark = isDark
        updateColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabledState else { return }
        alphaValue = 0.72
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabledState else { return }
        alphaValue = 1.0
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            onClick?()
        }
    }

    private func updateColors() {
        let fg: NSColor
        if isHighlightedSuccess {
            fg = isDark
                ? NSColor(srgbRed: 0.30, green: 0.85, blue: 0.48, alpha: 1.0)
                : NSColor(srgbRed: 0.08, green: 0.56, blue: 0.27, alpha: 1.0)
        } else {
            fg = isDark
                ? NSColor(srgbRed: 0.92, green: 0.92, blue: 0.94, alpha: 1.0)
                : NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0)
        }
        label.textColor = fg
        iconView.contentTintColor = fg

        if isHovered && isEnabledState {
            layer?.backgroundColor = isDark
                ? NSColor.white.withAlphaComponent(0.10).cgColor
                : NSColor.black.withAlphaComponent(0.06).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

private final class FlatToastIconButton: NSView {
    var onClick: (() -> Void)?

    private let imageView = NSImageView()
    private var isHovered = false
    private var isDark = false
    private var trackingAreaRef: NSTrackingArea?

    init(symbolName: String, tooltip: String, size: CGFloat = 20) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layer?.cornerRadius = 5
        toolTip = tooltip
        translatesAutoresizingMaskIntoConstraints = false

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            imageView.image = img.withSymbolConfiguration(cfg)
        }
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyAppearance(isDark: Bool) {
        self.isDark = isDark
        updateColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateColors()
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            onClick?()
        }
    }

    private func updateColors() {
        imageView.contentTintColor = isDark
            ? NSColor.white.withAlphaComponent(isHovered ? 0.92 : 0.56)
            : NSColor.black.withAlphaComponent(isHovered ? 0.85 : 0.45)
        layer?.backgroundColor = isHovered
            ? (isDark ? NSColor.white.withAlphaComponent(0.10).cgColor : NSColor.black.withAlphaComponent(0.06).cgColor)
            : NSColor.clear.cgColor
    }
}
