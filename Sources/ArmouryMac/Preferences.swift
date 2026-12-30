import SwiftUI
import AppKit
import CoreGraphics
import UserNotifications

// MARK: - Accent themes (shared by main window + preferences window)

enum AccentTheme: String, CaseIterable, Identifiable {
    case rog, prime, tuf, proart, aurora, nova, ember, glacier
    var id: String { rawValue }

    var title: String {
        switch self {
        case .rog: return "ROG"
        case .prime: return "PRIME"
        case .tuf: return "TUF"
        case .proart: return "ProArt"
        case .aurora: return "极光"
        case .nova: return "星云"
        case .ember: return "炽橙"
        case .glacier: return "冰川"
        }
    }

    var color: Color {
        switch self {
        case .rog: return Pal.red
        case .prime: return Pal.cyan
        case .tuf: return Pal.amber
        case .proart: return Color(red: 200.0 / 255.0, green: 138.0 / 255.0, blue: 85.0 / 255.0)
        case .aurora: return Color(red: 46.0 / 255.0, green: 230.0 / 255.0, blue: 168.0 / 255.0)
        case .nova: return Color(red: 167.0 / 255.0, green: 139.0 / 255.0, blue: 250.0 / 255.0)
        case .ember: return Color(red: 255.0 / 255.0, green: 122.0 / 255.0, blue: 26.0 / 255.0)
        case .glacier: return Color(red: 90.0 / 255.0, green: 169.0 / 255.0, blue: 255.0 / 255.0)
        }
    }

    static let storageKey = "ArmouryMac.accentKey"

    static func color(_ key: String) -> Color {
        AccentTheme(rawValue: key)?.color ?? Pal.red
    }
}

// MARK: - 外观（跟随系统 / 强制浅色 / 强制深色）

