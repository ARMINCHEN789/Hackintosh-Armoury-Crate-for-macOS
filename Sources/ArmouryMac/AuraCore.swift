import Foundation
import IOKit
import IOKit.hid

public let AsusUSBVendorID: Int = 0x0b05

public let AuraProductIDs: [Int] = [
    0x18f3,
    0x1872,
    0x1867,
    0x1889,
    0x19af,
]

public let AuraCommand: UInt8 = 0xec
public let AuraCommandLength = 65

public struct CommandColor: Hashable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public func scaled(by factor: Double) -> CommandColor {
        let f = max(0.0, min(1.0, factor))
        return CommandColor(
            r: UInt8(Double(r) * f),
            g: UInt8(Double(g) * f),
            b: UInt8(Double(b) * f)
        )
    }

    public static let white = CommandColor(r: 0xff, g: 0xff, b: 0xff)
    public static let black = CommandColor(r: 0x00, g: 0x00, b: 0x00)
    public static let red = CommandColor(r: 0xff, g: 0x00, b: 0x00)
    public static let green = CommandColor(r: 0x00, g: 0xff, b: 0x00)
    public static let blue = CommandColor(r: 0x00, g: 0x00, b: 0xff)
    public static let yellow = CommandColor(r: 0xff, g: 0xff, b: 0x00)
    public static let cyan = CommandColor(r: 0x00, g: 0xff, b: 0xff)
    public static let magenta = CommandColor(r: 0xff, g: 0x00, b: 0xff)
    public static let orange = CommandColor(r: 0xff, g: 0xa5, b: 0x00)
    public static let purple = CommandColor(r: 0x80, g: 0x00, b: 0x80)
    public static let pink = CommandColor(r: 0xff, g: 0xc0, b: 0xcb)
    public static let lime = CommandColor(r: 0x00, g: 0xff, b: 0x00)
    public static let teal = CommandColor(r: 0x00, g: 0x80, b: 0x80)
    public static let lavender = CommandColor(r: 0xe6, g: 0xe6, b: 0xfa)
    public static let brown = CommandColor(r: 0xa5, g: 0x2a, b: 0x2a)
    public static let beige = CommandColor(r: 0xf5, g: 0xf5, b: 0xdc)
    public static let maroon = CommandColor(r: 0x80, g: 0x00, b: 0x00)
    public static let olive = CommandColor(r: 0x80, g: 0x80, b: 0x00)
    public static let coral = CommandColor(r: 0xff, g: 0x7f, b: 0x50)
    public static let navy = CommandColor(r: 0x00, g: 0x00, b: 0x80)
    public static let aqua = CommandColor(r: 0x00, g: 0xff, b: 0xff)
    public static let grey = CommandColor(r: 0x80, g: 0x80, b: 0x80)
    public static let silver = CommandColor(r: 0xc0, g: 0xc0, b: 0xc0)
    public static let gold = CommandColor(r: 0xff, g: 0xd7, b: 0x00)
    
    public static var random: CommandColor {
        CommandColor(
            r: UInt8.random(in: 0...255),
            g: UInt8.random(in: 0...255),
            b: UInt8.random(in: 0...255)
        )
    }
    
    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }
    
    public init(hex: UInt32) {
        self.r = UInt8((hex >> 16) & 0xFF)
        self.g = UInt8((hex >> 8) & 0xFF)
        self.b = UInt8(hex & 0xFF)
    }
    
    public init?(hexString: String) {
        var hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        
        if hex.hasPrefix("#") {
            hex.removeFirst()
        }
        
        if hex.hasPrefix("0X") {
            hex.removeFirst(2)
        }
        
        guard hex.count == 6 else { return nil }
        
        var rgbValue: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&rgbValue) else { return nil }
        
        self.r = UInt8((rgbValue >> 16) & 0xFF)
        self.g = UInt8((rgbValue >> 8) & 0xFF)
        self.b = UInt8(rgbValue & 0xFF)
    }
    
    public var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }
    
    public func withBrightness(_ brightness: Double) -> CommandColor {
        let factor = max(0, min(1, brightness))
        // gamma 2.2 校正：LED 亮度感知非线性，线性缩放 4% 实际仍偏亮；
        // 用 gamma 校正后 4% → 0.075% → 几乎全暗，100% → 原值不变
        let gamma = pow(factor, 2.2)
        return CommandColor(
            r: UInt8(Double(r) * gamma),
            g: UInt8(Double(g) * gamma),
            b: UInt8(Double(b) * gamma)
        )
    }
}

public enum AuraDeviceType: String, CaseIterable {
    case mainboard = "主板芯片组"
    case memory = "内存"
    case cpu = "CPU"
    case gpu = "显卡"
    case keyboard = "键盘"
    case mouse = "鼠标"
    case headset = "耳机"
    case strip = "灯带"
    case fan = "风扇"
    case cooler = "散热器"
    case unknown = "其他"
    
