import Foundation
import Darwin
import IOKit
import IOKit.ps
import AppKit
import CoreGraphics
import CoreAudio
import SystemConfiguration

// MARK: - Native sensors (VKForFusion/Sensors.m, verified on this Hackintosh)

@_silgen_name("vk_sensors_init") private func vk_sensors_init() -> Int32
@_silgen_name("vk_smc_read") private func vk_smc_read(_ key: UnsafePointer<CChar>) -> Double
@_silgen_name("vk_cpu_temp_any") private func vk_cpu_temp_any() -> Double
@_silgen_name("vk_gpu_temp_any") private func vk_gpu_temp_any() -> Double
@_silgen_name("vk_fan_any") private func vk_fan_any() -> Double
@_silgen_name("vk_fan_all") private func vk_fan_all(_ out: UnsafeMutablePointer<Double>, _ max: Int32) -> Int32
@_silgen_name("vk_gpu_info") private func vk_gpu_info(_ name: UnsafeMutablePointer<CChar>, _ len: Int32, _ vramTotalGB: UnsafeMutablePointer<Double>)
@_silgen_name("vk_gpu_stat") private func vk_gpu_stat(_ field: UnsafePointer<CChar>) -> Double
@_silgen_name("vk_net_bps") private func vk_net_bps(_ down: UnsafeMutablePointer<Double>, _ up: UnsafeMutablePointer<Double>)
@_silgen_name("vk_disk_used_fraction") private func vk_disk_used_fraction() -> Double
@_silgen_name("vk_output_volume") private func vk_output_volume() -> Double

// MARK: - Static machine profile

struct HardwareProfile {
    var model: String = "Mac"
    var cpu: String = "CPU"
    var cpuShort: String = "CPU"
    var gpu: String = "GPU"
    var vramTotalGB: Double = 0
    var memoryTotalGB: Double = 0
    var memorySpeed: String = "—"
    var cores: Int = 0
    var threads: Int = 0
    var baseGHz: Double = 0
    var maxGHz: Double = 0
    var macOS: String = ""
    var build: String = ""
    var kernel: String = ""
    var diskTotalGB: Double = 0
    var display: String = "—"
    var displayUI: String = ""           // UI Looks like 逻辑分辨率（HiDPI 缩放），如 "3008 x 1692 @ 160.00Hz"
    var bootloader: String = "OpenCore"
    // —— 关于本机：主板 / 固件 / 缓存 等（参考 macOS 系统信息，不含序列号/UUID）——
    var boardName: String = "—"          // 真实主板名（BoardProfile 档案，黑苹果 DMI 读不到时用档案/探测）
    var chipset: String = "—"            // 芯片组系列（PCH 设备 ID 探测）
    var productURL: String = ""          // 主板产品官网（动态，按型号/系列）
    var modelIdentifier: String = ""     // 型号标识符（如 MacPro7,1）
    var cpuSpeedGHz: String = "—"        // 处理器速度
    var l2Cache: String = "—"            // L2 缓存
    var l3Cache: String = "—"            // L3 缓存
    var firmwareVersion: String = "—"    // 系统固件版本
    var osLoader: String = "—"           // OS Loader 版本
    var bootMode: String = "—"           // 引导模式（UEFI/OpenCore）

    static func load() -> HardwareProfile {
        var p = HardwareProfile()
        p.model = sysctlString("hw.model") ?? "Mac"
        p.modelIdentifier = p.model
        p.cpu = sysctlString("machdep.cpu.brand_string") ?? "CPU"
        p.cpuShort = p.cpu
            .replacingOccurrences(of: "12th Gen Intel(R) Core(TM) ", with: "")
            .replacingOccurrences(of: "13th Gen Intel(R) Core(TM) ", with: "")
            .replacingOccurrences(of: "14th Gen Intel(R) Core(TM) ", with: "")
            .replacingOccurrences(of: "Intel(R) Core(TM) ", with: "")
        p.cores = Int(sysctlInt("hw.physicalcpu") ?? 0)
        p.threads = Int(sysctlInt("hw.logicalcpu") ?? 0)
        p.baseGHz = (Double(sysctlInt("hw.cpufrequency") ?? 0) / 1_000_000_000).rounded(to: 2)
        p.maxGHz = (Double(sysctlInt("hw.cpufrequency_max") ?? 0) / 1_000_000_000).rounded(to: 2)
        p.memoryTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

        let ver = NSDictionary(contentsOfFile: "/System/Library/CoreServices/SystemVersion.plist")
        p.macOS = ver?["ProductVersion"] as? String ?? "macOS"
        p.build = ver?["ProductBuildVersion"] as? String ?? ""
        p.kernel = sysctlString("kern.osrelease") ?? ""

        // 主板档案：真实主板名 / 芯片组 / 官网（黑苹果 DMI 读不到，用档案库 + PCH 探测补全）
        let board = BoardProfile.load()
        p.boardName = board.isKnown ? board.boardName : (board.chipset != "—" ? "\(board.hostName) · \(board.chipset)" : board.hostName)
        p.chipset = board.chipset
        p.productURL = board.entry.productURL
        p.bootMode = "OpenCore · UEFI"

        // 解析 system_profiler SPHardwareDataType：处理器速度 / 缓存 / 固件 / OS Loader
        if let out = run("/usr/sbin/system_profiler", ["SPHardwareDataType"]) {
            p.cpuSpeedGHz = field(out, "Processor Speed") ?? "—"
            p.l2Cache = field(out, "L2 Cache") ?? "—"
            p.l3Cache = field(out, "L3 Cache") ?? "—"
            p.firmwareVersion = field(out, "System Firmware Version") ?? "—"
            p.osLoader = field(out, "OS Loader Version") ?? "—"
        }

        var gpuBuf = [CChar](repeating: 0, count: 128)
        var vram: Double = -1
        gpuBuf.withUnsafeMutableBufferPointer { buf in
            vk_gpu_info(buf.baseAddress!, Int32(buf.count), &vram)
        }
        p.gpu = String(cString: gpuBuf)
        if p.gpu.isEmpty { p.gpu = "GPU" }
        p.vramTotalGB = vram > 0 ? vram : 0

        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
           let size = attrs[.systemSize] as? NSNumber {
            p.diskTotalGB = size.doubleValue / 1_073_741_824
        }
        p.memorySpeed = probeMemorySpeed()
        let d = currentDisplay()
        p.display = d.physical
        p.displayUI = d.ui
        return p
    }

    private static func probeMemorySpeed() -> String {
        guard let out = run("/usr/sbin/system_profiler", ["SPMemoryDataType"]) else { return "—" }
        for line in out.split(separator: "\n") {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("Speed: ") {
                let v = String(s.dropFirst(7))
                if v.contains("MHz") { return v }
            }
        }
        return "—"
    }