enum AppAppearance {
    static let key = "ArmouryMac.appearance"
    static func apply(_ mode: String) {
        switch mode {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    /// SwiftUI 层配色方案：nil = 跟随系统
    static func colorScheme(_ mode: String) -> ColorScheme? {
        switch mode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

// MARK: - Launch at login (LaunchAgent plist in ~/Library/LaunchAgents)

enum LaunchAtLogin {
    static let label = "com.armin.armourymac.autostart"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// 开启/关闭开机自启；返回 nil 表示成功，否则返回错误描述。
    static func set(_ on: Bool) -> String? {
        let fm = FileManager.default
        if on {
            let dir = plistURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let exe = Bundle.main.bundleURL
                .appendingPathComponent("Contents/MacOS/ArmouryCrateMac").path
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [exe, "--autostart"],
                "RunAtLoad": true,
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive"
            ]
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: plistURL, options: .atomic)
                return nil
            } catch {
                return error.localizedDescription
            }
        } else {
            // 先让 launchd 忘记旧服务，再删 plist
            let task = Process()
            task.launchPath = "/bin/launchctl"
            task.arguments = ["bootout", "gui/\(getuid())/\(label)"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            try? task.run()
            task.waitUntilExit()
            do {
                if fm.fileExists(atPath: plistURL.path) { try fm.removeItem(at: plistURL) }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    }
}

// MARK: - Temperature alert notifications

final class TempAlertNotifier {
    static let shared = TempAlertNotifier()
    private var lastFire = Date.distantPast
    private var lastFireByKind: [String: Date] = [:]
    private var highUsageCounter = 0
    private var fanStoppedCounter = 0

    func requestAuthorization() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func canFire(_ kind: String, cooldown: TimeInterval) -> Bool {
        if let last = lastFireByKind[kind], Date().timeIntervalSince(last) < cooldown { return false }
        lastFireByKind[kind] = Date()
        return true
    }

    private func post(id: String, title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let req = UNNotificationRequest(
                identifier: "ArmouryMac.\(id).\(Int(Date().timeIntervalSince1970))",
                content: content, trigger: nil)
            center.add(req)
        }
    }

    /// 每次采样后调用；CPU / GPU 超过阈值时发系统通知（5 分钟内不重复）。
    func evaluate(cpu: Double?, gpu: Double?) {
        let d = UserDefaults.standard
        guard d.bool(forKey: "ArmouryMac.tempAlertEnabled") else { return }
        let stored = d.double(forKey: "ArmouryMac.tempAlertC")
        let threshold = stored > 0 ? stored : 85
        var hit: (String, Double)?
        if let c = cpu, c >= threshold { hit = ("CPU", c) }
        if hit == nil, let g = gpu, g >= threshold { hit = ("GPU", g) }
        guard let (name, temp) = hit else { return }
        guard Date().timeIntervalSince(lastFire) > 300 else { return }
        guard Bundle.main.bundleIdentifier != nil else { return }
        lastFire = Date()
        post(id: "tempAlert", title: "温度过高提醒",
             body: "\(name) 温度 \(Int(temp))°C，已超过阈值 \(Int(threshold))°C")
    }

    /// 扩展提醒：风扇停转 / 磁盘空间不足 / CPU 长时间满载（各项可在设置里单独开关，10 分钟冷却）。
    func evaluateSystem(fans: [Double], diskPercent: Double, cpuUsage: Double) {
        let d = UserDefaults.standard
        // 风扇停转：存在风扇但最大转速仍低于 100 RPM，连续 5 次采样确认
        if d.bool(forKey: "ArmouryMac.notifyFan") {
            if !fans.isEmpty && (fans.max() ?? 0) < 100 {
                fanStoppedCounter += 1
                if fanStoppedCounter == 5, canFire("fan", cooldown: 600) {
                    post(id: "fan", title: "风扇停转提醒", body: "检测到 \(fans.count) 个风扇转速低于 100 RPM，请检查散热")
                }
            } else {
                fanStoppedCounter = 0
            }
        }
        // 磁盘空间不足
        if d.bool(forKey: "ArmouryMac.notifyDisk"), diskPercent >= 95, canFire("disk", cooldown: 1800) {
            post(id: "disk", title: "磁盘空间不足", body: String(format: "系统盘已使用 %.1f%%，建议及时清理", diskPercent))
        }
        // CPU 持续满载 30 秒
        if d.bool(forKey: "ArmouryMac.notifyCPU") {
            if cpuUsage >= 0.95 {
                highUsageCounter += 1
                if highUsageCounter == 30, canFire("cpu", cooldown: 600) {
                    post(id: "cpu", title: "CPU 持续高负载", body: "CPU 占用已连续 30 秒超过 95%，可能影响散热与响应")
                }
            } else {
                highUsageCounter = 0
            }
        }
    }

    /// 网络断线提醒（LatencyMonitor 连续 3 次 ping 失败时调用）
    func notifyNetworkOffline() {
        let d = UserDefaults.standard
        guard d.bool(forKey: "ArmouryMac.notifyNetwork") else { return }
        guard canFire("network", cooldown: 600) else { return }
        post(id: "network", title: "网络连接异常", body: "连续 3 次外网 ping 失败，请检查有线 / Wi-Fi 连接")
    }
}

// MARK: - Preferences window (⌘, / 菜单栏「设置…」)

struct SettingsWindowView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, monitor, lighting, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "通用"
            case .monitor: return "监控与提醒"
            case .lighting: return "灯效"
            case .about: return "关于与重置"
            }
        }
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .monitor: return "waveform.path.ecg"
            case .lighting: return "sparkles"
            case .about: return "info.circle"
            }
        }
    }

    @ObservedObject private var telemetry = TelemetryEngine.shared
    @AppStorage(AccentTheme.storageKey) private var accentKey = AccentTheme.rog.rawValue
    @AppStorage("ArmouryMac.compactSidebar") private var compactSidebar = false
    @AppStorage("ArmouryMac.launchMinimized") private var launchMinimized = false
    @AppStorage("ArmouryMac.sampleInterval") private var sampleInterval = 1.0
    @AppStorage("ArmouryMac.tempAlertEnabled") private var tempAlertEnabled = false
    @AppStorage("ArmouryMac.tempAlertC") private var tempAlertC = 85.0
    @AppStorage("ArmouryMac.auraRestoreOnLaunch") private var restoreOnLaunch = false
    @AppStorage("ArmouryMac.auraResendOnWake") private var resendOnWake = true
    @AppStorage("ArmouryMac.auraOneKeySync") private var oneKeySync = true
    @AppStorage("ArmouryMac.menuBarMetric") private var menuBarMetric = "none"
    @AppStorage("ArmouryMac.menuBarIcon") private var menuBarIconStyle = "classic"
    @AppStorage(AppAppearance.key) private var appearanceMode = "system"
    @AppStorage("ArmouryMac.notifyFan") private var notifyFan = false
    @AppStorage("ArmouryMac.notifyDisk") private var notifyDisk = false
    @AppStorage("ArmouryMac.notifyCPU") private var notifyCPU = false
    @AppStorage("ArmouryMac.notifyNetwork") private var notifyNetwork = false
    @AppStorage("ArmouryMac.pingMonitor") private var pingMonitor = true
    @AppStorage(SleepBlocker.storageKey) private var preventSleep = false
    @ObservedObject private var aura = AuraModel.shared

    @State private var tab: Tab
    @State private var launchEnabled = LaunchAtLogin.isEnabled
    @State private var launchError: String?
    @State private var showResetConfirm = false

    init(initialTab: Tab = .general) {
        _tab = State(initialValue: initialTab)
    }

    private var accent: Color { AccentTheme.color(accentKey) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Pal.border).frame(width: 1)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(tab.title)
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundColor(Pal.text)
                    switch tab {
                    case .general: generalTab
                    case .monitor: monitorTab
                    case .lighting: lightingTab
                    case .about: aboutTab
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 680, height: 600)
        .background(Pal.bg0)
        .preferredColorScheme(AppAppearance.colorScheme(appearanceMode))
        .onAppear {
            TelemetryEngine.shared.start()
            launchEnabled = LaunchAtLogin.isEnabled
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.2.fill").foregroundColor(accent).font(.system(size: 15))
                Text("设置").font(.system(size: 13, weight: .bold))
            }
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .padding(.bottom, 10)

            ForEach(Tab.allCases) { t in
                Button {
                    tab = t
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: t.icon).font(.system(size: 11)).frame(width: 16)
                        Text(t.title).font(.system(size: 11.5, weight: tab == t ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(tab == t ? accent : Pal.text2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(tab == t ? accent.opacity(0.14) : Color.clear)
                    .cornerRadius(8)
                    .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("Armoury Crate for Mac")
                .font(.system(size: 9)).foregroundColor(Pal.text3)
                .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .frame(width: 156)
        .background(Pal.bg1)
    }

    // MARK: General

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            PrefCard(title: "主题色", icon: "paintpalette.fill") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(AccentTheme.allCases) { t in
                        Button {
                            accentKey = t.rawValue
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(t.color).frame(width: 12, height: 12)
                                Text(t.title).font(.system(size: 11))
                                if accentKey == t.rawValue {
                                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                                        .foregroundColor(t.color)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 8).padding(.vertical, 8)
                            .background(accentKey == t.rawValue ? t.color.opacity(0.14) : Pal.card2)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(accentKey == t.rawValue ? t.color : Pal.border, lineWidth: 1))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            PrefCard(title: "界面", icon: "sidebar.left") {
                PrefRow(title: "外观", subtitle: "跟随系统自动切换白天白色 / 夜间深色，也可手动固定") {
                    Picker("", selection: $appearanceMode) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .labelsHidden()
                    .onChange(of: appearanceMode) { v in AppAppearance.apply(v) }
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "收起侧边栏", subtitle: "主窗口左侧导航只显示图标") {
                    PrefToggle(isOn: compactSidebar, accent: accent) { compactSidebar.toggle() }
                }
            }

            PrefCard(title: "启动", icon: "power") {
                PrefRow(title: "开机自动登录后启动", subtitle: "写入 ~/Library/LaunchAgents，以菜单栏方式静默启动") {
                    PrefToggle(isOn: launchEnabled, accent: accent) {
                        let err = LaunchAtLogin.set(!launchEnabled)
                        launchError = err
                        launchEnabled = LaunchAtLogin.isEnabled
                    }
                }
                if let e = launchError {
                    Text(e).font(.system(size: 9.5)).foregroundColor(Pal.red)
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "启动时最小化到菜单栏", subtitle: "手动打开时直接收进菜单栏，不弹主窗口") {
                    PrefToggle(isOn: launchMinimized, accent: accent) { launchMinimized.toggle() }
                }
            }

            PrefCard(title: "菜单栏", icon: "menubar.rectangle") {
                PrefRow(title: "图标旁显示", subtitle: "在菜单栏败家之眼右侧追加实时数值") {
                    Picker("", selection: $menuBarMetric) {
                        Text("不显示").tag("none")
                        Text("CPU 温度").tag("cpu")
                        Text("风扇转速").tag("fan")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                    .labelsHidden()
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "图标样式", subtitle: "经典（败家之眼 + 数值）或仅显示数值文字") {
                    Picker("", selection: $menuBarIconStyle) {
                        Text("经典").tag("classic")
                        Text("仅数值").tag("text")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                    .labelsHidden()
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "防止睡眠", subtitle: "运行 caffeinate，保持系统与显示器不休眠（菜单栏也可随时开关）") {
                    PrefToggle(isOn: preventSleep, accent: accent) {
                        preventSleep.toggle()
                        SleepBlocker.shared.set(preventSleep)
                    }
                }
                Text("菜单栏下拉菜单里可直接切换音频输出、灯效预设与防止睡眠。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }
        }
    }

    // MARK: Monitor

    private var monitorTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            PrefCard(title: "传感器采样", icon: "waveform.path.ecg") {
                PrefRow(title: "采样间隔", subtitle: "CPU / GPU / 风扇 / 内存刷新频率") {
                    Picker("", selection: $sampleInterval) {
                        Text("1 秒").tag(1.0)
                        Text("2 秒").tag(2.0)
                        Text("5 秒").tag(5.0)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                    .labelsHidden()
                }
                Text("间隔越大越省 CPU；修改后立即生效。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }

            PrefCard(title: "温度提醒", icon: "thermometer.high") {
                PrefRow(title: "超过阈值时发系统通知", subtitle: "CPU 或 GPU 温度触及阈值时提醒（5 分钟内不重复）") {
                    PrefToggle(isOn: tempAlertEnabled, accent: accent) {
                        tempAlertEnabled.toggle()
                        if tempAlertEnabled { TempAlertNotifier.shared.requestAuthorization() }
                    }
                }
                Divider().background(Pal.border.opacity(0.4))
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("告警阈值").font(.system(size: 11.5))
                        Spacer()
                        Text("\(Int(tempAlertC))°C")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(accent)
                    }
                    Slider(value: $tempAlertC, in: 60...100, step: 1)
                        .tint(accent)
                }
                Text("首次开启时系统会请求通知权限，请在弹窗中点「允许」。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }

            PrefCard(title: "更多提醒", icon: "bell.badge.fill") {
                PrefRow(title: "风扇停转提醒", subtitle: "所有风扇转速连续低于 100 RPM 时通知（10 分钟内不重复）") {
                    PrefToggle(isOn: notifyFan, accent: accent) {
                        notifyFan.toggle()
                        if notifyFan { TempAlertNotifier.shared.requestAuthorization() }
                    }
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "磁盘空间不足", subtitle: "系统盘使用率超过 95% 时通知") {
                    PrefToggle(isOn: notifyDisk, accent: accent) {
                        notifyDisk.toggle()
                        if notifyDisk { TempAlertNotifier.shared.requestAuthorization() }
                    }
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "CPU 长时间满载", subtitle: "CPU 占用连续 30 秒超过 95% 时通知") {
                    PrefToggle(isOn: notifyCPU, accent: accent) {
                        notifyCPU.toggle()
                        if notifyCPU { TempAlertNotifier.shared.requestAuthorization() }
                    }
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "网络断线提醒", subtitle: "连续 3 次外网 ping 失败时通知") {
                    PrefToggle(isOn: notifyNetwork, accent: accent) {
                        notifyNetwork.toggle()
                        if notifyNetwork { TempAlertNotifier.shared.requestAuthorization() }
                    }
                }
            }

            PrefCard(title: "网络延迟监控", icon: "network") {
                PrefRow(title: "定时 Ping 外网与网关", subtitle: "每 5 秒一次，网络详情与延迟曲线使用；关闭后不再发起 ping") {
                    PrefToggle(isOn: pingMonitor, accent: accent) { pingMonitor.toggle() }
                }
            }
        }
    }

    // MARK: Lighting

    private var lightingTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            PrefCard(title: "灯效行为", icon: "sparkles") {
                PrefRow(title: "启动时恢复上次灯效", subtitle: "检测到 AURA 控制器后自动写入上次保存的分区设置") {
                    PrefToggle(isOn: restoreOnLaunch, accent: accent) { restoreOnLaunch.toggle() }
                }
                Divider().background(Pal.border.opacity(0.4))
                PrefRow(title: "睡眠唤醒后自动重发灯效", subtitle: "合盖/睡眠唤醒后控制器失电丢灯时自动重写一次") {
                    PrefToggle(isOn: resendOnWake, accent: accent) { resendOnWake.toggle() }
                }
            }
            PrefCard(title: "一键同步", icon: "arrow.triangle.2.circlepath") {
                PrefRow(title: "启用一键同步", subtitle: "把所有分区（含内存）同步为当前灯效设置") {
                    PrefToggle(isOn: oneKeySync, accent: accent) { oneKeySync.toggle() }
                }
                Divider().background(Pal.border.opacity(0.4))
                HStack(spacing: 10) {
                    Button {
                        aura.applyZone(.all)
                    } label: {
                        HStack(spacing: 6) {
                            if aura.busy {
                                ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10, weight: .bold))
                            }
                            Text(aura.busy ? "正在同步…" : "立即一键同步")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(oneKeySync ? .white : Pal.text3)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(oneKeySync && !aura.busy ? accent : Pal.card2)
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .disabled(!oneKeySync || aura.busy)

                    Text(aura.status)
                        .font(.system(size: 10)).foregroundColor(Pal.text3)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                Text("与主窗口灯效页右上角的一键同步按钮效果相同。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: About & reset

    private var aboutTab: some View {
        let p = telemetry.profile
        return VStack(alignment: .leading, spacing: 14) {
            PrefCard(title: "关于本机", icon: "desktopcomputer") {
                PrefInfoLine("型号名称", BoardProfile.hostInfo().name)
                PrefInfoLine("型号标识符", p.modelIdentifier)
                PrefInfoLine("主板", p.boardName)
                PrefInfoLine("芯片组", p.chipset)
                PrefInfoLine("处理器", "\(p.cpu) · \(p.cores) / \(p.threads)")
                PrefInfoLine("内存", "\(p.memoryTotalGB.oneText) GB · \(p.memorySpeed)")
                PrefInfoLine("图形卡", "\(p.gpu) · \(p.vramTotalGB.oneText) GB")
                PrefInfoLine("系统版本", "macOS \(p.macOS) (\(p.build)) · \(p.osLoader)")
                PrefInfoLine("传感器", telemetry.current.sensorSource)
                if !p.productURL.isEmpty,
                   let url = URL(string: p.productURL) {
                    Divider().background(Pal.border.opacity(0.4))
                    Link(destination: url) {
                        HStack(spacing: 6) {
                            Image(systemName: "safari").font(.system(size: 11)).foregroundColor(accent)
                            Text("查看主板产品官网").font(.system(size: 10.5, weight: .medium)).foregroundColor(accent)
                            Spacer()
                            Image(systemName: "arrow.up.right.square").font(.system(size: 10)).foregroundColor(Pal.text3)
                        }
                    }.buttonStyle(.plain)
                }
            }

            PrefCard(title: "显示模式", icon: "display") {
                ForEach(Array(displayRows().enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.name).font(.system(size: 10.5)).foregroundColor(Pal.text2)
                            .frame(width: 96, alignment: .leading)
                        Text(row.detail).font(.system(size: 10.5, design: .monospaced))
                        Spacer()
                    }.padding(.vertical, 3)
                }
            }

            PrefCard(title: "维护", icon: "wrench.and.screwdriver") {
                HStack(spacing: 10) {
                    Button {
                        showResetConfirm = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise").font(.system(size: 10))
                            Text("恢复默认设置").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(Pal.text)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Pal.card2)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.border, lineWidth: 1))
                        .cornerRadius(8)
                    }.buttonStyle(.plain)

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([prefsPlistURL()])
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder").font(.system(size: 10))
                            Text("打开配置目录").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(Pal.text)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Pal.card2)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.border, lineWidth: 1))
                        .cornerRadius(8)
                    }.buttonStyle(.plain)
                }
                Text("恢复默认只重置主题色、启动项与提醒等开关，不会清除自定义灯效颜色与主板档案。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }
        }
        .alert("恢复默认设置？", isPresented: $showResetConfirm) {
            Button("取消", role: .cancel) {}
            Button("恢复", role: .destructive) { resetDefaults() }
        } message: {
            Text("主题色、侧边栏、采样间隔、温度提醒、启动项与灯效开关都会回到默认值。")
        }
    }

    private func displayRows() -> [(name: String, detail: String)] {
        NSScreen.screens.map { s in
            let num = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let did = num.map { CGDirectDisplayID($0.uint32Value) }
            var detail = "\(Int(s.frame.width)) x \(Int(s.frame.height)) pt"
            if let did = did, let m = CGDisplayCopyDisplayMode(did) {
                let w = m.pixelWidth > 0 ? m.pixelWidth : m.width
                let h = m.pixelHeight > 0 ? m.pixelHeight : m.height
                let hz = m.refreshRate
                detail = (hz.isFinite && hz >= 1)
                    ? "\(w) x \(h) @ \(String(format: "%.0f", hz))Hz"
                    : "\(w) x \(h)"
                if CGDisplayIsMain(did) != 0 { detail += " · 主显示器" }
            }
            return (s.localizedName, detail)
        }
    }

    private func prefsPlistURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(Bundle.main.bundleIdentifier ?? "com.armin.armourymac").plist")
    }

    private func resetDefaults() {
        let d = UserDefaults.standard
        d.removeObject(forKey: AccentTheme.storageKey)
        d.removeObject(forKey: "ArmouryMac.compactSidebar")
        d.removeObject(forKey: "ArmouryMac.sampleInterval")
        d.removeObject(forKey: "ArmouryMac.tempAlertEnabled")
        d.removeObject(forKey: "ArmouryMac.tempAlertC")
        d.removeObject(forKey: "ArmouryMac.launchMinimized")
        d.removeObject(forKey: "ArmouryMac.auraResendOnWake")
        d.removeObject(forKey: "ArmouryMac.auraOneKeySync")
        d.set(true, forKey: "ArmouryMac.auraRestoreOnLaunch")
        _ = LaunchAtLogin.set(false)
        launchEnabled = LaunchAtLogin.isEnabled
        launchError = nil
    }
}

// MARK: - Small building blocks for the preferences window

private struct PrefCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11)).foregroundColor(Pal.text2)
                Text(title).font(.system(size: 12, weight: .bold))
                Spacer()
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pal.card)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Pal.border, lineWidth: 1))
        .cornerRadius(12)
    }
}

private struct PrefRow<Content: View>: View {
    let title: String
    let subtitle: String
    let trailing: Content

    init(title: String, subtitle: String, @ViewBuilder trailing: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11.5))
                Text(subtitle).font(.system(size: 9.5)).foregroundColor(Pal.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

private struct PrefToggle: View {
    let isOn: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? accent : Pal.card2)
                    .overlay(Capsule().stroke(Pal.border, lineWidth: isOn ? 0 : 1))
                    .frame(width: 38, height: 21)
                Circle()
                    .fill(Color.white)
                    .frame(width: 15, height: 15)
                    .padding(3)
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct PrefInfoLine: View {
    let k: String
    let v: String
    init(_ k: String, _ v: String) { self.k = k; self.v = v }
    var body: some View {
        HStack {
            Text(k).font(.system(size: 10.5)).foregroundColor(Pal.text2).frame(width: 76, alignment: .leading)
            Text(v).font(.system(size: 10.5, design: .monospaced))
            Spacer()
        }
        .padding(.vertical, 2.5)
    }
}