    public var icon: String {
        switch self {
        case .mainboard: return "cpu"
        case .memory: return "memorychip"
        case .cpu: return "cpu.fill"
        case .gpu: return "rectangle.fill"
        case .keyboard: return "keyboard"
        case .mouse: return "pointy.fill"
        case .headset: return "headphones"
        case .strip: return "light.strip.horizontal"
        case .fan: return "fanblades"
        case .cooler: return "snowflake"
        case .unknown: return "questionmark.circle"
        }
    }
    
    public var color: String {
        switch self {
        case .mainboard: return "绿色"
        case .memory: return "蓝色"
        case .cpu: return "橙色"
        case .gpu: return "紫色"
        case .keyboard: return "青色"
        case .mouse: return "粉色"
        case .headset: return "黄色"
        case .strip: return "红色"
        case .fan: return "白色"
        case .cooler: return "浅蓝色"
        case .unknown: return "灰色"
        }
    }
    
    public static func detect(from name: String, productId: Int? = nil) -> AuraDeviceType {
        let lowercased = name.lowercased()
        
        if lowercased.contains("mainboard") || lowercased.contains("motherboard") || lowercased.contains("主板") {
            return .mainboard
        }
        if lowercased.contains("memory") || lowercased.contains("dram") || lowercased.contains("ram") || lowercased.contains("内存") {
            return .memory
        }
        if lowercased.contains("cpu") || lowercased.contains("processor") || lowercased.contains("处理器") {
            return .cpu
        }
        if lowercased.contains("gpu") || lowercased.contains("graphics") || lowercased.contains("显卡") {
            return .gpu
        }
        if lowercased.contains("keyboard") || lowercased.contains("键盘") {
            return .keyboard
        }
        if lowercased.contains("mouse") || lowercased.contains("鼠标") {
            return .mouse
        }
        if lowercased.contains("headset") || lowercased.contains("headphone") || lowercased.contains("耳机") {
            return .headset
        }
        if lowercased.contains("strip") || lowercased.contains("灯带") {
            return .strip
        }
        if lowercased.contains("fan") || lowercased.contains("风扇") {
            return .fan
        }
        if lowercased.contains("cooler") || lowercased.contains("散热") {
            return .cooler
        }
        
        if let pid = productId {
            if pid == 0x19af || pid == 0x18f3 || pid == 0x1872 || pid == 0x1867 || pid == 0x1889 {
                return .mainboard
            }
        }
        
        return .unknown
    }
}

public class HIDDevice: Identifiable, ObservableObject {
    public let id = UUID()
    public let device: IOHIDDevice
    public let name: String
    public let vendorId: Int
    public let productId: Int
    @Published public var isLightOn: Bool = false
    @Published public var currentColor: CommandColor = .white
    @Published public var currentEffect: AuraEffect = .static
    
    public var deviceType: AuraDeviceType {
        return AuraDeviceType.detect(from: name, productId: productId)
    }
    
    public init(device: IOHIDDevice) {
        self.device = device
        self.name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
        self.vendorId = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        self.productId = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
    }
}

public enum AuraUSBControllerError: Error {
    case commandTooLong
    case invalidResponse(code: IOReturn)
    case noDeviceFound
}

// 0xEC 协议的灯效通道：0=主板板载灯区，1/2=5V ARGB 接口。
// 12V RGB 接口与板载灯区共用 CH0（UI 上是镜像卡）。
// 内存条 RGB 走 SMBus（pci8086,7aa3，ENE AUDA 控制器 @ 0x71/0x73），
// 由 AuraSMBus.kext 提供，见 MemoryLighting.swift。
public enum AuraZone: Int, CaseIterable, Identifiable {
    case all = -1
    case mainboard = 0
    case argb1 = 1      // ADD GEN2_1（direct 通道 1）
    case argb2 = 2      // ADD GEN2_2（direct 通道 2）
    case argb3 = 5      // ADD GEN2_3（direct 通道 3）
    case rgb12 = 3      // 12V RGB 接口（与板载灯区同通道，配置镜像）
    case memory = 4     // 内存灯效（SMBus ENE，独立控制器）

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .all: return "整体灯效"
        case .mainboard: return "主板灯效"
        case .argb1: return "ADD GEN2_1"
        case .argb2: return "ADD GEN2_2"
        case .argb3: return "ADD GEN2_3"
        case .rgb12: return "12V RGB 接口"
        case .memory: return "内存灯效"
        }
    }

    public var subtitle: String {
        switch self {
        case .all: return "ALL CHANNELS · 一键同步"
        case .mainboard: return "DIRECT 0 · 板载灯区"
        case .argb1: return "DIRECT 1 · 5V ADD GEN2_1"
        case .argb2: return "DIRECT 2 · 5V ADD GEN2_2"
        case .argb3: return "DIRECT 3 · 5V ADD GEN2_3"
        case .rgb12: return "12V RGB HEADER · 与板载灯区同通道"
        case .memory: return "SMBUS · ENE DRAM RGB"
        }
    }

    public var icon: String {
        switch self {
        case .all: return "sparkles"
        case .mainboard: return "cpu"
        case .argb1: return "light.strip.horizontal"
        case .argb2: return "fanblades"
        case .argb3: return "light.strip.horizontal"
        case .rgb12: return "lightbulb"
        case .memory: return "memorychip"
        }
    }

    /// direct 通道号（0=板载，1/2/3=ADD GEN2_1/2/3，各 120 颗）
    public var directChannel: UInt8? {
        switch self {
        case .mainboard, .rgb12: return 0
        case .argb1: return 1
        case .argb2: return 2
        case .argb3: return 3
        case .all, .memory: return nil
        }
    }

    /// 走 Aura USB 控制器的灯效通道（内存走 SMBus，不在其中）
    public var channels: [UInt8] {
        switch self {
        case .all: return [0, 1, 2]
        case .mainboard, .rgb12: return [0]
        case .argb1: return []
        case .argb2: return []
        case .argb3: return []
        case .memory: return []
        }
    }

    /// USB 上的分区卡（不含整体与内存）
    public static var usbZones: [AuraZone] { [.mainboard, .rgb12, .argb1, .argb2, .argb3] }
}

