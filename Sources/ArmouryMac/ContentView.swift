import SwiftUI
import AppKit
import Combine

// MARK: - Palette

enum Pal {
    /// 动态颜色：随系统外观（浅色 / 深色）自动切换
    static func dyn(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
    // 浅色（白天白底）/ 深色（夜间维持原样）
    static let bg0 = dyn(light: 0xF2F3F8, dark: 0x0A0A0E)
    static let bg1 = dyn(light: 0xEAECF2, dark: 0x101016)
    static let card = dyn(light: 0xFFFFFF, dark: 0x16161E)
    static let card2 = dyn(light: 0xF0F1F6, dark: 0x1C1C26)
    static let border = dyn(light: 0xD9DBE4, dark: 0x2B2B37)
    static let text = dyn(light: 0x17171F, dark: 0xF4F4F7)
    static let text2 = dyn(light: 0x55556A, dark: 0x9B9BAA)
    static let text3 = dyn(light: 0x86869A, dark: 0x646475)
    static let red = dyn(light: 0xE0002D, dark: 0xFF0033)
    static let redSoft = dyn(light: 0xDD3A52, dark: 0xFF5A70)
    static let amber = dyn(light: 0xC97A00, dark: 0xFFB020)
    static let cyan = dyn(light: 0x0C8FB0, dark: 0x38D9E8)
    static let green = dyn(light: 0x12A150, dark: 0x4ADE80)
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

extension Double {
    var pctText: String { String(format: "%.0f%%", self) }
    var ratioPctText: String { String(format: "%.0f%%", self * 100) }
    var oneText: String { String(format: "%.1f", self) }
    var gbText: String { String(format: "%.1f GB", self) }
    var rpmText: String { String(format: "%.0f RPM", self) }
}

extension View {
    func rogCard() -> some View {
        self.background(Pal.card)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Pal.border, lineWidth: 1))
            .cornerRadius(12)
    }
}

// MARK: - Aura lighting model

struct AuraZoneConfig: Codable, Equatable {
    var effect: Int = AuraEffect.spectrumCycle.rawValue
    var r: Int = 255
    var g: Int = 255
    var b: Int = 255
    var brightness: Double = 30
    var on: Bool = true

    var auraEffect: AuraEffect { AuraEffect(rawValue: effect) ?? .spectrumCycle }
    var commandColor: CommandColor { CommandColor(r: UInt8(r), g: UInt8(g), b: UInt8(b)) }
}

final class AuraModel: ObservableObject {
    static let shared = AuraModel()
    @Published var zoneConfigs: [Int: AuraZoneConfig] = [:]
    @Published var deviceName: String = "AURA LED Controller"
    @Published var deviceID: String = "0x0B05 : 0x19AF"
    @Published var status: String = "就绪"
    @Published var busy: Bool = false
    @Published var connected: Bool = false
    @Published var board: BoardProfile = BoardProfile.load()
    @Published var firmware: String = "—"
    @Published var channelSummary: String = ""
    @Published var autoAdapted: Bool = false
    @Published var memory = MemoryLightingModel()

    private var device: HIDDevice?
    private var hasRestoredOnLaunch = false
    private var detecting = false

    // 所有 AURA USB 控制器写入都走同一条串行队列：连续快速点击时按顺序落盘，最后一次点击生效
    private let usbQueue = DispatchQueue(label: "com.armoury.aura.usb", qos: .userInteractive)
    private var writeSeq: [Int: Int] = [:]
    private let writeLock = NSLock()
    static let lastBrightnessKey = "ArmouryMac.auraLastBrightness"

    private func beginWrite(_ key: Int) -> Int {
        writeLock.lock(); defer { writeLock.unlock() }
        let n = (writeSeq[key] ?? 0) + 1
        writeSeq[key] = n
        return n
    }

    private func isLatestWrite(_ key: Int, _ token: Int) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        return writeSeq[key] == token
    }

    // MARK: - 统一 direct 逐帧渲染器（板载 + 5V ADD GEN2 同一队列、同一节奏）
    // 实测（AULA3-6K75-0309）：固件内置模式 0x35 与 direct 0x40 互斥——
    // 写内置模式会把控制器踢出 direct（ARGB 灭），切 direct 又会覆盖板载内置效果。
    // 因此所有分区统一走 direct：direct 0 = 板载 20 颗，1/2/3 = ADD GEN2_1/2/3 各 120 颗。
    // 每帧 120ms，每包 EC 40 后读一次 HID 应答，保证固件持续刷新。

    struct RenderSpec {
        let effect: AuraEffect
        let brightness: Double
        let base: CommandColor
    }
    struct RenderState {
        let spec: RenderSpec
        let ledCount: Int
    }

    private var renderTimer: DispatchSourceTimer?
    private var renderGeneration = 0
    private var directPrepared = false
    /// direct 通道 -> 当前渲染状态（主线程写入，writeLock 保护快照）
    private var renderStates: [UInt8: RenderState] = [:]

    static let softLEDCount = 20
    static let argbLEDCount = 120
    /// 已接入的主板接口（默认按本机实配：板载灯区 + ADD GEN2_1 A 口）
    /// 5V/12V RGB 接口无硬件插入检测，用户在折叠区标记后持久化，界面自动展开/折叠
    @Published var connectedZones: Set<Int> = {
        if let saved = UserDefaults.standard.array(forKey: "ArmouryMac.connectedZones") as? [Int] {
            return Set(saved)
        }
        return [AuraZone.mainboard.rawValue, AuraZone.argb1.rawValue]
    }()

    /// 当前实际接入的 ADD GEN2 direct 通道
    var argbActiveChannels: [UInt8] {
        [AuraZone.argb1, .argb2, .argb3]
            .filter { connectedZones.contains($0.rawValue) }
            .compactMap { $0.directChannel }
    }

    func isZoneConnected(_ zone: AuraZone) -> Bool {
        zone == .mainboard || connectedZones.contains(zone.rawValue)
    }

    func setZoneConnected(_ zone: AuraZone, _ connected: Bool) {
        guard zone != .mainboard else { return }
        if connected { connectedZones.insert(zone.rawValue) }
        else {
            connectedZones.remove(zone.rawValue)
            if let dc = zone.directChannel, let dev = device {
                blackout(channel: dc, device: dev)
                setRender(channel: dc, spec: nil, device: dev)
            }
        }
        UserDefaults.standard.set(Array(connectedZones), forKey: "ArmouryMac.connectedZones")
        applyZone(.all)
    }

    private func snapshotRenderStates() -> [UInt8: RenderState] {
        writeLock.lock(); defer { writeLock.unlock() }
        return renderStates
    }

    private func bumpRenderGeneration() -> Int {
        writeLock.lock(); defer { writeLock.unlock() }
        renderGeneration += 1
        return renderGeneration
    }

    private func currentRenderGeneration() -> Int {
        writeLock.lock(); defer { writeLock.unlock() }
        return renderGeneration
    }

    /// 主线程调用：停止全部逐帧渲染
    private func stopSoftwareAnimation() {
        _ = bumpRenderGeneration()
        renderTimer?.cancel()
        renderTimer = nil
        writeLock.lock(); renderStates.removeAll(); writeLock.unlock()
    }

    /// 主线程调用：更新单个 direct 通道的渲染状态；nil 表示熄灭并停止该通道
    private func setRender(channel: UInt8, spec: RenderSpec?, device: HIDDevice) {
        writeLock.lock()
        if let spec {
            let leds = channel == 0 ? Self.softLEDCount : Self.argbLEDCount
            renderStates[channel] = RenderState(spec: spec, ledCount: leds)
        } else {
            renderStates.removeValue(forKey: channel)
        }
        let snapshot = renderStates
        writeLock.unlock()

        if snapshot.isEmpty {
            stopSoftwareAnimation()
            return
        }
        if renderTimer != nil { return }   // 已在跑，直接热更新状态，无需重启定时器

        let gen = currentRenderGeneration()
        let start = Date()
        var prepared = false
        let timer = DispatchSource.makeTimerSource(queue: usbQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(120), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            guard let self else { timer.cancel(); return }
            guard self.currentRenderGeneration() == gen else { timer.cancel(); return }
            let ctl = AuraUSBController(device: device)
            if !prepared || !self.directPrepared {
                do {
                    try ctl.prepareDirect(effectChannel: 0)
                    prepared = true
                    self.directPrepared = true
                } catch {
                    timer.cancel()
                    return
                }
            }
            let t = Date().timeIntervalSince(start)
            let states = self.snapshotRenderStates()
            for dc in states.keys.sorted() {
                guard let st = states[dc] else { continue }
                let frame = AuraSoftwarePatterns.frame(effect: st.spec.effect, t: t,
                                                       ledCount: st.ledCount,
                                                       brightness: st.spec.brightness / 100.0,
                                                       base: st.spec.base)
                _ = try? ctl.sendDirectFrame(colors: frame, channel: dc)
            }
        }
        timer.resume()
        renderTimer = timer
    }

    /// 熄灭单个 direct 通道（发一帧全黑，保持 direct 模式不影响其它通道）
    private func blackout(channel: UInt8, device: HIDDevice) {
        let needPrepare = !directPrepared
        if needPrepare { directPrepared = true }
        usbQueue.async {
            let ctl = AuraUSBController(device: device)
            if needPrepare { _ = try? ctl.prepareDirect(effectChannel: 0) }
            let leds = channel == 0 ? Self.softLEDCount : Self.argbLEDCount
            _ = try? ctl.sendDirectFrame(colors: [CommandColor](repeating: .black, count: leds), channel: channel)
        }
    }

    /// 该分区对应的 direct 通道与 LED 数
    private func renderTargets(for zone: AuraZone) -> [(UInt8, Int)] {
        switch zone {
        case .all:
            return [(0, Self.softLEDCount)] + argbActiveChannels.map { ($0, Self.argbLEDCount) }
        case .mainboard, .rgb12:
            return [(0, Self.softLEDCount)]
        default:
            if let dc = zone.directChannel { return [(dc, Self.argbLEDCount)] }
            return []
        }
    }

    /// 软件渲染是否接管某分区的板载灯（整体 / 主板 / 12V RGB 都驱动板载通道）
    private static func drivesOnboard(_ zone: AuraZone) -> Bool {
        zone == .all || zone == .mainboard || zone == .rgb12
    }

    /// 最近一次非零亮度（亮度被调到 0 / 被熄灯预设清零后，重新开灯或选灯效时恢复到这里）
    private var fallbackBrightness: Double {
        let v = UserDefaults.standard.double(forKey: Self.lastBrightnessKey)
        return v > 0 ? min(100, max(5, v)) : 30
    }

    // 初始化期间不发布 @Published，设备检测推迟到视图挂载后
    init() {
        var defaults: [Int: AuraZoneConfig] = [:]
        for z in AuraZone.allCases { defaults[z.rawValue] = AuraZoneConfig() }
        if let saved = UserDefaults.standard.data(forKey: "ArmouryMac.auraZones.v2"),
           let decoded = try? JSONDecoder().decode([Int: AuraZoneConfig].self, from: saved) {
            for z in AuraZone.allCases { defaults[z.rawValue] = decoded[z.rawValue] ?? defaults[z.rawValue] }
        } else if let saved = UserDefaults.standard.data(forKey: "ArmouryMac.aura"),
                  let p = try? JSONDecoder().decode(AuraPrefs.self, from: saved) {
            let legacy = AuraZoneConfig(effect: p.effect, r: p.r, g: p.g, b: p.b,
                                        brightness: p.brightness, on: p.on)
            for z in AuraZone.allCases { defaults[z.rawValue] = legacy }
        }
        zoneConfigs = defaults
    }

    struct AuraPrefs: Codable {
        var effect: Int
        var r: Int
        var g: Int
        var b: Int
        var brightness: Double
        var on: Bool
    }

    // 整体区代理，兼容首页与快捷入口
    var effect: AuraEffect { config(for: .all).auraEffect }
    var color: CommandColor { config(for: .all).commandColor }
    var brightness: Double { config(for: .all).brightness }
    var isOn: Bool { config(for: .all).on }

    func config(for zone: AuraZone) -> AuraZoneConfig {
        zoneConfigs[zone.rawValue] ?? AuraZoneConfig()
    }

    func prepare() {
        refreshDevice()
    }

    /// 后台检测 AURA 控制器：HID 枚举会阻塞数秒（等待设备回调），绝不能放在主线程。
    func refreshDevice() {
        guard !detecting else { return }
        detecting = true
        status = "正在检测 AURA 控制器…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let d = findAuraDevice()
            DispatchQueue.main.async {
                guard let self else { return }
                self.detecting = false
                self.applyFoundDevice(d)
            }
        }
    }

    private func applyFoundDevice(_ d: HIDDevice?) {
        stopSoftwareAnimation()
        directPrepared = false
        if let d {
            device = d
            connected = true
            deviceName = d.name
            deviceID = String(format: "0x%04X : 0x%04X", d.vendorId, d.productId)
            status = "设备已连接"
            probeAndAdapt()
        } else {
            device = nil
            connected = false
            firmware = "—"
            channelSummary = ""
            autoAdapted = false
            status = "未检测到 AURA 控制器"
        }
    }

    /// 连接后后台探测：固件版本 + 0xB0 配置表实测（自动适配其它主板）
    private func probeAndAdapt() {
        guard let dev = device else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let info = AuraUSBController(device: dev).probeInfo()
            DispatchQueue.main.async {
                guard let self else { return }
                self.firmware = info.firmware
                self.autoAdapted = true
                let argb = (0..<info.argbChannels).map { "CH\($0 + 1) \(info.argbLEDs[$0]) LED" }
                self.channelSummary = "CH0 板载 \(info.onboardLEDs) LED · " + argb.joined(separator: " · ")
                self.status = "已适配 · 固件 \(info.firmware)"
                // 启动恢复：仅在本次会话首次连接时执行一次
                if !self.hasRestoredOnLaunch,
                   UserDefaults.standard.bool(forKey: "ArmouryMac.auraRestoreOnLaunch") {
                    self.hasRestoredOnLaunch = true
                    self.applyZone(.all)
                }
            }
        }
    }

    /// 切换主板档案（灯效页手动指定型号，其它主板选"自动适配"即可）
    func setBoardKey(_ key: String) {
        UserDefaults.standard.set(key, forKey: "ArmouryMac.boardKey")
        board = board.withKey(key)
    }

    /// 统一 direct 逐帧写入：更新分区对应通道的渲染状态（不重启定时器，避免相位跳动）
    private func applyRender(zone: AuraZone, eff: AuraEffect, brightness: Double,
                             base: CommandColor, device: HIDDevice) {
        let targets = renderTargets(for: zone)
        if eff == .off || brightness <= 0 {
            for (dc, _) in targets {
                setRender(channel: dc, spec: nil, device: device)
                blackout(channel: dc, device: device)
            }
        } else {
            let spec = RenderSpec(effect: eff, brightness: max(0, min(100, brightness)), base: base)
            for (dc, _) in targets {
                setRender(channel: dc, spec: spec, device: device)
            }
        }
        status = "\(zone.title) · \(eff.name) · \(brightness.pctText)"
        busy = false
    }

    /// 分区 Direct 直控：该区全部 LED 涂当前颜色
    func applyDirectColor(zone: AuraZone) {
        if zone == .memory {
            let cfg = config(for: .memory)
            let scaled = cfg.commandColor.withBrightness(cfg.brightness / 100.0)
            let ctl = memory
            DispatchQueue.global(qos: .userInteractive).async {
                if !ctl.probed || !ctl.driverAvailable { ctl.refresh() }
                guard ctl.driverAvailable else { return }
                ctl.setStatic(color: scaled)
            }
            return
        }
        if device == nil {
            refreshDevice()
            status = "未检测到控制器，正在重新检测…"
            return
        }
        guard let dev = device else { return }
        let cfg = config(for: zone)
        LightingAutomation.shared.manualOverride()
        applyRender(zone: zone, eff: .static, brightness: cfg.brightness,
                    base: cfg.commandColor, device: dev)
        status = "\(zone.title) · 直控 \(cfg.commandColor.hexString)"
    }

    func applyZone(_ zone: AuraZone) {
        if zone == .memory { applyMemory(); return }
        if device == nil {
            refreshDevice()
            status = "未检测到控制器，正在重新检测…"
            return
        }
        guard let dev = device else { return }
        let cfg = config(for: zone)
        // 亮度 0% 强制关灯，>0% 正常效果
        let eff: AuraEffect = (cfg.on && cfg.brightness > 0) ? cfg.auraEffect : .off
        applyRender(zone: zone, eff: eff, brightness: cfg.brightness,
                    base: cfg.commandColor, device: dev)
        if zone == .all { applyMemory() }   // 一键同步包含内存
    }

    /// 内存灯效（SMBus ENE 控制器）
    private func applyMemory() {
        let cfg = config(for: .memory)
        // 亮度 0% 强制关灯，>0% 正常效果
        let eff: AuraEffect = (cfg.on && cfg.brightness > 0) ? cfg.auraEffect : .off
        let scaled = cfg.commandColor.withBrightness(cfg.brightness / 100.0)
        let ctl = memory
        DispatchQueue.global(qos: .userInteractive).async {
            if !ctl.probed || !ctl.driverAvailable { ctl.refresh() }
            guard ctl.driverAvailable else { return }
            switch eff {
            case .off: ctl.off()
            case .static, .direct: ctl.setStatic(color: scaled)
            default: ctl.setEffect(eff, color: scaled)
            }
        }
    }

    func apply() { applyZone(.all) }

    /// 覆盖发送灯效（不改保存的分区配置）：温度联动、定时熄灯、锁屏 / 休眠熄灯使用。
    func sendOverride(effect: AuraEffect, color: CommandColor, brightness: Double = 100) {
        let scaled = color.withBrightness(max(0, min(1, brightness / 100)))
        if let dev = device {
            applyRender(zone: .all, eff: effect, brightness: brightness, base: color, device: dev)
        } else {
            stopSoftwareAnimation()
        }
        // 内存灯效同步跟随
        let ctl = memory
        DispatchQueue.global(qos: .userInitiated).async {
            if !ctl.probed || !ctl.driverAvailable { ctl.refresh() }
            guard ctl.driverAvailable else { return }
            switch effect {
            case .off: ctl.off()
            case .static, .direct: ctl.setStatic(color: scaled)
            default: ctl.setEffect(effect, color: scaled)
            }
        }
    }

    func updateZone(_ zone: AuraZone, mutate: (inout AuraZoneConfig) -> Void) {
        var cfg = config(for: zone)
        mutate(&cfg)
        zoneConfigs[zone.rawValue] = cfg
        // 整体板块改动同步到所有分区
        if zone == .all {
            for z in AuraZone.usbZones + [.memory] {
                zoneConfigs[z.rawValue] = cfg
            }
        }
        // 12V RGB 接口与主板板载灯区共用 CH0，配置镜像保持一致
        if zone == .mainboard { zoneConfigs[AuraZone.rgb12.rawValue] = cfg }
        if zone == .rgb12 { zoneConfigs[AuraZone.mainboard.rawValue] = cfg }
        save()
        applyZone(zone)
    }

    func setEffect(_ e: AuraEffect, zone: AuraZone = .all) {
        LightingAutomation.shared.manualOverride()
        let fallback = fallbackBrightness
        updateZone(zone) { cfg in
            cfg.effect = e.rawValue
            if e != .off {
                cfg.on = true
                // 亮度被滑到 0 或被熄灯预设清零时，重新选灯效自动恢复亮度，避免“点了没反应”
                if cfg.brightness <= 0 { cfg.brightness = fallback }
            } else {
                cfg.on = false
            }
        }
    }

    func setColor(_ c: CommandColor, zone: AuraZone = .all) {
        LightingAutomation.shared.manualOverride()
        let fallback = fallbackBrightness
        updateZone(zone) { cfg in
            cfg.r = Int(c.r); cfg.g = Int(c.g); cfg.b = Int(c.b)
            let cur = AuraEffect(rawValue: cfg.effect) ?? .spectrumCycle
            // 关闭状态或当前是忽略基色的动态灯效（彩虹/光谱循环等）时，切到静态，保证点颜色立刻见效
            if cur == .off || !cur.isColorable { cfg.effect = AuraEffect.static.rawValue }
            cfg.on = true
            if cfg.brightness <= 0 { cfg.brightness = fallback }
        }
    }

    func setBrightness(_ v: Double, zone: AuraZone = .all) {
        LightingAutomation.shared.manualOverride()
        if v > 0 { UserDefaults.standard.set(v, forKey: Self.lastBrightnessKey) }
        updateZone(zone) { $0.brightness = v }
    }

    func togglePower(zone: AuraZone = .all) {
        LightingAutomation.shared.manualOverride()
        let fallback = fallbackBrightness
        updateZone(zone) { cfg in
            cfg.on.toggle()
            guard cfg.on else { return }
            // 开灯时：若灯效停留“关闭”或亮度为 0，点“开灯”会没有任何变化，这里一并恢复
            if cfg.effect == AuraEffect.off.rawValue { cfg.effect = AuraEffect.static.rawValue }
            if cfg.brightness <= 0 { cfg.brightness = fallback }
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(zoneConfigs) {
            UserDefaults.standard.set(data, forKey: "ArmouryMac.auraZones.v2")
        }
    }
}

