import AppKit
import Foundation

public enum CaptureMode: Equatable {
    case screenshot
    case recording
}

private final class ToolbarIconButton: NSView {
    var onClick: (() -> Void)?
    var isSelectedState = false {
        didSet { updateAppearance() }
    }
    var isEnabledState = true {
        didSet {
            alphaValue = isEnabledState ? 1.0 : 0.40
            updateAppearance()
        }
    }

    private let imageView = NSImageView()
    private var isHovered = false
    private var isDark = false
    private var trackingAreaRef: NSTrackingArea?

    init(symbolName: String, tooltip: String, size: CGFloat = 28) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layer?.cornerRadius = 6
        toolTip = tooltip

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            imageView.image = img.withSymbolConfiguration(config)
        }
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualToConstant: 18),
            imageView.heightAnchor.constraint(lessThanOrEqualToConstant: 18)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyTheme(isDark: Bool) {
        self.isDark = isDark
        updateAppearance()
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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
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

    private func updateAppearance() {
        if isSelectedState {
            layer?.backgroundColor = isDark
                ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0).cgColor
                : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0).cgColor
            imageView.contentTintColor = isDark
                ? NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)
                : .white
        } else {
            if isHovered && isEnabledState {
                layer?.backgroundColor = isDark
                    ? NSColor.white.withAlphaComponent(0.10).cgColor
                    : NSColor.black.withAlphaComponent(0.06).cgColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
            }
            imageView.contentTintColor = isDark
                ? NSColor(srgbRed: 0.92, green: 0.92, blue: 0.94, alpha: 1.0)
                : NSColor(srgbRed: 0.15, green: 0.15, blue: 0.18, alpha: 1.0)
        }
    }
}

private final class ToolbarActionPillButton: NSView {
    enum Style {
        case screenshot
        case record
    }

    var onClick: (() -> Void)?
    var isPrimary = false {
        didSet { updateAppearance() }
    }

    private let style: Style
    private let iconView = NSImageView()
    private let recordDot = NSView()
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var isDark = false
    private var trackingAreaRef: NSTrackingArea?

    init(style: Style, title: String, tooltip: String, width: CGFloat = 64) {
        self.style = style
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 28))
        wantsLayer = true
        layer?.cornerRadius = 6
        toolTip = tooltip

        label.stringValue = title
        label.font = .systemFont(ofSize: 12, weight: .semibold)

        let leadingView: NSView
        switch style {
        case .screenshot:
            if let img = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: title) {
                let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
                iconView.image = img.withSymbolConfiguration(config)
            }
            iconView.imageScaling = .scaleProportionallyDown
            leadingView = iconView
        case .record:
            recordDot.wantsLayer = true
            recordDot.layer?.cornerRadius = 3.5
            recordDot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                recordDot.widthAnchor.constraint(equalToConstant: 7),
                recordDot.heightAnchor.constraint(equalToConstant: 7)
            ])
            leadingView = recordDot
        }

        let inner = NSStackView(views: [leadingView, label])
        inner.orientation = .horizontal
        inner.alignment = .centerY
        inner.spacing = 5
        inner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(inner)

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: 28),
            inner.centerXAnchor.constraint(equalTo: centerXAnchor),
            inner.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyTheme(isDark: Bool) {
        self.isDark = isDark
        updateAppearance()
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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.78
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1.0
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            onClick?()
        }
    }

    private func updateAppearance() {
        switch style {
        case .screenshot:
            if isPrimary {
                let bg = isDark
                    ? (isHovered ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
                                 : NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1.0))
                    : (isHovered ? NSColor(srgbRed: 0.06, green: 0.06, blue: 0.08, alpha: 1.0)
                                 : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0))
                let fg: NSColor = isDark
                    ? NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 1.0)
                    : .white
                layer?.backgroundColor = bg.cgColor
                layer?.borderWidth = 0
                label.textColor = fg
                iconView.contentTintColor = fg
            } else {
                layer?.backgroundColor = isHovered
                    ? (isDark ? NSColor.white.withAlphaComponent(0.11).cgColor : NSColor.black.withAlphaComponent(0.06).cgColor)
                    : (isDark ? NSColor.white.withAlphaComponent(0.05).cgColor : NSColor.black.withAlphaComponent(0.03).cgColor)
                layer?.borderWidth = 0.5
                layer?.borderColor = isDark
                    ? NSColor.white.withAlphaComponent(0.12).cgColor
                    : NSColor.black.withAlphaComponent(0.09).cgColor
                let fg = isDark
                    ? NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1.0)
                    : NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1.0)
                label.textColor = fg
                iconView.contentTintColor = fg
            }

        case .record:
            if isPrimary {
                let bg = isHovered
                    ? NSColor(srgbRed: 0.85, green: 0.18, blue: 0.18, alpha: 1.0)
                    : NSColor(srgbRed: 0.91, green: 0.23, blue: 0.22, alpha: 1.0)
                layer?.backgroundColor = bg.cgColor
                layer?.borderWidth = 0
                label.textColor = .white
                recordDot.layer?.backgroundColor = NSColor.white.cgColor
            } else {
                layer?.backgroundColor = isHovered
                    ? (isDark ? NSColor.white.withAlphaComponent(0.11).cgColor : NSColor.black.withAlphaComponent(0.06).cgColor)
                    : (isDark ? NSColor.white.withAlphaComponent(0.05).cgColor : NSColor.black.withAlphaComponent(0.03).cgColor)
                layer?.borderWidth = 0.5
                layer?.borderColor = isDark
                    ? NSColor.white.withAlphaComponent(0.12).cgColor
                    : NSColor.black.withAlphaComponent(0.09).cgColor
                label.textColor = isDark
                    ? NSColor(srgbRed: 0.93, green: 0.93, blue: 0.95, alpha: 1.0)
                    : NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1.0)
                recordDot.layer?.backgroundColor = NSColor(srgbRed: 0.91, green: 0.23, blue: 0.22, alpha: 1.0).cgColor
            }
        }
    }
}