public struct AuraConnectedDevice {
    public let effectChannel: UInt8
    public let directChannel: UInt8
    public let numberOfLEDs: UInt8
    public let type: AuraConnectedDeviceType
}

public enum AuraConnectedDeviceType {
    case fixed
    case addressable
}

public struct AuraUSBDeviceConfiguration {
    private let data: Data
    
    public init(data: Data) {
        self.data = data
    }
    
    public var addressableChannelCount: UInt8 {
        data[0x02]
    }
    
    public var mainboardLEDCount: UInt8 {
        data[0x1b]
    }
    
    private func offsetForDevice(at index: UInt8) -> Int {
        return 6 * (Int(index) + 1)
    }
    
    public func addressableLEDCount(at index: UInt8) -> UInt8 {
        let offset = offsetForDevice(at: index)
        return data[offset + 0x0]
    }
    
    public var rootDevice: AuraConnectedDevice {
        AuraConnectedDevice(
            effectChannel: 0x0,
            directChannel: 0x4,
            numberOfLEDs: mainboardLEDCount,
            type: .fixed
        )
    }
    
    public var addressableDevices: [AuraConnectedDevice] {
        (0..<addressableChannelCount).map { index -> AuraConnectedDevice in
            AuraConnectedDevice(
                effectChannel: index + 1,
                directChannel: index,
                numberOfLEDs: addressableLEDCount(at: index),
                type: .addressable
            )
        }
    }
}

public struct AuraProbeInfo {
    public let firmware: String
    public let onboardLEDs: Int
    public let argbChannels: Int
    public let argbLEDs: [Int]
}

public class AuraUSBController {
    private let device: HIDDevice
    // 最近一次读到的 0xB0 配置表原始数据（自动适配依据）
    private var lastConfigData: Data?

    public init(device: HIDDevice) {
        self.device = device
    }

    // MARK: - 自动适配（配置表实测值，解析失败回退安全默认值）

    private func validated(_ raw: UInt8, in range: ClosedRange<Int>, fallback: Int) -> Int {
        let v = Int(raw)
        return range.contains(v) ? v : fallback
    }

    /// 板载灯区 LED 数（2...20，默认 8）。上限 20 是 0x36 命令 65 字节的硬限制。
    public func onboardLEDCount() -> Int {
        let v = lastConfigData.map { validated(AuraUSBDeviceConfiguration(data: $0).mainboardLEDCount, in: 2...20, fallback: 8) }
        return v ?? 8
    }

    /// ARGB 通道数（1...4，默认 2）
    public func addressableChannelCount() -> Int {
        let v = lastConfigData.map { validated(AuraUSBDeviceConfiguration(data: $0).addressableChannelCount, in: 1...4, fallback: 2) }
        return max(1, v ?? 2)
    }

    /// 指定 ARGB 通道的 LED 数（8...240，默认 120）。
    /// 下限 8：部分固件配置表偏移失效会解析出极小值；Direct 写多无害、写少会导致灯带不亮。
    public func addressableLEDCount(_ index: UInt8) -> Int {
        let v = lastConfigData.map { validated(AuraUSBDeviceConfiguration(data: $0).addressableLEDCount(at: index), in: 8...240, fallback: 120) }
        return v ?? 120
    }

