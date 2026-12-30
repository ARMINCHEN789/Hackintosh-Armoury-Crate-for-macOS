import Foundation
import IOKit

// MARK: - 内存灯效（SMBus ENE AUDA 控制器）
//
// 内存条 RGB 不走 Aura USB 控制器，而是挂在 PCH SMBus（Intel pci8086,7aa3）上，
// 由 AuraSMBus.kext（内核驱动）提供总线原语，这里通过 UserClient 调用。
// 协议与 OpenRGB ENESMBusController 一致：
//   - 设寄存器指针: SMBus write-word (cmd 0x00, 16 位寄存器地址字节交换)
//   - 读寄存器:     SMBus read-byte  (cmd 0x81)
//   - 写寄存器:     SMBus write-byte (cmd 0x01)
//   - 生效:         写 0x80A0 = 0x01
// 实测本机：两条内存 @ 0x71 / 0x73，固件名 AUDA0-E6K5-0101，各 8 颗 LED。

public struct MemoryStick: Identifiable, Equatable {
    public let address: UInt8       // SMBus 7 位地址
    public let name: String         // 固件字符串，如 AUDA0-E6K5-0101
    public let ledCount: Int        // 每条内存 LED 数（配置表 zone0）
    public let mode: Int            // 当前内部灯效模式
    public let direct: Bool         // 是否处于 direct 模式
    public let v2: Bool             // V2 寄存器布局（AUDA0-E6K5 等二代控制器：颜色区 0x8100/0x8160）
    public var id: UInt8 { address }
}

/// AuraSMBus.kext UserClient 的薄封装（每轮操作独立打开/关闭，与 smb_scan 一致）
final class SMBusBridge {
    private var conn: io_connect_t = 0

    deinit { close() }

    func open() -> Bool {
        if conn != 0 { return true }
        var iterator: io_iterator_t = 0
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("com_vk_AuraSMBusDriver"), &iterator)
        guard kr == KERN_SUCCESS else { return false }
        let service = IOIteratorNext(iterator)
        IOObjectRelease(iterator)
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let openKr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard openKr == KERN_SUCCESS else { conn = 0; return false }
        return true
    }

    func close() {
        if conn != 0 { IOServiceClose(conn); conn = 0 }
    }

    // selector 0: probe(addr) -> 1 ACK / 0 NACK
    func probeAddr(_ addr: UInt8) -> Bool {
        var out: UInt64 = 0
        var oc: UInt32 = 1
        let kr = IOConnectCallScalarMethod(conn, 0, [UInt64(addr & 0x7F)], 1, &out, &oc)
        return kr == KERN_SUCCESS && out == 1
    }

    // selector 1: readByte(addr, cmd) -> value（负值表示错误）
    func readByte(_ addr: UInt8, _ cmd: UInt8) -> UInt8? {
        var out: UInt64 = 0
        var oc: UInt32 = 1
        let kr = IOConnectCallScalarMethod(conn, 1, [UInt64(addr), UInt64(cmd)], 2, &out, &oc)
        guard kr == KERN_SUCCESS, Int64(bitPattern: out) >= 0 else { return nil }
        return UInt8(out & 0xFF)
    }

    // selector 2: writeByte(addr, cmd, val)
    func writeByte(_ addr: UInt8, _ cmd: UInt8, _ val: UInt8) -> Bool {
        IOConnectCallScalarMethod(conn, 2, [UInt64(addr), UInt64(cmd), UInt64(val)], 3, nil, nil) == KERN_SUCCESS
    }

    // selector 6: writeWord(addr, cmd, val16)
    func writeWord(_ addr: UInt8, _ cmd: UInt8, _ val: UInt16) -> Bool {
        IOConnectCallScalarMethod(conn, 6, [UInt64(addr), UInt64(cmd), UInt64(val)], 3, nil, nil) == KERN_SUCCESS
    }
}