private final class ToolbarCircleOptionButton: NSView {
    var onClick: (() -> Void)?
    var isSelectedState = false {
        didSet { updateAppearance() }
    }

    private let isColorSwatch: Bool
    private let swatchColor: NSColor
    private let dotView = NSView()
    private var isDark = false

    init(thickness: StrokeThickness) {
        self.isColorSwatch = false
        self.swatchColor = .white
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        wantsLayer = true
        layer?.cornerRadius = 11

        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = thickness.dotDiameter * 0.5
        dotView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dotView)

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22),
            dotView.widthAnchor.constraint(equalToConstant: thickness.dotDiameter),
            dotView.heightAnchor.constraint(equalToConstant: thickness.dotDiameter),
            dotView.centerXAnchor.constraint(equalTo: centerXAnchor),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateAppearance()
    }

    init(color: NSColor) {
        self.isColorSwatch = true
        self.swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = color.cgColor
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 16)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyTheme(isDark: Bool) {
        self.isDark = isDark
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            onClick?()
        }
    }

    private func updateAppearance() {
        if isColorSwatch {
            let activeBorder = isDark
                ? NSColor.white.cgColor
                : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0).cgColor
            let inactiveBorder = isDark
                ? NSColor.white.withAlphaComponent(0.28).cgColor
                : NSColor.black.withAlphaComponent(0.18).cgColor
            layer?.borderWidth = isSelectedState ? 2.0 : 0.75
            layer?.borderColor = isSelectedState ? activeBorder : inactiveBorder
        } else {
            dotView.layer?.backgroundColor = isDark
                ? NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1.0).cgColor
                : NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0).cgColor
            layer?.backgroundColor = isSelectedState
                ? (isDark ? NSColor.white.withAlphaComponent(0.18).cgColor : NSColor.black.withAlphaComponent(0.10).cgColor)
                : NSColor.clear.cgColor
        }
    }
}

public final class FloatingToolbarView: NSView {
    public var onSelectTool: ((AnnotationTool) -> Void)?
    public var onSelectColor: ((NSColor) -> Void)?
    public var onSelectThickness: ((StrokeThickness) -> Void)?
    public var onUndo: (() -> Void)?
    public var onSave: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onCopy: (() -> Void)?
    public var onRecord: (() -> Void)?

    public private(set) var captureMode: CaptureMode = .screenshot
    public private(set) var selectedTool: AnnotationTool = .none
    public private(set) var selectedColor: NSColor = AnnotationColorPalette.colors[0]
    public private(set) var selectedThickness: StrokeThickness = .medium
    public private(set) var hasSelectedAnnotation: Bool = false

    private let mainShadowContainer = NSView()
    private let styleShadowContainer = NSView()
    private let mainPanel = NSView()
    private let stylePanel = NSView()
    private let mainStack = NSStackView()
    private let styleStack = NSStackView()

    private var toolButtons: [AnnotationTool: ToolbarIconButton] = [:]
    private var screenshotOnlyViews: [NSView] = []
    private var separators: [NSView] = []