    /// 连接探测：固件版本字符串 + 实测通道 / LED 配置
    public func probeInfo() -> AuraProbeInfo {
        var fw = ""
        var onboard = 8
        var argbCount = 2
        var argbLEDs: [Int] = []
        do {
            try openDevice()
            try getFirmwareVersion()
            Thread.sleep(forTimeInterval: 0.12)
            fw = firmwareName()
            Thread.sleep(forTimeInterval: 0.05)
            _ = try getConfigurationTable()
            onboard = onboardLEDCount()
            argbCount = addressableChannelCount()
            argbLEDs = (0..<argbCount).map { addressableLEDCount(UInt8($0)) }
        } catch {
            // 探测失败不影响主功能，全部保持默认值
        }
        return AuraProbeInfo(firmware: fw.isEmpty ? "—" : fw,
                             onboardLEDs: onboard,
                             argbChannels: argbCount,
                             argbLEDs: argbLEDs)
    }
    
    /// Direct 模式通道表：按控制器实测 LED 数动态生成（effect 通道 0=板载 direct 通道 4，1/2=ARGB direct 通道 0/1）
    private func directChannelTable() -> [(effectChannel: UInt8, directChannel: UInt8, ledCount: Int)] {
        var table = [(effectChannel: UInt8(0), directChannel: UInt8(4), ledCount: onboardLEDCount())]
        for i in 0..<addressableChannelCount() {
            table.append((UInt8(i + 1), UInt8(i), addressableLEDCount(UInt8(i))))
        }
        return table
    }

    public func setEffectOn(color: CommandColor = .white, effect: AuraEffect = .static) throws {
        try openDevice()

        print("Initializing device...")
        try getFirmwareVersion()
        Thread.sleep(forTimeInterval: 0.1)
        try getConfigurationTable()
        Thread.sleep(forTimeInterval: 0.1)

        if effect == .direct {
            print("Setting lights to on using Direct mode...")

            for channel in directChannelTable() {
                print("  Effect Channel \(channel.effectChannel), Direct Channel \(channel.directChannel)...")
                
                try setEffect(effect: .direct, effectChannel: channel.effectChannel)
                Thread.sleep(forTimeInterval: 0.05)
                
                let colors = [CommandColor](repeating: color, count: channel.ledCount)
                
                let chunkSize = 20
                let chunks = colors.chunked(into: chunkSize)
                
                for (index, chunk) in chunks.enumerated() {
                    let apply = index == chunks.count - 1
                    try setDirect(chunk, startLED: UInt8(index * chunkSize), channel: channel.directChannel, apply: apply)
                }
            }
        } else {
            print("Setting lights to on using built-in effect: \(effect.name)...")
            
            for effectChannel in 0...2 {
                print("  Effect Channel \(effectChannel)...")
                try setBuiltInEffect(effect: effect, color: color, effectChannel: UInt8(effectChannel))
                Thread.sleep(forTimeInterval: 0.05)
            }
            
            try commit()
            Thread.sleep(forTimeInterval: 0.05)
        }
        
        print("✓ All lights turned on with effect: \(effect.name)")
    }
    
    public func setEffectOn() throws {
        try setEffectOn(color: .white, effect: .static)
    }
    
    public func setBuiltInEffect(effect: AuraEffect, color: CommandColor, effectChannel: UInt8) throws {
        try setEffect(effect: effect, effectChannel: effectChannel)

        // 实测（AULA3-6K75-0309）：彩色循环(4) / 星夜(13) 在写入 0x36 颜色包后会被打断成全灭；
        // 彩虹(5) / 雨滴(22) 不需要颜色包。因此只有可着色的内置效果才继续写颜色。
        Thread.sleep(forTimeInterval: 0.05)
        guard effect.writesColorPacket else { return }
        let isFixed = effectChannel == 0
        // 板载区按实测 LED 数写入（0x36 65 字节限制下最多 20），ARGB 区写 1 个基准色
        let ledCount = isFixed ? onboardLEDCount() : 1
        let colors = [CommandColor](repeating: color, count: ledCount)
        try setColors(colors, startLED: 0, channel: effectChannel, isFixed: isFixed)
    }

    /// 仅写入指定灯效区域（或整体同步），0xEC / 65B HID FeatureReport
    public func applyZone(_ zone: AuraZone, effect: AuraEffect, color: CommandColor) throws {
        try openDevice()
        try getFirmwareVersion()
        Thread.sleep(forTimeInterval: 0.08)
        _ = try getConfigurationTable()
        Thread.sleep(forTimeInterval: 0.08)

        if effect == .off {
            try applyOffAll()
            print("✓ \(zone.title) -> 关闭")
            return
        }
        for ch in zone.channels {
            try setBuiltInEffect(effect: effect, color: color, effectChannel: ch)
            Thread.sleep(forTimeInterval: 0.04)
        }
        try commit()
        Thread.sleep(forTimeInterval: 0.04)
        print("✓ \(zone.title) -> \(effect.name), channels \(zone.channels.map(String.init).joined(separator: ","))")
    }