// MARK: - Root

enum Page: String, CaseIterable, Identifiable {
    case dashboard = "首页"
    case monitor = "系统监控"
    case aura = "灯效 & Aura Sync"
    case keyboard = "键盘"
    case devices = "设备"
    case health = "黑苹果体检"
    case settings = "设置"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .monitor: return "waveform.path.ecg"
        case .aura: return "sparkles"
        case .keyboard: return "keyboard"
        case .devices: return "display"
        case .health: return "checkmark.shield"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @StateObject private var telemetry = TelemetryEngine.shared
    @ObservedObject var aura: AuraModel
    @State private var page: Page
    @AppStorage(AccentTheme.storageKey) private var accentKey = AccentTheme.rog.rawValue
    @AppStorage("ArmouryMac.compactSidebar") private var compactSidebar = false
    @AppStorage(AppAppearance.key) private var appearanceMode = "system"

    private var accent: Color { AccentTheme.color(accentKey) }

    init(aura: AuraModel, initialPage: Page = .dashboard) {
        self.aura = aura
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(page: $page, compact: $compactSidebar, telemetry: telemetry, aura: aura, accent: accent)
                .frame(width: compactSidebar ? 68 : 206)
            ZStack {
                Pal.bg1
                GridPattern()
                Group {
                    switch page {
                    case .dashboard: DashboardView(telemetry: telemetry, aura: aura, accent: accent)
                    case .monitor: MonitorView(telemetry: telemetry, accent: accent)
                    case .aura: AuraView(aura: aura, accent: accent)
                    case .keyboard: KeyboardView(accent: accent)
                    case .devices: DevicesView(telemetry: telemetry, accent: accent)
                    case .health: HealthCheckView(accent: accent)
                    case .settings: SettingsView(telemetry: telemetry)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Pal.bg0)
        .foregroundColor(Pal.text)
        .preferredColorScheme(AppAppearance.colorScheme(appearanceMode))
        .onAppear {
            DispatchQueue.main.async {
                telemetry.start()
            }
        }
        .environment(\.accentColorValue, accent)
    }
}

private struct AccentKey: EnvironmentKey {
    static let defaultValue: Color = Pal.red
}
private extension EnvironmentValues {
    var accentColorValue: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

private struct GridPattern: View {
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += 46 }
            var y: CGFloat = 0
            while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += 46 }
            ctx.stroke(path, with: .color(Pal.text.opacity(0.025)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Binding var page: Page
    @Binding var compact: Bool
    @ObservedObject var telemetry: TelemetryEngine
    @ObservedObject var aura: AuraModel
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if compact {
                    // 收缩模式：RogEye 居中 + toggle 按钮在下方
                    VStack(spacing: 10) {
                        RogEye(accent: accent)
                            .frame(width: 40, height: 24)
                        Button { compact.toggle() } label: {
                            Image(systemName: "sidebar.right")
                                .font(.system(size: 14)).foregroundColor(Pal.text3)
                        }.buttonStyle(.plain).help("展开侧边栏")
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    // 展开模式：RogEye + toggle 按钮一行，文字在下方
                    HStack {
                        RogEye(accent: accent)
                            .frame(width: 80, height: 48)
                            .padding(.leading, 18)
                        Spacer()
                        Button { compact.toggle() } label: {
                            Image(systemName: "sidebar.left")
                                .font(.system(size: 14)).foregroundColor(Pal.text3)
                        }.buttonStyle(.plain).help("收起侧边栏")
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("ARMOURY CRATE").font(.system(size: 12, weight: .black)).tracking(0.4).lineLimit(1).minimumScaleFactor(0.75)
                        Text("MAC EDITION").font(.system(size: 8, weight: .bold)).foregroundColor(Pal.text3).tracking(1).lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, compact ? 16 : 18)
            .padding(.top, 22)
            .padding(.bottom, 20)

            Text(compact ? "" : "导航").font(.system(size: 10, weight: .semibold))
                .foregroundColor(Pal.text3).padding(.horizontal, 18).padding(.bottom, 8)

            ForEach(Page.allCases) { p in
                Button {
                    page = p
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: p.icon)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(page == p ? accent : Pal.text2)
                            .frame(width: 32)
                        if !compact {
                            Text(p.rawValue)
                                .font(.system(size: 13.5, weight: page == p ? .semibold : .regular))
                                .foregroundColor(page == p ? Pal.text : Pal.text2)
                            Spacer()
                            if p == .aura && aura.connected {
                                Text("1").font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(accent).cornerRadius(8)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(page == p ? accent.opacity(0.14) : Color.clear)
                    .overlay(alignment: .leading) {
                        if page == p { Rectangle().fill(accent).frame(width: 3) }
                    }
                }
                .buttonStyle(.plain)
                .padding(.bottom, 2)
            }

            Spacer()

            if !compact {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle().fill(Pal.green).frame(width: 6, height: 6)
                        Text("启动时长").font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text(telemetry.current.uptimeText).font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    Text(String(format: "CPU %@  ·  GPU %@  ·  %@ GB",
                                telemetry.current.cpuTemp.map { String(format: "%.0f°C", $0) } ?? "—",
                                telemetry.current.gpuTemp.map { String(format: "%.0f°C", $0) } ?? "—",
                                telemetry.current.memoryUsedGB.oneText))
                        .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text3)
                }
                .padding(12)
                .background(Pal.card)
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Pal.border, lineWidth: 1))
                .cornerRadius(9)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            } else {
                Circle().fill(Pal.green).frame(width: 8, height: 8)
                    .padding(.bottom, 20).padding(.leading, 30)
            }
        }
        .background(Pal.bg0)
    }
}

private struct RogEye: View {
    let accent: Color
    private var image: NSImage? {
        if let p = Bundle.main.path(forResource: "rog-eye-neon", ofType: "png"),
           let img = NSImage(contentsOfFile: p) { return img }
        return nil
    }
    var body: some View {
        if let img = image {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            // 兜底：简单线条版
            Canvas { ctx, size in
                let w = size.width, h = size.height
                var p = Path()
                p.move(to: CGPoint(x: w * 0.05, y: h * 0.55))
                p.addLine(to: CGPoint(x: w * 0.17, y: h * 0.50))
                p.addLine(to: CGPoint(x: w * 0.15, y: h * 0.66))
                p.closeSubpath()
                ctx.stroke(p, with: .color(accent), lineWidth: 2)
            }
        }
    }
}

// MARK: - Dashboard (home)

struct DashboardView: View {
    @ObservedObject var telemetry: TelemetryEngine
    @ObservedObject var aura: AuraModel
    let accent: Color
    @State private var showSettings = false

    var body: some View {
        let t = telemetry.current
        let p = telemetry.profile
        VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "首页", subtitle: "SYSTEM OVERVIEW", accent: accent)

                HStack(alignment: .top, spacing: 16) {
                    // Left hero column
                    VStack(alignment: .leading, spacing: 14) {
                        HeroCard(profile: p, telemetry: t, accent: accent)
                        DeviceStrip(telemetry: telemetry, aura: aura, accent: accent)
                        HomeAudioCard(telemetry: telemetry, accent: accent)
                    }
                    .frame(width: 380)

                    // Right telemetry column
                    VStack(spacing: 12) {
                        HStack(alignment: .top, spacing: 12) {
                            TelemetryColumn(title: "CPU", tag: "PROCESSOR", accent: accent, rows: [
                                ("频率", t.cpuGHz.map { String(format: "%.2f GHz", $0) } ?? "—"),
                                ("使用率", t.cpuUsage.ratioPctText),
                                ("内存频率", p.memorySpeed),
                                ("温度", t.cpuTemp.map { String(format: "%.0f °C", $0) } ?? "—"),
                                ("电压", t.cpuPower.map { String(format: "%.1f W", $0) } ?? "—"),
                                ("核心 / 线程", "\(p.cores) / \(p.threads)"),
                                ("主频上限", String(format: "%.2f GHz", p.maxGHz)),
                            ])
                            TelemetryColumn(title: "GPU", tag: "ACCELERATOR", accent: accent, rows: [
                                ("型号", p.gpu.replacingOccurrences(of: "AMD Radeon Pro ", with: "")),
                                ("使用率", t.gpuUsage.map(\.pctText) ?? "—"),
                                ("显存频率", p.vramTotalGB > 0 ? String(format: "%.0f GB", p.vramTotalGB) : "—"),
                                ("温度", t.gpuTemp.map { String(format: "%.0f °C", $0) } ?? "—"),
                                ("功耗", t.gpuPower.map { String(format: "%.0f W", $0) } ?? "—"),
                                ("风扇", t.gpuFanRPM.map(\.rpmText) ?? "—"),
                                ("显存占用", t.gpuVRAMUsedGB.map { String(format: "%.2f GB", $0) } ?? "—"),
                            ])
                        }

                        HStack(alignment: .top, spacing: 12) {
                            FanCard(telemetry: telemetry, accent: accent)
                            MemoryCard(telemetry: telemetry, accent: accent)
                        }

                        OperationModeCard(telemetry: telemetry, accent: accent)
                        NetworkCard(telemetry: telemetry, accent: accent)
                    }
                    .frame(maxWidth: .infinity)
                }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showSettings) { SettingsView(telemetry: telemetry) }
    }
}

private struct PageHeader: View {
    let title: String
    let subtitle: String
    let accent: Color
    @State private var clock = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(alignment: .bottom, spacing: 10) {
                Text(title).font(.system(size: 26, weight: .heavy))
                Text(subtitle).font(.system(size: 9, weight: .semibold))
                    .foregroundColor(Pal.text3).tracking(1.2).padding(.bottom, 4)
            }
            Spacer()
            HStack(spacing: 14) {
                Text(clock.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11, design: .monospaced)).foregroundColor(Pal.text2)
                Image(systemName: "speaker.wave.2").foregroundColor(Pal.text2)
            }
        }
        .onReceive(timer) { clock = $0 }
    }
}

private struct HeroCard: View {
    let profile: HardwareProfile
    let telemetry: Telemetry
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                HeroBoardImage(accent: accent)
                    .frame(height: 216)
                VStack(alignment: .leading, spacing: 4) {
                    Text("ARMOURY CRATE").font(.system(size: 24, weight: .black, design: .rounded)).italic().foregroundColor(.white)
                    Text("MAC EDITION · AURA SYNC").font(.system(size: 12, weight: .bold)).tracking(2).foregroundColor(accent)
                }
                .padding(.leading, 18).padding(.bottom, 14)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(profile.cpuShort).font(.system(size: 12, weight: .semibold))
                Text(profile.gpu).font(.system(size: 11)).foregroundColor(Pal.text2)
                HStack(spacing: 6) {
                    Tag(profile.model)
                    Tag("macOS \(profile.macOS)")
                    Tag("\(profile.memoryTotalGB.oneText) GB DDR5")
                }
                HStack(spacing: 6) {
                    Tag("OpenCore")
                    // 首页显示 HiDPI 逻辑分辨率；无缩放时回退物理分辨率
                    Tag(profile.displayUI.isEmpty ? profile.display : "HiDPI \(profile.displayUI)")
                    if let vol = telemetry.volume { Tag(String(format: "音量 %.0f%%", vol)) }
                }
                Text("传感器：\(telemetry.sensorSource) · 实时采样 1s")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3).padding(.top, 2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Pal.card)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Pal.border, lineWidth: 1))
        .cornerRadius(12)
    }

    private func Tag(_ s: String) -> some View {
        Text(s).font(.system(size: 9, weight: .medium)).foregroundColor(Pal.text2)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Pal.card2).cornerRadius(5)
    }
}