/// ENE 寄存器访问（对齐 OpenRGB ENERegisterRead / ENERegisterWrite / ENERegisterWriteBlock）
private enum ENE {
    static let deviceName: UInt16    = 0x1000
    static let cfgZone0LEDs: UInt16  = 0x1C03
    static let colorsDirect: UInt16  = 0x8000   // V1 direct 模式颜色区（DIMM_LED-01xx / LED-0116）
    static let colorsEffect: UInt16  = 0x8010   // V1 内部灯效颜色区
    static let colorsDirectV2: UInt16 = 0x8100  // V2 direct 模式颜色区（AUDA0-E6K5 二代，30 字节）
    static let colorsEffectV2: UInt16 = 0x8160  // V2 内部灯效颜色区（30 字节）
    static let direct: UInt16        = 0x8020
    static let mode: UInt16          = 0x8021
    static let speed: UInt16         = 0x8022
    static let direction: UInt16     = 0x8023
    static let apply: UInt16         = 0x80A0

    static func setPointer(_ bus: SMBusBridge, _ addr: UInt8, _ reg: UInt16) -> Bool {
        let swapped = (reg << 8) | (reg >> 8)   // 16 位字节交换
        return bus.writeWord(addr, 0x00, swapped)
    }

    static func read(_ bus: SMBusBridge, _ addr: UInt8, _ reg: UInt16) -> UInt8? {
        guard setPointer(bus, addr, reg) else { return nil }
        return bus.readByte(addr, 0x81)
    }

    static func write(_ bus: SMBusBridge, _ addr: UInt8, _ reg: UInt16, _ val: UInt8) -> Bool {
        guard setPointer(bus, addr, reg) else { return false }
        return bus.writeByte(addr, 0x01, val)
    }

    static func writeBlock(_ bus: SMBusBridge, _ addr: UInt8, _ reg: UInt16, _ data: [UInt8]) -> Bool {
        for (i, b) in data.enumerated() {
            if !write(bus, addr, reg + UInt16(i), b) { return false }
        }
        return true
    }

    static func apply(_ bus: SMBusBridge, _ addr: UInt8) {
        _ = write(bus, addr, apply, 0x01)
    }
}

public final class MemoryLightingModel: ObservableObject {
    @Published public private(set) var sticks: [MemoryStick] = []
    @Published public private(set) var probed: Bool = false
    @Published public private(set) var lastStatus: String = "未检测"

    public init() {}

    public var driverAvailable: Bool { !sticks.isEmpty }