    /// 全通道关灯：实测本机固件只把 ch0 写 mode 0 不会熄灯，
    /// 必须三通道都写 mode 0 + 三通道黑色颜色包（0x36）+ commit 才全灭。
    private func applyOffAll() throws {
        for ch in UInt8(0)...2 {
            try setEffect(effect: .off, effectChannel: ch)
            Thread.sleep(forTimeInterval: 0.04)
            let n = ch == 0 ? max(1, onboardLEDCount()) : 1
            try setColors([CommandColor](repeating: .black, count: n),
                          startLED: 0, channel: ch, isFixed: ch == 0)
            Thread.sleep(forTimeInterval: 0.04)
        }
        try commit()
        Thread.sleep(forTimeInterval: 0.04)
    }

    /// 分区 Direct 直控：把该区全部 LED 涂成同一颜色
    /// 实测 direct 通道：0=板载 20 颗，1/2/3=ADD GEN2_1/2/3 各 120 颗
    public func applyDirect(zone: AuraZone, color: CommandColor) throws {
        try openDevice()
        try send(commandBytes: [AuraCommand, 0x82]); readAck()
        _ = try getConfigurationTable(); readAck()
        for ch in UInt8(0)...3 {
            try setEffect(effect: .direct, effectChannel: ch)
            readAck()
        }
        let targets: [(UInt8, Int)]
        switch zone {
        case .all: targets = [(0, 20), (1, 120), (2, 120), (3, 120)]
        case .mainboard, .rgb12: targets = [(0, 20)]
        case .argb1: targets = [(1, 120)]
        case .argb2: targets = [(2, 120)]
        case .argb3: targets = [(3, 120)]
        case .memory: return
        }
        for (dc, leds) in targets {
            let chunks = [CommandColor](repeating: color, count: leds).chunked(into: 20)
            for (i, chunk) in chunks.enumerated() {
                try setDirect(chunk, startLED: UInt8(i * 20), channel: dc, apply: i == chunks.count - 1)
                readAck()
            }
        }
        try commit()
        print("✓ \(zone.title) Direct -> \(color.hexString)")
    }

    public func setEffectOff() throws {
        try openDevice()
        
        print("Initializing device...")
        try getFirmwareVersion()
        Thread.sleep(forTimeInterval: 0.1)
        try getConfigurationTable()
        Thread.sleep(forTimeInterval: 0.1)
        
        print("Setting lights to off...")
        try applyOffAll()
        print("✓ All lights turned off")
    }
    
    public func setDirectColor(_ color: CommandColor) throws {
        try openDevice()
        
        print("Initializing device...")
        try getFirmwareVersion()
        Thread.sleep(forTimeInterval: 0.1)
        try getConfigurationTable()
        Thread.sleep(forTimeInterval: 0.1)
        
        print("Setting direct color...")

        for channel in directChannelTable() {
            print("  Effect Channel \(channel.effectChannel), Direct Channel \(channel.directChannel)...")
            
            try setEffect(effect: .direct, effectChannel: channel.effectChannel)
            Thread.sleep(forTimeInterval: 0.05)
            
            let colors = [CommandColor](repeating: color, count: channel.ledCount)
            
            let chunkSize = 20
            let chunks = colors.chunked(into: chunkSize)
            
            for (index, chunk) in chunks.enumerated() {
                let apply = index == chunks.count - 1
                try setDirect(chunk, startLED: UInt8(index * chunkSize), channel: channel.directChannel, apply: apply)
            }
        }
        
        print("✓ Color set to RGB(\(color.r), \(color.g), \(color.b))")
    }
    
    /// 读取 0xEC HID 输入应答。实测（AULA3-6K75-0309）：direct 流式帧必须一包一应答，
    /// 否则固件只认第一帧、灯会停在固定彩色。
    private func readAck() {
        usleep(8_000)
        var buf = [UInt8](repeating: 0, count: AuraCommandLength)
        var len = AuraCommandLength
        _ = IOHIDDeviceGetReport(device.device, kIOHIDReportTypeInput, CFIndex(AuraCommand), &buf, &len)
    }

    /// 软件动画：切换到 direct 模式（只在动画启动时执行一次）
    /// 实测（AULA3-6K75-0309）：必须 ch0/1/2/3 全部切 direct(0xFF) 才接受 EC 40 帧。
    /// direct 通道映射：0=板载灯（20 颗），1/2/3=ADD GEN2_1/2/3（各 120 颗）。
    public func prepareDirect(effectChannel: UInt8) throws {
        try openDevice()
        try send(commandBytes: [AuraCommand, 0x82]); readAck()
        _ = try getConfigurationTable(); readAck()
        for ch in UInt8(0)...3 {
            try setEffect(effect: .direct, effectChannel: ch)
            readAck()
        }
    }