// 通用科技感主板线稿（不绑定具体主板型号，任何机器都适用）
private struct TechBoardArt: View {
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(Color.black))

            // 细网格
            var grid = Path()
            var gx: CGFloat = 0
            while gx <= w { grid.move(to: CGPoint(x: gx, y: 0)); grid.addLine(to: CGPoint(x: gx, y: h)); gx += 30 }
            var gy: CGFloat = 0
            while gy <= h { grid.move(to: CGPoint(x: 0, y: gy)); grid.addLine(to: CGPoint(x: w, y: gy)); gy += 30 }
            ctx.stroke(grid, with: .color(Color.white.opacity(0.04)), lineWidth: 0.5)

            // HUD 圆弧（以 CPU 插槽为圆心）
            let hub = CGPoint(x: w * 0.24, y: h * 0.34)
            for (r, alpha, lw) in [(w * 0.42, 0.10, 1.0), (w * 0.32, 0.16, 0.8), (w * 0.24, 0.24, 0.7)] {
                var arc = Path()
                arc.addArc(center: hub, radius: r, startAngle: .degrees(210), endAngle: .degrees(60), clockwise: false)
                ctx.stroke(arc, with: .color(accent.opacity(alpha)), lineWidth: lw)
            }
            // 圆弧刻度
            var ticks = Path()
            for i in 0..<18 {
                let ang = (210.0 + Double(i) * 8.3) * .pi / 180
                let r1 = w * 0.42 - 5, r2 = w * 0.42 + 3
                ticks.move(to: CGPoint(x: hub.x + CGFloat(cos(ang)) * r1, y: hub.y + CGFloat(sin(ang)) * r1))
                ticks.addLine(to: CGPoint(x: hub.x + CGFloat(cos(ang)) * r2, y: hub.y + CGFloat(sin(ang)) * r2))
            }
            ctx.stroke(ticks, with: .color(accent.opacity(0.30)), lineWidth: 0.7)

            // 四角 HUD 括号
            let m: CGFloat = 12, L: CGFloat = 22
            var br = Path()
            br.move(to: CGPoint(x: m, y: m + L)); br.addLine(to: CGPoint(x: m, y: m)); br.addLine(to: CGPoint(x: m + L, y: m))
            br.move(to: CGPoint(x: w - m - L, y: m)); br.addLine(to: CGPoint(x: w - m, y: m)); br.addLine(to: CGPoint(x: w - m, y: m + L))
            br.move(to: CGPoint(x: m, y: h - m - L)); br.addLine(to: CGPoint(x: m, y: h - m)); br.addLine(to: CGPoint(x: m + L, y: h - m))
            br.move(to: CGPoint(x: w - m - L, y: h - m)); br.addLine(to: CGPoint(x: w - m, y: h - m)); br.addLine(to: CGPoint(x: w - m, y: h - m - L))
            ctx.stroke(br, with: .color(accent.opacity(0.55)), lineWidth: 1.2)

            // ---- 主板线稿（细线 + 发光）----
            let x0 = w * 0.09, y0 = h * 0.08, x1 = w * 0.91, y1 = h * 0.80

            // 板框：白色细线 + 内圈红色光 + 外发光
            let board = chamferPath(x0, y0, x1, y1, 13)
            ctx.stroke(board, with: .color(accent.opacity(0.10)), lineWidth: 3.5)
            ctx.stroke(board, with: .color(Color.white.opacity(0.55)), lineWidth: 1.2)
            let inner = chamferPath(x0 + 6, y0 + 6, x1 - 6, y1 - 6, 9)
            ctx.stroke(inner, with: .color(accent.opacity(0.32)), lineWidth: 0.8)

            // CPU 插槽：双层方框 + 十字准星
            let csR = CGRect(x: x0 + 26, y: y0 + 18, width: 84, height: 84)
            ctx.stroke(Path(csR), with: .color(accent.opacity(0.90)), lineWidth: 1.5)
            let csI = CGRect(x: csR.minX + 12, y: csR.minY + 12, width: 60, height: 60)
            ctx.stroke(Path(csI), with: .color(accent.opacity(0.35)), lineWidth: 0.7)
            var cross = Path()
            cross.move(to: CGPoint(x: csR.midX - 7, y: csR.midY)); cross.addLine(to: CGPoint(x: csR.midX + 7, y: csR.midY))
            cross.move(to: CGPoint(x: csR.midX, y: csR.minY - 7)); cross.addLine(to: CGPoint(x: csR.midX, y: csR.minY + 7))
            cross.move(to: CGPoint(x: csR.midX, y: csR.midY - 7)); cross.addLine(to: CGPoint(x: csR.midX, y: csR.midY + 7))
            cross.move(to: CGPoint(x: csR.midX - 7, y: csR.minY - 7)); cross.addLine(to: CGPoint(x: csR.midX + 7, y: csR.minY + 7))
            ctx.stroke(cross, with: .color(accent.opacity(0.55)), lineWidth: 0.6)
            ctx.fill(Path(ellipseIn: CGRect(x: csR.midX - 2, y: csR.minY - 2, width: 4, height: 4)), with: .color(accent))

            // DIMM 插槽：4 条竖线
            var dimm = Path()
            for i in 0..<4 {
                let dx = x0 + 130 + CGFloat(i) * 14
                dimm.move(to: CGPoint(x: dx, y: y0 + 16))
                dimm.addLine(to: CGPoint(x: dx, y: y0 + 100))
                dimm.move(to: CGPoint(x: dx - 4, y: y0 + 16)); dimm.addLine(to: CGPoint(x: dx + 4, y: y0 + 16))
                dimm.move(to: CGPoint(x: dx - 4, y: y0 + 100)); dimm.addLine(to: CGPoint(x: dx + 4, y: y0 + 100))
            }
            ctx.stroke(dimm, with: .color(Color.white.opacity(0.42)), lineWidth: 1.0)

            // I/O 区域：右上角小方块组
            var io = Path()
            for i in 0..<3 {
                let ix = x1 - 72 + CGFloat(i) * 19
                io.addRect(CGRect(x: ix, y: y0 + 13, width: 13, height: 26))
            }
            ctx.stroke(io, with: .color(Color.white.opacity(0.35)), lineWidth: 0.8)

            // 供电散热鳍片：右上竖线组
            var fins = Path()
            for i in 0..<9 {
                let fx = x1 - 78 - CGFloat(i) * 9
                fins.move(to: CGPoint(x: fx, y: y0 + 14))
                fins.addLine(to: CGPoint(x: fx, y: y0 + 40 - CGFloat(i % 3) * 4))
            }
            ctx.stroke(fins, with: .color(accent.opacity(0.30)), lineWidth: 0.7)

            // M.2 装甲：双横线
            var m2 = Path()
            m2.move(to: CGPoint(x: x0 + 26, y: y0 + 116)); m2.addLine(to: CGPoint(x: x0 + 172, y: y0 + 116))
            m2.move(to: CGPoint(x: x0 + 26, y: y0 + 124)); m2.addLine(to: CGPoint(x: x0 + 172, y: y0 + 124))
            ctx.stroke(m2, with: .color(accent.opacity(0.40)), lineWidth: 0.9)

            // PCIe 插槽：两条长横线 + 端部竖线
            var pcie = Path()
            for i in 0..<2 {
                let py = y0 + 140 + CGFloat(i) * 24
                pcie.move(to: CGPoint(x: x0 + 24, y: py)); pcie.addLine(to: CGPoint(x: x1 - 160, y: py))
                pcie.move(to: CGPoint(x: x0 + 24, y: py - 5)); pcie.addLine(to: CGPoint(x: x0 + 24, y: py + 5))
                pcie.move(to: CGPoint(x: x1 - 160, y: py - 5)); pcie.addLine(to: CGPoint(x: x1 - 160, y: py + 5))
            }
            ctx.stroke(pcie, with: .color(Color.white.opacity(0.45)), lineWidth: 1.0)

            // 芯片组：右下角方框 + 引脚 + 内部发光核
            let chipX = x1 - 96, chipY = y1 - 66, chipW: CGFloat = 62, chipH: CGFloat = 46
            var chip = Path()
            chip.addRect(CGRect(x: chipX, y: chipY, width: chipW, height: chipH))
            for i in 0..<5 {
                let px = chipX + 8 + CGFloat(i) * 11
                chip.move(to: CGPoint(x: px, y: chipY)); chip.addLine(to: CGPoint(x: px, y: chipY - 5))
                chip.move(to: CGPoint(x: px, y: chipY + chipH)); chip.addLine(to: CGPoint(x: px, y: chipY + chipH + 5))
            }
            ctx.stroke(chip, with: .color(accent.opacity(0.75)), lineWidth: 1.1)
            let coreR = CGRect(x: chipX + 18, y: chipY + 13, width: 26, height: 20)
            ctx.fill(Path(coreR), with: .color(accent.opacity(0.22)))
            ctx.stroke(Path(coreR), with: .color(accent.opacity(0.65)), lineWidth: 0.8)

            // 电路走线：CPU -> DIMM / 芯片组，带 45° 折弯与节点
            var traces = Path()
            traces.move(to: CGPoint(x: x0 + 110, y: y0 + 32))
            traces.addLine(to: CGPoint(x: x0 + 120, y: y0 + 32))
            traces.addLine(to: CGPoint(x: x0 + 126, y: y0 + 26))
            traces.move(to: CGPoint(x: x0 + 110, y: y0 + 64))
            traces.addLine(to: CGPoint(x: x0 + 162, y: y0 + 64))
            traces.addLine(to: CGPoint(x: x0 + 170, y: y0 + 72))
            traces.move(to: CGPoint(x: x0 + 68, y: y0 + 102))
            traces.addLine(to: CGPoint(x: x0 + 68, y: y0 + 112))
            traces.move(to: CGPoint(x: x1 - 140, y: y1 - 42))
            traces.addLine(to: CGPoint(x: x1 - 116, y: y1 - 42))
            traces.addLine(to: CGPoint(x: x1 - 108, y: y1 - 50))
            traces.move(to: CGPoint(x: x0 + 190, y: y0 + 140))
            traces.addLine(to: CGPoint(x: x0 + 190, y: y0 + 128))
            ctx.stroke(traces, with: .color(accent.opacity(0.30)), lineWidth: 0.7)
            let nodes: [CGPoint] = [
                CGPoint(x: x0 + 126, y: y0 + 26), CGPoint(x: x0 + 170, y: y0 + 72),
                CGPoint(x: x0 + 68, y: y0 + 112), CGPoint(x: x1 - 108, y: y1 - 50),
                CGPoint(x: x1 - 44, y: y0 + 44), CGPoint(x: x0 + 190, y: y0 + 128),
            ]
            for pt in nodes {
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 1.6, y: pt.y - 1.6, width: 3.2, height: 3.2)), with: .color(accent))
                ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)),
                           with: .color(accent.opacity(0.25)), lineWidth: 0.6)
            }

            // 横向扫描线
            var scan = Path()
            var sy: CGFloat = y0
            while sy <= y1 { scan.move(to: CGPoint(x: x0, y: sy)); scan.addLine(to: CGPoint(x: x1, y: sy)); sy += 10 }
            ctx.stroke(scan, with: .color(Color.white.opacity(0.025)), lineWidth: 0.4)

            // 底部刻度尺
            var ruler = Path()
            let ry = h - 30
            ruler.move(to: CGPoint(x: w * 0.09, y: ry)); ruler.addLine(to: CGPoint(x: w * 0.91, y: ry))
            for i in 0...20 {
                let tx = w * 0.09 + (w * 0.82) * CGFloat(i) / 20
                let th: CGFloat = i % 5 == 0 ? 7 : 3.5
                ruler.move(to: CGPoint(x: tx, y: ry)); ruler.addLine(to: CGPoint(x: tx, y: ry - th))
            }
            ctx.stroke(ruler, with: .color(Color.white.opacity(0.16)), lineWidth: 0.6)

            // 底部渐变（托住标题）
            ctx.fill(Path(CGRect(x: 0, y: h * 0.62, width: w, height: h * 0.38)), with: .linearGradient(
                Gradient(colors: [.clear, Color(hex: 0x0A0A0E).opacity(0.50), Color(hex: 0x0A0A0E).opacity(0.96)]),
                startPoint: CGPoint(x: 0, y: h * 0.62), endPoint: CGPoint(x: 0, y: h)))
        }
    }
}

// 首页主板图：优先加载现代化 ROG 主板实物图，无图时回退科技感线稿（任何机器都可用）
private struct HeroBoardImage: View {
    let accent: Color
    private var image: NSImage? {
        for ext in ["png", "jpg"] {
            if let p = Bundle.main.path(forResource: "rog-sci-fi-board", ofType: ext),
               let img = NSImage(contentsOfFile: p) { return img }
        }
        for ext in ["jpg", "png"] {
            if let p = Bundle.main.path(forResource: "rog-z890-flagship", ofType: ext),
               let img = NSImage(contentsOfFile: p) { return img }
        }
        // 兼容旧资源名
        for ext in ["jpg", "png"] {
            if let p = Bundle.main.path(forResource: "rog-hero-board", ofType: ext),
               let img = NSImage(contentsOfFile: p) { return img }
        }
        return nil
    }
    var body: some View {
        if let img = image {
            ZStack {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                // 四角 HUD 括号 + 底部渐变（保持品牌风格）
                LinearGradient(colors: [.clear, Color.black.opacity(0.35), Color.black.opacity(0.88)],
                               startPoint: .top, endPoint: .bottom)
                Canvas { ctx, size in
                    let w = size.width, h = size.height
                    let m: CGFloat = 12, L: CGFloat = 24
                    var br = Path()
                    br.move(to: CGPoint(x: m, y: m + L)); br.addLine(to: CGPoint(x: m, y: m)); br.addLine(to: CGPoint(x: m + L, y: m))
                    br.move(to: CGPoint(x: w - m - L, y: m)); br.addLine(to: CGPoint(x: w - m, y: m)); br.addLine(to: CGPoint(x: w - m, y: m + L))
                    br.move(to: CGPoint(x: m, y: h - m - L)); br.addLine(to: CGPoint(x: m, y: h - m)); br.addLine(to: CGPoint(x: m + L, y: h - m))
                    br.move(to: CGPoint(x: w - m - L, y: h - m)); br.addLine(to: CGPoint(x: w - m, y: h - m)); br.addLine(to: CGPoint(x: w - m, y: h - m - L))
                    ctx.stroke(br, with: .color(accent.opacity(0.6)), lineWidth: 1.3)
                }
            }
            .clipped()
        } else {
            TechBoardArt(accent: accent)
        }
    }
}

private func chamferPath(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ c: CGFloat) -> Path {
    Path { p in
        p.move(to: CGPoint(x: x0 + c, y: y0))
        p.addLine(to: CGPoint(x: x1 - c, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y0 + c))
        p.addLine(to: CGPoint(x: x1, y: y1 - c))
        p.addLine(to: CGPoint(x: x1 - c, y: y1))
        p.addLine(to: CGPoint(x: x0 + c, y: y1))
        p.addLine(to: CGPoint(x: x0, y: y1 - c))
        p.addLine(to: CGPoint(x: x0, y: y0 + c))
        p.closeSubpath()
    }
}

private struct MotherboardOutline: View {
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(Pal.bg0))

            // 背景科技网格
            var grid = Path()
            var gx: CGFloat = 0
            while gx <= w { grid.move(to: CGPoint(x: gx, y: 0)); grid.addLine(to: CGPoint(x: gx, y: h)); gx += 24 }
            var gy: CGFloat = 0
            while gy <= h { grid.move(to: CGPoint(x: 0, y: gy)); grid.addLine(to: CGPoint(x: w, y: gy)); gy += 24 }
            ctx.stroke(grid, with: .color(Pal.text.opacity(0.035)), lineWidth: 0.5)

            let x0 = w * 0.07, y0 = h * 0.06, x1 = w * 0.93, y1 = h * 0.91
            let bw = x1 - x0, bh = y1 - y0

            // 主板斜切外框 + Aura 内发光环
            let board = chamferPath(x0, y0, x1, y1, 14)
            ctx.fill(board, with: .color(Color(hex: 0x111118)))
            ctx.fill(board, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.10), Color.clear]),
                startPoint: CGPoint(x: x0, y: y0), endPoint: CGPoint(x: x1, y: y1)))
            ctx.stroke(board, with: .color(accent.opacity(0.7)), lineWidth: 1.5)
            let auraRing = chamferPath(x0 + 5, y0 + 5, x1 - 5, y1 - 5, 11)
            ctx.stroke(auraRing, with: .color(accent.opacity(0.22)), lineWidth: 2.5)

            // 电路走线
            var traces = Path()
            for i in 0..<7 {
                let ty = y0 + 34 + CGFloat(i) * 10
                traces.move(to: CGPoint(x: x0 + 108, y: ty))
                traces.addLine(to: CGPoint(x: x0 + 126 + CGFloat(i % 3) * 8, y: ty))
                traces.addLine(to: CGPoint(x: x0 + 136 + CGFloat(i % 3) * 8, y: ty + 12))
            }
            for i in 0..<5 {
                let tx = x0 + 28 + CGFloat(i) * 16
                traces.move(to: CGPoint(x: tx, y: y0 + 112))
                traces.addLine(to: CGPoint(x: tx, y: y0 + 132))
            }
            ctx.stroke(traces, with: .color(accent.opacity(0.28)), lineWidth: 0.8)

            // CPU 插槽（双层斜切装甲）
            let cpu = chamferPath(x0 + 20, y0 + 20, x0 + 108, y0 + 108, 9)
            ctx.fill(cpu, with: .color(Color(hex: 0x191922)))
            ctx.stroke(cpu, with: .color(accent.opacity(0.9)), lineWidth: 1.6)
            let core = chamferPath(x0 + 32, y0 + 32, x0 + 96, y0 + 96, 5)
            ctx.stroke(core, with: .color(accent.opacity(0.4)), lineWidth: 0.9)
            ctx.fill(chamferPath(x0 + 46, y0 + 46, x0 + 82, y0 + 82, 4),
                     with: .color(accent.opacity(0.14)))

            // 4 条 DDR5 DIMM 插槽
            for i in 0..<4 {
                let r = Path(CGRect(x: x0 + 122 + CGFloat(i) * 11, y: y0 + 22, width: 5, height: 86))
                ctx.fill(r, with: .color(Color(hex: 0x262632)))
                ctx.stroke(r, with: .color(accent.opacity(0.5)), lineWidth: 0.6)
            }

            // 右上角 I/O 与供电模块
            for i in 0..<4 {
                let r = Path(CGRect(x: x1 - 50 + CGFloat(i) * 9, y: y0 + 16, width: 6, height: 22))
                ctx.fill(r, with: .color(Color(hex: 0x22222D)))
                ctx.stroke(r, with: .color(Pal.text2.opacity(0.3)), lineWidth: 0.5)
            }
            let vrm = chamferPath(x0 + 150, y0 + 18, x1 - 60, y0 + 44, 6)
            ctx.fill(vrm, with: .color(Color(hex: 0x181820)))
            ctx.stroke(vrm, with: .color(Pal.text2.opacity(0.25)), lineWidth: 0.7)

            // M.2 散热装甲
            let m2 = chamferPath(x0 + 20, y0 + 124, x0 + 164, y0 + 148, 6)
            ctx.fill(m2, with: .color(Color(hex: 0x1C1C26)))
            ctx.stroke(m2, with: .color(accent.opacity(0.45)), lineWidth: 0.9)
            for i in 0..<8 {
                let lx = x0 + 30 + CGFloat(i) * 16
                var slash = Path()
                slash.move(to: CGPoint(x: lx, y: y0 + 144))
                slash.addLine(to: CGPoint(x: lx + 8, y: y0 + 128))
                ctx.stroke(slash, with: .color(Pal.text2.opacity(0.16)), lineWidth: 0.7)
            }

            // PCIe x16 装甲槽
            for i in 0..<2 {
                let py = y0 + bh * 0.66 + CGFloat(i) * 24
                let slot = Path(CGRect(x: x0 + 20, y: py, width: bw * 0.62, height: 8))
                ctx.fill(slot, with: .color(Color(hex: 0x1F1F2A)))
                ctx.stroke(slot, with: .color(accent.opacity(0.55)), lineWidth: 0.8)
                let bracket = Path(CGRect(x: x0 + 20, y: py - 3, width: 10, height: 14))
                ctx.fill(bracket, with: .color(accent.opacity(0.55)))
            }

            // 芯片组装甲 + 迷你 ROG 眼
            let chip = chamferPath(x1 - 96, y1 - 72, x1 - 18, y1 - 18, 9)
            ctx.fill(chip, with: .color(Color(hex: 0x1B1B25)))
            ctx.stroke(chip, with: .color(accent.opacity(0.8)), lineWidth: 1.2)
            var eye = Path()
            let ex = x1 - 72, ey = y1 - 54
            eye.move(to: CGPoint(x: ex, y: ey))
            eye.addLine(to: CGPoint(x: ex + 18, y: ey))
            eye.addLine(to: CGPoint(x: ex + 30, y: ey + 14))
            eye.addLine(to: CGPoint(x: ex + 48, y: ey + 14))
            eye.addLine(to: CGPoint(x: ex + 48, y: ey + 18))
            eye.addLine(to: CGPoint(x: ex + 28, y: ey + 18))
            eye.addLine(to: CGPoint(x: ex + 16, y: ey + 4))
            eye.addLine(to: CGPoint(x: ex, y: ey + 4))
            eye.closeSubpath()
            ctx.fill(eye, with: .color(accent))

            // 节点点缀
            for pt in [CGPoint(x: x0 + 136, y: y0 + 46), CGPoint(x: x0 + 136, y: y0 + 56),
                       CGPoint(x: x0 + 60, y: y0 + 132), CGPoint(x: x1 - 110, y: y1 - 46)] {
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 1.5, y: pt.y - 1.5, width: 3, height: 3)),
                         with: .color(accent))
            }
        }
    }
}

