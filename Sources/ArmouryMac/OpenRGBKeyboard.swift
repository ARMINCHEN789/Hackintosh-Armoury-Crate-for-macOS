import Foundation
import IOKit
import IOKit.hid

// MARK: - OpenRGB 键盘灯效模式（ASUS Aura Keyboard 协议）
//
// 数值与 OpenRGB 的 AsusAuraKeyboardController.h 中 AURA_KEYBOARD_MODE_* 一致。
// .off 是本地扩展：发送 static 黑色 + 亮度 0 来关灯。

enum ORKBAuraEffect: Int, CaseIterable, Identifiable {
    case off = -1
    case `static` = 0
    case breathing = 1
    case colorCycle = 2
    case reactive = 3
    case wave = 4
    case ripple = 5
    case starryNight = 6
    case quicksand = 7
    case current = 8
    case rainDrop = 9

    var id: Int { rawValue }

    /// 写入 0x51 0x2C 帧第 4 字节的模式值
    var modeValue: UInt8 { UInt8(max(0, rawValue)) }

    var name: String {
        switch self {
        case .off: return "关闭"
        case .static: return "静态"
        case .breathing: return "呼吸"
        case .colorCycle: return "彩虹循环"
        case .reactive: return "触发"
        case .wave: return "波浪"
        case .ripple: return "涟漪"
        case .starryNight: return "星夜"
        case .quicksand: return "流沙"
        case .current: return "电流"
        case .rainDrop: return "雨滴"
        }
    }

    var icon: String {
        switch self {
        case .off: return "power"
        case .static: return "circle.fill"
        case .breathing: return "circle.circle"
        case .colorCycle: return "sparkles"
        case .reactive: return "bolt"
        case .wave: return "waveform"
        case .ripple: return "dot.radiowaves.left.and.right"
        case .starryNight: return "star"
        case .quicksand: return "hourglass"
        case .current: return "wind"
        case .rainDrop: return "cloud.rain"
        }
    }

    /// 是否需要把颜色写进帧里（彩虹循环由固件生成颜色）
    var usesColor: Bool {
        switch self {
        case .off, .static, .breathing, .reactive, .wave, .ripple, .starryNight, .quicksand, .current, .rainDrop:
            return true
        case .colorCycle:
            return false
        }
    }
}

enum AuraKeyboardError: LocalizedError {
    case cannotOpen(IOReturn)
    case sendFailed(IOReturn)

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let r): return "无法打开厂商接口（0x\(String(UInt32(bitPattern: r), radix: 16))）"
        case .sendFailed(let r): return "HID 写入失败（0x\(String(UInt32(bitPattern: r), radix: 16))）"
        }
    }
}

// MARK: - 移植自 OpenRGB 的 AuraKeyboardController
//
// 帧格式（65 字节，首字节为 report ID 0）：
//   [0] 0x00  report ID
//   [1] 0x51  [2] 0x2C
//   [3] mode  [4] 0x00  [5] speed  [6] brightness(0-100)  [7] color_mode  [8] direction
//   per-led 键盘（除 TUF K1/K5 外）：[9]=0x02，[10..12]=R,G,B
//   非 per-led 键盘（TUF K1 0x1945 / K5 0x1899）：[9..11]=R,G,B
// 亮度和 OpenRGB 一致使用 0-100；速度默认 0x50（OpenRGB 默认值按型号在 30-121 之间）。

final class AuraKeyboardController {
    private let device: IOHIDDevice
    let productID: Int

    init(device: HIDDevice, productID: Int) {
        self.device = device.device
        self.productID = productID
    }

    var isPerLedKeyboard: Bool {
        productID != 0x1945 && productID != 0x1899
    }

    /// 发送灯效。effect 为 .off 时写 static 黑色、亮度 0。
    func apply(effect: ORKBAuraEffect, color: CommandColor, brightness: Double, speed: UInt8 = 0x50) throws {
        let openRes = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openRes == kIOReturnSuccess else { throw AuraKeyboardError.cannotOpen(openRes) }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

        var buf = [UInt8](repeating: 0, count: 65)
        let isOff = effect == .off
        let mode = isOff ? ORKBAuraEffect.static.modeValue : effect.modeValue
        let dim = isOff ? 0 : UInt8(max(0, min(100, brightness)).rounded())
        let rgb = isOff ? CommandColor.black : color
        let needsColor = isOff || effect.usesColor

        buf[0] = 0x00
        buf[1] = 0x51
        buf[2] = 0x2C
        buf[3] = mode
        buf[4] = 0x00
        buf[5] = (mode == 0) ? 0x00 : speed
        buf[6] = dim
        buf[7] = 0x00                     // color_mode：单色
        buf[8] = 0x00                     // direction：左→右

        if isPerLedKeyboard {
            buf[9] = 0x02
            if needsColor {
                buf[10] = rgb.r
                buf[11] = rgb.g
                buf[12] = rgb.b
            }
        } else {
            if needsColor {
                buf[9] = rgb.r
                buf[10] = rgb.g
                buf[11] = rgb.b
            }
        }

        try write(buf)
    }

    /// macOS 的 IOHIDDeviceSetReport 不包含 report ID 字节：发送 buf[1...64] 共 64 字节
    private func write(_ buf: [UInt8]) throws {
        var payload = Array(buf.dropFirst())
        let res: IOReturn = payload.withUnsafeMutableBufferPointer { p in
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(buf[0]), p.baseAddress!, p.count)
        }
        guard res == kIOReturnSuccess else { throw AuraKeyboardError.sendFailed(res) }
    }
}