    private var undoButton: ToolbarIconButton!
    private var saveButton: ToolbarIconButton!
    private var cancelButton: ToolbarIconButton!
    private var copyButton: ToolbarActionPillButton!
    private var recordButton: ToolbarActionPillButton!
    private var colorButtons: [(NSColor, ToolbarCircleOptionButton)] = []
    private var thicknessButtons: [(StrokeThickness, ToolbarCircleOptionButton)] = []

    private let mainHeight: CGFloat = 40
    private let styleHeight: CGFloat = 34
    private let spacing: CGFloat = 6
    private let mainHorizontalPadding: CGFloat = 8
    private let styleHorizontalPadding: CGFloat = 10

    private var mainPanelWidth: CGFloat = 456
    private var stylePanelWidth: CGFloat = 258

    private var showsStylePanel: Bool {
        captureMode == .screenshot && (selectedTool != .none || hasSelectedAnnotation)
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupPanels()
        updateModeVisibility()
        updateSelections()
        applyTheme()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }

    public func setCaptureMode(_ mode: CaptureMode) {
        captureMode = mode
        if mode == .recording {
            selectedTool = .none
            hasSelectedAnnotation = false
        }
        updateModeVisibility()
        updateSelections()
        needsLayout = true
    }

    public func requiredSize() -> CGSize {
        recalculatePanelWidths()
        let showStyle = showsStylePanel
        let width = max(mainPanelWidth, showStyle ? stylePanelWidth : 0)
        let height = showStyle ? (mainHeight + spacing + styleHeight) : mainHeight
        return CGSize(width: ceil(width), height: ceil(height))
    }

    public func setTool(_ tool: AnnotationTool) {
        selectedTool = tool
        updateSelections()
        needsLayout = true
    }

    public func setHasSelectedAnnotation(_ hasSelection: Bool) {
        hasSelectedAnnotation = hasSelection
        needsLayout = true
    }

    public func setStyle(color: NSColor, thickness: StrokeThickness) {
        selectedColor = color
        selectedThickness = thickness
        updateSelections()
    }

    public func setCanUndo(_ canUndo: Bool) {
        undoButton.isEnabledState = canUndo
    }

    public var isUndoEnabledForTesting: Bool {
        undoButton.isEnabledState
    }

    public func simulateUndoClickForTesting() {
        if undoButton.isEnabledState {
            onUndo?()
        }
    }

    public func simulateRecordClickForTesting() {
        onRecord?()
    }

    /// Returns frames of currently visible main action buttons for layout verification in tests.
    public var mainButtonFramesForTesting: [(String, CGSize)] {
        var result: [(String, CGSize)] = []
        if captureMode == .screenshot {
            for (tool, btn) in toolButtons {
                result.append((tool.rawValue, btn.frame.size))
            }
            result.append(("undo", undoButton.frame.size))
            result.append(("save", saveButton.frame.size))
        }
        result.append(("cancel", cancelButton.frame.size))
        result.append(("copy", copyButton.frame.size))
        result.append(("record", recordButton.frame.size))
        return result
    }