private struct DeviceStrip: View {
    @ObservedObject var telemetry: TelemetryEngine
    @ObservedObject var aura: AuraModel
    let accent: Color
    @State private var expanded = false

    /// 除 AURA LED 控制器外的其它 USB 设备
    private var otherDevices: [USBDeviceInfo] {
        telemetry.usbDevices.filter { !($0.vendorID == 0x0B05 && $0.productID == 0x19AF) }
    }

    private var auraTile: some View {
        DeviceTile(name: "AURA LED", sub: "0x19AF · \(aura.connected ? "已连接" : "未连接")", icon: "sparkles", active: aura.connected, accent: accent) {
            aura.apply()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("设备 (\(telemetry.usbDevices.count))").font(.system(size: 13, weight: .bold))
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(expanded ? "收起" : "显示所有")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10))
                    .foregroundColor(expanded ? accent : Pal.text3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if expanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8, alignment: .leading)],
                          alignment: .leading, spacing: 10) {
                    auraTile
                    ForEach(otherDevices) { d in
                        DeviceTile(name: d.name, sub: d.hexPID, icon: "bolt.horizontal.circle", active: false, accent: accent) {}
                    }
                }
            } else {
                HStack(spacing: 8) {
                    auraTile
                    ForEach(otherDevices.prefix(3)) { d in
                        DeviceTile(name: d.name, sub: d.hexPID, icon: "bolt.horizontal.circle", active: false, accent: accent) {}
                    }
                }
                .clipped()
            }
        }
        .padding(14)
        .rogCard()
    }
}

private struct DeviceTile: View {
    let name: String
    let sub: String
    let icon: String
    let active: Bool
    let accent: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Pal.card2).frame(width: 62, height: 44)
                    Image(systemName: icon).font(.system(size: 18)).foregroundColor(active ? accent : Pal.text2)
                }
                Text(name).font(.system(size: 9.5, weight: .medium)).lineLimit(1)
                Text(sub).font(.system(size: 8, design: .monospaced)).foregroundColor(Pal.text3).lineLimit(1)
            }
            .frame(width: 84)
        }.buttonStyle(.plain)
    }
}

/// 首页蓝牙面板：蓝牙开关（开/关）+ 连接概况。
private struct HomeBluetoothCard: View {
    let accent: Color
    @State private var info: BluetoothInfo?
    @State private var power = true
    @State private var loaded = false
    @State private var busy = false
    @State private var errorText: String?

    private var subtitle: String {
        if !loaded { return "检测中…" }
        if !power { return "蓝牙已关闭" }
        if let info = info {
            let connected = info.devices.filter { $0.connected }.count
            let chip = info.chipset.isEmpty ? "蓝牙控制器" : info.chipset
            return connected > 0 ? "已开启 · \(connected) 台已连接 · \(chip)" : "已开启 · \(chip)"
        }
        return "已开启"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("蓝牙").font(.system(size: 13, weight: .bold))
                Spacer()
                Text("BLUETOOTH").font(.system(size: 8.5, weight: .semibold)).foregroundColor(Pal.text3).tracking(0.8)
            }
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(power ? accent.opacity(0.16) : Pal.card2)
                        .frame(width: 42, height: 42)
                    BluetoothGlyph(color: power ? accent : Pal.text3).frame(width: 22, height: 22)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(power ? "已开启" : "已关闭")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(power ? Pal.text : Pal.text3)
                        if busy { ProgressView().scaleEffect(0.45).frame(width: 12, height: 12) }
                    }
                    Text(subtitle).font(.system(size: 9.5)).foregroundColor(Pal.text3).lineLimit(1)
                }
                Spacer()
                RogToggle(isOn: power, accent: accent, enabled: !busy) { setPower(!power) }
            }
            if let e = errorText {
                Text(e).font(.system(size: 9.5)).foregroundColor(Pal.red).lineLimit(2)
            }
        }
        .padding(14)
        .rogCard()
        .onAppear { reload() }
    }

    private func reload() {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = TelemetryEngine.bluetoothPowerState()
            let i = TelemetryEngine.scanBluetoothInfo()
            DispatchQueue.main.async {
                if let p = p { power = p; errorText = nil }
                info = i
                loaded = true
            }
        }
    }

    private func setPower(_ on: Bool) {
        guard !busy else { return }
        busy = true
        errorText = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let res = TelemetryEngine.setBluetoothPower(on)
            let info = TelemetryEngine.scanBluetoothInfo()
            DispatchQueue.main.async {
                busy = false
                loaded = true
                if let res = res {
                    power = res
                } else {
                    errorText = "开关失败：请在 系统设置 › 隐私与安全性 › 蓝牙 中允许本应用"
                    if let p = TelemetryEngine.bluetoothPowerState() { power = p }
                }
                self.info = info
            }
        }
    }
}

/// 首页音频面板：输出设备列表，点击即切换系统默认播放设备（类似 macOS 声音菜单）。
private struct HomeAudioCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var rows: [AudioOutputRow] = []
    @State private var loaded = false
    @State private var switching: UInt32?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("音频").font(.system(size: 13, weight: .bold))
                Spacer()
                Text("OUTPUT · 切换播放设备").font(.system(size: 8.5, weight: .semibold)).foregroundColor(Pal.text3).tracking(0.6)
            }
            if !loaded {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
                    Text("正在探测输出设备…").font(.system(size: 10)).foregroundColor(Pal.text3)
                }.frame(height: 34)
            } else if rows.isEmpty {
                Text("未检测到音频输出设备").font(.system(size: 10)).foregroundColor(Pal.text3).frame(height: 34)
            } else {
                VStack(spacing: 4) {
                    ForEach(rows) { row in
                        Button { select(row) } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle().fill(row.isDefault ? accent.opacity(0.20) : Pal.card2).frame(width: 30, height: 30)
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(row.isDefault ? accent : Pal.text2)
                                }
                                Text(row.name)
                                    .font(.system(size: 12, weight: row.isDefault ? .semibold : .regular))
                                    .foregroundColor(row.isDefault ? Pal.text : Pal.text2)
                                    .lineLimit(1)
                                Spacer()
                                if switching == row.id {
                                    ProgressView().scaleEffect(0.45).frame(width: 12, height: 12)
                                } else if row.isDefault {
                                    Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundColor(accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 36)
                            .background(row.isDefault ? accent.opacity(0.12) : Color.clear)
                            .cornerRadius(8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .rogCard()
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ArmouryMacAudioChanged"))) { _ in
            reload()
        }
    }

    private func reload() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = TelemetryEngine.coreAudioDevices().filter { $0.hasOutput }
                .map { AudioOutputRow(id: $0.id, name: $0.name, isDefault: $0.isDefault) }
            DispatchQueue.main.async { rows = list; loaded = true }
        }
    }

    private func select(_ row: AudioOutputRow) {
        guard switching == nil, !row.isDefault else { return }
        switching = row.id
        DispatchQueue.global(qos: .userInitiated).async {
            _ = TelemetryEngine.setDefaultOutputDevice(row.id)
            let list = TelemetryEngine.coreAudioDevices().filter { $0.hasOutput }
                .map { AudioOutputRow(id: $0.id, name: $0.name, isDefault: $0.isDefault) }
            DispatchQueue.main.async {
                rows = list
                switching = nil
                telemetry.sample()
            }
        }
    }
}

private struct AudioOutputRow: Identifiable {
    let id: UInt32
    let name: String
    let isDefault: Bool
}

/// 主题风格拨动开关（Rog 红胶囊）。
private struct RogToggle: View {
    let isOn: Bool
    let accent: Color
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? accent : Pal.card2)
                    .overlay(Capsule().stroke(isOn ? Color.clear : Pal.border, lineWidth: 1))
                    .frame(width: 40, height: 22)
                Circle()
                    .fill(Color.white.opacity(isOn ? 0.96 : 0.72))
                    .frame(width: 16, height: 16)
                    .padding(3)
            }
            .animation(.easeInOut(duration: 0.16), value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.6)
    }
}

private struct TelemetryColumn: View {
    let title: String
    let tag: String
    let accent: Color
    let rows: [(String, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.system(size: 19, weight: .heavy))
                Spacer()
                Text(tag).font(.system(size: 8.5, weight: .semibold)).foregroundColor(Pal.text3).tracking(0.8)
            }
            .padding(.bottom, 10)
            ForEach(rows.indices, id: \.self) { i in
                HStack {
                    Text(rows[i].0).font(.system(size: 10.5)).foregroundColor(Pal.text2)
                    Spacer()
                    Text(rows[i].1).font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Pal.text).lineLimit(1)
                }
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    if i < rows.count - 1 { Rectangle().fill(Pal.border.opacity(0.6)).frame(height: 0.5) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .rogCard()
        .frame(minHeight: 232)
    }
}

private struct FanCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        let t = telemetry.current
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("风扇").font(.system(size: 16, weight: .bold))
                Spacer()
                Text("SMC").font(.system(size: 8.5)).foregroundColor(Pal.text3)
            }.padding(.bottom, 8)
            FanRow(label: "CPU 风扇", value: t.fanRPMs.first?.rpmText ?? "未检测到")
            FanRow(label: "GPU 风扇", value: t.gpuFanRPM.map(\.rpmText) ?? "—")
            if t.fanRPMs.count > 1 {
                FanRow(label: "机箱风扇 1", value: t.fanRPMs[1].rpmText)
            }
            if t.fanRPMs.count > 2 {
                FanRow(label: "机箱风扇 2", value: t.fanRPMs[2].rpmText)
            }
            // 水冷泵：转速 >3000 RPM 的风扇自动识别为水泵
            if let pumpRPM = t.fanRPMs.first(where: { $0 > 3000 }) {
                FanRow(label: "水冷泵", value: pumpRPM.rpmText)
            }
            FanRow(label: "数据来源", value: t.sensorSource)
        }
        .padding(14)
        .rogCard()
        .frame(minHeight: 190)
    }
}

private struct FanRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).font(.system(size: 10.5)).foregroundColor(Pal.text2)
            Spacer()
            Text(value).font(.system(size: 10.5, design: .monospaced)).lineLimit(1)
        }.padding(.vertical, 7)
    }
}

private struct MemoryCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        let t = telemetry.current
        let total = telemetry.profile.memoryTotalGB
        let free = max(0, total - t.memoryUsedGB)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("内存").font(.system(size: 16, weight: .bold))
                Spacer()
                Text("UNIFIED").font(.system(size: 8.5)).foregroundColor(Pal.text3)
            }.padding(.bottom, 8)
            MemRow(label: "RAM", value: "\(t.memoryUsedGB.oneText) GB / \(total.oneText) GB", ratio: t.memoryPressure, accent: accent)
            MemRow(label: "交换空间", value: "\(t.memorySwapUsedGB.oneText) GB / \(t.memorySwapTotalGB.oneText) GB", ratio: t.memorySwapTotalGB > 0 ? t.memorySwapUsedGB / t.memorySwapTotalGB : 0, accent: accent)
            MemRow(label: "缓存", value: t.memoryCachedGB.gbText, ratio: total > 0 ? t.memoryCachedGB / total : 0, accent: accent)
            HStack {
                Text("可用").font(.system(size: 10.5)).foregroundColor(Pal.text2)
                Spacer()
                Text(free.gbText).font(.system(size: 10.5, design: .monospaced))
            }.padding(.vertical, 7)
            ProgressBar(value: max(0, 1 - t.memoryPressure), color: Pal.green)
        }
        .padding(14)
        .rogCard()
        .frame(minHeight: 190)
    }
}

private struct MemRow: View {
    let label: String
    let value: String
    let ratio: Double
    let accent: Color
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).font(.system(size: 10.5)).foregroundColor(Pal.text2)
                Spacer()
                Text(value).font(.system(size: 10.5, design: .monospaced))
            }
            ProgressBar(value: ratio, color: accent, height: 3)
        }.padding(.bottom, 7)
    }
}

struct ProgressBar: View {
    let value: Double
    let color: Color
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Pal.card2).frame(height: height)
                Rectangle().fill(color)
                    .frame(width: g.size.width * min(1, max(0, value)), height: height)
            }
        }.frame(height: height)
    }
}

private struct OperationModeCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var mode = "Mac"
    var body: some View {
        let t = telemetry.current
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("操作模式").font(.system(size: 13, weight: .bold))
                Text("当前显示实时系统状态，未修改电源策略").font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }
            Spacer()
            HStack(spacing: 6) {
                InfoPill(title: "负载", value: String(format: "%.2f", t.loadAverage))
                InfoPill(title: "下载", value: String(format: "%.2f MB/s", t.netDownMBps))
                InfoPill(title: "上传", value: String(format: "%.2f MB/s", t.netUpMBps))
                InfoPill(title: "磁盘", value: t.diskPercent.pctText)
            }
        }
        .padding(14)
        .rogCard()
    }
}

private struct InfoPill: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 9)).foregroundColor(Pal.text3)
            Text(value).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Pal.card2).cornerRadius(8)
    }
}

private struct NetworkCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        let t = telemetry.current
        let primary = telemetry.netInterfaces.first { $0.isActive } ?? telemetry.netInterfaces.first
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("网络与流量").font(.system(size: 13, weight: .bold))
                Spacer()
                Text(primary.map { "\($0.name)  \($0.isActive ? "● 已连接" : "○ 待机")" } ?? "扫描中")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(primary?.isActive == true ? Pal.green : Pal.text3)
            }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时下行 ↓").font(.system(size: 9)).foregroundColor(Pal.text3)
                    Text(String(format: "%.2f MB/s", t.netDownMBps))
                        .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundColor(Pal.cyan)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时上行 ↑").font(.system(size: 9)).foregroundColor(Pal.text3)
                    Text(String(format: "%.2f MB/s", t.netUpMBps))
                        .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundColor(Pal.amber)
                }
                Spacer()
                TrafficSparkline(down: telemetry.netDownHistory, up: telemetry.netUpHistory)
                    .frame(width: 140, height: 36)
            }
            HStack(spacing: 6) {
                NetPill("IP", primary?.ip ?? "—")
                NetPill("MAC", primary?.mac ?? "—")
                NetPill("累计 ↓/↑", String(format: "%.1f / %.1f GB", primary?.rxGB ?? 0, primary?.txGB ?? 0))
                NetPill("峰值 ↓/↑", String(format: "%.1f / %.1f MB/s", telemetry.netDownPeakMBps, telemetry.netUpPeakMBps))
            }
        }
        .padding(13).rogCard()
    }
}