    /// 软件动画：写入一帧 direct 颜色（EC 40，按 20 颗分包，最后一包带 apply 位）
    /// 每包之后读一次 HID 应答，保证固件真正提交这一帧。
    public func sendDirectFrame(colors: [CommandColor], channel: UInt8 = 0) throws {
        guard !colors.isEmpty else { return }
        let chunkSize = 20
        let chunks = colors.chunked(into: chunkSize)
        for (index, chunk) in chunks.enumerated() {
            let apply: UInt8 = index == chunks.count - 1 ? 0x80 : 0x00
            try send(commandBytes: [
                AuraCommand,
                0x40,
                apply | channel,
                UInt8(index * chunkSize),
                UInt8(chunk.count),
            ] + chunk.flatMap { [$0.r, $0.g, $0.b] })
            readAck()
        }
    }

    private func setDirect(_ rgbs: [CommandColor], startLED: UInt8, channel: UInt8, apply: Bool) throws {
        try send(commandBytes: [
            AuraCommand,
            0x40,
            (apply ? 0x80 : 0x00) | channel,
            startLED,
            UInt8(rgbs.count)
        ] + rgbs.flatMap { [$0.r, $0.g, $0.b] })
    }
    
    private func getFirmwareVersion() throws {
        try send(commandBytes: [
            AuraCommand,
            0x82,
        ])
    }
    
    private func getConfigurationTable() throws -> AuraUSBDeviceConfiguration {
        try send(commandBytes: [
            AuraCommand,
            0xb0,
        ])

        Thread.sleep(forTimeInterval: 0.2)

        let report = UnsafeMutablePointer<UInt8>.allocate(capacity: AuraCommandLength)
        defer { report.deallocate() }

        var reportLength = AuraCommandLength

        let result = IOHIDDeviceGetReport(
            device.device,
            kIOHIDReportTypeInput,
            CFIndex(AuraCommand),
            report,
            &reportLength
        )

        if result != kIOReturnSuccess {
            print("Warning: Could not read configuration, using defaults")
            lastConfigData = nil
            return AuraUSBDeviceConfiguration(data: Data(repeating: 0, count: 64))
        }

        let data = Data(bytes: report, count: reportLength)
        lastConfigData = data
        return AuraUSBDeviceConfiguration(data: data)
    }

    /// 固件版本字符串（0x82 响应为可打印 ASCII，如 "AULA3-A"）
    private func firmwareName() -> String {
        let report = UnsafeMutablePointer<UInt8>.allocate(capacity: AuraCommandLength)
        defer { report.deallocate() }
        var reportLength = AuraCommandLength
        guard IOHIDDeviceGetReport(
            device.device,
            kIOHIDReportTypeInput,
            CFIndex(AuraCommand),
            report,
            &reportLength
        ) == kIOReturnSuccess else { return "" }

        let bytes = UnsafeBufferPointer(start: report, count: reportLength)
        let chars = bytes.dropFirst(2).prefix { $0 >= 0x20 && $0 <= 0x7E }
        let s = String(String.UnicodeScalarView(chars.compactMap { UnicodeScalar($0) }))
        return s.trimmingCharacters(in: .whitespaces)
    }
    
    private func setEffect(effect: AuraEffect, effectChannel: UInt8) throws {
        try send(commandBytes: [
            AuraCommand,
            0x35,
            effectChannel,
            0x0,
            0x0,
            UInt8(effect.rawValue),
        ])
    }
    
    private func setColors(_ rgbs: [CommandColor], startLED: UInt8, channel: UInt8, isFixed: Bool) throws {
        if rgbs.isEmpty { return }
        
        let padding = [UInt8](repeating: 0, count: Int(startLED) * 3)
        
        try send(commandBytes: [
            AuraCommand,
            0x36,
            channel,
            isFixed ? 0xff : 0x0,
            0x0,
        ] + padding + rgbs.flatMap { [$0.r, $0.g, $0.b] })
    }
    
    private func commit() throws {
        try send(commandBytes: [
            AuraCommand,
            0x3f,
            0x55
        ])
    }
    
    private func openDevice() throws {
        let result = IOHIDDeviceOpen(device.device, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            throw AuraUSBControllerError.invalidResponse(code: result)
        }
    }
    
    private func send(commandBytes: [UInt8]) throws {
        guard commandBytes.count <= AuraCommandLength else {
            throw AuraUSBControllerError.commandTooLong
        }
        
        var bytes = commandBytes + [UInt8](repeating: 0, count: AuraCommandLength - commandBytes.count)
        
        let response = IOHIDDeviceSetReport(
            device.device,
            kIOHIDReportTypeOutput,
            CFIndex(AuraCommand),
            &bytes,
            bytes.count
        )
        
        if response != kIOReturnSuccess {
            throw AuraUSBControllerError.invalidResponse(code: response)
        }
    }
}