    /// 返回主显示器信息：(物理分辨率 @ 刷新率, HiDPI 逻辑分辨率 @ 刷新率)
    static func currentDisplay() -> (physical: String, ui: String) {
        // 优先走 CoreGraphics：直接取主显示器当前模式，物理分辨率 + 实际刷新率，避免多显示器时串到别的屏幕。
        if let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()) {
            let w = mode.pixelWidth > 0 ? mode.pixelWidth : mode.width
            let h = mode.pixelHeight > 0 ? mode.pixelHeight : mode.height
            let hz = mode.refreshRate
            let hasHz = hz.isFinite && hz >= 1
            let physical = hasHz ? "\(w) x \(h) @ \(String(format: "%.0f", hz))Hz" : "\(w) x \(h)"
            // UI Looks like：HiDPI 缩放下的逻辑分辨率（点尺寸），与系统信息保持两位小数格式
            var ui = ""
            if mode.width > 0, mode.height > 0, (mode.width != w || mode.height != h) {
                ui = hasHz
                    ? "\(mode.width) x \(mode.height) @ \(String(format: "%.2f", hz))Hz"
                    : "\(mode.width) x \(mode.height)"
            }
            return (physical, ui)
        }
        // 兜底：解析 system_profiler，只取标了 Main Display: Yes 的那块屏幕。
        guard let out = run("/usr/sbin/system_profiler", ["SPDisplaysDataType"]) else { return ("—", "") }
        var curRes = ""
        var lastRes = ""
        var lastLooks = ""
        var mainRes = ""
        var mainLooks = ""
        for line in out.split(separator: "\n") {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("Resolution: ") { curRes = String(s.dropFirst(12)); lastRes = curRes }
            if s.hasPrefix("UI Looks like: ") { lastLooks = String(s.dropFirst(15)) }
            if s.hasPrefix("Main Display: Yes"), mainLooks.isEmpty {
                mainLooks = lastLooks
                mainRes = curRes
            }
        }
        let physical = mainRes.isEmpty ? lastRes : mainRes
        let looks = mainLooks.isEmpty ? lastLooks : mainLooks
        if physical.isEmpty {
            return (looks.isEmpty ? "—" : looks, "")
        }
        return (physical, looks == physical ? "" : looks)
    }

    /// 解析 system_profiler 输出中 "Key: Value" 形式的字段值（支持 Key 带括号，如 "L2 Cache (per Core)"）。
    private static func field(_ output: String, _ key: String) -> String? {
        for line in output.split(separator: "\n") {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix(key), let idx = s.firstIndex(of: ":") {
                let v = s[s.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
        }
        return nil
    }

    private static func run(_ path: String, _ args: [String]) -> String? {
        let task = Process()
        task.launchPath = path
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        try? task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Live telemetry

struct Telemetry {
    var cpuUsage: Double = 0
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var perCore: [Double] = []
    var cpuGHz: Double? = nil
    var cpuTemp: Double? = nil
    var cpuPower: Double? = nil
    var boardTemp: Double? = nil        // 主板 / 系统温度（SMC 提供时）
    var waterTemp: Double? = nil        // 水冷水温（SMC 提供时）

    var gpuUsage: Double? = nil
    var gpuTemp: Double? = nil
    var gpuPower: Double? = nil
    var gpuFanRPM: Double? = nil
    var gpuVRAMUsedGB: Double? = nil

    var fanRPMs: [Double] = []          // SMCSuperIO / AppleSMC fans
    var sensorSource: String = "AppleSMC / SMCSuperIO"

    var memoryUsedGB: Double = 0
    var memoryAppGB: Double = 0
    var memoryWiredGB: Double = 0
    var memoryCompressedGB: Double = 0
    var memoryCachedGB: Double = 0
    var memorySwapUsedGB: Double = 0
    var memorySwapTotalGB: Double = 0
    var memoryPressure: Double = 0

    var diskUsedGB: Double = 0
    var diskPercent: Double = 0
    var netDownMBps: Double = 0
    var netUpMBps: Double = 0
    var volume: Double? = nil
    var loadAverage: Double = 0
    var uptime: TimeInterval = 0

    /// 开机时长简写：8小时21分 / 2天3小时 / 15分钟
    var uptimeText: String {
        let total = max(0, Int(uptime))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 { return hours > 0 ? "\(days)天\(hours)小时" : "\(days)天" }
        if hours > 0 { return mins > 0 ? "\(hours)小时\(mins)分" : "\(hours)小时" }
        return "\(mins)分钟"
    }
}

/// 开机时长（含睡眠时间），与系统信息「启动后的时间长度」一致。
/// 注意不能用 ProcessInfo.systemUptime：它不含睡眠时段，会比系统信息少。
func bootUptime() -> TimeInterval {
    var tv = timeval()
    var size = MemoryLayout<timeval>.size
    var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
    guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else {
        return ProcessInfo.processInfo.systemUptime
    }
    let boot = Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    return max(0, Date().timeIntervalSince1970 - boot)
}

struct USBDeviceInfo: Identifiable, Hashable {
    var id: String { "\(vendorID):\(productID):\(name)" }
    var name: String
    var vendor: String
    var vendorID: Int
    var productID: Int
    var hexVID: String { String(format: "0x%04X", vendorID) }
    var hexPID: String { String(format: "0x%04X", productID) }
}

enum NetKind: String, Hashable { case wifi, ethernet, thunderbolt, other }

struct NetworkInterfaceInfo: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var ip: String
    var mac: String
    var rxBytes: UInt64
    var txBytes: UInt64
    var isUp: Bool
    var isActive: Bool
    var kind: NetKind = .other
    var mediaLabel: String = ""    // Wi-Fi / 以太网 / 雷雳 等
    var router: String = ""
    var linkSpeed: String = ""     // Media Subtype (2500Base-T / Auto Select)
    var rssi: String = ""          // Wi-Fi 信号强度
    var noise: String = ""         // Wi-Fi 噪声
    var channel: String = ""       // Wi-Fi 频道
    var phyMode: String = ""       // 802.11ax 等
    var linkRate: String = ""      // 链路速率 Mbps
    var security: String = ""      // WPA2 等
    var rxGB: Double { Double(rxBytes) / 1_073_741_824 }
    var txGB: Double { Double(txBytes) / 1_073_741_824 }
}

struct VolumeInfo: Identifiable, Hashable {
    var id: String { mountPoint }
    var name: String
    var mountPoint: String
    var fileSystem: String
    var totalGB: Double
    var usedGB: Double
    var freeGB: Double
    var percent: Double
    var isRemovable: Bool
}

// MARK: - Engine

/// CoreGraphics 显示配置变化回调：切换分辨率 / 刷新率、插拔或镜像显示器时触发。
private func armouryDisplayReconfigCallback(_ display: CGDirectDisplayID,
                                           _ flags: CGDisplayChangeSummaryFlags,
                                           _ userInfo: UnsafeMutableRawPointer?) {
    // begin 阶段新模式尚未生效，只处理配置完成 / 屏幕增删 / 桌面布局变化
    if flags.contains(.beginConfigurationFlag) { return }
    let relevant: CGDisplayChangeSummaryFlags = [.setModeFlag, .desktopShapeChangedFlag, .addFlag, .removeFlag, .setMainFlag]
    guard !flags.isDisjoint(with: relevant) else { return }
    DispatchQueue.main.async {
        TelemetryEngine.shared.refreshDisplay()
    }
}

final class TelemetryEngine: ObservableObject {
    static let shared = TelemetryEngine()
    @Published var profile: HardwareProfile = HardwareProfile()
    @Published var current = Telemetry()
    @Published var history: [Telemetry] = []
    @Published var usbDevices: [USBDeviceInfo] = []
    @Published var netInterfaces: [NetworkInterfaceInfo] = []
    @Published var netDownHistory: [Double] = []
    @Published var netUpHistory: [Double] = []
    @Published var netDownPeakMBps: Double = 0
    @Published var netUpPeakMBps: Double = 0
    @Published var volumes: [VolumeInfo] = []
    @Published var volumesLoading = false
    @Published var volumesUpdatedAt: Date? = nil
    @Published var lastUpdate: Date = Date()
    // 长历史（1 小时 @ 1s）与本次会话峰值统计
    @Published var longHistory: [RigSample] = []
    @Published var peaks = RigPeaks()
    @Published var peaksSince: Date = Date()

    private var prevTicks: [Ticks]?
    private var timer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    private var mountObservers: [NSObjectProtocol] = []
    private var displayObserver: NSObjectProtocol?
    private var coreCount = 0
    private var tickCount = 0

    private struct Ticks {
        var user: UInt64
        var system: UInt64
        var idle: UInt64
        var nice: UInt64
        var total: UInt64 { user + system + idle + nice }
        var busy: UInt64 { user + system + nice }
    }

    // 初始化期间绝不执行 IO / 发布 @Published，否则 SwiftUI 构建视图图时会触发 AttributeGraph cycle
    init() {}

    func start() {
        guard timer == nil else { return }
        _ = vk_sensors_init()
        peaks = RigPeaks()
        peaksSince = Date()
        SleepBlocker.shared.startMonitoring()
        LatencyMonitor.shared.start()
        // 静态硬件信息（system_profiler）放到后台线程，完成后回主线程回填
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var p = HardwareProfile.load()
            DispatchQueue.main.async {
                // 回填瞬间再取一次当前主屏模式，避免加载期间切了分辨率又写回旧值
                let d = HardwareProfile.currentDisplay()
                p.display = d.physical
                p.displayUI = d.ui
                self?.profile = p
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: preferredInterval, repeats: true) { [weak self] _ in
            self?.sample()
        }
        timer?.tolerance = min(0.1, preferredInterval * 0.1)
        // 设置里改了采样间隔后即时重排定时器
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.applyPreferredInterval()
            }
        }
        // 硬盘插拔事件：仅挂载/卸载时触发一次读取，平时不轮询
        if mountObservers.isEmpty {
            let nc = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
                let ob = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.refreshVolumes()
                }
                mountObservers.append(ob)
            }
        }
        // 系统显示器分辨率 / 刷新率变化（系统设置切换、插拔显示器、合盖唤醒）：实时更新主屏信息
        if displayObserver == nil {
            displayObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.refreshDisplay()
            }
            // 双保险：直接挂 CoreGraphics 显示重配置回调（某些场景 AppKit 通知不发，但 CG 回调必发）
            CGDisplayRegisterReconfigurationCallback(armouryDisplayReconfigCallback, nil)
        }
        // 放到下一轮 runloop，确保视图图已经构建完成再推送第一次采样
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.timer != nil else { return }
            self.sample()
            self.usbDevices = Self.scanUSBDevices()
            self.refreshExternalState()
            // 预热第二次采样，得到真实 CPU 占用率，避免首帧显示 0%
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self = self, self.timer != nil else { return }
                self.sample()
            }
        }
    }

    /// 读取网络接口列表。仅在首次启动、打开网络板块或点刷新时调用，平时不轮询。
    func refreshNetInterfaces() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let list = Self.scanNetworkInterfaces()
            DispatchQueue.main.async { self?.netInterfaces = list }
        }
    }

    func refreshExternalState() {
        netInterfaces = Self.scanNetworkInterfaces()
        refreshVolumes()
    }

    /// 读取硬盘/挂载卷信息。仅在首次启动、打开存储板块、点刷新或硬盘插拔时调用；
    /// 平时保持静默，不在采样定时器里轮询。
    func refreshVolumes() {
        guard !volumesLoading else { return }
        volumesLoading = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let list = Self.scanVolumes()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.volumes = list
                self.volumesUpdatedAt = Date()
                self.volumesLoading = false
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let o = defaultsObserver {
            NotificationCenter.default.removeObserver(o)
            defaultsObserver = nil
        }
        for o in mountObservers { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        mountObservers.removeAll()
        if let o = displayObserver {
            NotificationCenter.default.removeObserver(o)
            CGDisplayRemoveReconfigurationCallback(armouryDisplayReconfigCallback, nil)
            displayObserver = nil
        }
    }

    /// 系统显示器设置变化后重探主屏的分辨率 / HiDPI 逻辑分辨率，刷新首页与设备页。
    func refreshDisplay() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let d = HardwareProfile.currentDisplay()
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard self.profile.display != d.physical || self.profile.displayUI != d.ui else { return }
                var p = self.profile
                p.display = d.physical
                p.displayUI = d.ui
                self.profile = p
            }
        }
    }

    /// 采样间隔（秒）：默认 1 秒，可在设置里改为 2 / 5 秒。
    private var preferredInterval: TimeInterval {
        let v = UserDefaults.standard.double(forKey: "ArmouryMac.sampleInterval")
        return v >= 0.5 ? min(v, 10) : 1.0
    }

    private func applyPreferredInterval() {
        guard let t = timer else { return }
        let want = preferredInterval
        guard abs(t.timeInterval - want) > 0.01 else { return }
        t.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: want, repeats: true) { [weak self] _ in
            self?.sample()
        }
        timer?.tolerance = min(0.1, want * 0.1)
    }

    func refreshDevices() {
        usbDevices = Self.scanUSBDevices()
    }

    func sample() {
        var t = Telemetry()
        let ticks = readTicks() ?? []
        coreCount = ticks.count
        if let old = prevTicks, old.count == ticks.count {
            var sumBusy: UInt64 = 0, sumTotal: UInt64 = 0
            var sumUser: UInt64 = 0, sumSystem: UInt64 = 0
            for (o, n) in zip(old, ticks) {
                let td = n.total >= o.total ? n.total - o.total : 0
                let bd = n.busy >= o.busy ? n.busy - o.busy : 0
                t.perCore.append(td > 0 ? Double(bd) / Double(td) : 0)
                sumBusy &+= bd
                sumTotal &+= td
                sumUser &+= n.user >= o.user ? n.user - o.user : 0
                sumSystem &+= n.system >= o.system ? n.system - o.system : 0
            }
            t.cpuUsage = sumTotal > 0 ? Double(sumBusy) / Double(sumTotal) : 0
            let active = sumUser + sumSystem
            if active > 0 {
                t.cpuUser = Double(sumUser) / Double(active) * t.cpuUsage
                t.cpuSystem = Double(sumSystem) / Double(active) * t.cpuUsage
            }
        }
        prevTicks = ticks

        var loadAvg = [Double](repeating: 0, count: 3)
        getloadavg(&loadAvg, 3)
        t.loadAverage = loadAvg[0]
        t.uptime = bootUptime()

        // CPU frequency: dynamic estimate from usage + load (hw.cpufrequency is nominal on this machine)
        let base = profile.baseGHz > 0 ? profile.baseGHz : 3.7
        let turbo = profile.maxGHz > base ? profile.maxGHz : base * 1.27
        let boost = min(1.0, t.cpuUsage * 0.75 + t.loadAverage / Double(max(1, coreCount)) * 0.45)
        t.cpuGHz = base + (turbo - base) * boost

        // Temperatures & fans — real SMC / SMCSuperIO / IOAccelerator values
        let cpuT = positive(vk_cpu_temp_any())
        let gpuT = positive(vk_gpu_temp_any())
        t.cpuTemp = cpuT
        t.gpuTemp = gpuStat("Temperature(C)") ?? gpuT
        TempAlertNotifier.shared.evaluate(cpu: t.cpuTemp, gpu: t.gpuTemp)
        // CPU 封装功耗：PC0C（sp96，单位 W，VirtualSMC 实时功耗），回退 PCPC
        t.cpuPower = positive(vk_smc_read("PC0C")) ?? positive(vk_smc_read("PCPC"))
        t.boardTemp = Self.firstTemp(["TN0P", "TN0D", "TH0P", "TH1P", "Ts0P", "TA0P"])
        t.waterTemp = Self.firstTemp(["TW0P", "TW0D", "TW1P"])
        var fans: [Double] = []
        var fanBuf = [Double](repeating: 0, count: 8)
        let fn = Int(vk_fan_all(&fanBuf, Int32(fanBuf.count)))
        if fn > 0 { fans = Array(fanBuf.prefix(fn)) }
        t.fanRPMs = fans
        t.sensorSource = fans.isEmpty ? "AppleSMC" : "AppleSMC · SMCSuperIO · \(fans.count) 风扇"

        // GPU
        t.gpuUsage = gpuStat("GPU Activity(%)") ?? gpuStat("Device Utilization %")
        t.gpuPower = gpuStat("Total Power(W)")
        t.gpuFanRPM = gpuStat("Fan Speed(RPM)")
        if let vramUsed = gpuStat("inUseVidMemoryBytes"), vramUsed > 0 {
            t.gpuVRAMUsedGB = vramUsed / 1_073_741_824
        } else if let vramUsed = gpuStat("vramUsedBytes"), vramUsed > 0 {
            t.gpuVRAMUsedGB = vramUsed / 1_073_741_824
        }

        // Memory
        let mem = Self.memorySample()
        t.memoryUsedGB = mem.used
        t.memoryAppGB = mem.app
        t.memoryWiredGB = mem.wired
        t.memoryCompressedGB = mem.compressed
        t.memoryCachedGB = mem.cached
        t.memorySwapUsedGB = mem.swapUsed
        t.memorySwapTotalGB = mem.swapTotal
        t.memoryPressure = profile.memoryTotalGB > 0 ? min(1, mem.used / profile.memoryTotalGB) : 0

        // Disk & Network & Volume
        let diskFrac = vk_disk_used_fraction()
        if diskFrac >= 0 {
            t.diskPercent = diskFrac * 100
            t.diskUsedGB = profile.diskTotalGB * diskFrac
        }
        var down: Double = 0, up: Double = 0
        vk_net_bps(&down, &up)
        t.netDownMBps = max(0, down / 1_048_576)
        t.netUpMBps = max(0, up / 1_048_576)
        let vol = vk_output_volume()
        t.volume = vol >= 0 ? vol : Self.coreAudioVolume()

        current = t
        history.append(t)
        if history.count > 90 { history.removeFirst(history.count - 90) }
        netDownHistory.append(t.netDownMBps)
        netUpHistory.append(t.netUpMBps)
        if netDownHistory.count > 90 { netDownHistory.removeFirst(netDownHistory.count - 90) }
        if netUpHistory.count > 90 { netUpHistory.removeFirst(netUpHistory.count - 90) }
        netDownPeakMBps = max(netDownPeakMBps, t.netDownMBps)
        netUpPeakMBps = max(netUpPeakMBps, t.netUpMBps)
        tickCount += 1
        lastUpdate = Date()

        // —— 长历史（1s 采样保留 1 小时）与峰值统计 ——
        let pump = fans.filter { $0 > 3000 }.max()
        let caseFans = fans.filter { $0 > 0 && $0 <= 3000 }
        let sample = RigSample(
            time: Date(), cpuTemp: t.cpuTemp, gpuTemp: t.gpuTemp,
            cpuUsage: t.cpuUsage, cpuPower: t.cpuPower, gpuPower: t.gpuPower,
            fanRPM: caseFans.max(), pumpRPM: pump,
            netDownMBps: t.netDownMBps, netUpMBps: t.netUpMBps,
            memPressure: t.memoryPressure)
        longHistory.append(sample)
        if longHistory.count > 3600 { longHistory.removeFirst(longHistory.count - 3600) }
        var pk = peaks
        if let v = t.cpuTemp { pk.cpuTempMax = max(pk.cpuTempMax, v); pk.cpuTempMin = min(pk.cpuTempMin, v) }
        if let v = t.gpuTemp { pk.gpuTempMax = max(pk.gpuTempMax, v); pk.gpuTempMin = min(pk.gpuTempMin, v) }
        pk.cpuUsageMax = max(pk.cpuUsageMax, t.cpuUsage)
        if let v = caseFans.max() { pk.fanMax = max(pk.fanMax, v) }
        if let v = t.cpuPower { pk.cpuPowerMax = max(pk.cpuPowerMax, v) }
        if let v = t.gpuPower { pk.gpuPowerMax = max(pk.gpuPowerMax, v) }
        pk.sampleCount += 1
        peaks = pk
        // 扩展通知：风扇停转 / 磁盘空间不足 / CPU 持续高负载
        TempAlertNotifier.shared.evaluateSystem(fans: fans, diskPercent: t.diskPercent, cpuUsage: t.cpuUsage)
    }

    /// 清零本次会话峰值统计
    func resetPeaks() {
        peaks = RigPeaks()
        peaksSince = Date()
    }

    private func readTicks() -> [Ticks]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let r = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                    &cpuCount, &info, &infoCount)
        guard r == KERN_SUCCESS, let info else { return nil }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), size)
        }
        var out: [Ticks] = []
        for i in 0..<Int(cpuCount) {
            let b = i * 4
            out.append(Ticks(
                user: UInt64(UInt32(bitPattern: info[b])),
                system: UInt64(UInt32(bitPattern: info[b + 1])),
                idle: UInt64(UInt32(bitPattern: info[b + 2])),
                nice: UInt64(UInt32(bitPattern: info[b + 3]))))
        }
        return out
    }

    private static func memorySample() -> (used: Double, app: Double, wired: Double,
                                           compressed: Double, cached: Double,
                                           swapUsed: Double, swapTotal: Double) {
        let gb = 1_073_741_824.0
        let total = Double(ProcessInfo.processInfo.physicalMemory) / gb
        let pageSize = UInt64(getpagesize())
        var s = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &s) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard r == KERN_SUCCESS else { return (0, 0, 0, 0, 0, 0, 0) }
        let active = Double(s.active_count) * Double(pageSize) / gb
        let wired = Double(s.wire_count) * Double(pageSize) / gb
        let compressed = Double(s.compressor_page_count) * Double(pageSize) / gb
        let inactive = Double(s.inactive_count) * Double(pageSize) / gb
        let speculative = Double(s.speculative_count) * Double(pageSize) / gb
        let purgeable = Double(s.purgeable_count) * Double(pageSize) / gb
        let cached = max(0, inactive + speculative - purgeable)
        let used = min(total, active + wired + compressed)
        let swap = swapUsage()
        return (used, active, wired, compressed, cached, swap.used, swap.total)
    }

    private static func swapUsage() -> (used: Double, total: Double) {
        var size = 0
        sysctlbyname("vm.swapusage", nil, &size, nil, 0)
        guard size > 0 else { return (0, 0) }
        var buf = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname("vm.swapusage", &buf, &size, nil, 0) == 0 else { return (0, 0) }
        let text = String(cString: buf)
        func number(_ tag: String) -> Double {
            guard let range = text.range(of: tag) else { return 0 }
            let rest = text[range.upperBound...]
            let val = rest.prefix(while: { $0.isNumber || $0 == "." })
            return Double(val) ?? 0
        }
        return (number("used = "), number("total = "))
    }

    private static func coreAudioVolume() -> Double? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &addr, 0, nil, &size, &device) == noErr, device != 0 else { return nil }
        addr.mSelector = kAudioDevicePropertyVolumeScalar
        addr.mScope = kAudioObjectPropertyScopeOutput
        addr.mElement = 1
        var vol: Float32 = 0
        size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &vol) == noErr else { return nil }
        return Double(vol) * 100
    }

    private func gpuStat(_ key: String) -> Double? {
        positive(key.withCString { vk_gpu_stat($0) })
    }

    /// 依次尝试 SMC 温度键，返回第一个合理值（主板 / 水温等扩展传感器）
    private static func firstTemp(_ keys: [String]) -> Double? {
        for k in keys {
            let v = k.withCString { vk_smc_read($0) }
            if v > 5 && v < 120 { return v }
        }
        return nil
    }

    private func positive(_ v: Double) -> Double? { v > 0 ? v : nil }

    // MARK: - USB device enumeration (IORegistry)

    static func scanUSBDevices() -> [USBDeviceInfo] {
        var out: [USBDeviceInfo] = []
        var seen = Set<String>()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOUSBHostDevice"),
                                           &iterator) == kIOReturnSuccess else {
            return out
        }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            var propsUnmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsUnmanaged,
                                                    kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = propsUnmanaged?.takeRetainedValue() as? [String: Any] else { continue }
            guard let product = props["USB Product Name"] as? String, !product.isEmpty else { continue }
            let vid = (props["idVendor"] as? NSNumber)?.intValue ?? 0
            let pid = (props["idProduct"] as? NSNumber)?.intValue ?? 0
            let vendor = (props["USB Vendor Name"] as? String) ?? "USB"
            let key = "\(vid):\(pid):\(product)"
            if seen.insert(key).inserted {
                out.append(USBDeviceInfo(name: product, vendor: vendor, vendorID: vid, productID: pid))
            }
        }
        // 补充 HID 设备（VALKYRIE 副屏走 USB Display 的 HID 接口，不在 IOUSBHostDevice 列表）
        var hidIterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"),
                                        &hidIterator) == kIOReturnSuccess {
            defer { IOObjectRelease(hidIterator) }
            while true {
                let entry = IOIteratorNext(hidIterator)
                if entry == 0 { break }
                defer { IOObjectRelease(entry) }
                var raw: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(entry, &raw, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                      let props = raw?.takeRetainedValue() as? [String: Any] else { continue }
                let vid = (props["VendorID"] as? NSNumber)?.intValue ?? 0
                let pid = (props["ProductID"] as? NSNumber)?.intValue ?? 0
                guard vid == 0x345F && pid == 0x9132 else { continue }
                let name = (props["Product"] as? String) ?? "VALKYRIE 副屏"
                let vendor = (props["Manufacturer"] as? String) ?? "USB Display"
                let key = "\(vid):\(pid):\(name)"
                if seen.insert(key).inserted {
                    out.append(USBDeviceInfo(name: name, vendor: vendor, vendorID: vid, productID: pid))
                }
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    // MARK: - Network interfaces & cumulative traffic

    static func scanNetworkInterfaces() -> [NetworkInterfaceInfo] {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return [] }
        defer { freeifaddrs(addrs) }

        struct Basic { var ip = ""; var mac = ""; var up = false }
        var byName: [String: Basic] = [:]
        var ptr = first
        while true {
            let ifa = ptr.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            var entry = byName[name] ?? Basic()
            if (flags & IFF_UP) != 0 { entry.up = true }
            if let sa = ifa.ifa_addr {
                if sa.pointee.sa_family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        entry.ip = String(cString: host)
                    }
                } else if sa.pointee.sa_family == UInt8(AF_LINK) {
                    // macOS sockaddr_dl: len(0) family(1) index(2-3) type(4) nlen(5) alen(6) slen(7) data(8+)
                    let dl = UnsafeRawPointer(sa)
                    let nlen = Int(dl.load(fromByteOffset: 5, as: UInt8.self))
                    let alen = Int(dl.load(fromByteOffset: 6, as: UInt8.self))
                    if alen == 6 {
                        let bytes = (0..<6).map { dl.load(fromByteOffset: 8 + nlen + $0, as: UInt8.self) }
                        entry.mac = bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
                    }
                }
            }
            byName[name] = entry
            guard let next = ifa.ifa_next else { break }
            ptr = next
        }

        // NET_RT_IFLIST2 -> RTM_IFINFO2 (if_msghdr2)，64 位累计收发字节
        var counters: [Int32: (rx: UInt64, tx: UInt64)] = [:]
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_LINK, NET_RT_IFLIST2, 0]
        var len: size_t = 0
        if sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 {
            var buf = [UInt8](repeating: 0, count: len)
            if sysctl(&mib, 6, &buf, &len, nil, 0) == 0 {
                let hdrSize = MemoryLayout<if_msghdr2>.size
                buf.withUnsafeBytes { raw in
                    var offset = 0
                    while offset + 4 <= raw.count {
                        let msglen = Int(UInt16(buf[offset]) | (UInt16(buf[offset + 1]) << 8))
                        if msglen <= 0 { break }
                        if buf[offset + 3] == UInt8(RTM_IFINFO2), offset + hdrSize <= raw.count {
                            let msg = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                            counters[Int32(msg.ifm_index)] = (msg.ifm_data.ifi_ibytes, msg.ifm_data.ifi_obytes)
                        }
                        offset += msglen
                    }
                }
            }
        }

        // 探测 Wi-Fi 接口：扫描 IORegistry IO80211Interface 的 BSD Name
        let wifiNames = scanWiFiInterfaces()

        var result: [NetworkInterfaceInfo] = []
        for (name, info) in byName {
            if name.hasPrefix("lo") || name.hasPrefix("utun") || name.hasPrefix("awdl") { continue }
            let idx = Int32(if_nametoindex(name))
            let c = counters[idx] ?? (0, 0)
            let isWiFi = wifiNames.contains(name)
            let kind: NetKind
            let media: String
            if isWiFi {
                kind = .wifi; media = "Wi-Fi"
            } else if name.hasPrefix("en") {
                kind = .ethernet; media = "以太网"
            } else if name.hasPrefix("bridge") {
                kind = .other; media = "桥接"
            } else if name.hasPrefix("vlan") {
                kind = .other; media = "VLAN"
            } else if name.hasPrefix("thunder") {
                kind = .thunderbolt; media = "雷电"
            } else {
                kind = .other; media = name
            }
            result.append(NetworkInterfaceInfo(
                name: name, ip: info.ip, mac: info.mac,
                rxBytes: c.rx, txBytes: c.tx,
                isUp: info.up, isActive: info.up && !info.ip.isEmpty,
                kind: kind, mediaLabel: media))
        }
        // 按接口名自然顺序排列：en0, en1, en2(Wi-Fi), en3, en5 …，非 en 接口（bridge 等）排最后
        func ifaceRank(_ s: String) -> (group: Int, index: Int, name: String) {
            if s.hasPrefix("en"), let n = Int(s.dropFirst(2)) { return (0, n, s) }
            return (1, 0, s)
        }
        return result.sorted { a, b in
            let ra = ifaceRank(a.name), rb = ifaceRank(b.name)
            if ra.group != rb.group { return ra.group < rb.group }
            if ra.index != rb.index { return ra.index < rb.index }
            return ra.name < rb.name
        }
    }

    /// 异步按需扫描网络详情（router / linkSpeed / Wi-Fi 无线参数），返回 [接口名: 详情]。
    static func scanNetworkDetails() -> [String: NetworkInterfaceInfo] {
        var out: [String: NetworkInterfaceInfo] = [:]
        // 1. SPNetworkDataType → router + linkSpeed
        let net = shell("system_profiler SPNetworkDataType 2>/dev/null")
        var curDev = ""
        for raw in net.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if let v = fieldValue(line, "BSD Device Name") {
                curDev = v
                if out[curDev] == nil {
                    out[curDev] = NetworkInterfaceInfo(name: v, ip: "", mac: "", rxBytes: 0, txBytes: 0, isUp: false, isActive: false)
                }
                continue
            }
            guard !curDev.isEmpty, var entry = out[curDev] else { continue }
            if let v = fieldValue(line, "Router") {
                if entry.router.isEmpty && !v.contains(":") { entry.router = v }
            }
            if let v = fieldValue(line, "Media Subtype") {
                if entry.linkSpeed.isEmpty && v != "none" { entry.linkSpeed = v }
            }
            out[curDev] = entry
        }
        // 2. SPAirPortDataType → Wi-Fi 详情
        let air = shell("system_profiler SPAirPortDataType 2>/dev/null")
        var curWifi = ""
        var inCurrentNet = false
        var d = (phy: "", ch: "", sec: "", rssi: "", noise: "", rate: "")
        for raw in air.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            let indent = String(raw).prefix(while: { $0 == " " }).count
            if indent == 8 && line.hasSuffix(":") && !line.contains(" ") {
                if !curWifi.isEmpty && !(d.phy.isEmpty && d.ch.isEmpty) {
                    if var e = out[curWifi] { e.phyMode = d.phy; e.channel = d.ch; e.security = d.sec; e.rssi = d.rssi; e.noise = d.noise; e.linkRate = d.rate; out[curWifi] = e }
                }
                curWifi = String(line.dropLast())
                inCurrentNet = false
                d = ("", "", "", "", "", "")
                continue
            }
            if line.hasPrefix("Current Network Information:") { inCurrentNet = true; continue }
            if line.hasPrefix("Other Local") || line.hasPrefix("Other Wi-Fi") { inCurrentNet = false; continue }
            guard inCurrentNet, !curWifi.isEmpty else { continue }
            if let v = fieldValue(line, "PHY Mode") { d.phy = v }
            if let v = fieldValue(line, "Channel") { d.ch = v }
            if let v = fieldValue(line, "Security") { d.sec = v }
            if line.hasPrefix("Signal / Noise:") {
                let v = String(line.dropFirst("Signal / Noise:".count).trimmingCharacters(in: .whitespaces))
                let parts = v.components(separatedBy: " / ")
                if parts.count == 2 {
                    d.rssi = parts[0].replacingOccurrences(of: "dBm", with: "").trimmingCharacters(in: .whitespaces)
                    d.noise = parts[1].replacingOccurrences(of: "dBm", with: "").trimmingCharacters(in: .whitespaces)
                }
            }
            if let v = fieldValue(line, "Transmit Rate") { d.rate = v }
        }
        if !curWifi.isEmpty && !(d.phy.isEmpty && d.ch.isEmpty) {
            if var e = out[curWifi] { e.phyMode = d.phy; e.channel = d.ch; e.security = d.sec; e.rssi = d.rssi; e.noise = d.noise; e.linkRate = d.rate; out[curWifi] = e }
        }
        return out
    }

    /// 扫描所有 Wi-Fi 接口的 BSD Name（如 en2）。
    /// macOS 26 上无线接口类为 AirPort_BrcmNIC_Interface，IOKit 直匹配 IO80211Interface 会漏掉，
    /// 故优先用 networksetup 硬件端口表，IOKit 作兜底。
    private static func scanWiFiInterfaces() -> Set<String> {
        var names = Set<String>()
        // 1) networksetup -listallhardwareports
        let out = shell("networksetup -listallhardwareports 2>/dev/null")
        var wifiPort = false
        for raw in out.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                let port = line.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces).lowercased()
                wifiPort = port.contains("wi-fi") || port.contains("wifi") || port.contains("airport") || port.contains("无线")
            } else if wifiPort, line.hasPrefix("Device:") {
                let dev = line.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
                if !dev.isEmpty { names.insert(dev) }
                wifiPort = false
            }
        }
        // 2) IOKit 兜底：IO80211Interface / 各类 AirPort 接口
        for cls in ["IO80211Interface", "AirPort_BrcmNIC_Interface"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                               IOServiceMatching(cls),
                                               &iterator) == kIOReturnSuccess else { continue }
            defer { IOObjectRelease(iterator) }
            while true {
                let entry = IOIteratorNext(iterator)
                if entry == 0 { break }
                defer { IOObjectRelease(entry) }
                if let bsd = IORegistryEntryCreateCFProperty(entry, "BSD Name" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String {
                    names.insert(bsd)
                }
            }
        }
        return names
    }

    // MARK: - Mounted volumes (auto-refresh to pick up newly attached drives)

    static func scanVolumes() -> [VolumeInfo] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) else { return [] }
        let gb = 1_073_741_824.0
        var out: [VolumeInfo] = []
        for url in urls {
            var s = statfs()
            guard statfs(url.path, &s) == 0 else { continue }
            let total = Double(s.f_blocks) * Double(s.f_bsize) / gb
            let free = Double(s.f_bavail) * Double(s.f_bsize) / gb
            guard total > 0.05 else { continue }
            let used = max(0, total - free)
            let fs = withUnsafePointer(to: &s.f_fstypename) { ptr -> String in
                ptr.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) }
            }
            let vals = try? url.resourceValues(forKeys: keys)
            let name = vals?.volumeName ?? url.lastPathComponent
            let removable = (vals?.volumeIsRemovable ?? false) || (vals?.volumeIsEjectable ?? false)
            out.append(VolumeInfo(
                name: name, mountPoint: url.path, fileSystem: fs,
                totalGB: total, usedGB: used, freeGB: free,
                percent: (used / total) * 100, isRemovable: removable))
        }
        return out.sorted { $0.totalGB > $1.totalGB }
    }

    // MARK: - Bluetooth & Thunderbolt 设备扫描（IORegistry）

    static func scanBluetoothDevices() -> [(name: String, address: String)] {
        var out: [(name: String, address: String)] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBluetoothDevice"),
                                           &iterator) == kIOReturnSuccess else { return out }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            let name = (IORegistryEntryCreateCFProperty(entry, "IOBluetoothDeviceName" as CFString,
                                                         kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String) ?? "Bluetooth 设备"
            let addr = (IORegistryEntryCreateCFProperty(entry, "DeviceAddress" as CFString,
                                                         kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String) ?? ""
            out.append((name, addr))
        }
        return out
    }

    static func scanThunderboltDevices() -> [String] {
        var out: [String] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOThunderboltPort"),
                                           &iterator) == kIOReturnSuccess else { return out }
        defer { IOObjectRelease(iterator) }
        var seen = Set<String>()
        while true {
            let entry = IOIteratorNext(iterator)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            if let name = IORegistryEntryCreateCFProperty(entry, "Description" as CFString,
                                                           kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String, seen.insert(name).inserted {
                out.append(name)
            }
        }
        return out
    }

    // MARK: - 音频 / 蓝牙 / 雷电 结构化扫描（system_profiler 解析）

    static func scanAudioDevices() -> [AudioDeviceInfo] {
        let out = shell("system_profiler SPAudioDataType 2>/dev/null")
        guard !out.isEmpty else { return [] }
        var devices: [AudioDeviceInfo] = []
        var cur = AudioDeviceInfo(name: "")
        var flush: () -> Void = {
            if !cur.name.isEmpty { devices.append(cur); cur = AudioDeviceInfo(name: "") }
        }
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix(while: { $0 == " " }).count
            // 设备名：8 空格缩进且以冒号结尾、不在 Devices/Volumes 等容器行
            if indent == 8 && line.hasSuffix(":") && !line.contains("Devices:") {
                flush()
                cur.name = String(line.dropLast())
                continue
            }
            guard !cur.name.isEmpty else { continue }
            if let v = fieldValue(line, "Manufacturer") { cur.manufacturer = v }
            if let v = fieldValue(line, "Transport") { cur.transport = v }
            if let v = fieldValue(line, "Output Channels") { cur.outputChannels = Int(v) ?? 0 }
            if let v = fieldValue(line, "Input Channels") { cur.inputChannels = Int(v) ?? 0; cur.isInput = true }
            if let v = fieldValue(line, "Current SampleRate") { cur.sampleRate = Int(v) ?? 0 }
            if line.hasPrefix("Default Output Device:") && line.contains("Yes") { cur.isDefaultOutput = true }
        }
        flush()
        // 用 CoreAudio 补充真实设备 ID 与权威的默认输出状态（支持点击切换默认输出）
        let core = coreAudioDevices()
        let defID = currentDefaultOutputID()
        var used = Set<UInt32>()
        for i in devices.indices {
            if defID != 0 { devices[i].isDefaultOutput = false }
            guard devices[i].outputChannels > 0 else { continue }
            if let m = core.first(where: { $0.name == devices[i].name && $0.hasOutput && !used.contains($0.id) }) {
                devices[i].deviceID = m.id
                used.insert(m.id)
                devices[i].isDefaultOutput = (m.id == defID)
            }
        }
        return devices
    }

    /// 枚举 CoreAudio 设备（名称、是否有输出流、是否当前默认输出）。
    static func coreAudioDevices() -> [(id: UInt32, name: String, hasOutput: Bool, isDefault: Bool)] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        let defID = currentDefaultOutputID()
        var out: [(id: UInt32, name: String, hasOutput: Bool, isDefault: Bool)] = []
        for id in ids {
            var nAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
            var cfName: CFString = "" as CFString
            var nSize = UInt32(MemoryLayout<CFString>.size)
            guard AudioObjectGetPropertyData(id, &nAddr, 0, nil, &nSize, &cfName) == noErr else { continue }
            var sAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                   mScope: kAudioObjectPropertyScopeOutput,
                                                   mElement: kAudioObjectPropertyElementMain)
            var sSize: UInt32 = 0
            AudioObjectGetPropertyDataSize(id, &sAddr, 0, nil, &sSize)
            out.append((id: UInt32(id), name: cfName as String, hasOutput: sSize > 0, isDefault: UInt32(id) == defID))
        }
        return out
    }

    static func currentDefaultOutputID() -> UInt32 {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id) == noErr else { return 0 }
        return UInt32(id)
    }

    /// 切换系统默认输出设备（CoreAudio 标准属性，无需额外权限）。
    @discardableResult
    static func setDefaultOutputDevice(_ deviceID: UInt32) -> Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(deviceID)
        let st = AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        return st == noErr
    }

    static func scanBluetoothInfo() -> BluetoothInfo? {
        let out = shell("system_profiler SPBluetoothDataType 2>/dev/null")
        guard !out.isEmpty else { return nil }
        var info = BluetoothInfo()
        var inController = false, inConnected = false, inNotConnected = false
        var curDev = (name: "", address: "", connected: false, rssi: "")
        for raw in out.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line == "Bluetooth Controller:" { inController = true; inConnected = false; inNotConnected = false; continue }
            if line == "Connected:" { inController = false; inConnected = true; inNotConnected = false; continue }
            if line == "Not Connected:" { inController = false; inConnected = false; inNotConnected = true; continue }
            if inController {
                if let v = fieldValue(line, "Address") { info.controllerAddress = v }
                if let v = fieldValue(line, "Chipset") { info.chipset = v }
                if let v = fieldValue(line, "Firmware Version") { info.firmware = v }
                if let v = fieldValue(line, "State") { info.state = v }
            }
            if inConnected || inNotConnected {
                // 设备名：带缩进且以冒号结尾
                if !line.isEmpty && line.hasSuffix(":") && !line.contains(": ") && !line.contains("Address")
                    && !line.contains("Vendor") && !line.contains("Firmware") && !line.contains("Minor")
                    && !line.contains("RSSI") && !line.contains("Product") && !line.contains("Case")
                    && !line.contains("Serial") {
                    if !curDev.name.isEmpty { info.devices.append(curDev) }
                    curDev = (String(line.dropLast()), "", inConnected, "")
                }
                if let v = fieldValue(line, "Address") { curDev.address = v }
                if let v = fieldValue(line, "RSSI") { curDev.rssi = v }
            }
        }
        if !curDev.name.isEmpty { info.devices.append(curDev) }
        return info
    }

    // MARK: - 蓝牙电源开关（通过 bundle 内 bt-helper 子进程调用 IOBluetooth 私有接口）

    /// 运行 bt-helper 并返回其打印的 0/1 状态；工具缺失、崩溃（如 TCC 拒权）时返回 nil。
    private static func runBTHelper(_ args: [String]) -> Int? {
        guard let path = Bundle.main.path(forResource: "bt-helper", ofType: nil) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let s = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              let v = Int(s) else { return nil }
        return v
    }

    static func bluetoothPowerState() -> Bool? {
        guard let v = runBTHelper(["get"]) else { return nil }
        return v != 0
    }

    /// 设置蓝牙开关，返回设置后的实际状态；失败返回 nil。
    @discardableResult
    static func setBluetoothPower(_ on: Bool) -> Bool? {
        guard let v = runBTHelper(["set", on ? "1" : "0"]) else { return nil }
        return v != 0
    }

    static func scanThunderboltInfo() -> ThunderboltInfo? {
        let out = shell("system_profiler SPThunderboltDataType 2>/dev/null")
        var info = ThunderboltInfo()
        var portCount = 0
        var hasDevice = false
        for raw in out.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if let v = fieldValue(line, "Vendor Name") { info.vendor = v }
            if let v = fieldValue(line, "Device Name") { info.deviceName = v }
            if line.hasPrefix("Speed:") { if info.speed.isEmpty { info.speed = fieldValue(line, "Speed") ?? "" } }
            if line.hasPrefix("Receptacle:") { portCount += 1 }
            if line.hasPrefix("Status:") && !line.contains("No device") { hasDevice = true }
        }
        // 自动探测判定：只有真实的雷电端口（Receptacle）或控制器设备名才算存在。
        // 没有端口的"总线名"条目（常见于无雷电硬件的黑苹果）视为未检测到。
        guard portCount > 0 || !info.deviceName.isEmpty else { return nil }
        if info.vendor.isEmpty { info.vendor = info.deviceName.isEmpty ? "雷电控制器" : "Thunderbolt" }
        if info.speed.isEmpty { info.speed = "—" }
        info.portCount = portCount
        info.hasDevice = hasDevice
        return info
    }

    // MARK: - PCIe / NVMe 明细（system_profiler）

    static func scanPCIeDevices() -> [PCIeDeviceInfo] {
        let out = shell("system_profiler SPPCIDataType 2>/dev/null")
        var list: [PCIeDeviceInfo] = []
        var cur: PCIeDeviceInfo? = nil
        for raw in out.split(separator: "\n") {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix(while: { $0 == " " }).count
            if trimmed.isEmpty { continue }
            if indent == 4 && trimmed.hasSuffix(":") {
                if let c = cur { list.append(c) }
                cur = PCIeDeviceInfo(name: String(trimmed.dropLast()))
                continue
            }
            guard cur != nil else { continue }
            if let v = fieldValue(trimmed, "Type") { cur!.type = v }
            if let v = fieldValue(trimmed, "Slot") { cur!.slot = v }
            if let v = fieldValue(trimmed, "Vendor ID") { cur!.vendorID = v }
            if let v = fieldValue(trimmed, "Device ID") { cur!.deviceID = v }
            if let v = fieldValue(trimmed, "Link Width") { cur!.linkWidth = v }
            if let v = fieldValue(trimmed, "Link Speed") { cur!.linkSpeed = v }
            if let v = fieldValue(trimmed, "Link Status") { cur!.linkStatus = v }
            if let v = fieldValue(trimmed, "Driver Installed") { cur!.driverInstalled = v }
        }
        if let c = cur { list.append(c) }
        return list
    }

    static func scanNVMeDevices() -> [NVMeDeviceInfo] {
        let out = shell("system_profiler SPNVMeDataType 2>/dev/null")
        var list: [NVMeDeviceInfo] = []
        var cur: NVMeDeviceInfo? = nil
        var controller = ""
        for raw in out.split(separator: "\n") {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix(while: { $0 == " " }).count
            if trimmed.isEmpty { continue }
            if indent == 4 && trimmed.hasSuffix(":") {
                controller = String(trimmed.dropLast())
                continue
            }
            if indent == 8 && trimmed.hasSuffix(":") {
                if let c = cur { list.append(c) }
                cur = NVMeDeviceInfo(controller: controller, model: String(trimmed.dropLast()))
                continue
            }
            guard cur != nil else { continue }
            if let v = fieldValue(trimmed, "Capacity") { cur!.capacity = v }
            if let v = fieldValue(trimmed, "Model") { cur!.model = v }
            if let v = fieldValue(trimmed, "Revision") { cur!.revision = v }
            if let v = fieldValue(trimmed, "Serial Number") { cur!.serial = v }
            if let v = fieldValue(trimmed, "Link Width") { cur!.linkWidth = v }
            if let v = fieldValue(trimmed, "Link Speed") { cur!.linkSpeed = v }
            if let v = fieldValue(trimmed, "S.M.A.R.T. status") { cur!.smart = v }
            if let v = fieldValue(trimmed, "TRIM Support") { cur!.trim = v }
        }
        if let c = cur { list.append(c) }
        return list
    }

    // MARK: - USB 拓扑树（ioreg -p IOUSB 层级）

    static func scanUSBTTree() -> [USBNode] {
        let out = rigShell("/usr/sbin/ioreg", ["-p", "IOUSB", "-l", "-w", "0"], timeout: 4)
        // 用路径栈追踪层级：每层占 2 列
        var stack: [(depth: Int, path: [Int])] = []
        var childrenByPath: [[Int]: [USBNode]] = [:]
        var currentKey: [Int]? = nil
        var currentIndex: Int? = nil

        for raw in out.split(separator: "\n") {
            let line = String(raw)
            // ioreg 树形输出带 "| |" 前缀，需一并去掉
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " |\t"))
            if trimmed.isEmpty { continue }
            // 节点行： +-o NAME@ADDR  <class CLASS, ...>
            if let r = line.range(of: "+-o ") {
                let col = line.distance(from: line.startIndex, to: r.lowerBound)
                let depth = col / 2
                let rest = String(line[r.upperBound...])
                guard let clsR = rest.range(of: "  <class ") else { continue }
                let left = String(rest[..<clsR.lowerBound])
                let clsPart = String(rest[clsR.upperBound...])
                let cls = clsPart.components(separatedBy: ",").first ?? ""
                let name = left.components(separatedBy: "@").first ?? left
                if left.hasPrefix("Root") || cls.hasPrefix("IORegistryEntry") { continue }
                let isController = cls.contains("XHCI") || cls.contains("EHCI") || cls.contains("OHCI") || cls.contains("UHCI") || cls.contains("USBHostController")
                let isDev = cls == "IOUSBHostDevice"
                guard isController || isDev else {
                    // 接口等子类节点：保持栈，但不加入树
                    while let top = stack.last, top.depth >= depth { stack.removeLast() }
                    stack.append((depth, stack.last?.path ?? []))
                    currentKey = nil; currentIndex = nil
                    continue
                }
                while let top = stack.last, top.depth >= depth { stack.removeLast() }
                let parentPath = stack.last?.path ?? []
                let node = USBNode(name: name, className: cls, isController: isController)
                let idx = (childrenByPath[parentPath]?.count) ?? 0
                childrenByPath[parentPath, default: []].append(node)
                let myPath = parentPath + [idx]
                stack.append((depth, myPath))
                // 父节点已存在时同步其 children
                if !parentPath.isEmpty {
                    let parentParent = Array(parentPath.dropLast())
                    let parentIdx = parentPath.last!
                    if var pNode = childrenByPath[parentParent]?[parentIdx] {
                        pNode.children = childrenByPath[parentPath] ?? []
                        childrenByPath[parentParent]![parentIdx] = pNode
                    }
                }
                currentKey = parentPath
                currentIndex = idx
                continue
            }
            // 属性行
            guard let key = currentKey, let idx = currentIndex,
                  let node = childrenByPath[key]?[idx] else { continue }
            var n = node
            if trimmed.hasPrefix("\"USB Product Name\" = \"") {
                if let v = quotedValue(trimmed, "\"USB Product Name\"") { n.name = v }
            } else if trimmed.hasPrefix("\"USB Vendor Name\" = \"") {
                if let v = quotedValue(trimmed, "\"USB Vendor Name\"") { n.vendor = v }
            } else if trimmed.hasPrefix("\"USBSpeed\" = ") || trimmed.hasPrefix("\"Device Speed\" = ") {
                let k = trimmed.hasPrefix("\"USBSpeed\"") ? "\"USBSpeed\"" : "\"Device Speed\""
                if n.speedLabel.isEmpty, let v = intValue(trimmed, k) {
                    n.speedLabel = usbSpeedLabel(v)
                }
            } else if trimmed.hasPrefix("\"idVendor\" = ") {
                if let v = intValue(trimmed, "\"idVendor\"") { n.vendorID = v }
            } else if trimmed.hasPrefix("\"idProduct\" = ") {
                if let v = intValue(trimmed, "\"idProduct\"") { n.productID = v }
            }
            childrenByPath[key]?[idx] = n
        }
        // 最终整理：从根路径递归组装
        func build(_ parent: [Int]) -> [USBNode] {
            var arr = childrenByPath[parent] ?? []
            for i in arr.indices {
                arr[i].children = build(parent + [i])
            }
            return arr
        }
        return build([])
    }

    private static func usbSpeedLabel(_ v: Int) -> String {
        switch v {
        case 0: return "1.5 Mb/s"
        case 1: return "12 Mb/s"
        case 2: return "480 Mb/s"
        case 3: return "5 Gb/s"
        case 4: return "10 Gb/s"
        case 5: return "20 Gb/s"
        default: return ""
        }
    }

    private static func quotedValue(_ line: String, _ key: String) -> String? {
        let prefix = key + " = \""
        guard let r = line.range(of: prefix) else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let v = String(rest[..<end])
        return v.isEmpty ? nil : v
    }

    private static func intValue(_ line: String, _ key: String) -> Int? {
        let prefix = key + " = "
        guard let r = line.range(of: prefix) else { return nil }
        let rest = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let digits = rest.prefix(while: { $0.isNumber })
        return Int(digits)
    }

    private static func fieldValue(_ line: String, _ key: String) -> String? {
        guard line.hasPrefix("\(key):") else { return nil }
        let v = line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }

    private static func shell(_ cmd: String) -> String {
        let p = Process()
        p.launchPath = "/bin/sh"
        p.arguments = ["-c", cmd]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        p.launch()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// MARK: - 设备信息结构体
struct AudioDeviceInfo: Identifiable {
    var id: String { name }
    var name: String
    var manufacturer: String = "—"
    var transport: String = "—"
    var outputChannels: Int = 0
    var inputChannels: Int = 0
    var isInput: Bool = false
    var sampleRate: Int = 0
    var isDefaultOutput: Bool = false
    var deviceID: UInt32 = 0
}

struct BluetoothInfo {
    var controllerAddress: String = ""
    var chipset: String = ""
    var firmware: String = ""
    var state: String = ""
    var devices: [(name: String, address: String, connected: Bool, rssi: String)] = []
}

struct PCIeDeviceInfo: Identifiable, Hashable {
    var id: String { "\(name)-\(slot)-\(deviceID)" }
    var name: String = ""
    var type: String = ""
    var slot: String = ""
    var vendorID: String = ""
    var deviceID: String = ""
    var linkWidth: String = ""
    var linkSpeed: String = ""
    var linkStatus: String = ""
    var driverInstalled: String = ""
}

struct NVMeDeviceInfo: Identifiable, Hashable {
    var id: String { "\(controller)-\(model)-\(serial)" }
    var controller: String = ""
    var model: String = ""
    var capacity: String = ""
    var revision: String = ""
    var serial: String = ""
    var linkWidth: String = ""
    var linkSpeed: String = ""
    var smart: String = ""
    var trim: String = ""
}

struct USBNode: Identifiable, Hashable {
    var id: String = UUID().uuidString
    var name: String = ""
    var className: String = ""
    var speedLabel: String = ""
    var vendor: String = ""
    var vendorID: Int = 0
    var productID: Int = 0
    var isController: Bool = false
    var children: [USBNode] = []
}

struct ThunderboltInfo {
    var vendor: String = ""
    var deviceName: String = ""
    var speed: String = ""
    var portCount: Int = 0
    var hasDevice: Bool = false
}

// MARK: - Helpers

private func sysctlString(_ key: String) -> String? {
    var size = 0
    guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size + 1)
    guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}

private func sysctlInt(_ key: String) -> Int64? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(key, &value, &size, nil, 0) == 0 else { return nil }
    return value
}

private extension Double {
    func rounded(to places: Int) -> Double {
        let f = pow(10.0, Double(places))
        return (self * f).rounded() / f
    }
}