private struct NetPill: View {
    let title: String
    let value: String
    init(_ title: String, _ value: String) { self.title = title; self.value = value }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 8.5)).foregroundColor(Pal.text3)
            Text(value).font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text2).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Pal.card2).cornerRadius(6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TrafficSparkline: View {
    let down: [Double]
    let up: [Double]
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                Rectangle().fill(Pal.border.opacity(0.5)).frame(height: 0.5)
                    .offset(y: h * 0.5)
                if down.count > 1 {
                    let maxV = max(0.05, (down + up).max() ?? 0.05)
                    trafficPath(down, w: w, h: h, maxV: maxV).stroke(Pal.cyan, lineWidth: 1.6)
                    trafficPath(up, w: w, h: h, maxV: maxV).stroke(Pal.amber, lineWidth: 1.4)
                }
            }
        }
    }

    private func trafficPath(_ values: [Double], w: CGFloat, h: CGFloat, maxV: Double) -> Path {
        var p = Path()
        let step = w / CGFloat(max(1, values.count - 1))
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: CGFloat(i) * step, y: h - h * CGFloat(min(1, max(0, v / maxV))))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

// MARK: - System Monitor page

struct MonitorView: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var paused = false
    @State private var cachedHistory: [Telemetry] = []
    @ObservedObject private var stress = StressTester.shared

    var body: some View {
        let t = telemetry.current
        let samples = paused ? cachedHistory : telemetry.history
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "系统监控", subtitle: "SYSTEM TELEMETRY", accent: accent)
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        // CPU live chart
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("CPU 实时负载").font(.system(size: 14, weight: .bold))
                                Spacer()
                                Text("PROCESSOR").font(.system(size: 9)).foregroundColor(Pal.text3)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                Text(t.cpuUsage.ratioPctText).font(.system(size: 38, weight: .heavy, design: .rounded))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(format: "用户 %.1f%%  ·  系统 %.1f%%", t.cpuUser * 100, t.cpuSystem * 100))
                                        .font(.system(size: 10)).foregroundColor(Pal.text2)
                                    Text(String(format: "%d 核心 / %d 线程  ·  平均负载 %.2f",
                                                telemetry.profile.cores, telemetry.profile.threads, t.loadAverage))
                                        .font(.system(size: 10)).foregroundColor(Pal.text3)
                                }
                            }
                            Sparkline(cpu: samples.map(\.cpuUsage), gpu: samples.map { ($0.gpuUsage ?? 0) / 100 }, accent: accent)
                                .frame(height: 118)
                        }
                        .padding(16).rogCard()

                        // 历史曲线 + 峰值统计
                        HistoryTrendCard(telemetry: telemetry, accent: accent)

                        // Per core
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("每核心负载").font(.system(size: 13, weight: .bold))
                                Spacer()
                                Text("\(t.perCore.count) THREADS").font(.system(size: 9)).foregroundColor(Pal.text3)
                            }
                            let cols = 3
                            let rows = Array(stride(from: 0, to: max(1, t.perCore.count), by: cols))
                            ForEach(rows, id: \.self) { r in
                                HStack(spacing: 12) {
                                    ForEach(0..<cols, id: \.self) { c in
                                        let idx = r + c
                                        if idx < t.perCore.count {
                                            CoreBar(index: idx, value: t.perCore[idx], accent: accent)
                                        } else {
                                            Spacer().frame(maxWidth: .infinity)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(16).rogCard()

                        StorageDetailCard(telemetry: telemetry, accent: accent)
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 14) {
                        // GPU
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("GPU").font(.system(size: 13, weight: .bold))
                                Spacer()
                                Text("ACCELERATOR").font(.system(size: 9)).foregroundColor(Pal.text3)
                            }
                            Text(telemetry.profile.gpu).font(.system(size: 11)).foregroundColor(Pal.text2).lineLimit(1)
                            HStack(alignment: .firstTextBaseline) {
                                Text(t.gpuUsage.map(\.pctText) ?? "—").font(.system(size: 32, weight: .heavy, design: .rounded))
                                Spacer()
                                Text(t.gpuTemp.map { String(format: "%.0f°C", $0) } ?? "—")
                                    .font(.system(size: 13, weight: .semibold)).foregroundColor(Pal.amber)
                            }
                            ProgressBar(value: (t.gpuUsage ?? 0) / 100, color: accent, height: 6)
                            HStack {
                                MetricMini(title: "功耗", value: t.gpuPower.map { String(format: "%.0f W", $0) } ?? "—")
                                MetricMini(title: "显存", value: t.gpuVRAMUsedGB.map { String(format: "%.2f GB", $0) } ?? "—")
                                MetricMini(title: "风扇", value: t.gpuFanRPM.map(\.rpmText) ?? "—")
                            }
                        }
                        .padding(16).rogCard()

                        // Thermals
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("温度与散热").font(.system(size: 13, weight: .bold))
                                Spacer()
                                Text(t.sensorSource).font(.system(size: 8.5)).foregroundColor(Pal.text3)
                            }
                            BigTherm(title: "CPU 封装", value: t.cpuTemp)
                            if let pw = t.cpuPower {
                                HStack {
                                    Text("CPU 封装功耗").font(.system(size: 10.5)).foregroundColor(Pal.text2)
                                    Spacer()
                                    Text(String(format: "%.1f W", pw)).font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(Pal.amber)
                                }
                            }
                            if let bt = t.boardTemp { BigTherm(title: "主板 / 系统", value: bt) }
                            if let wt = t.waterTemp { BigTherm(title: "水冷水温", value: wt) }
                            if let fans = t.gpuFanRPM { BigTherm(title: "GPU 风扇", value: fans, suffix: " RPM") }
                            ForEach(Array(t.fanRPMs.enumerated()), id: \.offset) { i, rpm in
                                // 转速 >3000 RPM 的风扇是水冷泵，不按机箱风扇编号
                                let isPump = rpm > 3000
                                BigTherm(title: isPump ? "水冷泵" : (i == 0 ? "CPU / 主风扇" : "机箱风扇 \(i)"), value: rpm, suffix: " RPM")
                            }
                        }
                        .padding(16).rogCard()

                        MemoryDetailCard(telemetry: telemetry, accent: accent)
                        NetworkDetailCard(telemetry: telemetry, accent: accent)
                    }
                    .frame(width: 330)
                }
            }
            .padding(24)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                Button {
                    if stress.running { stress.stop() } else { stress.start(seconds: 30) }
                } label: {
                    Label(stress.running ? "停止 \(stress.remaining)s" : "满载测试 30s",
                          systemImage: stress.running ? "stop.fill" : "flame.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(stress.running ? Pal.amber.opacity(0.18) : Pal.card2)
                        .foregroundColor(stress.running ? Pal.amber : Pal.text)
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(stress.running ? Pal.amber : Pal.border, lineWidth: 1))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .help("CPU 满载 30 秒做短时烤机，观察温度与风扇爬升；期间机器会明显变慢")

                Button {
                    if !paused { cachedHistory = telemetry.history }
                    paused.toggle()
                } label: {
                    Label(paused ? "继续采样" : "暂停采样", systemImage: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Pal.card2).foregroundColor(Pal.text)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.border, lineWidth: 1)).cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
            .padding(.trailing, 24).padding(.top, 22)
        }
    }
}

// MARK: - 监控历史曲线（1 分钟 / 10 分钟 / 1 小时）

private struct HistoryTrendCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var rangeIndex = 0
    private let ranges: [(title: String, seconds: TimeInterval)] = [("1 分钟", 60), ("10 分钟", 600), ("1 小时", 3600)]

    var body: some View {
        let samples = filteredSamples()
        let pk = telemetry.peaks
        let cpuTemps: [Double?] = samples.map { $0.cpuTemp }
        let gpuTemps: [Double?] = samples.map { $0.gpuTemp }
        let loads: [Double?] = samples.map { $0.cpuUsage }
        let fans: [Double?] = samples.map { max($0.fanRPM ?? 0, $0.pumpRPM ?? 0) }
        let fanMax = max(3000, (fans.compactMap { $0 }.max() ?? 0) * 1.15)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("历史趋势").font(.system(size: 13, weight: .bold))
                Text("\(samples.count) 采样").font(.system(size: 9)).foregroundColor(Pal.text3)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(ranges.indices, id: \.self) { i in
                        let sel = i == rangeIndex
                        Button { rangeIndex = i } label: {
                            Text(ranges[i].title)
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(sel ? accent.opacity(0.18) : Pal.card2)
                                .foregroundColor(sel ? accent : Pal.text2)
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(sel ? accent.opacity(0.6) : Pal.border, lineWidth: 1))
                                .cornerRadius(6)
                        }.buttonStyle(.plain)
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                trendCell("CPU 温度", value: telemetry.current.cpuTemp.map { String(format: "%.0f°C", $0) } ?? "—",
                          values: cpuTemps, range: 20...100, color: accent)
                trendCell("GPU 温度", value: telemetry.current.gpuTemp.map { String(format: "%.0f°C", $0) } ?? "—",
                          values: gpuTemps, range: 20...100, color: Pal.amber)
                trendCell("CPU 负载", value: telemetry.current.cpuUsage.pctText,
                          values: loads, range: 0...1, color: Pal.cyan)
                trendCell("风扇 / 水泵", value: telemetry.current.fanRPMs.max().map { "\(Int($0)) RPM" } ?? "—",
                          values: fans, range: 0...fanMax, color: Pal.green)
            }
            Divider().background(Pal.border)
            HStack(spacing: 14) {
                peakStat("CPU 峰值", pk.cpuTempMax > 0 ? String(format: "%.0f°C", pk.cpuTempMax) : "—")
                peakStat("GPU 峰值", pk.gpuTempMax > 0 ? String(format: "%.0f°C", pk.gpuTempMax) : "—")
                peakStat("负载峰值", pk.cpuUsageMax > 0 ? pk.cpuUsageMax.pctText : "—")
                peakStat("风扇峰值", pk.fanMax > 0 ? "\(Int(pk.fanMax)) RPM" : "—")
                peakStat("功耗峰值", pk.cpuPowerMax > 0 ? String(format: "%.0f W", pk.cpuPowerMax) : "—")
                Spacer()
                Button("清零") { telemetry.resetPeaks() }
                    .font(.system(size: 9.5, weight: .semibold)).buttonStyle(.plain).foregroundColor(accent)
            }
            Text("自 \(peakTimeText) 起统计 · 1 秒采样，保留最近 1 小时 · 共 \(pk.sampleCount) 次采样")
                .font(.system(size: 8.5)).foregroundColor(Pal.text3)
        }
        .padding(16).rogCard()
    }

    private func filteredSamples() -> [RigSample] {
        let cutoff = Date().addingTimeInterval(-ranges[rangeIndex].seconds)
        return telemetry.longHistory.filter { $0.time >= cutoff }
    }

    private var peakTimeText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: telemetry.peaksSince)
    }

    private func trendCell(_ title: String, value: String, values: [Double?],
                           range: ClosedRange<Double>, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 10, weight: .semibold)).foregroundColor(Pal.text2)
                Spacer()
                Text(value).font(.system(size: 10, design: .monospaced)).foregroundColor(color)
            }
            TrendChart(values: values, range: range, color: color)
                .frame(height: 40)
        }
        .padding(8)
        .background(Pal.card2.opacity(0.5))
        .cornerRadius(8)
    }

    private func peakStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 8.5)).foregroundColor(Pal.text3)
            Text(value).font(.system(size: 10.5, design: .monospaced)).foregroundColor(Pal.text)
        }
    }
}

private struct TrendChart: View {
    let values: [Double?]
    let range: ClosedRange<Double>
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 2, size.height > 2 else { return }
            for i in 1...2 {
                let y = size.height * CGFloat(i) / 3
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(Pal.border.opacity(0.6)), lineWidth: 0.5)
            }
            let n = values.count
            guard n > 1 else { return }
            let lo = range.lowerBound, hi = max(range.upperBound, lo + 0.0001)
            func point(_ i: Int, _ v: Double) -> CGPoint {
                let x = size.width * CGFloat(i) / CGFloat(n - 1)
                let t = min(1, max(0, (v - lo) / (hi - lo)))
                return CGPoint(x: x, y: size.height * (1 - CGFloat(t)))
            }
            var line = Path()
            var started = false
            var first: CGPoint?
            for (i, v) in values.enumerated() {
                guard let v = v else { started = false; continue }
                let p = point(i, v)
                if !started { line.move(to: p); started = true; if first == nil { first = p } }
                else { line.addLine(to: p) }
            }
            if let fp = first {
                var fill = line
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: fp.x, y: size.height))
                fill.closeSubpath()
                ctx.fill(fill, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.30), color.opacity(0.0)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
    }
}

private struct StorageDetailCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("存储详情").font(.system(size: 13, weight: .bold))
                Spacer()
                Text(volumesStatusText(telemetry)).font(.system(size: 9)).foregroundColor(Pal.text3)
                Button { telemetry.refreshVolumes() } label: {
                    Group {
                        if telemetry.volumesLoading {
                            ProgressView().controlSize(.mini).scaleEffect(0.6)
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 11)).foregroundColor(Pal.text2)
                        }
                    }
                }.buttonStyle(.plain).help("重新读取硬盘与挂载卷")
            }
            if telemetry.volumes.isEmpty {
                Text("正在扫描已挂载磁盘…").font(.system(size: 10.5)).foregroundColor(Pal.text3)
                    .padding(.vertical, 8)
            } else {
                ForEach(telemetry.volumes) { v in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: v.isRemovable ? "externaldrive" : "internaldrive")
                                .font(.system(size: 11)).foregroundColor(v.isRemovable ? Pal.cyan : accent)
                            Text(v.name).font(.system(size: 11, weight: .semibold))
                            if v.isRemovable { Badge("外接", accent: Pal.cyan) }
                            Spacer()
                            Text(v.percent.pctText)
                                .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                        }
                        HStack {
                            Text(String(format: "已用 %.1f GB / 共 %.1f GB", v.usedGB, v.totalGB))
                                .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                            Spacer()
                            Text(String(format: "空余 %.1f GB", v.freeGB))
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundColor(Pal.green)
                        }
                        ProgressBar(value: v.percent / 100, color: v.percent > 90 ? Pal.red : accent, height: 4)
                        Text("\(v.mountPoint)  ·  \(v.fileSystem.uppercased())")
                            .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                    }
                    .padding(.bottom, 8)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Pal.border.opacity(0.5)).frame(height: 0.5)
                    }
                }
            }
            Text("启动时读取一次；打开本面板、点刷新或插拔硬盘时才重新读取，平时静默不轮询")
                .font(.system(size: 9)).foregroundColor(Pal.text3)
        }
        .padding(16).rogCard()
        .onAppear { telemetry.refreshVolumes() }
    }
}

private func volumesStatusText(_ telemetry: TelemetryEngine) -> String {
    if telemetry.volumesLoading { return "读取中…" }
    if let d = telemetry.volumesUpdatedAt {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return "\(telemetry.volumes.count) 个卷 · 上次读取 \(f.string(from: d))"
    }
    return "\(telemetry.volumes.count) 个卷"
}

private struct MemoryDetailCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        let t = telemetry.current
        let total = telemetry.profile.memoryTotalGB
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("内存详情").font(.system(size: 13, weight: .bold))
                Spacer()
                Text("\(t.memoryUsedGB.oneText) / \(total.oneText) GB")
                    .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
            }
            ProgressBar(value: t.memoryPressure, color: accent, height: 5)
            DetailRow("App 内存", t.memoryAppGB.gbText)
            DetailRow("线框 Wired", t.memoryWiredGB.gbText)
            DetailRow("压缩", t.memoryCompressedGB.gbText)
            DetailRow("缓存", t.memoryCachedGB.gbText)
            DetailRow("可用", max(0, total - t.memoryUsedGB).gbText, valueColor: Pal.green)
            DetailRow("交换空间", String(format: "%.1f / %.1f GB", t.memorySwapUsedGB, t.memorySwapTotalGB))
        }
        .padding(16).rogCard()
    }
}

