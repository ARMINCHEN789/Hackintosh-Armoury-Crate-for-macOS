import Foundation

// MARK: - 软件渲染灯效（固件内置无反应的灯效 + 全部 5V ADD GEN2 灯效，App 端逐帧 EC 40）
//
// 实测（ROG MAXIMUS Z790 HERO · AURA 控制器固件 AULA3-6K75-0309 + Windows MBLedSDK ecmodelist）：
//   板载灯固件内置模式（只发 0x35+commit，不写颜色包）：1 静态 / 2 呼吸 / 3 闪烁 / 4 彩色循环(光谱循环) /
//   5 彩虹 / 7 追逐渐变 / 8 光谱追逐渐变 / 9 追逐 / 13 星夜 / 22 雨滴 / 关闭(mode 0+三通道黑)。
//   注意 4/13 写入 0x36 颜色包会被打断成全灭（见 AuraEffect.writesColorPacket）。
//   以下 5 个在板载固件上无内置反应，改由 App 软件渲染（direct 0，20 颗 LED，120ms 一帧 + 每包读应答）：
//   光谱呼吸(6) / 光谱追逐(10) / 光谱波浪(11) / 彩虹脉冲(12) / 音乐(14)。
//   5V ADD GEN2_1/2/3（direct 1/2/3，接 WS2812B 可定址灯条，各 120 颗）不吃 0x36 颜色包，所有灯效统一走本帧引擎。
//   WS2812B 的 +5V / Data / Ground 三针时序由主板 AURA USB 控制器内部产生，macOS 侧只需按通道写入 RGB 帧。

public enum AuraSoftwarePatterns {
    /// 固件内置模式无反应、需要软件渲染的灯效集合
    public static let effects: Set<AuraEffect> = [
        .spectrumCycleBreathing, .spectrumCycleChase, .spectrumCycleWave,
        .chaseRainbowPulse, .music,
    ]

    public static func needsSoftware(_ effect: AuraEffect) -> Bool {
        effects.contains(effect)
    }

    // MARK: - 颜色工具

    private static func byte(_ x: Double) -> UInt8 {
        UInt8(max(0, min(255, (x * 255).rounded())))
    }