public enum AuraEffect: Int, CaseIterable {
    case off = 0
    case `static` = 1
    case breathing = 2
    case flashing = 3
    case spectrumCycle = 4
    case rainbow = 5
    case spectrumCycleBreathing = 6
    case chaseFade = 7
    case spectrumCycleChaseFade = 8
    case chase = 9
    case spectrumCycleChase = 10
    case spectrumCycleWave = 11
    case chaseRainbowPulse = 12
    case starryNight = 13
    case rain = 22
    case music = 14
    case direct = 0xff

    /// 写 0x36 颜色包是否安全。实测（AULA3-6K75-0309）：
    /// 可着色效果 + 旧版一直带颜色写入且有效的 7/8/9 返回 true；
    /// 彩色循环(4) / 星夜(13) 带颜色包会被打断成全灭，彩虹(5) / 雨滴(22) 不需要颜色 → false。
    public var writesColorPacket: Bool {
        switch self {
        case .static, .breathing, .flashing, .chaseFade, .spectrumCycleChaseFade, .chase:
            return true
        default:
            return false
        }
    }
    
    public var isColorable: Bool {
        switch self {
        case .off: return false
        case .static: return true
        case .breathing: return true
        case .flashing: return true
        case .spectrumCycle: return false
        case .rainbow: return false
        case .spectrumCycleBreathing: return false
        case .chaseFade: return true
        case .spectrumCycleChaseFade: return false
        case .chase: return true
        case .spectrumCycleChase: return false
        case .spectrumCycleWave: return false
        case .chaseRainbowPulse: return false
        case .starryNight: return false
        case .rain: return false
        case .music: return false
        case .direct: return false
        }
    }
    
    public var name: String {
        switch self {
        case .off: return "关闭"
        case .static: return "静态"
        case .breathing: return "呼吸"
        case .flashing: return "闪烁"
        case .spectrumCycle: return "光谱循环"
        case .rainbow: return "彩虹"
        case .spectrumCycleBreathing: return "光谱呼吸"
        case .chaseFade: return "追逐渐变"
        case .spectrumCycleChaseFade: return "光谱追逐渐变"
        case .chase: return "追逐"
        case .spectrumCycleChase: return "光谱追逐"
        case .spectrumCycleWave: return "光谱波浪"
        case .chaseRainbowPulse: return "彩虹脉冲"
        case .starryNight: return "星空"
        case .rain: return "雨滴"
        case .music: return "音乐"
        case .direct: return "直接控制"
        }
    }
    
    public static var effects: [Self] {
        let hiddenEffects: [Self] = [.direct]
        return Self.allCases.filter { !hiddenEffects.contains($0) }
    }
}

public extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}

public class DeviceFinder {
    public var foundDevices: [HIDDevice] = []
    public var timeoutOccurred = false
    
    public init() {}
    
