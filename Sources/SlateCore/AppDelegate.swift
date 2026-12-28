import AppKit
import Foundation

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let reopenNotificationName = Notification.Name("com.slate.screenshot.reopenPreferences")
    private static let hideMenuIconDefaultsKey = "Slate.hideStatusBarIcon"
    private static let launchConfiguredDefaultsKey = "Slate.launchAtLoginConfigured"
    private static let permissionPromptedDefaultsKey = "Slate.didPromptPermissionOnLaunch"

    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var captureMenuItem: NSMenuItem!
    private var recordMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!
    private var lastDisplayedRecordingSecond: Int = -1
    private var currentRecordingStatus: RecordingStatus = .idle

    private let hotkeyManager = HotkeyManager()
    private let launchManager = LaunchAtLoginManager()
    private let coordinator = CaptureCoordinator()
    private var preferencesController: PreferencesWindowController?

    private var isMenuIconHidden: Bool {
        get { UserDefaults.standard.bool(forKey: Self.hideMenuIconDefaultsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.hideMenuIconDefaultsKey)
            if currentRecordingStatus == .idle {
                statusItem.isVisible = !newValue
            }
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if !ensureSingleInstance() {
            NSApp.terminate(nil)
            return
        }

        setupMainMenu()
        configureDefaultLaunchAtLoginIfNeeded()
        setupStatusBar()
        observeReopenNotification()

        coordinator.onError = { [weak self] error in
            self?.presentErrorAlert(error)
        }
        coordinator.onRecordingStatusChanged = { [weak self] status in
            self?.updateStatusBarForRecording(status)
        }

        hotkeyManager.onTrigger = { [weak self] in
            Task { @MainActor in
                self?.coordinator.startCapture(mode: .screenshot)
            }
        }
        hotkeyManager.onRecordTrigger = { [weak self] in
            Task { @MainActor in
                self?.coordinator.startCapture(mode: .recording)
            }
        }
        _ = hotkeyManager.registerAll()

        if !ScreenCaptureService.hasScreenRecordingPermission()
            && !UserDefaults.standard.bool(forKey: Self.permissionPromptedDefaultsKey) {
            UserDefaults.standard.set(true, forKey: Self.permissionPromptedDefaultsKey)
            ScreenCaptureService.requestScreenRecordingPermission()
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPreferences()
        return true
    }

    private func ensureSingleInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return true }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ownPID }
        if !others.isEmpty {
            DistributedNotificationCenter.default().postNotificationName(
                Self.reopenNotificationName,
                object: bundleID,
                userInfo: nil,
                deliverImmediately: true
            )
            return false
        }
        return true
    }

    private func observeReopenNotification() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotificationName,
            object: bundleID,
            queue: .main
        ) { [weak self] _ in
            self?.openPreferences()
        }
    }

    private func configureDefaultLaunchAtLoginIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.launchConfiguredDefaultsKey) else { return }
        if Bundle.main.bundlePath.hasPrefix("/Applications/") {
            try? launchManager.setEnabled(true)
            defaults.set(true, forKey: Self.launchConfiguredDefaultsKey)
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = !isMenuIconHidden

        let menu = NSMenu()
        captureMenuItem = NSMenuItem(
            title: "立即截图  \(hotkeyManager.currentCombo.displayString)",
            action: #selector(triggerCapture),
            keyEquivalent: ""
        )
        captureMenuItem.target = self
        menu.addItem(captureMenuItem)

        recordMenuItem = NSMenuItem(
            title: "开始录屏  \(hotkeyManager.recordCombo.displayString)",
            action: #selector(triggerRecord),
            keyEquivalent: ""
        )
        recordMenuItem.target = self
        menu.addItem(recordMenuItem)

        menu.addItem(NSMenuItem.separator())

        launchAtLoginMenuItem = NSMenuItem(
            title: "开机自启动",
            action: #selector(toggleLaunchAtLoginFromMenu),
            keyEquivalent: ""
        )
        launchAtLoginMenuItem.target = self
        launchAtLoginMenuItem.state = launchManager.isEnabled ? .on : .off
        menu.addItem(launchAtLoginMenuItem)

        let prefsItem = NSMenuItem(title: "快捷键与设置…", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 Slate", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusMenu = menu
        applyIdleStatusBarAppearance()
    }

    private func applyIdleStatusBarAppearance() {
        statusItem.menu = statusMenu
        statusItem.length = NSStatusItem.squareLength
        statusItem.isVisible = !isMenuIconHidden
        if let button = statusItem.button {
            button.target = nil
            button.action = nil
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
            if let img = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Slate") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "截"
            }
            button.toolTip = "Slate 截屏 (\(hotkeyManager.currentCombo.displayString)) · 录屏 (\(hotkeyManager.recordCombo.displayString))"
        }
    }

    private func updateStatusBarForRecording(_ status: RecordingStatus) {
        currentRecordingStatus = status
        switch status {
        case .idle:
            lastDisplayedRecordingSecond = -1
            applyIdleStatusBarAppearance()

        case .recording(let elapsed):
            let sec = max(0, Int(floor(elapsed)))
            let needsRebuild = (statusItem.menu != nil) || (sec != lastDisplayedRecordingSecond)
            guard needsRebuild else { return }
            lastDisplayedRecordingSecond = sec

            statusItem.isVisible = true
            statusItem.menu = nil
            statusItem.length = NSStatusItem.variableLength
            if let button = statusItem.button {
                button.image = nil
                button.target = self
                button.action = #selector(stopRecordingFromStatusBar)
                button.attributedTitle = Self.makeRecordingTimerTitle(elapsed: elapsed)
                button.toolTip = "点击停止录屏 (\(hotkeyManager.recordCombo.displayString) / Esc)"
            }

        case .finalizing:
            statusItem.isVisible = true
            statusItem.menu = nil
            statusItem.length = NSStatusItem.variableLength
            if let button = statusItem.button {
                button.image = nil
                button.target = nil
                button.action = nil
                button.attributedTitle = NSAttributedString(
                    string: "保存中…",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                        .foregroundColor: NSColor.secondaryLabelColor
                    ]
                )
            }
        }
    }

    private static func makeRecordingTimerTitle(elapsed: TimeInterval) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(
            string: "● ",
            attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.92, green: 0.23, blue: 0.22, alpha: 1.0),
                .baselineOffset: 0.5
            ]
        ))
        result.append(NSAttributedString(
            string: RecordingGeometry.formatDuration(elapsed),
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.labelColor
            ]
        ))
        return result
    }

    private func refreshMenuShortcutTitle() {
        let shot = hotkeyManager.currentCombo.displayString
        let rec = hotkeyManager.recordCombo.displayString
        captureMenuItem.title = "立即截图  \(shot)"
        recordMenuItem.title = "开始录屏  \(rec)"
        if currentRecordingStatus == .idle {
            statusItem.button?.toolTip = "Slate 截屏 (\(shot)) · 录屏 (\(rec))"
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        UserDefaults.standard.set(true, forKey: Self.launchConfiguredDefaultsKey)
        do {
            try launchManager.setEnabled(enabled)
        } catch {
            presentErrorAlert(error)
        }
        launchAtLoginMenuItem.state = launchManager.isEnabled ? .on : .off
        preferencesController?.refreshState()
    }

    @objc private func toggleLaunchAtLoginFromMenu() {
        setLaunchAtLogin(!launchManager.isEnabled)
    }

    @objc private func triggerCapture() {
        Task { @MainActor in
            coordinator.startCapture(mode: .screenshot)
        }
    }

    @objc private func triggerRecord() {
        Task { @MainActor in
            coordinator.startCapture(mode: .recording)
        }
    }

    @objc private func stopRecordingFromStatusBar() {
        Task { @MainActor in
            coordinator.stopRecording()
        }
    }

    @objc private func openPreferences() {
        if preferencesController == nil {
            preferencesController = PreferencesWindowController(
                hotkeyManager: hotkeyManager,
                launchManager: launchManager,
                isMenuIconHidden: isMenuIconHidden,
                onShortcutChanged: { [weak self] in
                    self?.refreshMenuShortcutTitle()
                },
                onLaunchAtLoginToggled: { [weak self] enabled in
                    self?.setLaunchAtLogin(enabled)
                },
                onHideMenuIconToggled: { [weak self] hidden in
                    self?.isMenuIconHidden = hidden
                },
                onQuitRequested: { [weak self] in
                    self?.quitApp()
                }
            )
        }
        preferencesController?.showAndActivate()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func presentErrorAlert(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Slate 提示"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning

        let isPermissionError: Bool
        if case ScreenCaptureError.permissionDenied = error {
            isPermissionError = true
        } else if case ScreenRecordingError.permissionDenied = error {
            isPermissionError = true
        } else {
            isPermissionError = false
        }

        if isPermissionError {
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        } else {
            alert.addButton(withTitle: "确定")
            alert.runModal()
        }
    }
}
