import Foundation
import SwiftUI
import AppKit
import CoreWLAN

// MARK: - 轻量历史采样（1 小时 @ 1s，供监控页趋势图使用）

struct RigSample {
    var time: Date
    var cpuTemp: Double?
    var gpuTemp: Double?
    var cpuUsage: Double
    var cpuPower: Double?
    var gpuPower: Double?
    var fanRPM: Double?      // 非水泵风扇（最高转速）
    var pumpRPM: Double?     // 水冷泵（>3000 RPM）
    var netDownMBps: Double
    var netUpMBps: Double
    var memPressure: Double
}

struct RigPeaks {
    var cpuTempMax: Double = 0
    var gpuTempMax: Double = 0
    var cpuUsageMax: Double = 0
    var fanMax: Double = 0
    var cpuPowerMax: Double = 0
    var gpuPowerMax: Double = 0
    var cpuTempMin: Double = 999
    var gpuTempMin: Double = 999
    var sampleCount: Int = 0
}

// MARK: - 防止睡眠（caffeinate 子进程，随 App 退出自动结束）

final class SleepBlocker {
    static let shared = SleepBlocker()
    static let storageKey = "ArmouryMac.preventSleep"

    private var process: Process?
    private var observer: NSObjectProtocol?
    private var started = false

    var isActive: Bool { process?.isRunning == true }
    var isEnabledSetting: Bool { UserDefaults.standard.bool(forKey: Self.storageKey) }

    func startMonitoring() {
        guard !started else { return }
        started = true
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.apply()
        }
        apply()
    }

    func set(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.storageKey)
        apply()
    }

    func apply() {
        let on = UserDefaults.standard.bool(forKey: Self.storageKey)
        if on {
            if process?.isRunning != true {
                let p = Process()
                p.launchPath = "/usr/bin/caffeinate"
                // -d 防显示器睡眠，-i 防空闲睡眠，-s 防系统睡眠，-w <pid> 随 App 退出自动退出
                p.arguments = ["-d", "-i", "-s", "-w", "\(getpid())"]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                process = p
            }
        } else {
            stop()
        }
    }

    func stop() {
        if let p = process, p.isRunning { p.terminate() }
        process = nil
    }
}

// MARK: - 网络延迟监控（外网 + 网关 ping，5 秒一次）

final class LatencyMonitor: ObservableObject {
    static let shared = LatencyMonitor()
    static let storageKey = "ArmouryMac.pingMonitor"

    @Published var latencyMs: Double? = nil        // 外网延迟（223.5.5.5）
    @Published var history: [Double?] = []         // 最近 120 个采样（约 10 分钟）
    @Published var gateway: String = ""
    @Published var gatewayLatencyMs: Double? = nil
    @Published var consecutiveFailures: Int = 0
    @Published var lastUpdate: Date? = nil

    // Wi-Fi 信号（CoreWLAN，5 秒一次，无需定位权限）
    @Published var wifiInterface: String = ""
    @Published var wifiRssi: Double? = nil
    @Published var wifiNoise: Double? = nil
    @Published var wifiRate: Double? = nil
    @Published var wifiChannel: String = ""
    @Published var wifiHistory: [Double?] = []