    /// HSV -> RGB（h 任意实数，s/v 0...1）
    private static func hsv(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let hh = (h.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let sat = max(0, min(1, s))
        let val = max(0, min(1, v))
        let c = val * sat
        let x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        let m = val - c
        let rgb: (Double, Double, Double)
        switch Int(hh) {
        case 0: rgb = (c, x, 0)
        case 1: rgb = (x, c, 0)
        case 2: rgb = (0, c, x)
        case 3: rgb = (0, x, c)
        case 4: rgb = (x, 0, c)
        default: rgb = (c, 0, x)
        }
        return (rgb.0 + m, rgb.1 + m, rgb.2 + m)
    }

    private static func color(_ h: Double, _ s: Double, _ v: Double) -> CommandColor {
        let c = hsv(h, s, v)
        return CommandColor(r: byte(c.0), g: byte(c.1), b: byte(c.2))
    }

    /// 稳定哈希（0...1），星空的随机闪烁用
    private static func rand(_ a: Int, _ b: Int) -> Double {
        var x = UInt64(bitPattern: Int64(a &* 0x9E3779B1 &+ b &* 0x85EBCA77))
        x ^= x >> 33
        x = x &* 0xff51afd7ed558ccd
        x ^= x >> 33
        x = x &* 0xc4ceb9fe1a85ec53
        x ^= x >> 33
        return Double(x % 100_000) / 100_000.0
    }

    private static func fract(_ x: Double) -> Double {
        x - x.rounded(.down)
    }

    // MARK: - 单帧渲染

    /// 计算某一时刻一帧的 LED 颜色（ledCount 颗，brightness 0...1，base 为可着色灯效的基色）
    public static func frame(effect: AuraEffect, t: Double, ledCount: Int,
                             brightness: Double, base: CommandColor = .white) -> [CommandColor] {
        let n = max(1, ledCount)
        let b = max(0, min(1, brightness))
        let dn = Double(n)
        let baseR = Double(base.r) / 255.0 * b
        let baseG = Double(base.g) / 255.0 * b
        let baseB = Double(base.b) / 255.0 * b
        func baseColor(_ factor: Double) -> CommandColor {
            CommandColor(r: byte(baseR * factor), g: byte(baseG * factor), b: byte(baseB * factor))
        }
        var out: [CommandColor] = []
        out.reserveCapacity(n)

        switch effect {
        case .off, .direct:
            for _ in 0..<n {
                out.append(effect == .off ? .black : baseColor(1))
            }

        case .static:
            for _ in 0..<n { out.append(baseColor(1)) }

        case .breathing:
            let v = 0.12 + 0.88 * (0.5 + 0.5 * sin(2 * .pi * t * 0.45))
            for _ in 0..<n { out.append(baseColor(v)) }

        case .flashing:
            let v = (sin(2 * .pi * t * 1.8) > 0) ? 1.0 : 0.06
            for _ in 0..<n { out.append(baseColor(v)) }

        case .chaseFade, .spectrumCycleChaseFade, .chase:
            // 追逐 / 追逐渐变：高亮段沿灯带移动，带指数拖尾
            let speed = effect == .chase ? 12.0 : 5.0
            let head = fract(t * speed / dn) * dn
            let tail = effect == .chase ? max(2.0, dn / 8.0) : max(3.0, dn / 3.0)
            for i in 0..<n {
                let d = fract((Double(i) - head) / dn) * dn
                let f = d < tail ? pow(1.0 - d / tail, 1.8) : 0.04
                if effect == .spectrumCycleChaseFade {
                    out.append(color(t * 0.20 + Double(i) / dn * 0.4, 1, b * f))
                } else {
                    out.append(baseColor(f))
                }
            }

        case .rain:
            // 雨滴：随机亮点沿灯带下落，带短拖尾
            for i in 0..<n {
                let drop = fract((t * 0.35 + rand(i, 53)) / 3.0)
                let dist = abs(fract(Double(i) / dn - drop) - 0.5)
                let f = dist < 0.06 ? pow(1.0 - dist / 0.06, 2) : 0.03
                out.append(color(0.55 + 0.12 * rand(i, 59), 0.45, b * f))
            }

        case .spectrumCycle:
            // 整条灯同一色相，色相匀速旋转
            let c = color(t * 0.10, 1, b)
            for _ in 0..<n { out.append(c) }

        case .rainbow:
            // 沿灯带流动的彩虹（已实测有效）
            for i in 0..<n {
                out.append(color(t * 0.18 + Double(i) / dn, 1, b))
            }

        case .spectrumCycleBreathing:
            // 色相旋转 + 整体呼吸明暗
            let v = b * (0.22 + 0.78 * (0.5 + 0.5 * sin(2 * .pi * t * 0.35)))
            let c = color(t * 0.08, 1, v)
            for _ in 0..<n { out.append(c) }

        case .spectrumCycleChase:
            // 彗星追逐：头部一个亮点沿灯带移动，拖尾渐暗并随色相变化
            let tail = max(3.0, dn / 3.0)
            let head = fract(t * 9.0 / dn) * dn
            for i in 0..<n {
                let d = fract((Double(i) - head) / dn) * dn
                if d < tail {
                    let f = 1.0 - d / tail
                    out.append(color(t * 0.22 + Double(i) / dn * 0.25, 1, b * pow(f, 1.6)))
                } else {
                    out.append(color(t * 0.22 + Double(i) / dn * 0.25, 1, b * 0.04))
                }
            }

        case .spectrumCycleWave:
            // 光谱波浪：色相与亮度都沿灯带按正弦波动
            for i in 0..<n {
                let x = Double(i) / dn
                let h = t * 0.12 + 0.10 * sin(2 * .pi * x + t * 2.0)
                let v = b * max(0.06, min(1, 0.55 + 0.45 * sin(2 * .pi * x * 1.5 - t * 2.4)))
                out.append(color(h, 1, v))
            }

        case .chaseRainbowPulse:
            // 彩虹 + 整体节奏脉冲
            let pulse = 0.45 + 0.55 * (0.5 + 0.5 * sin(2 * .pi * t * 0.9))
            for i in 0..<n {
                out.append(color(t * 0.18 + Double(i) / dn, 1, b * pulse))
            }

        case .starryNight:
            // 星空：每颗 LED 按各自随机周期闪烁（冷色为主，偶尔暖色）
            for i in 0..<n {
                let period = 1.5 + 2.0 * rand(i, 7)
                let offset = rand(i, 13) * period
                let pos = fract((t + offset) / period) * period
                var v = 0.0
                if pos < 0.5 {
                    v = sin(.pi * pos / 0.5)
                    v = b * (0.35 + 0.65 * rand(i, 21)) * v
                }
                let hue = rand(i, 31) < 0.15 ? 0.12 : 0.56 + 0.16 * rand(i, 37)
                let sat = 0.35 + 0.55 * rand(i, 41)
                out.append(color(hue, sat, v))
            }

        case .music:
            // 音乐律动（软件模拟 120BPM 节拍：每拍亮度脉冲 + 色相阶跃）
            let beat = t * 2.0
            let k = floor(beat)
            let phase = beat - k
            let env = 0.25 + 0.75 * pow(1.0 - phase, 2.5)
            for i in 0..<n {
                let x = Double(i) / dn
                let h = k * 0.07 + x * 0.35
                let v = b * env * (0.35 + 0.65 * x)
                out.append(color(h, 1, v))
            }

        default:
            for _ in 0..<n { out.append(baseColor(1)) }
        }
        return out
    }
}