private struct NetworkDetailCard: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var liveTimer: Timer?
    var body: some View {
        let t = telemetry.current
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("网络详情").font(.system(size: 13, weight: .bold))
                Spacer()
                HStack(spacing: 6) {
                    let active = telemetry.netInterfaces.filter { $0.isActive }
                    let wifiCount = active.filter { $0.kind == .wifi }.count
                    if wifiCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "wifi").font(.system(size: 9)).foregroundColor(Pal.cyan)
                            Text("Wi-Fi ×\(wifiCount)").font(.system(size: 9)).foregroundColor(Pal.cyan)
                        }
                    }
                    Text("\(active.count) 接入").font(.system(size: 9)).foregroundColor(Pal.text3)
                }
            }
            HStack {
                MetricMini(title: "下行", value: String(format: "%.2f MB/s", t.netDownMBps))
                MetricMini(title: "上行", value: String(format: "%.2f MB/s", t.netUpMBps))
                MetricMini(title: "峰值 ↓", value: String(format: "%.1f MB/s", telemetry.netDownPeakMBps))
            }
            TrafficSparkline(down: telemetry.netDownHistory, up: telemetry.netUpHistory)
                .frame(height: 42)
            ForEach(telemetry.netInterfaces.filter { $0.isActive }) { iface in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: iface.kind == .wifi ? "wifi" : (iface.kind == .ethernet ? "network" : "bolt.horizontal"))
                            .font(.system(size: 10))
                            .foregroundColor(iface.kind == .wifi ? Pal.cyan : Pal.text3)
                        Text(iface.name).font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        Text(iface.mediaLabel).font(.system(size: 8.5)).foregroundColor(Pal.text3)
                        Spacer()
                        Text(iface.ip.isEmpty ? "无 IPv4" : iface.ip)
                            .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                    }
                    HStack {
                        Text(iface.mac.isEmpty ? "—" : iface.mac)
                            .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                        Spacer()
                        Text(String(format: "↓ %.2f GB / ↑ %.2f GB", iface.rxGB, iface.txGB))
                            .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                    }
                }
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) { Rectangle().fill(Pal.border.opacity(0.4)).frame(height: 0.5) }
            }
        }
        .padding(16).rogCard()
        .onAppear {
            let engine = telemetry
            engine.refreshNetInterfaces()
            liveTimer?.invalidate()
            liveTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { _ in
                engine.refreshNetInterfaces()
            }
        }
        .onDisappear {
            liveTimer?.invalidate()
            liveTimer = nil
        }
    }
}

private struct DetailRow: View {
    let title: String
    let value: String
    var valueColor: Color = Pal.text
    init(_ title: String, _ value: String, valueColor: Color = Pal.text) {
        self.title = title; self.value = value; self.valueColor = valueColor
    }
    var body: some View {
        HStack {
            Text(title).font(.system(size: 10)).foregroundColor(Pal.text2)
            Spacer()
            Text(value).font(.system(size: 10, design: .monospaced)).foregroundColor(valueColor)
        }
    }
}

private struct CoreBar: View {
    let index: Int
    let value: Double
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(String(format: "C%02d", index)).font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text3)
                Spacer()
                Text(value.ratioPctText).font(.system(size: 10, design: .monospaced))
            }
            ProgressBar(value: value, color: value > 0.8 ? Pal.red : accent, height: 3)
        }.frame(maxWidth: .infinity)
    }
}

private struct MetricMini: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 9)).foregroundColor(Pal.text3)
            Text(value).font(.system(size: 10, design: .monospaced))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BigTherm: View {
    let title: String
    let value: Double?
    var suffix: String = "°C"
    var body: some View {
        HStack {
            Text(title).font(.system(size: 10.5)).foregroundColor(Pal.text2)
            Spacer()
            Text(value.map { String(format: "%.0f", $0) + suffix } ?? "—")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
        }.padding(.vertical, 5)
    }
}

private struct Sparkline: View {
    let cpu: [Double]
    let gpu: [Double]
    let accent: Color
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                ForEach([0.0, 0.5, 1.0], id: \.self) { v in
                    Rectangle().fill(Pal.border.opacity(0.5)).frame(height: 0.5)
                        .offset(y: h * (1 - v))
                }
                if cpu.count > 1 {
                    path(for: gpu, in: w, h: h).stroke(Pal.amber.opacity(0.85), lineWidth: 1.8)
                    path(for: cpu, in: w, h: h).stroke(accent, lineWidth: 2.0)
                    path(for: cpu, in: w, h: h)
                        .stroke(accent.opacity(0.18), lineWidth: 8)
                        .blur(radius: 4)
                }
            }
            .clipped()
        }
    }

    private func path(for values: [Double], in w: CGFloat, h: CGFloat) -> Path {
        var p = Path()
        let step = w / CGFloat(max(1, values.count - 1))
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: CGFloat(i) * step,
                             y: h - h * CGFloat(min(1, max(0, v))))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

// MARK: - Aura Sync page

struct AuraView: View {
    @ObservedObject var aura: AuraModel
    let accent: Color
    @State private var customColor = Color.red
    @State private var brightnessDraft: Double = 30

    private let swatches: [(String, CommandColor)] = [
        ("白", .white), ("红", .red), ("橙", .orange), ("黄", .yellow),
        ("绿", .green), ("青", .cyan), ("蓝", .blue), ("紫", .purple),
        ("粉", .magenta), ("金", .gold)
    ]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "灯效 & Aura Sync", subtitle: "AURA SYNC", accent: accent)

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        // Connected device
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.12)).frame(width: 56, height: 56)
                                Image(systemName: "sparkles").font(.system(size: 24)).foregroundColor(accent)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(aura.deviceName).font(.system(size: 15, weight: .bold))
                                Text("VID:PID \(aura.deviceID)  ·  固件 \(aura.firmware)  ·  Aura USB 0xEC / 65B")
                                    .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text3)
                                HStack(spacing: 8) {
                                    Text(aura.status).font(.system(size: 10)).foregroundColor(aura.connected ? Pal.green : Pal.amber)
                                    if aura.autoAdapted {
                                        Label(aura.board.isKnown ? "档案已适配" : "已按控制器实测适配", systemImage: "checkmark.seal.fill")
                                            .font(.system(size: 9)).foregroundColor(Pal.cyan)
                                    }
                                }
                                HStack(spacing: 4) {
                                    Image(systemName: "server.rack").font(.system(size: 9)).foregroundColor(Pal.text3)
                                    Text("主板：\(aura.board.boardName)").font(.system(size: 9.5)).foregroundColor(Pal.text3)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 8) {
                                Toggle("启动恢复灯效", isOn: Binding(
                                    get: { UserDefaults.standard.bool(forKey: "ArmouryMac.auraRestoreOnLaunch") },
                                    set: { UserDefaults.standard.set($0, forKey: "ArmouryMac.auraRestoreOnLaunch") }
                                ))
                                .toggleStyle(.switch).controlSize(.mini).font(.system(size: 9.5))
                                Button(aura.isOn ? "关灯" : "开灯") { aura.togglePower() }
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(aura.isOn ? accent : Pal.card2)
                                    .foregroundColor(.white).cornerRadius(8).buttonStyle(.plain)
                            }
                        }
                        .padding(16).rogCard()

                        // 整体灯效板块（一键同步三个硬件通道）
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: "sparkles").foregroundColor(accent)
                                Text("整体灯效").font(.system(size: 15, weight: .heavy))
                                Spacer()
                                Button {
                                    aura.apply()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.system(size: 11, weight: .bold))
                                        Text("一键同步")
                                            .font(.system(size: 11, weight: .bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(aura.busy ? Pal.card2 : accent)
                                    .cornerRadius(8)
                                }
                                .buttonStyle(.plain)
                                .disabled(aura.busy)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 122), spacing: 10)], spacing: 10) {
                                ForEach(AuraEffect.effects, id: \.self) { eff in
                                    Button {
                                        aura.setEffect(eff)
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: effectIcon(eff))
                                                .font(.system(size: 16))
                                                .foregroundColor(aura.effect == eff && aura.isOn ? accent : Pal.text2)
                                            Text(eff.name).font(.system(size: 10.5, weight: .medium))
                                                .foregroundColor(aura.effect == eff && aura.isOn ? Pal.text : Pal.text2)
                                        }
                                        .frame(maxWidth: .infinity).frame(height: 58)
                                        .background(aura.effect == eff && aura.isOn ? accent.opacity(0.14) : Pal.card2)
                                        .overlay(RoundedRectangle(cornerRadius: 9)
                                            .stroke(aura.effect == eff && aura.isOn ? accent : Pal.border, lineWidth: 1))
                                        .cornerRadius(9)
                                    }.buttonStyle(.plain)
                                }
                            }
                            Divider().background(Pal.border)
                            HStack(spacing: 6) {
                                ForEach(swatches, id: \.0) { name, c in
                                    Button { aura.setColor(c) } label: {
                                        VStack(spacing: 3) {
                                            Circle()
                                                .fill(Color(red: Double(c.r)/255, green: Double(c.g)/255, blue: Double(c.b)/255))
                                                .frame(width: 22, height: 22)
                                                .overlay(Circle().stroke(aura.color == c ? Pal.text : Pal.text.opacity(0.2), lineWidth: aura.color == c ? 1.5 : 1))
                                            Text(name).font(.system(size: 8.5)).foregroundColor(Pal.text3)
                                        }
                                        .padding(.horizontal, 3)
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                            HStack {
                                ColorPicker("自定义颜色", selection: $customColor, supportsOpacity: false)
                                    .font(.system(size: 11))
                                Spacer()
                                Button("应用") {
                                    let c = NSColor(customColor).usingColorSpace(.sRGB) ?? .red
                                    aura.setColor(CommandColor(
                                        r: UInt8((c.redComponent * 255).rounded()),
                                        g: UInt8((c.greenComponent * 255).rounded()),
                                        b: UInt8((c.blueComponent * 255).rounded())))
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(accent.opacity(0.14))
                                .foregroundColor(accent)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(accent.opacity(0.45), lineWidth: 1))
                                .cornerRadius(6).buttonStyle(.plain)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("整体亮度").font(.system(size: 11)).foregroundColor(Pal.text2)
                                    Spacer()
                                    Text(brightnessDraft.pctText).font(.system(size: 11, design: .monospaced))
                                }
                                Slider(value: $brightnessDraft, in: 0...100, step: 1) { editing in
                                    if !editing { aura.setBrightness(brightnessDraft) }
                                }
                                .accentColor(accent)
                            }
                            HStack {
                                Button {
                                    aura.refreshDevice()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .bold))
                                        Text("重新检测设备").font(.system(size: 10.5, weight: .semibold))
                                    }
                                    .foregroundColor(Pal.text2)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Pal.card2)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Pal.border, lineWidth: 1))
                                    .cornerRadius(6)
                                }.buttonStyle(.plain)
                                Spacer()
                                if aura.busy {
                                    ProgressView().controlSize(.small)
                                    Text("写入中…").font(.system(size: 9.5)).foregroundColor(Pal.text3)
                                }
                            }
                        }
                        .padding(16).rogCard()

                        // 灯效预设 + 自动化（温度联动 / 定时 / 熄灯）
                        LightingAutomationCard(accent: accent)

                        // 内存灯效（移动到自定义颜色板块下方）
                        MemoryZoneCard(aura: aura, accent: accent)
                    }
                    .frame(width: 560)

                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(AuraZone.usbZones.filter { aura.isZoneConnected($0) }) { zone in
                            AuraZoneCard(aura: aura, zone: zone, accent: accent)
                        }
                        // 未接入接口自动折叠，接灯后可展开标记
                        AuraUnusedZonesDisclosure(aura: aura, accent: accent)
                        // 主板档案（自动适配）
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: "server.rack").foregroundColor(accent)
                                Text("主板档案").font(.system(size: 12, weight: .bold))
                                Spacer()
                                if aura.board.isKnown {
                                    Badge("已适配", accent: Pal.green)
                                } else if aura.autoAdapted {
                                    Badge("通用适配", accent: Pal.cyan)
                                }
                            }
                            Picker("", selection: Binding(
                                get: { aura.board.boardKey },
                                set: { aura.setBoardKey($0) }
                            )) {
                                ForEach(BoardProfile.Entry.catalog) { e in
                                    Text(e.name).tag(e.key)
                                }
                            }
                            .labelsHidden().font(.system(size: 11)).frame(maxWidth: .infinity)
                            if aura.board.isKnown {
                                let e = aura.board.entry
                                Text("接口：5V ARGB ×\(e.argbHeaders) · 12V RGB ×\(e.rgbHeaders) · 板载灯区 \(e.onboardLEDs) LED")
                                    .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2)
                                ForEach(e.notes, id: \.self) { n in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle().fill(accent.opacity(0.7)).frame(width: 3, height: 3).padding(.top, 5)
                                        Text(n).font(.system(size: 10)).foregroundColor(Pal.text2)
                                    }
                                }
                            } else if !aura.channelSummary.isEmpty {
                                Text(aura.channelSummary)
                                    .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2)
                                Text("未指定型号时按控制器实测自动适配，任何主板无需改动即可使用。")
                                    .font(.system(size: 10)).foregroundColor(Pal.text3)
                            }
                            // 主板产品官网（动态，按主板型号/系列自动匹配）
                            if !aura.board.entry.productURL.isEmpty {
                                Divider().background(Pal.border.opacity(0.4))
                                Link(destination: URL(string: aura.board.entry.productURL) ?? URL(string: "https://www.asus.com/motherboards/")!) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "safari").font(.system(size: 11)).foregroundColor(accent)
                                        Text("查看 \(aura.board.entry.badge) 产品官网").font(.system(size: 10.5, weight: .medium)).foregroundColor(accent)
                                        Spacer()
                                        Image(systemName: "arrow.up.right.square").font(.system(size: 10)).foregroundColor(Pal.text3)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14).rogCard()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("同步说明").font(.system(size: 12, weight: .bold))
                            Text("AURA LED 控制器（0x0B05:0x18F3，固件 AULA3-6K75-0309）通过 65 字节 0xEC HID Report 写入：DIRECT 0 为主板板载灯区（20 颗，12V RGB 接口与板载共用）、DIRECT 1 / 2 / 3 为 ADD GEN2_1 / 2 / 3（5V WS2812B 可定址灯条，+5V / Data / Ground 三针，各 120 颗，由板载 Aura 控制器输出 WS2812B 时序）。内存灯效走 SMBus（Intel PCH 600 系 7AA3 / 700 系 7A23 + AuraSMBus 内核驱动），协议与 OpenRGB 一致。整体板块一键同步全部通道。")
                                .font(.system(size: 10)).foregroundColor(Pal.text2).lineSpacing(4)
                            Text("动态灯效说明：板载灯内置支持 静态 / 呼吸 / 闪烁 / 光谱循环 / 彩虹 / 追逐渐变 / 光谱追逐渐变 / 追逐 / 星空 / 雨滴（与 Windows Armoury Crate 的 MBLedSDK 模式表一致；彩色循环与星夜不写颜色包以免被打断成全灭）。光谱呼吸 / 光谱追逐 / 光谱波浪 / 彩虹脉冲 / 音乐 由 App 端软件渲染。5V ADD GEN2（WS2812B）口实测不吃 0x36 颜色包，所有灯效统一按 120ms 节奏逐帧 EC 40 直控写入（每包读 HID 应答），与板载灯同步。")
                                .font(.system(size: 10)).foregroundColor(Pal.text2).lineSpacing(4)
                        }
                        .padding(14).rogCard()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
        }
        .onAppear { brightnessDraft = aura.brightness }
        .onChange(of: aura.brightness) { v in
            if abs(v - brightnessDraft) > 0.5 { brightnessDraft = v }
        }
    }

    private func effectIcon(_ e: AuraEffect) -> String {
        switch e {
        case .off: return "power"
        case .static: return "circle.fill"
        case .breathing: return "circle.circle"
        case .flashing: return "bolt"
        case .spectrumCycle: return "sparkles"
        case .rainbow: return "rays"
        case .spectrumCycleBreathing: return "wind"
        case .chaseFade, .spectrumCycleChaseFade: return "ellipsis"
        case .chase, .spectrumCycleChase: return "arrow.right.circle"
        case .spectrumCycleWave: return "waveform"
        case .chaseRainbowPulse: return "heart"
        case .starryNight: return "star"
        case .rain: return "cloud.rain.fill"
        case .music: return "music.note"
        case .direct: return "paintbrush"
        }
    }
}

/// 未接入的主板接口折叠区：类似网络接口，只展开已接入接口，其余折叠在此
private struct AuraUnusedZonesDisclosure: View {
    @ObservedObject var aura: AuraModel
    let accent: Color
    @State private var expanded = false

    private var unused: [AuraZone] {
        AuraZone.usbZones.filter { !aura.isZoneConnected($0) }
    }

    private var used: [AuraZone] {
        AuraZone.usbZones.filter { $0 != .mainboard && aura.isZoneConnected($0) }
    }

    var body: some View {
        if !unused.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(Pal.text3)
                        Image(systemName: "plug").font(.system(size: 12)).foregroundColor(Pal.text3)
                        Text("未接入接口（\(unused.count)）")
                            .font(.system(size: 11, weight: .medium)).foregroundColor(Pal.text2)
                        Spacer()
                        Text("接灯后点开标记").font(.system(size: 9.5)).foregroundColor(Pal.text3)
                    }
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)

                if expanded {
                    VStack(alignment: .leading, spacing: 0) {
                    Divider().background(Pal.border.opacity(0.4))
                    ForEach(unused) { zone in
                        HStack(spacing: 8) {
                            Image(systemName: zone.icon).font(.system(size: 12)).foregroundColor(Pal.text3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(zone.title).font(.system(size: 11, weight: .medium))
                                Text(zone.subtitle).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                            }
                            Spacer()
                            Button("标记已接入") { aura.setZoneConnected(zone, true) }
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Pal.card2).foregroundColor(accent)
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(Pal.border, lineWidth: 1))
                                .cornerRadius(6).buttonStyle(.plain)
                        }
                        .padding(.horizontal, 13).padding(.vertical, 7)
                    }
                    if !used.isEmpty {
                        Divider().background(Pal.border.opacity(0.4))
                        ForEach(used) { zone in
                            HStack(spacing: 8) {
                                Image(systemName: zone.icon).font(.system(size: 12)).foregroundColor(accent)
                                Text(zone.title).font(.system(size: 11, weight: .medium))
                                Spacer()
                                Button("已接入 ✓") { aura.setZoneConnected(zone, false) }
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(accent.opacity(0.15)).foregroundColor(accent)
                                    .overlay(RoundedRectangle(cornerRadius: 6)
                                        .stroke(accent.opacity(0.5), lineWidth: 1))
                                    .cornerRadius(6).buttonStyle(.plain)
                            }
                            .padding(.horizontal, 13).padding(.vertical, 7)
                        }
                    }
                    }
                    .padding(.bottom, 6)
                }
            }
            .rogCard()
        }
    }
}