    private var timer: Timer?
    private var wifiTimer: Timer?
    private var inFlight = false
    private let externalHost = "223.5.5.5"
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let gw = Self.defaultGateway()
            DispatchQueue.main.async { self?.gateway = gw }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.probe()
        }
        timer?.tolerance = 1.0
        wifiTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.probeWifi()
        }
        wifiTimer?.tolerance = 1.0
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.probe()
            self?.probeWifi()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        wifiTimer?.invalidate()
        wifiTimer = nil
        started = false
    }

    /// 读取当前 Wi-Fi 信号强度 / 噪声 / 协商速率（CoreWLAN）
    func probeWifi() {
        DispatchQueue.global(qos: .utility).async {
            let iface = CWWiFiClient.shared().interface()
            let name = iface?.interfaceName ?? ""
            let rssi = iface?.rssiValue()
            let noise = iface?.noiseMeasurement()
            let rate = iface?.transmitRate()
            let ch = iface?.wlanChannel()?.channelNumber
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.wifiInterface = name
                self.wifiChannel = ch.map { "\($0)" } ?? ""
                if let r = rssi, r < 0, r > -120 {
                    self.wifiRssi = Double(r)
                    self.wifiNoise = (noise.map { Double($0) } ?? -90)
                    self.wifiRate = rate.map { Double($0) }
                    self.wifiHistory.append(Double(r))
                } else {
                    self.wifiRssi = nil
                    self.wifiNoise = nil
                    self.wifiRate = nil
                    if !self.wifiHistory.isEmpty { self.wifiHistory.append(nil) }
                }
                if self.wifiHistory.count > 120 { self.wifiHistory.removeFirst(self.wifiHistory.count - 120) }
            }
        }
    }

    func probe() {
        guard !inFlight else { return }
        let d = UserDefaults.standard
        if d.object(forKey: Self.storageKey) != nil, !d.bool(forKey: Self.storageKey) { return }
        inFlight = true
        let gw = gateway
        let host = externalHost
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ext = Self.ping(host)
            let gwMs = gw.isEmpty ? nil : Self.ping(gw)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.inFlight = false
                self.latencyMs = ext
                self.gatewayLatencyMs = gwMs
                self.lastUpdate = Date()
                self.history.append(ext)
                if self.history.count > 120 { self.history.removeFirst(self.history.count - 120) }
                if ext == nil {
                    self.consecutiveFailures += 1
                    if self.consecutiveFailures == 3 {
                        TempAlertNotifier.shared.notifyNetworkOffline()
                    }
                } else {
                    self.consecutiveFailures = 0
                }
            }
        }
    }

    /// 读取默认网关（route -n get default）
    static func defaultGateway() -> String {
        let out = rigShell("/sbin/route", ["-n", "get", "default"])
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("gateway:") {
                return line.dropFirst("gateway:".count).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    /// ping 一次，返回平均延迟 ms；失败返回 nil
    static func ping(_ host: String) -> Double? {
        let out = rigShell("/sbin/ping", ["-c", "1", "-W", "1000", "-t", "2", host])
        guard let r = out.range(of: "time=") else { return nil }
        let rest = out[r.upperBound...]
        let num = rest.prefix(while: { $0.isNumber || $0 == "." })
        return Double(num)
    }
}

// MARK: - 短时烤机测试（CPU 满载 30 秒，观察温度 / 风扇爬升）

final class StressTester: ObservableObject {
    static let shared = StressTester()
    @Published var running = false
    @Published var remaining: Int = 0
    @Published var total: Int = 30
    @Published var workers: Int = 0

    private var deadline = Date()
    private var ticker: Timer?
    private var stopFlag = false

    func start(seconds: Int = 30) {
        guard !running else { return }
        let n = max(1, ProcessInfo.processInfo.activeProcessorCount)
        running = true
        total = seconds
        remaining = seconds
        workers = n
        stopFlag = false
        deadline = Date().addingTimeInterval(Double(seconds))
        for _ in 0..<n {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var acc = 0.0
                var base = 1.0
                while self?.stopFlag == false && Date() < (self?.deadline ?? Date()) {
                    for _ in 0..<20000 {
                        base = sin(base + 0.001) * cos(base * 0.5 + acc)
                        acc += base * 0.0001
                    }
                    if acc > 1e9 || acc < -1e9 { acc = 0 }
                }
            }
        }
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let left = Int(max(0, self.deadline.timeIntervalSinceNow.rounded()))
            self.remaining = left
            if left <= 0 { self.finish() }
        }
    }

    func stop() {
        stopFlag = true
        finish()
    }

    private func finish() {
        stopFlag = true
        ticker?.invalidate()
        ticker = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.running = false
            self?.remaining = 0
        }
    }
}

// MARK: - Shell 辅助

func rigShell(_ path: String, _ args: [String], timeout: TimeInterval = 5) -> String {
    let task = Process()
    task.launchPath = path
    task.arguments = args
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = Pipe()
    do { try task.run() } catch { return "" }
    // 防止命令卡住：超时后强制结束
    let deadline = Date().addingTimeInterval(timeout)
    while task.isRunning && Date() < deadline {
        usleep(20_000)
    }
    if task.isRunning { task.terminate() }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
}