    /// Computes toolbar frame near `selectionRect` within `bounds`, preferring below, then above, then inside bottom.
    public static func preferredFrame(
        forSize size: CGSize,
        selectionRect: CGRect,
        bounds: CGRect
    ) -> CGRect {
        let margin: CGFloat = 10
        let gap: CGFloat = 8

        var x = selectionRect.maxX - size.width
        x = max(bounds.minX + margin, min(x, bounds.maxX - size.width - margin))

        let belowY = selectionRect.minY - gap - size.height
        let aboveY = selectionRect.maxY + gap

        let y: CGFloat
        if belowY >= bounds.minY + margin {
            y = belowY
        } else if aboveY + size.height <= bounds.maxY - margin {
            y = aboveY
        } else {
            y = max(bounds.minY + margin, selectionRect.minY + margin)
        }

        return CGRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    public override func layout() {
        super.layout()
        recalculatePanelWidths()
        let showStyle = showsStylePanel
        styleShadowContainer.isHidden = !showStyle
        if showStyle {
            mainShadowContainer.frame = CGRect(x: 0, y: styleHeight + spacing, width: mainPanelWidth, height: mainHeight)
            styleShadowContainer.frame = CGRect(x: 0, y: 0, width: stylePanelWidth, height: styleHeight)
        } else {
            mainShadowContainer.frame = CGRect(x: 0, y: 0, width: mainPanelWidth, height: mainHeight)
        }
        mainPanel.frame = mainShadowContainer.bounds
        stylePanel.frame = styleShadowContainer.bounds
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if mainShadowContainer.frame.contains(local) {
            return super.hitTest(point)
        }
        if !styleShadowContainer.isHidden && styleShadowContainer.frame.contains(local) {
            return super.hitTest(point)
        }
        return nil
    }

    public override func mouseDown(with event: NSEvent) {
        // Swallow clicks on the toolbar background so they don't fall through to the canvas.
    }

    private func setupPanels() {
        configureFlatPanel(container: mainShadowContainer, surface: mainPanel, cornerRadius: 10)
        configureFlatPanel(container: styleShadowContainer, surface: stylePanel, cornerRadius: 8)
        addSubview(mainShadowContainer)
        addSubview(styleShadowContainer)

        mainStack.orientation = .horizontal
        mainStack.alignment = .centerY
        mainStack.spacing = 4
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainPanel.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: mainPanel.leadingAnchor, constant: mainHorizontalPadding),
            mainStack.centerYAnchor.constraint(equalTo: mainPanel.centerYAnchor)
        ])

        let toolSpecs: [(AnnotationTool, String, String)] = [
            (.none, "cursorarrow", "选择与调整"),
            (.rectangle, "square", "方框"),
            (.ellipse, "circle", "圆圈"),
            (.arrow, "arrow.up.right", "箭头"),
            (.brush, "pencil.tip", "涂画"),
            (.text, "textformat", "文字")
        ]

        for (tool, symbol, tip) in toolSpecs {
            let btn = ToolbarIconButton(symbolName: symbol, tooltip: tip)
            btn.onClick = { [weak self] in
                guard let self = self else { return }
                if tool == .none {
                    self.selectedTool = .none
                } else {
                    self.selectedTool = (self.selectedTool == tool) ? .none : tool
                }
                self.updateSelections()
                self.onSelectTool?(self.selectedTool)
            }
            toolButtons[tool] = btn
            screenshotOnlyViews.append(btn)
            mainStack.addArrangedSubview(btn)
        }

        let sep1 = makeSeparator()
        screenshotOnlyViews.append(sep1)
        mainStack.addArrangedSubview(sep1)

        undoButton = ToolbarIconButton(symbolName: "arrow.uturn.backward", tooltip: "撤销 (⌘Z)")
        undoButton.onClick = { [weak self] in self?.onUndo?() }
        setCanUndo(false)
        screenshotOnlyViews.append(undoButton)
        mainStack.addArrangedSubview(undoButton)

        let sep2 = makeSeparator()
        screenshotOnlyViews.append(sep2)
        mainStack.addArrangedSubview(sep2)

        saveButton = ToolbarIconButton(symbolName: "square.and.arrow.down", tooltip: "保存到文件 (⌘S)")
        saveButton.onClick = { [weak self] in self?.onSave?() }
        screenshotOnlyViews.append(saveButton)
        mainStack.addArrangedSubview(saveButton)

        cancelButton = ToolbarIconButton(symbolName: "xmark", tooltip: "取消 (Esc)")
        cancelButton.onClick = { [weak self] in self?.onCancel?() }
        mainStack.addArrangedSubview(cancelButton)

        let sep3 = makeSeparator()
        mainStack.addArrangedSubview(sep3)

        // Side-by-side 「截图」 and 「录屏」 buttons
        copyButton = ToolbarActionPillButton(
            style: .screenshot,
            title: "截图",
            tooltip: "截图并复制到剪贴板 (Enter / 双击)",
            width: 64
        )
        copyButton.onClick = { [weak self] in self?.onCopy?() }
        mainStack.addArrangedSubview(copyButton)

        recordButton = ToolbarActionPillButton(
            style: .record,
            title: "录屏",
            tooltip: "开始录制所选区域",
            width: 64
        )
        recordButton.onClick = { [weak self] in self?.onRecord?() }
        mainStack.addArrangedSubview(recordButton)

        setupStylePanel()
        recalculatePanelWidths()
    }

    private func setupStylePanel() {
        styleStack.orientation = .horizontal
        styleStack.alignment = .centerY
        styleStack.spacing = 6
        styleStack.translatesAutoresizingMaskIntoConstraints = false
        stylePanel.addSubview(styleStack)

        NSLayoutConstraint.activate([
            styleStack.leadingAnchor.constraint(equalTo: stylePanel.leadingAnchor, constant: styleHorizontalPadding),
            styleStack.centerYAnchor.constraint(equalTo: stylePanel.centerYAnchor)
        ])

        for thickness in StrokeThickness.allCases {
            let btn = ToolbarCircleOptionButton(thickness: thickness)
            btn.onClick = { [weak self] in
                guard let self = self else { return }
                self.selectedThickness = thickness
                self.updateSelections()
                self.onSelectThickness?(thickness)
            }
            thicknessButtons.append((thickness, btn))
            styleStack.addArrangedSubview(btn)
        }

        styleStack.addArrangedSubview(makeSeparator())

        for color in AnnotationColorPalette.colors {
            let btn = ToolbarCircleOptionButton(color: color)
            btn.onClick = { [weak self] in
                guard let self = self else { return }
                self.selectedColor = color
                self.updateSelections()
                self.onSelectColor?(color)
            }
            colorButtons.append((color, btn))
            styleStack.addArrangedSubview(btn)
        }
    }

    private func updateModeVisibility() {
        let showScreenshotTools = (captureMode == .screenshot)
        for v in screenshotOnlyViews {
            v.isHidden = !showScreenshotTools
        }
        copyButton.isPrimary = (captureMode == .screenshot)
        recordButton.isPrimary = (captureMode == .recording)
        copyButton.toolTip = (captureMode == .screenshot)
            ? "截图并复制到剪贴板 (Enter / 双击)"
            : "改为截图并复制到剪贴板"
        recordButton.toolTip = (captureMode == .recording)
            ? "开始录屏 (Enter / 双击)"
            : "录制所选区域"
        recalculatePanelWidths()
    }

    private func recalculatePanelWidths() {
        mainStack.layoutSubtreeIfNeeded()
        styleStack.layoutSubtreeIfNeeded()
        mainPanelWidth = ceil(mainStack.fittingSize.width) + mainHorizontalPadding * 2
        stylePanelWidth = ceil(styleStack.fittingSize.width) + styleHorizontalPadding * 2
    }

    private func configureFlatPanel(container: NSView, surface: NSView, cornerRadius: CGFloat) {
        container.wantsLayer = true
        container.layer?.masksToBounds = false

        surface.wantsLayer = true
        surface.layer?.cornerRadius = cornerRadius
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 0.75
        container.addSubview(surface)
    }

    private func makeSeparator() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 0.75),
            view.heightAnchor.constraint(equalToConstant: 16)
        ])
        separators.append(view)
        return view
    }

    private func applyTheme() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        let surfaceBG = isDark
            ? NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.98).cgColor
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.98).cgColor
        let borderColor = isDark
            ? NSColor.white.withAlphaComponent(0.12).cgColor
            : NSColor.black.withAlphaComponent(0.09).cgColor
        let shadowOpacity: Float = isDark ? 0.34 : 0.14

        for (container, surface) in [(mainShadowContainer, mainPanel), (styleShadowContainer, stylePanel)] {
            container.layer?.shadowColor = NSColor.black.cgColor
            container.layer?.shadowOpacity = shadowOpacity
            container.layer?.shadowRadius = 12
            container.layer?.shadowOffset = CGSize(width: 0, height: -4)
            surface.layer?.backgroundColor = surfaceBG
            surface.layer?.borderColor = borderColor
        }

        let sepColor = isDark
            ? NSColor.white.withAlphaComponent(0.11).cgColor
            : NSColor.black.withAlphaComponent(0.09).cgColor
        for sep in separators {
            sep.layer?.backgroundColor = sepColor
        }

        for btn in toolButtons.values {
            btn.applyTheme(isDark: isDark)
        }
        undoButton.applyTheme(isDark: isDark)
        saveButton.applyTheme(isDark: isDark)
        cancelButton.applyTheme(isDark: isDark)
        copyButton.applyTheme(isDark: isDark)
        recordButton.applyTheme(isDark: isDark)
        for (_, btn) in thicknessButtons {
            btn.applyTheme(isDark: isDark)
        }
        for (_, btn) in colorButtons {
            btn.applyTheme(isDark: isDark)
        }
    }

    private func updateSelections() {
        for (tool, btn) in toolButtons {
            btn.isSelectedState = (tool == selectedTool)
        }
        for (thickness, btn) in thicknessButtons {
            btn.isSelectedState = (thickness == selectedThickness)
        }
        for (color, btn) in colorButtons {
            btn.isSelectedState = AnnotationColorPalette.colorsMatch(color, selectedColor)
        }
    }
}