private struct AuraZoneCard: View {
    @ObservedObject var aura: AuraModel
    let zone: AuraZone
    let accent: Color
    @State private var brightnessDraft: Double = 30

    private let swatches: [CommandColor] = [
        .white, .red, .orange, .yellow, .green, .cyan, .blue, .purple, .magenta, .gold
    ]

    var body: some View {
        let cfg = aura.config(for: zone)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(cfg.on ? accent.opacity(0.14) : Pal.card2).frame(width: 34, height: 34)
                    Image(systemName: zone.icon).font(.system(size: 15))
                        .foregroundColor(cfg.on ? accent : Pal.text3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(zone.title).font(.system(size: 12.5, weight: .bold))
                    Text(zone.subtitle).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                }
                Spacer()
                Button("直控") { aura.applyDirectColor(zone: zone) }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Pal.card2)
                    .foregroundColor(aura.busy ? Pal.text3 : accent)
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(Pal.border, lineWidth: 1))
                    .cornerRadius(6).buttonStyle(.plain)
                    .disabled(aura.busy)
                Button(cfg.on ? "已开" : "已关") { aura.togglePower(zone: zone) }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(cfg.on ? accent.opacity(0.2) : Pal.card2)
                    .foregroundColor(cfg.on ? accent : Pal.text3)
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(cfg.on ? accent.opacity(0.6) : Pal.border, lineWidth: 1))
                    .cornerRadius(6).buttonStyle(.plain)
            }
            HStack {
                Text("灯效").font(.system(size: 10.5)).foregroundColor(Pal.text2)
                Spacer()
                Picker("", selection: Binding(
                    get: { cfg.auraEffect },
                    set: { aura.setEffect($0, zone: zone) }
                )) {
                    ForEach(AuraEffect.effects, id: \.self) { Text($0.name).tag($0) }
                }
                .labelsHidden().frame(width: 176)
            }
            HStack(spacing: 6) {
                ForEach(swatches, id: \.hexString) { c in
                    Button { aura.setColor(c, zone: zone) } label: {
                        Circle()
                            .fill(Color(red: Double(c.r)/255, green: Double(c.g)/255, blue: Double(c.b)/255))
                            .frame(width: 17, height: 17)
                            .overlay(Circle().stroke(cfg.commandColor == c ? Pal.text : Pal.text.opacity(0.15),
                                                     lineWidth: cfg.commandColor == c ? 1.5 : 0.8))
                        .padding(2.5)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text(cfg.commandColor.hexString)
                    .font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
            }
            HStack(spacing: 8) {
                Text("亮度").font(.system(size: 10.5)).foregroundColor(Pal.text2)
                Slider(value: $brightnessDraft, in: 0...100, step: 1) { editing in
                    if !editing { aura.setBrightness(brightnessDraft, zone: zone) }
                }
                .accentColor(accent)
                Text(brightnessDraft.pctText)
                    .font(.system(size: 10, design: .monospaced)).frame(width: 34, alignment: .trailing)
            }
        }
        .padding(13).rogCard()
        .onAppear { brightnessDraft = cfg.brightness }
        .onChange(of: cfg.brightness) { newValue in brightnessDraft = newValue }
    }
}

// 内存灯效卡（SMBus ENE 控制器，每条内存独立 8 颗 LED）
private struct MemoryZoneCard: View {
    @ObservedObject var aura: AuraModel
    let accent: Color
    @State private var brightnessDraft: Double = 30

    private let swatches: [CommandColor] = [
        .white, .red, .orange, .yellow, .green, .cyan, .blue, .purple, .magenta, .gold
    ]
    // ENE 内存固件确认支持的灯效
    private let memoryEffects: [AuraEffect] = [
        .off, .static, .breathing, .flashing, .spectrumCycle, .rainbow
    ]

    var body: some View {
        let cfg = aura.config(for: .memory)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(cfg.on && aura.memory.driverAvailable ? accent.opacity(0.14) : Pal.card2)
                        .frame(width: 34, height: 34)
                    Image(systemName: AuraZone.memory.icon).font(.system(size: 15))
                        .foregroundColor(cfg.on && aura.memory.driverAvailable ? accent : Pal.text3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AuraZone.memory.title).font(.system(size: 12.5, weight: .bold))
                    Text(aura.memory.subtitleText).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                }
                Spacer()
                if aura.memory.driverAvailable {
                    Text(aura.memory.lastStatus).font(.system(size: 8.5, design: .monospaced))
                        .foregroundColor(Pal.green)
                } else {
                    Text(aura.memory.lastStatus).font(.system(size: 8.5, design: .monospaced))
                        .foregroundColor(Pal.amber)
                }
                Button("直控") { aura.applyDirectColor(zone: .memory) }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Pal.card2)
                    .foregroundColor(aura.memory.driverAvailable ? accent : Pal.text3)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Pal.border, lineWidth: 1))
                    .cornerRadius(6).buttonStyle(.plain)
                    .disabled(!aura.memory.driverAvailable)
                Button(cfg.on ? "已开" : "已关") { aura.togglePower(zone: .memory) }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(cfg.on ? accent.opacity(0.2) : Pal.card2)
                    .foregroundColor(cfg.on ? accent : Pal.text3)
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(cfg.on ? accent.opacity(0.6) : Pal.border, lineWidth: 1))
                    .cornerRadius(6).buttonStyle(.plain)
                    .disabled(!aura.memory.driverAvailable)
            }
            // 每条内存状态行
            ForEach(aura.memory.sticks) { stick in
                HStack(spacing: 8) {
                    Circle().fill(Pal.green).frame(width: 5, height: 5)
                    Text(String(format: "SMBus 0x%02X", stick.address))
                        .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                    Text(stick.name).font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text3)
                    Spacer()
                    Text("\(stick.ledCount) LED")
                        .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                    Text(stick.direct ? "直控" : "灯效 \(stick.mode)")
                        .font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.cyan)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Pal.card2).cornerRadius(4)
                }
            }
            HStack {
                Text("灯效").font(.system(size: 10.5)).foregroundColor(Pal.text2)
                Spacer()
                Picker("", selection: Binding(
                    get: { cfg.auraEffect },
                    set: { aura.setEffect($0, zone: .memory) }
                )) {
                    ForEach(memoryEffects, id: \.self) { Text($0.name).tag($0) }
                }
                .labelsHidden().frame(width: 176)
                .disabled(!aura.memory.driverAvailable)
            }
            HStack(spacing: 6) {
                ForEach(swatches, id: \.hexString) { c in
                    Button { aura.setColor(c, zone: .memory) } label: {
                        Circle()
                            .fill(Color(red: Double(c.r)/255, green: Double(c.g)/255, blue: Double(c.b)/255))
                            .frame(width: 17, height: 17)
                            .overlay(Circle().stroke(cfg.commandColor == c ? Pal.text : Pal.text.opacity(0.15),
                                                     lineWidth: cfg.commandColor == c ? 1.5 : 0.8))
                        .padding(2.5)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text(cfg.commandColor.hexString)
                    .font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
            }
            HStack(spacing: 8) {
                Text("亮度").font(.system(size: 10.5)).foregroundColor(Pal.text2)
                Slider(value: $brightnessDraft, in: 0...100, step: 1) { editing in
                    if !editing { aura.setBrightness(brightnessDraft, zone: .memory) }
                }
                .accentColor(accent)
                .disabled(!aura.memory.driverAvailable)
                Text(brightnessDraft.pctText)
                    .font(.system(size: 10, design: .monospaced)).frame(width: 34, alignment: .trailing)
            }
        }
        .padding(13).rogCard()
        .onAppear {
            brightnessDraft = cfg.brightness
            if !aura.memory.probed { aura.memory.refresh() }
        }
        .onChange(of: cfg.brightness) { newValue in brightnessDraft = newValue }
    }
}

private extension MemoryLightingModel {
    var subtitleText: String {
        if !probed { return "SMBUS · 检测中…" }
        if sticks.isEmpty { return "SMBUS · AURASMBUS KEXT" }
        return "SMBUS · \(sticks.count) 条内存 · \(sticks.map { String(format: "0x%02X", $0.address) }.joined(separator: " / "))"
    }
}

enum DeviceCategory: String, CaseIterable, Identifiable {
    case displays = "显示器", storage = "存储", pcie = "PCIe", audio = "音频", network = "网络"
    case bluetooth = "蓝牙", usb = "USB", sensors = "传感器", thunderbolt = "雷电"
    /// 仅用于 `--shot` 快照指定初始子板块
    static var snapshotInitial: DeviceCategory? = nil
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .displays: return "display"
        case .storage: return "internaldrive"
        case .pcie: return "cpu"
        case .audio: return "speaker.wave.2"
        case .network: return "network"
        case .bluetooth: return "wave.3.right"
        case .usb: return "cable.connector"
        case .sensors: return "thermometer"
        case .thunderbolt: return "bolt.fill"
        }
    }
}

struct DevicesView: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var category: DeviceCategory = DeviceCategory.snapshotInitial ?? .displays

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                PageHeader(title: "设备", subtitle: "CONNECTED HARDWARE", accent: accent)
                HStack(alignment: .top, spacing: 14) {
                    // 左侧分类导航（子板块）
                    VStack(spacing: 3) {
                        ForEach(DeviceCategory.allCases) { cat in
                            Button {
                                category = cat
                            } label: {
                                HStack(spacing: 10) {
                                    Group {
                                        if cat == .bluetooth {
                                            BluetoothGlyph(color: category == cat ? accent : Pal.text2)
                                                .frame(width: 18, height: 18)
                                        } else {
                                            Image(systemName: cat.icon)
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundColor(category == cat ? accent : Pal.text2)
                                        }
                                    }
                                    .frame(width: 22)
                                    Text(cat.rawValue)
                                        .font(.system(size: 12, weight: category == cat ? .semibold : .regular))
                                        .foregroundColor(category == cat ? Pal.text : Pal.text2)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(category == cat ? accent.opacity(0.14) : Color.clear)
                                .overlay(alignment: .leading) {
                                    if category == cat { Rectangle().fill(accent).frame(width: 3) }
                                }
                                .cornerRadius(7)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(width: 170)
                    .padding(10).rogCard()

                    // 右侧子板块内容
                    ScrollView(showsIndicators: false) {
                        Group {
                            switch category {
                            case .displays: DisplaySubSection(telemetry: telemetry, accent: accent)
                            case .storage: StorageSubSection(telemetry: telemetry, accent: accent)
                            case .pcie: PCIeSubSection(accent: accent)
                            case .audio: AudioSubSection(telemetry: telemetry, accent: accent)
                            case .network: NetworkSubSection(telemetry: telemetry, accent: accent)
                            case .bluetooth: BluetoothSubSection(accent: accent)
                            case .usb: USBSubSection(telemetry: telemetry, accent: accent)
                            case .sensors: SensorSubSection(telemetry: telemetry, accent: accent)
                            case .thunderbolt: ThunderboltSubSection(accent: accent)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
        }
    }
}

struct SubHeader: View {
    let title: String
    let subtitle: String
    let accent: Color
    var body: some View {
        HStack {
            Text(title).font(.system(size: 14, weight: .bold))
            Text(subtitle).font(.system(size: 9, weight: .semibold)).foregroundColor(Pal.text3).tracking(1)
            Spacer()
        }
    }
}

private struct DevRow: View {
    let icon: String
    let title: String
    var subtitle: String = ""
    var detail: String = ""
    var badges: [String] = []
    let accent: Color
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Pal.card2).frame(width: 38, height: 38)
                Image(systemName: icon).font(.system(size: 15)).foregroundColor(accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2)
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 9.5)).foregroundColor(Pal.text3)
                }
            }
            Spacer()
            ForEach(badges, id: \.self) { Badge($0, accent: Pal.cyan) }
        }
        .padding(12).rogCard()
    }
}

// 显示器子板块（显示内容）
private struct DisplaySubSection: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        let p = telemetry.profile
        VStack(alignment: .leading, spacing: 10) {
            SubHeader(title: "显示器", subtitle: "DISPLAYS · 显示内容", accent: accent)
            DevRow(icon: "rectangle.fill", title: p.gpu,
                   subtitle: "图形处理器 · \(p.vramTotalGB.oneText) GB · Metal 3", badges: ["GPU"], accent: accent)
            DevRow(icon: "display", title: p.display,
                   subtitle: "主显示器 · 分辨率与刷新率",
                   detail: p.displayUI.isEmpty ? "" : "HiDPI \(p.displayUI)",
                   badges: [], accent: accent)
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.system(size: 10)).foregroundColor(Pal.text3)
                Text("分辨率与刷新率由系统实时探测；黑苹果下部分显示器型号读不到属正常。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }.padding(.horizontal, 4)
        }
    }
}

private struct StorageSubSection: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("存储").font(.system(size: 14, weight: .bold))
                Text("STORAGE VOLUMES").font(.system(size: 9, weight: .semibold)).foregroundColor(Pal.text3).tracking(1)
                Spacer()
                Text(volumesStatusText(telemetry)).font(.system(size: 9.5)).foregroundColor(Pal.text3)
                Button { telemetry.refreshVolumes() } label: {
                    HStack(spacing: 4) {
                        if telemetry.volumesLoading {
                            ProgressView().controlSize(.mini).scaleEffect(0.6)
                        } else {
                            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                        }
                        Text(telemetry.volumesLoading ? "读取中…" : "读取硬盘").font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundColor(accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(accent.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(accent.opacity(0.45), lineWidth: 1))
                    .cornerRadius(7)
                }.buttonStyle(.plain).disabled(telemetry.volumesLoading)
            }
            if telemetry.volumes.isEmpty {
                EmptyHint(text: "未检测到已挂载卷")
            } else {
                ForEach(telemetry.volumes) { v in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8).fill(v.isRemovable ? accent.opacity(0.14) : Pal.card2).frame(width: 38, height: 38)
                            Image(systemName: v.isRemovable ? "externaldrive" : "internaldrive").font(.system(size: 15)).foregroundColor(v.isRemovable ? accent : Pal.text2)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(v.name).font(.system(size: 12, weight: .semibold))
                            Text("\(v.mountPoint) · \(v.fileSystem)").font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text3)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.0f GB / %.0f GB", v.usedGB, v.totalGB)).font(.system(size: 10, design: .monospaced))
                            ProgressBar(value: v.percent / 100, color: v.percent > 85 ? Pal.red : accent, height: 3).frame(width: 90)
                        }
                    }.padding(12).rogCard()
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.system(size: 10)).foregroundColor(Pal.text3)
                Text("打开本板块时读取一次，之后静默；点「读取硬盘」或插拔硬盘时才会重新读取。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }.padding(.horizontal, 4).padding(.top, 2)
        }
        .onAppear { telemetry.refreshVolumes() }
    }
}

private struct AudioSubSection: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var devices: [AudioDeviceInfo] = []
    @State private var loading = true
    var body: some View {
        let t = telemetry.current
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("音频").font(.system(size: 14, weight: .bold))
                Text("AUDIO · \(devices.count) 设备").font(.system(size: 9, weight: .semibold)).foregroundColor(Pal.text3).tracking(1)
                Spacer()
                Button {
                    reload()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .bold))
                        Text("刷新").font(.system(size: 10))
                    }.foregroundColor(accent).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            DevRow(icon: "speaker.wave.2.fill", title: t.volume.map { String(format: "系统输出音量 %.0f%%", $0) } ?? "音量 —",
                   subtitle: "CoreAudio 默认输出", badges: [], accent: accent)
            if devices.isEmpty {
                EmptyHint(text: loading ? "正在探测音频设备…" : "未检测到音频设备")
            } else {
                ForEach(devices.indices, id: \.self) { i in
                    let d = devices[i]
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(d.isDefaultOutput ? accent.opacity(0.16) : Pal.card2)
                                .frame(width: 38, height: 38)
                            Image(systemName: d.isInput ? "mic.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 15))
                                .foregroundColor(d.isDefaultOutput ? accent : Pal.text2)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(d.name).font(.system(size: 12, weight: .semibold))
                                if d.isDefaultOutput { Badge("默认输出", accent: accent) }
                                if d.isInput { Badge("输入", accent: Pal.cyan) }
                            }
                            Text("\(d.manufacturer) · \(d.transport) · \(d.sampleRate > 0 ? "\(d.sampleRate) Hz" : "—") · \(d.outputChannels > 0 ? "\(d.outputChannels) ch" : (d.inputChannels > 0 ? "\(d.inputChannels) ch 输入" : ""))")
                                .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                        }
                        Spacer()
                        if d.outputChannels > 0 && d.deviceID != 0 {
                            if d.isDefaultOutput {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundColor(Pal.green)
                                    Text("当前默认").font(.system(size: 9.5, weight: .semibold)).foregroundColor(Pal.green)
                                }
                            } else {
                                Button {
                                    switchDefault(d)
                                } label: {
                                    Text("设为默认")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(accent)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(accent.opacity(0.12))
                                        .cornerRadius(6)
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(accent.opacity(0.35), lineWidth: 0.7))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding(12).rogCard()
                }
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = TelemetryEngine.scanAudioDevices()
            DispatchQueue.main.async { devices = list; loading = false }
        }
    }

    private func switchDefault(_ d: AudioDeviceInfo) {
        guard TelemetryEngine.setDefaultOutputDevice(d.deviceID) else { return }
        let def = TelemetryEngine.currentDefaultOutputID()
        for j in devices.indices {
            devices[j].isDefaultOutput = (devices[j].deviceID != 0 && devices[j].deviceID == def)
        }
        telemetry.sample()
    }
}