    public func findAuraDevices() -> [HIDDevice] {
        let managerRef = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        
        var deviceMatches: [[String: Any]] = []
        for productId in AuraProductIDs {
            deviceMatches.append([
                kIOHIDProductIDKey: productId,
                kIOHIDVendorIDKey: AsusUSBVendorID
            ])
        }
        
        print("Looking for devices with VendorID: 0x\(String(AsusUSBVendorID, radix: 16))")
        print("ProductIDs: \(AuraProductIDs.map { "0x\(String($0, radix: 16))" })")
        
        IOHIDManagerSetDeviceMatchingMultiple(managerRef, deviceMatches as CFArray)
        
        IOHIDManagerScheduleWithRunLoop(
            managerRef,
            CFRunLoopGetCurrent(),
            CFRunLoopMode.defaultMode.rawValue
        )
        
        let openResult = IOHIDManagerOpen(managerRef, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openResult == kIOReturnSuccess else {
            print("Failed to open HID Manager: \(openResult)")
            return []
        }
        
        print("HID Manager opened successfully")
        
        let matchingCallback: IOHIDDeviceCallback = { inContext, inResult, inSender, inIOHIDDeviceRef in
            let this: DeviceFinder = Unmanaged<DeviceFinder>.fromOpaque(inContext!).takeUnretainedValue()
            this.deviceAdded(inResult, inSender: inSender!, inIOHIDDeviceRef: inIOHIDDeviceRef)
        }
        
        IOHIDManagerRegisterDeviceMatchingCallback(
            managerRef,
            matchingCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )
        
        print("Waiting for device callback (5 seconds timeout)...")
        
        // 找到设备后回调里会立即 CFRunLoopStop，未找到时最多等 4 秒
        let timeout: TimeInterval = 4.0
        CFRunLoopRunInMode(CFRunLoopMode.defaultMode, timeout, false)
        
        if let devicesSet = IOHIDManagerCopyDevices(managerRef) {
            let devices = devicesSet as! Set<IOHIDDevice>
            print("Checking \(devices.count) device(s) from HID Manager...")
            
            for device in devices {
                let hidDevice = HIDDevice(device: device)
                if !foundDevices.contains(where: { $0.productId == hidDevice.productId }) {
                    print("✓ Device found via direct query!")
                    print("  Name: \(hidDevice.name)")
                    print("  Vendor ID: 0x\(String(hidDevice.vendorId, radix: 16))")
                    print("  Product ID: 0x\(String(hidDevice.productId, radix: 16))")
                    print("  Type: \(hidDevice.deviceType.rawValue)")
                    foundDevices.append(hidDevice)
                }
            }
        }
        
        print("Total devices found: \(foundDevices.count)")
        return foundDevices
    }
    
    private func deviceAdded(_ inResult: IOReturn, inSender: UnsafeMutableRawPointer, inIOHIDDeviceRef: IOHIDDevice!) {
        let device = HIDDevice(device: inIOHIDDeviceRef)
        
        if !foundDevices.contains(where: { $0.productId == device.productId }) {
            print("✓ Device found via callback!")
            print("  Name: \(device.name)")
            print("  Vendor ID: 0x\(String(device.vendorId, radix: 16))")
            print("  Product ID: 0x\(String(device.productId, radix: 16))")
            print("  Type: \(device.deviceType.rawValue)")
            foundDevices.append(device)
            // 已拿到控制器，立即结束等待，不再空等到超时
            CFRunLoopStop(CFRunLoopGetCurrent())
        } else {
            print("  Device already in list: \(device.name)")
        }
    }
}

public func listAllHIDDevices() {
    print("\nListing all HID devices on system:")
    print("===================================")
    
    let managerRef = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(managerRef, nil)
    
    IOHIDManagerScheduleWithRunLoop(
        managerRef,
        CFRunLoopGetCurrent(),
        CFRunLoopMode.defaultMode.rawValue
    )
    
    let openResult = IOHIDManagerOpen(managerRef, IOOptionBits(kIOHIDOptionsTypeNone))
    guard openResult == kIOReturnSuccess else {
        print("Failed to open HID Manager for listing: \(openResult)")
        return
    }
    
    CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.5, false)
    
    guard let devicesSet = IOHIDManagerCopyDevices(managerRef) else {
        print("No devices found")
        return
    }
    
    let devices = devicesSet as! Set<IOHIDDevice>
    
    var asusDevices: [(name: String, vendorId: Int, productId: Int, usagePage: Int, usage: Int)] = []
    
    for device in devices {
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
        let vendorId = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        let productId = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        let usagePage = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsagePageKey as CFString) as? Int ?? 0
        let usage = IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int ?? 0
        
        if vendorId == AsusUSBVendorID {
            asusDevices.append((name: name, vendorId: vendorId, productId: productId, usagePage: usagePage, usage: usage))
        }
    }
    
    if asusDevices.isEmpty {
        print("No ASUS devices (VendorID: 0x\(String(AsusUSBVendorID, radix: 16))) found")
    } else {
        print("Found \(asusDevices.count) ASUS device(s):")
        for (index, device) in asusDevices.enumerated() {
            print("  [\(index + 1)] \(device.name)")
            print("      Vendor ID: 0x\(String(device.vendorId, radix: 16))")
            print("      Product ID: 0x\(String(device.productId, radix: 16))")
            print("      Usage Page: 0x\(String(device.usagePage, radix: 16))")
            print("      Usage: 0x\(String(device.usage, radix: 16))")
            
            let isKnown = AuraProductIDs.contains(device.productId)
            let isLikelyController = device.usagePage == 0xFF00 || device.usagePage == 0xFF89
            
            if isKnown {
                print("      Status: ✓ SUPPORTED Aura Controller")
            } else if isLikelyController {
                print("      Status: ⚠️  POTENTIAL Aura Controller (add to AuraProductIDs)")
                print("      Suggested: Add 0x\(String(device.productId, radix: 16)) to AuraProductIDs array")
            } else {
                print("      Status: ✗ Not an Aura Controller")
            }
        }
    }
}

public func findAuraDevice() -> HIDDevice? {
    listAllHIDDevices()
    
    print("\nSearching for Aura device...")
    print("=============================")
    
    let finder = DeviceFinder()
    return finder.findAuraDevices().first
}

public func findAuraDevices() -> [HIDDevice] {
    listAllHIDDevices()
    
    print("\nSearching for Aura devices...")
    print("=============================")
    
    let finder = DeviceFinder()
    return finder.findAuraDevices()
}

public func groupDevicesByType(_ devices: [HIDDevice]) -> [AuraDeviceType: [HIDDevice]] {
    var grouped: [AuraDeviceType: [HIDDevice]] = [:]
    
    for device in devices {
        let type = device.deviceType
        if grouped[type] == nil {
            grouped[type] = []
        }
        grouped[type]?.append(device)
    }
    
    return grouped
}