    /// ENE 内存地址表（OpenRGB ene_ram_addresses）
    private let candidateAddresses: [UInt8] = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77,
                                               0x4F, 0x66, 0x67, 0x39, 0x3A, 0x3B, 0x3C, 0x3D]

    /// 探测所有 ENE 内存 RGB 控制器（只读）
    public func refresh() {
        let bus = SMBusBridge()
        guard bus.open() else {
            DispatchQueue.main.async {
                self.sticks = []
                self.probed = true
                self.lastStatus = "AuraSMBus 驱动未加载"
            }
            return
        }
        var found: [MemoryStick] = []
        for addr in candidateAddresses {
            guard bus.probeAddr(addr) else { continue }
            var chars: [Character] = []
            for i in 0..<16 {
                if let c = ENE.read(bus, addr, ENE.deviceName + UInt16(i)), c >= 0x20, c <= 0x7E {
                    chars.append(Character(UnicodeScalar(c)))
                }
            }
            let name = String(chars).trimmingCharacters(in: .whitespaces)
            guard name.hasPrefix("AUDA") || name.contains("DIMM_LED") else { continue }
            let ledRaw = ENE.read(bus, addr, ENE.cfgZone0LEDs).map { Int($0) } ?? 8
            let ledCount = (1...32).contains(ledRaw) ? ledRaw : 8
            let mode = ENE.read(bus, addr, ENE.mode).map { Int($0) } ?? -1
            let direct = (ENE.read(bus, addr, ENE.direct) ?? 0) != 0
            let v2 = isV2Firmware(name)
            found.append(MemoryStick(address: addr, name: name.isEmpty ? "ENE DRAM" : name,
                                     ledCount: ledCount, mode: mode, direct: direct, v2: v2))
        }
        bus.close()
        DispatchQueue.main.async {
            self.sticks = found
            self.probed = true
            self.lastStatus = found.isEmpty ? "未发现内存 RGB 控制器" : "在线 · \(found.count) 条内存"
        }
    }

    /// 关灯：direct 模式 + 全黑 + 生效
    public func off() {
        forEachStick { bus, addr, ledCount, v2 in
            let colors = v2 ? ENE.colorsDirectV2 : ENE.colorsDirect
            _ = ENE.write(bus, addr, ENE.direct, 0x01)
            ENE.apply(bus, addr)
            _ = ENE.writeBlock(bus, addr, colors, [UInt8](repeating: 0, count: ledCount * 3))
            ENE.apply(bus, addr)
        }
    }

    /// 直控静态颜色（direct 模式，颜色精确）
    public func setStatic(color: CommandColor) {
        let rgb = [color.r, color.b, color.g]   // ENE 内存颜色顺序: R, B, G
        forEachStick { bus, addr, ledCount, v2 in
            let colors = v2 ? ENE.colorsDirectV2 : ENE.colorsDirect
            _ = ENE.write(bus, addr, ENE.direct, 0x01)
            ENE.apply(bus, addr)
            var data: [UInt8] = []
            for _ in 0..<ledCount { data += rgb }
            _ = ENE.writeBlock(bus, addr, colors, data)
            ENE.apply(bus, addr)
        }
    }

    /// 内部灯效模式（0=关 1=静态 2=呼吸 3=闪烁 4=光谱循环 5=彩虹 …14）
    public func setEffect(_ effect: AuraEffect, color: CommandColor) {
        let mode = UInt8(clamping: max(0, min(14, effect.rawValue)))
        let rgb = [color.r, color.b, color.g]
        forEachStick { bus, addr, ledCount, v2 in
            let colors = v2 ? ENE.colorsEffectV2 : ENE.colorsEffect
            _ = ENE.write(bus, addr, ENE.direct, 0x00)   // 退出 direct
            ENE.apply(bus, addr)
            var data: [UInt8] = []
            for _ in 0..<ledCount { data += rgb }
            _ = ENE.writeBlock(bus, addr, colors, data)
            _ = ENE.write(bus, addr, ENE.mode, mode)
            _ = ENE.write(bus, addr, ENE.speed, 0x02)    // 中速
            _ = ENE.write(bus, addr, ENE.direction, 0x00)
            ENE.apply(bus, addr)
        }
    }

    /// 固件名 → 寄存器布局：AUDA0-E6K5 等二代控制器用 V2（0x8100/0x8160），其余 V1（0x8000/0x8010）
    private func isV2Firmware(_ name: String) -> Bool {
        name.hasPrefix("AUDA") && !name.contains("DIMM_LED")
    }

    private func forEachStick(_ body: (SMBusBridge, UInt8, Int, Bool) -> Void) {
        let bus = SMBusBridge()
        guard bus.open() else {
            DispatchQueue.main.async { self.lastStatus = "AuraSMBus 驱动未加载" }
            return
        }
        let list = sticks.isEmpty ? candidateAddresses.compactMap { addr -> MemoryStick? in
            guard bus.probeAddr(addr) else { return nil }
            var chars: [Character] = []
            for i in 0..<16 {
                if let c = ENE.read(bus, addr, ENE.deviceName + UInt16(i)), c >= 0x20, c <= 0x7E {
                    chars.append(Character(UnicodeScalar(c)))
                }
            }
            let name = String(chars)
            guard name.hasPrefix("AUDA") || name.contains("DIMM_LED") else { return nil }
            let ledRaw = ENE.read(bus, addr, ENE.cfgZone0LEDs).map { Int($0) } ?? 8
            return MemoryStick(address: addr, name: name.isEmpty ? "ENE DRAM" : name,
                               ledCount: (1...32).contains(ledRaw) ? ledRaw : 8, mode: 0, direct: false,
                               v2: isV2Firmware(name))
        } : sticks
        for stick in list {
            body(bus, stick.address, stick.ledCount, stick.v2)
        }
        bus.close()
        DispatchQueue.main.async {
            self.lastStatus = "已写入 · \(list.count) 条内存"
            self.refresh()
        }
    }
}
