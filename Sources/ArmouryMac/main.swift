import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate, NSMenuDelegate {
    private var window: NSWindow?
    private var prefsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var statusTimer: Timer?
    private var menuBarIcon: NSImage?
    private var menuBarIconRatio: CGFloat = 1
    private let aura = AuraModel.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMenuBar()

        let args = CommandLine.arguments
        // 外观：跟随系统（设置里可强制浅色/深色）；快照可用 --light / --dark 覆盖
        if args.contains("--light") {
            NSApp.appearance = NSAppearance(named: .aqua)
        } else if args.contains("--dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        } else {
            AppAppearance.apply(UserDefaults.standard.string(forKey: AppAppearance.key) ?? "system")
        }
        var initialPage: Page? = nil
        var snapshotPath: String? = nil
        var snapshotPrefs = false
        var prefSnapshotTab: SettingsWindowView.Tab = .general
        var snapshotDelay: Double = 3.5
        if let i = args.firstIndex(of: "--shot"), args.count >= i + 3 {
            snapshotPath = args[i + 2]
            if args.count >= i + 4, let d = Double(args[i + 3]) { snapshotDelay = d }
            switch args[i + 1] {
            case "dashboard": initialPage = .dashboard
            case "monitor": initialPage = .monitor
            case "aura": initialPage = .aura
            case "keyboard": initialPage = .keyboard
            case "devices": initialPage = .devices
            case "devices-pcie": initialPage = .devices; DeviceCategory.snapshotInitial = .pcie
            case "devices-usb": initialPage = .devices; DeviceCategory.snapshotInitial = .usb
            case "devices-network": initialPage = .devices; DeviceCategory.snapshotInitial = .network
            case "devices-bluetooth": initialPage = .devices; DeviceCategory.snapshotInitial = .bluetooth
            case "devices-thunderbolt": initialPage = .devices; DeviceCategory.snapshotInitial = .thunderbolt
            case "health": initialPage = .health
            case "settings": initialPage = .settings
            case "prefs": snapshotPrefs = true
            case "prefs-monitor": snapshotPrefs = true; prefSnapshotTab = .monitor
            case "prefs-lighting": snapshotPrefs = true; prefSnapshotTab = .lighting
            case "prefs-about": snapshotPrefs = true; prefSnapshotTab = .about
            default: break
            }
        }

        let win = makeMainWindow(initialPage: initialPage ?? .dashboard)
        window = win
        // 快照调试：--tall 拉高窗口，便于一次截下整页长内容（如键盘页支持库）
        if snapshotPath != nil && args.contains("--tall") {
            win.setContentSize(NSSize(width: 1180, height: 2150))
        }
        let autostart = args.contains("--autostart")
        let minimized = autostart || UserDefaults.standard.bool(forKey: "ArmouryMac.launchMinimized")
        if snapshotPath == nil && minimized {
            // 静默启动：只驻留菜单栏
            NSApp.setActivationPolicy(.accessory)
        } else {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        if snapshotPrefs {
            let prefsWin = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false)
            prefsWin.title = "Armoury Crate for Mac Settings"
            prefsWin.backgroundColor = .windowBackgroundColor
            prefsWin.appearance = NSApp.appearance
            prefsWin.contentView = NSHostingView(rootView: SettingsWindowView(initialTab: prefSnapshotTab))
            prefsWin.center()
            prefsWin.makeKeyAndOrderFront(nil)
            window = prefsWin
        }

        DispatchQueue.main.async { [weak self] in
            self?.aura.prepare()
            TelemetryEngine.shared.start()
            LightingAutomation.shared.start()
        }

        // 睡眠唤醒后自动重发灯效（控制器失电丢灯时恢复）
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard UserDefaults.standard.bool(forKey: "ArmouryMac.auraResendOnWake") else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.aura.applyZone(.all)
            }
        }

        if let path = snapshotPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + snapshotDelay) { [weak self] in
                self?.renderSnapshot(to: path)
            }
        }
    }

    private func renderSnapshot(to path: String) {
        guard let view = window?.contentView else { NSApp.terminate(nil); return }
        view.layoutSubtreeIfNeeded()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let w = max(1, Int(view.bounds.width * scale))
        let h = max(1, Int(view.bounds.height * scale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0) else { NSApp.terminate(nil); return }
        rep.size = NSSize(width: view.bounds.width, height: view.bounds.height)
        // 以视图自身外观绘制（窗口强制浅色/深色时，动态颜色按窗口外观解析，而非系统全局外观）
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            view.cacheDisplay(in: view.bounds, to: rep)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let png = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }

    private func makeMainWindow(initialPage: Page = .dashboard) -> NSWindow {
        let root = RootView(aura: aura, initialPage: initialPage)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        win.title = "Armoury Crate for Mac"
        win.titlebarAppearsTransparent = false
        win.backgroundColor = .windowBackgroundColor
        win.appearance = NSApp.appearance
        win.contentView = NSHostingView(rootView: root)
        win.center()
        win.minSize = NSSize(width: 940, height: 620)
        win.delegate = self
        let toolbar = NSToolbar(identifier: "ArmouryToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.showsBaselineSeparator = false
        win.toolbar = toolbar
        return win
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        minimizeToMenuBar()
        return false
    }

    // MARK: - Menu bar

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: 34)
        if let button = item.button {
            let img = menuBarImage()
            menuBarIcon = img
            if let img = img, img.size.height > 0 {
                menuBarIconRatio = img.size.width / img.size.height
            }
            button.image = img
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            button.toolTip = "Armoury Crate for Mac"
            if let img = img, img.size.height > 0 {
                // 按败家之眼实际宽高比撑满按钮高度，避免被压成小方块
                button.image?.size = NSSize(width: 28, height: 28 * img.size.height / img.size.width)
            }
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        rebuildMenu(menu)

        // 每 1.5 秒刷新菜单栏文字（CPU 温度 / 风扇转速）
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.updateMenuBarTitle()
        }
        statusTimer?.tolerance = 0.5
        updateMenuBarTitle()
    }

    // MARK: 菜单栏动态菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu(menu)
    }

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let open = NSMenuItem(title: "打开 Armoury Crate", action: #selector(showMainWindow), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)
        let prefsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)
        menu.addItem(NSMenuItem.separator())

        // 音频输出子菜单
        let audioItem = NSMenuItem(title: "音频输出", action: nil, keyEquivalent: "")
        let audioMenu = NSMenu()
        let devices = TelemetryEngine.coreAudioDevices().filter { $0.hasOutput }
        if devices.isEmpty {
            let empty = NSMenuItem(title: "未检测到输出设备", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            audioMenu.addItem(empty)
        } else {
            for d in devices {
                let mi = NSMenuItem(title: d.name, action: #selector(selectAudioDevice(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = NSNumber(value: d.id)
                mi.state = d.isDefault ? .on : .off
                audioMenu.addItem(mi)
            }
        }
        audioItem.submenu = audioMenu
        menu.addItem(audioItem)

        // 灯效预设子菜单
        let presetItem = NSMenuItem(title: "灯效预设", action: nil, keyEquivalent: "")
        let presetMenu = NSMenu()
        let presets = aura.allPresets
        let activeID = aura.activePresetID
        for p in presets {
            let mi = NSMenuItem(title: p.name, action: #selector(applyPresetFromMenu(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = p.id
            mi.state = (p.id == activeID) ? .on : .off
            presetMenu.addItem(mi)
        }
        presetMenu.addItem(NSMenuItem.separator())
        let tempLinkItem = NSMenuItem(title: "温度联动灯效", action: #selector(toggleTempLink(_:)), keyEquivalent: "")
        tempLinkItem.target = self
        tempLinkItem.state = UserDefaults.standard.bool(forKey: LightingAutomation.tempLinkKey) ? .on : .off
        presetMenu.addItem(tempLinkItem)
        presetItem.submenu = presetMenu
        menu.addItem(presetItem)

        // 防止睡眠开关
        let sleepItem = NSMenuItem(title: "防止睡眠", action: #selector(togglePreventSleep(_:)), keyEquivalent: "")
        sleepItem.target = self
        sleepItem.state = SleepBlocker.shared.isEnabledSetting ? .on : .off
        menu.addItem(sleepItem)

        menu.addItem(NSMenuItem.separator())

        let quit = NSMenuItem(title: "退出 Armoury Crate", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func updateMenuBarTitle() {
        guard let item = statusItem, let button = item.button else { return }
        let d = UserDefaults.standard
        let metric = d.string(forKey: "ArmouryMac.menuBarMetric") ?? "none"
        let style = d.string(forKey: "ArmouryMac.menuBarIcon") ?? "classic"
        let showIcon = style != "text"
        let t = TelemetryEngine.shared.current
        var text = ""
        switch metric {
        case "cpu":
            if let c = t.cpuTemp { text = String(format: " %.0f°C", c) }
        case "fan":
            if let f = t.fanRPMs.filter({ $0 <= 3000 }).max() ?? t.fanRPMs.max() {
                text = " \(Int(f)) RPM"
            }
        default:
            text = ""
        }
        // 仅数值模式且未选指标时，用 ROG 字样占位
        if !showIcon && text.isEmpty { text = " ROG" }
        let iconNeedsChange = showIcon ? (button.image !== menuBarIcon) : (button.image != nil)
        if button.title == text && !iconNeedsChange { return }
        button.image = showIcon ? menuBarIcon : nil
        button.title = text
        item.length = text.isEmpty ? 34 : NSStatusItem.variableLength
        if showIcon, let img = button.image, img.size.height > 0 {
            let w: CGFloat = text.isEmpty ? 28 : 20
            img.size = NSSize(width: w, height: w / max(0.01, menuBarIconRatio))
        }
    }

    @objc private func selectAudioDevice(_ sender: NSMenuItem) {
        guard let num = sender.representedObject as? NSNumber else { return }
        _ = TelemetryEngine.setDefaultOutputDevice(num.uint32Value)
        NotificationCenter.default.post(name: Notification.Name("ArmouryMacAudioChanged"), object: nil)
    }

    @objc private func applyPresetFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let p = aura.allPresets.first(where: { $0.id == id }) else { return }
        LightingAutomation.noteManualPreset()
        aura.applyPreset(p)
    }

    @objc private func toggleTempLink(_ sender: NSMenuItem) {
        let key = LightingAutomation.tempLinkKey
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
    }

    @objc private func togglePreventSleep(_ sender: NSMenuItem) {
        SleepBlocker.shared.set(!SleepBlocker.shared.isEnabledSetting)
    }

    private func menuBarImage() -> NSImage? {
        if let path = Bundle.main.path(forResource: "rog-icon-menubar", ofType: "png"),
           let img = NSImage(contentsOfFile: path) {
            // 保持图片自身宽高比（横向败家之眼），不再强制压成 26×26 方块
            let ratio = img.size.height > 0 ? img.size.width / img.size.height : 1
            img.size = NSSize(width: 28, height: 28 / ratio)
            img.isTemplate = true   // 跟随菜单栏深浅色自动反色
            return img
        }
        return NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Armoury Crate")
    }

    @objc private func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if window == nil { window = makeMainWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func minimizeToMenuBar() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    private func makeSettingsWindow() -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 620),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        win.title = "Armoury Crate for Mac 设置"
        win.backgroundColor = .windowBackgroundColor
        win.appearance = NSApp.appearance
        win.contentView = NSHostingView(rootView: SettingsWindowView())
        win.center()
        win.minSize = NSSize(width: 600, height: 480)
        win.isReleasedWhenClosed = false
        return win
    }

    @objc private func openSettingsWindow() {
        NSApp.setActivationPolicy(.regular)
        if prefsWindow == nil { prefsWindow = makeSettingsWindow() }
        prefsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func quitApp() { NSApp.terminate(nil) }

    // MARK: - Toolbar

    private let minimizeID = NSToolbarItem.Identifier("minimizeToMenuBar")
    private let titleID = NSToolbarItem.Identifier("brandTitle")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [minimizeID, .flexibleSpace, titleID, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [minimizeID, titleID, .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if itemIdentifier == minimizeID {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "最小化到菜单栏"
            item.paletteLabel = "最小化到菜单栏"
            item.toolTip = "隐藏窗口，常驻菜单栏"
            let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 28, height: 24))
            btn.image = NSImage(systemSymbolName: "square.minus", accessibilityDescription: "最小化到菜单栏")
            btn.bezelStyle = .inline
            btn.isBordered = false
            btn.target = self
            btn.action = #selector(minimizeToMenuBar)
            item.view = btn
            return item
        }
        if itemIdentifier == titleID {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Armoury Crate"
            let label = NSTextField(labelWithString: "ARMOURY CRATE  ·  MAC EDITION")
            label.font = NSFont.systemFont(ofSize: 9, weight: .bold)
            label.textColor = .secondaryLabelColor
            item.view = label
            return item
        }
        return nil
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

@main
struct ArmouryMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Settings {
            SettingsWindowView()
        }
    }
}