private struct NetworkSubSection: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    @State private var details: [String: NetworkInterfaceInfo] = [:]
    @State private var loading = true
    var body: some View {
        let activeNets = telemetry.netInterfaces.filter { $0.isActive }
        VStack(alignment: .leading, spacing: 10) {
            SubHeader(title: "网络", subtitle: "NETWORK · \(activeNets.count) 接入", accent: accent)
            LatencyCard(accent: accent)
            WiFiSignalCard(accent: accent)
            if activeNets.isEmpty {
                EmptyHint(text: "无已接入的网络接口")
            } else {
                ForEach(activeNets) { iface in
                    let det = details[iface.name]
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: iface.kind == .wifi ? "wifi" : (iface.kind == .ethernet ? "network" : "bolt.horizontal"))
                                .font(.system(size: 14))
                                .foregroundColor(iface.kind == .wifi ? Pal.cyan : accent)
                            Text(iface.name).font(.system(size: 12, weight: .bold, design: .monospaced))
                            Text(iface.mediaLabel).font(.system(size: 9.5)).foregroundColor(Pal.text3)
                            Spacer()
                            if iface.isActive { Badge("已连接", accent: Pal.green) } else { Badge("未连接", accent: Pal.text3) }
                        }
                        NetFieldRow("IP 地址", iface.ip.isEmpty ? "—" : iface.ip)
                        NetFieldRow("硬件地址", iface.mac.isEmpty ? "—" : iface.mac)
                        NetFieldRow("连接速度", (det?.linkSpeed.isEmpty == false) ? det!.linkSpeed : (loading ? "加载中…" : "—"))
                        if let r = det?.router, !r.isEmpty { NetFieldRow("路由器", r) }
                        if iface.kind == .wifi, let det = det {
                            if !det.phyMode.isEmpty { NetFieldRow("PHY 模式", det.phyMode) }
                            if !det.channel.isEmpty { NetFieldRow("频道", det.channel) }
                            if !det.security.isEmpty { NetFieldRow("安全性", det.security) }
                            if !det.rssi.isEmpty { NetFieldRow("信号强度", "\(det.rssi) dBm") }
                            if !det.noise.isEmpty { NetFieldRow("噪声", "\(det.noise) dBm") }
                            if !det.linkRate.isEmpty { NetFieldRow("链路速率", "\(det.linkRate) Mbps") }
                        }
                        NetFieldRow("累计流量", String(format: "↓ %.2f GB · ↑ %.2f GB", iface.rxGB, iface.txGB))
                    }
                    .padding(12).rogCard()
                }
            }
        }
        .onAppear {
            telemetry.refreshNetInterfaces()
            DispatchQueue.global(qos: .userInitiated).async {
                let d = TelemetryEngine.scanNetworkDetails()
                DispatchQueue.main.async { details = d; loading = false }
            }
        }
    }
}

private struct NetFieldRow: View {
    let label: String
    let value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }
    var body: some View {
        HStack {
            Text(label).font(.system(size: 10)).foregroundColor(Pal.text3)
            Spacer()
            Text(value).font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2)
        }
    }
}

/// 蓝牙符文（按明哥提供的标准蓝牙符号图抠出的透明 PNG，模板渲染跟随主题色）。
private struct BluetoothGlyph: View {
    var color: Color = Color(red: 0.2, green: 0.48, blue: 0.93)

    private static let glyphImage: NSImage? = {
        guard let p = Bundle.main.path(forResource: "bluetooth-glyph", ofType: "png"),
              let img = NSImage(contentsOfFile: p) else { return nil }
        img.isTemplate = true
        return img
    }()

    var body: some View {
        if let img = Self.glyphImage {
            Image(nsImage: img)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .foregroundColor(color)
        } else {
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let cx = w / 2, cy = h / 2
                let s = min(w, h) * 0.32
                let top = CGPoint(x: cx, y: cy - s)
                let bot = CGPoint(x: cx, y: cy + s)
                let ru = CGPoint(x: cx + s * 0.62, y: cy - s * 0.5)
                let rd = CGPoint(x: cx + s * 0.62, y: cy + s * 0.5)
                let mid = CGPoint(x: cx, y: cy)
                let lw = max(1.5, min(w, h) * 0.11)
                var v = Path(); v.move(to: top); v.addLine(to: bot)
                ctx.stroke(v, with: .color(color), lineWidth: lw)
                var p = Path()
                p.move(to: top)
                p.addLine(to: ru)
                p.addLine(to: mid)
                p.addLine(to: rd)
                p.addLine(to: bot)
                ctx.stroke(p, with: .color(color), lineWidth: lw)
            }
        }
    }
}

private struct BluetoothSubSection: View {
    let accent: Color
    @State private var info: BluetoothInfo?
    @State private var loading = true
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("蓝牙").font(.system(size: 14, weight: .bold))
                Text("BLUETOOTH").font(.system(size: 9, weight: .semibold)).foregroundColor(Pal.text3).tracking(1)
                Spacer()
                Button {
                    reload()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9, weight: .bold))
                        Text("刷新").font(.system(size: 10))
                    }.foregroundColor(accent).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "gearshape").font(.system(size: 9, weight: .bold))
                        Text("蓝牙设置").font(.system(size: 10))
                    }.foregroundColor(Pal.text2).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.leading, 8)
            }
            if let info = info {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.14)).frame(width: 38, height: 38)
                        BluetoothGlyph(color: accent).frame(width: 20, height: 20)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("蓝牙控制器").font(.system(size: 12, weight: .semibold))
                            Badge(info.state.lowercased().contains("on") ? "已开启" : "关闭", accent: Pal.green)
                        }
                        Text("\(info.chipset.isEmpty ? "—" : info.chipset) · \(info.firmware.isEmpty ? "—" : info.firmware)")
                            .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                    }
                    Spacer()
                    Text(info.controllerAddress.isEmpty ? "" : info.controllerAddress)
                        .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                }.padding(12).rogCard()
                if !info.devices.isEmpty {
                    SubHeader(title: "我的设备", subtitle: "\(info.devices.count) 台", accent: accent).padding(.top, 2)
                    ForEach(info.devices.indices, id: \.self) { i in
                        let d = info.devices[i]
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8).fill(Pal.card2).frame(width: 38, height: 38)
                                Image(systemName: "headphones").font(.system(size: 15)).foregroundColor(Pal.text2)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.system(size: 12, weight: .semibold))
                                HStack(spacing: 5) {
                                    Text(d.connected ? "已连接" : "未连接")
                                        .font(.system(size: 9.5)).foregroundColor(d.connected ? Pal.green : Pal.text3)
                                    if !d.rssi.isEmpty {
                                        Text("· 信号 \(d.rssi) dBm").font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text3)
                                    }
                                }
                            }
                            Spacer()
                            Text("电量 —").font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
                        }.padding(12).rogCard()
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle").font(.system(size: 10)).foregroundColor(Pal.text3)
                        Text("macOS 未向第三方开放蓝牙外设电量接口，电量一栏显示为 —；信号强度来自系统蓝牙列表。")
                            .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                    }.padding(.horizontal, 4).padding(.top, 2)
                }
            } else {
                EmptyHint(text: loading ? "正在探测蓝牙…" : "未检测到蓝牙控制器")
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let i = TelemetryEngine.scanBluetoothInfo()
            DispatchQueue.main.async { info = i; loading = false }
        }
    }
}

private struct USBSubSection: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        USBTreeSubSection(accent: accent)
            .onAppear { telemetry.refreshDevices() }
    }
}

private struct SensorSubSection: View {
    @ObservedObject var telemetry: TelemetryEngine
    let accent: Color
    var body: some View {
        let t = telemetry.current
        VStack(alignment: .leading, spacing: 10) {
            SubHeader(title: "传感器", subtitle: "SENSORS · 实时", accent: accent)
            HStack(spacing: 10) {
                DevRow(icon: "thermometer.medium", title: "CPU 温度",
                       subtitle: t.cpuTemp.map { String(format: "%.0f °C", $0) } ?? "—", badges: [], accent: accent)
                DevRow(icon: "thermometer.medium", title: "GPU 温度",
                       subtitle: t.gpuTemp.map { String(format: "%.0f °C", $0) } ?? "—", badges: [], accent: accent)
            }
            // 散热：逐个风扇（转速 >3000 自动识别为水冷泵）
            if !t.fanRPMs.isEmpty {
                let pumpCount = t.fanRPMs.filter { $0 > 3000 }.count
                SubHeader(title: "散热风扇", subtitle: "COOLING · \(t.fanRPMs.count) 个\(pumpCount > 0 ? " · 含水冷泵" : "")", accent: accent).padding(.top, 4)
                ForEach(t.fanRPMs.indices, id: \.self) { i in
                    let isPump = t.fanRPMs[i] > 3000
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isPump ? Pal.cyan.opacity(0.16) : Pal.card2)
                                .frame(width: 38, height: 38)
                            Image(systemName: isPump ? "drop.fill" : "fanblades")
                                .font(.system(size: 15))
                                .foregroundColor(isPump ? Pal.cyan : accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(isPump ? "水冷泵" : "风扇 \(i + 1)").font(.system(size: 12, weight: .semibold))
                                if isPump { Badge("水冷", accent: Pal.cyan) }
                            }
                            Text(String(format: "%.0f RPM", t.fanRPMs[i]))
                                .font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                        }
                        Spacer()
                        ProgressBar(value: min(1.0, t.fanRPMs[i] / (isPump ? 6000.0 : 2000.0)), color: isPump ? Pal.cyan : accent, height: 4).frame(width: 80)
                    }.padding(12).rogCard()
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 10)).foregroundColor(Pal.green)
                Text("数据源：\(t.sensorSource)").font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }.padding(.horizontal, 4)
        }
    }
}

private struct ThunderboltSubSection: View {
    let accent: Color
    @State private var info: ThunderboltInfo?
    @State private var scanned = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SubHeader(title: "雷电 / USB4", subtitle: "THUNDERBOLT", accent: accent)
            if let info = info {
                DevRow(icon: "bolt.fill", title: "\(info.vendor) · \(info.deviceName.isEmpty ? "雷电控制器" : info.deviceName)",
                       subtitle: "雷电/USB4 控制器已加载",
                       badges: ["\(info.portCount) 端口", info.speed], accent: accent)
                DevRow(icon: info.hasDevice ? "cable.connector" : "powerplug",
                       title: info.hasDevice ? "外设已接入" : "无外设接入",
                       subtitle: info.hasDevice ? "端口状态：设备已连接" : "端口状态：全部空闲，等待接入雷电外设",
                       badges: [], accent: accent)
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").font(.system(size: 10)).foregroundColor(Pal.text3)
                    Text("控制器由 macOS 原生 IOThunderboltFamily 驱动；黑苹果下无需额外注入即可识别。")
                        .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                }.padding(.horizontal, 4)
            } else if scanned {
                DevRow(icon: "bolt.slash", title: "未检测到雷电 / USB4 控制器",
                       subtitle: "本机没有雷电总线（或控制器未加载），雷电页无可用设备",
                       badges: ["无设备"], accent: accent)
            } else {
                EmptyHint(text: "正在探测雷电/USB4 控制器…")
            }
        }
        .onAppear {
            info = TelemetryEngine.scanThunderboltInfo()
            scanned = true
        }
    }
}

struct EmptyHint: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.dashed").font(.system(size: 11)).foregroundColor(Pal.text3)
            Text(text).font(.system(size: 10.5)).foregroundColor(Pal.text3)
        }.padding(16).rogCard()
    }
}

struct Badge: View {
    let text: String
    let accent: Color
    init(_ text: String, accent: Color) { self.text = text; self.accent = accent }
    var body: some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundColor(accent)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(accent.opacity(0.14)).cornerRadius(4)
    }
}

// MARK: - Settings page

private struct SettingsView: View {
    @ObservedObject var telemetry: TelemetryEngine
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AccentTheme.storageKey) private var accentKey = AccentTheme.rog.rawValue
    @AppStorage("ArmouryMac.compactSidebar") private var compact = false

    private var accent: Color { AccentTheme.color(accentKey) }

    var body: some View {
        let p = telemetry.profile
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                PageHeader(title: "设置", subtitle: "PREFERENCES", accent: accent)
                VStack(alignment: .leading, spacing: 12) {
                    Text("主题色").font(.system(size: 13, weight: .bold))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(AccentTheme.allCases) { t in
                            let c = t.color
                            Button {
                                accentKey = t.rawValue
                            } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(c).frame(width: 12, height: 12)
                                    Text(t.title).font(.system(size: 11))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 8).padding(.vertical, 8)
                                .background(accentKey == t.rawValue ? c.opacity(0.14) : Pal.card2)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(accentKey == t.rawValue ? c : Pal.border, lineWidth: 1))
                                .cornerRadius(8)
                            }.buttonStyle(.plain)
                        }
                    }
                    Toggle("收起侧边栏", isOn: $compact).font(.system(size: 12))
                    Text("更多偏好（开机自启、采样间隔、温度提醒、灯效恢复）在菜单栏 ⌘, 打开的设置窗口中。")
                        .font(.system(size: 10)).foregroundColor(Pal.text3)
                }
                .padding(16).rogCard()

                // 关于本机（参考 macOS 系统信息，不含序列号 / 硬件 UUID / 预置 UUID）
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "desktopcomputer").font(.system(size: 14)).foregroundColor(accent)
                        Text("关于本机").font(.system(size: 13, weight: .bold))
                        Spacer()
                        Text(p.boardName).font(.system(size: 10, weight: .semibold)).foregroundColor(accent)
                    }
                    Divider().background(Pal.border.opacity(0.4))
                    Group {
                        InfoLine("型号名称", BoardProfile.hostInfo().name)
                        InfoLine("型号标识符", p.modelIdentifier)
                        InfoLine("主板", p.boardName)
                        InfoLine("芯片组", p.chipset)
                        InfoLine("处理器名称", p.cpu)
                        InfoLine("处理器速度", p.cpuSpeedGHz)
                        InfoLine("核心 / 线程", "\(p.cores) / \(p.threads)")
                        InfoLine("L2 缓存", p.l2Cache)
                        InfoLine("L3 缓存", p.l3Cache)
                        InfoLine("内存", "\(p.memoryTotalGB.oneText) GB · \(p.memorySpeed)")
                        InfoLine("图形卡", "\(p.gpu) · \(p.vramTotalGB.oneText) GB")
                        InfoLine("显示器", p.display)
                    }
                    Divider().background(Pal.border.opacity(0.4))
                    Group {
                        InfoLine("系统版本", "macOS \(p.macOS) (\(p.build))")
                        InfoLine("内核", p.kernel)
                        InfoLine("系统固件", p.firmwareVersion)
                        InfoLine("OS Loader", p.osLoader)
                        InfoLine("引导模式", p.bootMode)
                        InfoLine("传感器", telemetry.current.sensorSource)
                    }
                    if !p.productURL.isEmpty {
                        Divider().background(Pal.border.opacity(0.4))
                        Link(destination: URL(string: p.productURL) ?? URL(string: "https://www.asus.com/motherboards/")!) {
                            HStack(spacing: 6) {
                                Image(systemName: "safari").font(.system(size: 11)).foregroundColor(accent)
                                Text("查看主板产品官网").font(.system(size: 10.5, weight: .medium)).foregroundColor(accent)
                                Spacer()
                                Image(systemName: "arrow.up.right.square").font(.system(size: 10)).foregroundColor(Pal.text3)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                .padding(16).rogCard()

                Button("关闭") { dismiss() }.font(.system(size: 11)).foregroundColor(Pal.text2).buttonStyle(.plain)
            }
            .padding(24)
        }
    }
}

private struct InfoLine: View {
    let k: String
    let v: String
    init(_ k: String, _ v: String) { self.k = k; self.v = v }
    var body: some View {
        HStack {
            Text(k).font(.system(size: 10.5)).foregroundColor(Pal.text2).frame(width: 84, alignment: .leading)
            Text(v).font(.system(size: 10.5, design: .monospaced))
            Spacer()
        }.padding(.vertical, 3)
    }
}
