import Foundation
import SwiftUI
import AppKit
import Combine
import IOKit
import IOKit.hid

// MARK: - 键盘 HID 扫描模型

struct KBInterfaceInfo: Identifiable {
    let id = UUID()
    let usagePage: Int
    let usage: Int
    let maxInput: Int
    let maxOutput: Int
    let maxFeature: Int
    let transport: String

    var usageText: String { String(format: "0x%02X : 0x%02X", usagePage, usage) }
    var isKeyboard: Bool { usagePage == 0x01 && (usage == 0x06 || usage == 0x07) }
    var isLampArray: Bool { usagePage == 0x59 }
    var isVendor: Bool { usagePage >= 0xFF00 }

    var kindText: String {
        if isLampArray { return "HID LampArray" }
        if isVendor { return "厂商自定义接口" }
        if isKeyboard { return "标准键盘" }
        if usagePage == 0x0C { return "多媒体控制" }
        if usagePage == 0x01 && usage == 0x02 { return "鼠标" }
        return "其他 HID"
    }

    var reportText: String {
        "IN \(maxInput)B · OUT \(maxOutput)B · FEAT \(maxFeature)B"
    }
}

struct KeyboardDeviceInfo: Identifiable {
    let id = UUID()
    let name: String
    let vendorID: Int
    let productID: Int
    let locationID: Int
    let manufacturer: String
    let serial: String
    let interfaces: [KBInterfaceInfo]
    let isROG: Bool
    /// 键盘主接口（标准键盘 collections），用于通用探测
    let keyboardDevice: HIDDevice?
    /// 厂商自定义接口，作为灯光控制候选
    let vendorDevice: HIDDevice?
    /// HID LampArray 接口（通用灯光标准）
    let lampDevice: HIDDevice?

    var vidpid: String { String(format: "0x%04X : 0x%04X", vendorID, productID) }
    var locationText: String { String(format: "0x%08X", locationID) }

    /// OpenRGB 收录的键盘型号（按 VID/PID 匹配）
    var openRGBMatch: ORKBEntry? {
        OpenRGBKeyboardCatalog.match(vendorID: vendorID, productID: productID)
    }

    /// 本 App 已移植 OpenRGB 的 ASUS Aura Keyboard 写入协议
    var hasAuraKeyboardAdapter: Bool { openRGBMatch?.adapter == .auraKeyboard }

    var controllerKind: String {
        if lampDevice != nil { return "HID LampArray" }
        if vendorDevice != nil { return "厂商自定义 HID" }
        return "标准键盘接口"
    }

    var controllerIcon: String {
        if lampDevice != nil { return "lightbulb.led" }
        if vendorDevice != nil { return "cpu" }
        return "keyboard"
    }

    /// 优先用厂商灯光接口，其次键盘主接口
    var controlTarget: HIDDevice? { vendorDevice ?? lampDevice ?? keyboardDevice }
}

enum KeyboardScanner {
    /// 同步扫描（调用方放到后台线程）：把所有带标准键盘接口的 HID 复合设备按物理位置合并成一个键盘。
    /// 走 IORegistry 枚举，不打开 IOHIDManager——标准键盘接口受 TCC 输入监控限制，直接 Open 会整批失败。
    static func scan() -> [KeyboardDeviceInfo] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching(kIOHIDDeviceKey),
                                           &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        func prop(_ service: io_service_t, _ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }

        struct RawDev {
            let ref: IOHIDDevice
            let name: String
            let vendor: Int
            let product: Int
            let location: Int
            let manufacturer: String
            let serial: String
            let iface: KBInterfaceInfo
        }

        var raw: [RawDev] = []
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            guard let dev = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { continue }
            let vendor = prop(service, kIOHIDVendorIDKey as String) as? Int ?? 0
            let product = prop(service, kIOHIDProductIDKey as String) as? Int ?? 0
            let name = prop(service, kIOHIDProductKey as String) as? String ?? "Unknown"
            let location = prop(service, kIOHIDLocationIDKey as String) as? Int ?? 0
            let manufacturer = prop(service, kIOHIDManufacturerKey as String) as? String ?? ""
            let serial = prop(service, kIOHIDSerialNumberKey as String) as? String ?? ""
            let usagePage = prop(service, kIOHIDPrimaryUsagePageKey as String) as? Int ?? 0
            let usage = prop(service, kIOHIDPrimaryUsageKey as String) as? Int ?? 0
            let maxIn = prop(service, kIOHIDMaxInputReportSizeKey as String) as? Int ?? 0
            let maxOut = prop(service, kIOHIDMaxOutputReportSizeKey as String) as? Int ?? 0
            let maxFeat = prop(service, kIOHIDMaxFeatureReportSizeKey as String) as? Int ?? 0
            let transport = prop(service, kIOHIDTransportKey as String) as? String ?? ""
            let iface = KBInterfaceInfo(usagePage: usagePage, usage: usage,
                                        maxInput: maxIn, maxOutput: maxOut, maxFeature: maxFeat,
                                        transport: transport)
            raw.append(RawDev(ref: dev, name: name, vendor: vendor, product: product,
                              location: location, manufacturer: manufacturer, serial: serial, iface: iface))
        }

        // 同一物理键盘的多个 HID 接口共享 locationID；蓝牙键盘没有 location 时退化为 vid+pid+serial
        let grouped = Dictionary(grouping: raw) { d -> String in
            if d.location != 0 { return "\(d.vendor)-\(d.product)-\(d.location)" }
            return "\(d.vendor)-\(d.product)-\(d.serial)-\(d.name)"
        }

        var result: [KeyboardDeviceInfo] = []
        for (_, items) in grouped {
            guard let any = items.first, items.contains(where: { $0.iface.isKeyboard }) else { continue }
            // 排除 macOS 自带的虚拟蓝牙控制器（会伪装成键盘接口，不是真实键盘）
            if any.vendor == 0x05AC && any.product == 0x8290 { continue }
            if any.name.localizedCaseInsensitiveContains("Bluetooth USB Host Controller") { continue }
            let sorted = items.sorted { $0.iface.usagePage > $1.iface.usagePage }
            let keyboard = sorted.filter { $0.iface.isKeyboard }
                .max { $0.iface.maxInput < $1.iface.maxInput } ?? any
            let lamp = sorted.first { $0.iface.isLampArray }
            // 厂商灯光接口：ASUS Aura Keyboard 的 OpenRGB 检测要求 usage page 0xFF00（通常还有 interface 1）
            let vendor = sorted.first { $0.iface.usagePage == 0xFF00 && $0.iface.maxOutput >= 32 }
                ?? sorted.first { $0.iface.usagePage == 0xFF00 }
                ?? sorted.first { $0.iface.isVendor && $0.iface.maxOutput > 1 }
            let upper = any.name.uppercased()
            let isROG = any.vendor == AsusUSBVendorID
                || upper.contains("ROG ")
                || upper.contains("REPUBLIC OF GAMERS")
                || upper.contains("ASUS")
            result.append(KeyboardDeviceInfo(
                name: any.name,
                vendorID: any.vendor,
                productID: any.product,
                locationID: any.location,
                manufacturer: any.manufacturer,
                serial: any.serial,
                interfaces: sorted.map { $0.iface },
                isROG: isROG,
                keyboardDevice: HIDDevice(device: keyboard.ref),
                vendorDevice: vendor.map { HIDDevice(device: $0.ref) },
                lampDevice: lamp.map { HIDDevice(device: $0.ref) }
            ))
        }

        // ROG 键盘靠前，其次按名称排序
        result.sort {
            if $0.isROG != $1.isROG { return $0.isROG && !$1.isROG }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        return result
    }
}

// MARK: - 键盘灯光控制器（扫描 + 发送）

final class KeyboardModel: ObservableObject {
    @Published var devices: [KeyboardDeviceInfo] = []
    @Published var scanning = false
    @Published var busy = false
    @Published var status = "等待扫描键盘"
    @Published var logLines: [String] = []

    @Published var selectedROGID: UUID?
    @Published var selectedGenericID: UUID?

    // ROG 键盘控制状态
    @Published var rogOn = true
    @Published var rogEffect: ORKBAuraEffect = .static
    @Published var rogColor: CommandColor = .red
    @Published var rogBrightness: Double = 60

    // 通用键盘控制状态
    @Published var genericOn = true
    @Published var genericEffect: ORKBAuraEffect = .static
    @Published var genericColor: CommandColor = .cyan
    @Published var genericBrightness: Double = 60

    var rogDevices: [KeyboardDeviceInfo] { devices.filter { $0.isROG } }
    var genericDevices: [KeyboardDeviceInfo] { devices.filter { !$0.isROG } }

    var selectedROG: KeyboardDeviceInfo? { rogDevices.first { $0.id == selectedROGID } }
    var selectedGeneric: KeyboardDeviceInfo? { genericDevices.first { $0.id == selectedGenericID } }

    func scan() {
        guard !scanning else { return }
        scanning = true
        status = "正在扫描 HID 键盘…"
        DispatchQueue.global(qos: .userInitiated).async {
            let found = KeyboardScanner.scan()
            DispatchQueue.main.async {
                self.devices = found
                self.scanning = false
                let rog = found.filter { $0.isROG }
                let gen = found.filter { !$0.isROG }
                if self.selectedROG == nil || !found.contains(where: { $0.id == self.selectedROGID }) {
                    self.selectedROGID = rog.first?.id
                }
                if self.selectedGeneric == nil || !found.contains(where: { $0.id == self.selectedGenericID }) {
                    self.selectedGenericID = gen.first?.id
                }
                self.status = "检测到 \(found.count) 个键盘 · ROG \(rog.count) · 通用 \(gen.count)"
                self.appendLog(self.status)
            }
        }
    }

    private func appendLog(_ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        logLines.insert("[\(stamp)] \(line)", at: 0)
        if logLines.count > 5 { logLines.removeLast(logLines.count - 5) }
    }

    /// 统一收尾：回到主线程更新状态与日志
    private func finish(_ msg: String) {
        DispatchQueue.main.async {
            self.busy = false
            self.status = msg
            self.appendLog(msg)
        }
    }

    /// OpenRGB 的 ASUS Aura Keyboard 协议（0x51 0x2C），用于 ROG / TUF 键盘
    private func sendOpenRGBAura(dev: KeyboardDeviceInfo, target: HIDDevice, label: String,
                                 on: Bool, effect: ORKBAuraEffect, color: CommandColor, brightness: Double) {
        let ctrl = AuraKeyboardController(device: target, productID: dev.productID)
        do {
            try ctrl.apply(effect: on ? effect : .off, color: color, brightness: brightness)
            let entry = dev.openRGBMatch
            let model = entry?.name ?? dev.name
            let msg = "\(label) 已通过 OpenRGB Aura Keyboard 协议写入 → \(model) · \(on ? effect.name : "关闭") · 亮度 \(Int(brightness.rounded()))% · 模式 0x\(String((on ? effect : .off).modeValue, radix: 16))"
            finish(msg)
        } catch {
            finish("\(label) 写入失败 → \(dev.name)：\(error.localizedDescription)")
        }
    }

    /// 尝试用 Aura 0xEC 协议向设备发送灯效（旧探测路径，OpenRGB 未收录设备使用）
    private func sendAura(_ target: HIDDevice, label: String, deviceName: String,
                          on: Bool, effect: AuraEffect, color: CommandColor, brightness: Double,
                          completion: @escaping (Bool, String) -> Void) {
        let openRes = IOHIDDeviceOpen(target.device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard openRes == kIOReturnSuccess else {
            let extra = openRes == kIOReturnNotPermitted ? " · 系统拒绝打开（标准键盘接口需要输入监控权限）" : ""
            completion(false, "\(deviceName)：无法打开控制接口（0x\(String(UInt32(bitPattern: openRes), radix: 16))\(extra)）")
            return
        }
        IOHIDDeviceClose(target.device, IOOptionBits(kIOHIDOptionsTypeNone))
        let ctrl = AuraUSBController(device: target)
        let probe = ctrl.probeInfo()
        guard probe.firmware != "—" else {
            completion(false, "\(deviceName)：OpenRGB 未收录且 Aura 0xEC 协议无响应（固件查询为空），需要品牌私有协议")
            return
        }
        do {
            let c = color.withBrightness(brightness / 100)
            try ctrl.applyZone(.all, effect: on ? effect : .off, color: c)
            completion(true, "\(label) 已发送（Aura 0xEC 回退）→ \(deviceName) · 固件 \(probe.firmware) · 通道 \(probe.argbChannels + 1)")
        } catch {
            completion(false, "\(label) 发送失败 → \(deviceName)：\(error)")
        }
    }

    func applyROG() {
        guard !busy else { return }
        guard let dev = selectedROG else {
            status = "未选择 ROG 键盘"
            return
        }
        busy = true
        status = "正在向 \(dev.name) 发送灯效…"
        let on = rogOn, effect = rogEffect, color = rogColor, brightness = rogBrightness
        DispatchQueue.global(qos: .userInitiated).async {
            if let target = dev.vendorDevice {
                self.sendOpenRGBAura(dev: dev, target: target, label: "ROG 键盘",
                                     on: on, effect: effect, color: color, brightness: brightness)
            } else if let fallback = dev.controlTarget {
                self.sendAura(fallback, label: "ROG 键盘", deviceName: dev.name, on: on,
                              effect: .static, color: color, brightness: brightness) { ok, msg in
                    DispatchQueue.main.async {
                        self.busy = false; self.status = msg; self.appendLog(msg)
                    }
                }
            } else {
                self.finish("\(dev.name)：未找到可用的厂商灯光接口（需要 usage page 0xFF00 的 HID 集合）")
            }
        }
    }

    func applyGeneric() {
        guard !busy else { return }
        guard let dev = selectedGeneric else {
            status = "未选择通用键盘"
            return
        }
        // 1) OpenRGB 已收录
        if let entry = dev.openRGBMatch {
            if entry.adapter == .auraKeyboard, let target = dev.vendorDevice {
                busy = true
                status = "正在向 \(dev.name) 发送灯效…"
                let on = genericOn, effect = genericEffect, color = genericColor, brightness = genericBrightness
                DispatchQueue.global(qos: .userInitiated).async {
                    self.sendOpenRGBAura(dev: dev, target: target, label: "通用键盘",
                                         on: on, effect: effect, color: color, brightness: brightness)
                }
                return
            }
            let msg = "\(dev.name)：OpenRGB 已收录 · \(entry.brand) \(entry.protocolName)（\(entry.vidpid)），该协议写入尚未移植，已保留设备识别与信息展示"
            status = msg; appendLog(msg)
            return
        }
        // 2) 未收录：保留 HID LampArray / 厂商接口 / Aura 0xEC 回退探测
        if let lamp = dev.lampDevice {
            let msg = "\(dev.name)：OpenRGB 未收录 · 已识别 HID LampArray 接口（\(lamp.name)），写入协议待适配"
            status = msg; appendLog(msg)
            return
        }
        guard let target = dev.vendorDevice else {
            let msg = "\(dev.name)：OpenRGB 未收录 · 仅有标准键盘接口（白光/无 RGB 或私有协议），无法写入灯光"
            status = msg; appendLog(msg)
            return
        }
        let maxOut = IOHIDDeviceGetProperty(target.device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int ?? 0
        guard maxOut >= 65 else {
            let msg = "\(dev.name)：OpenRGB 未收录 · 厂商接口输出报告仅 \(maxOut) 字节（需 65 字节），无法写入灯光"
            status = msg; appendLog(msg)
            return
        }
        busy = true
        status = "正在向 \(dev.name) 发送灯效…"
        let on = genericOn, color = genericColor, brightness = genericBrightness
        DispatchQueue.global(qos: .userInitiated).async {
            self.sendAura(target, label: "通用控件", deviceName: dev.name, on: on,
                          effect: .static, color: color, brightness: brightness) { ok, msg in
                DispatchQueue.main.async {
                    self.busy = false
                    self.status = msg
                    self.appendLog(msg)
                }
            }
        }
    }
}

// MARK: - 键盘页面

struct KeyboardView: View {
    @StateObject private var model = KeyboardModel()
    let accent: Color

    private let rogEffects: [ORKBAuraEffect] = [.static, .breathing, .colorCycle, .reactive, .wave, .ripple, .starryNight, .quicksand, .current, .rainDrop]
    private let genericEffects: [ORKBAuraEffect] = [.static, .breathing, .colorCycle, .reactive, .wave, .ripple, .starryNight, .quicksand, .current, .rainDrop]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // 标题
                HStack(alignment: .bottom, spacing: 10) {
                    Text("键盘").font(.system(size: 26, weight: .heavy))
                    Text("KEYBOARD RGB").font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Pal.text3).tracking(1.2).padding(.bottom, 4)
                    Spacer()
                    if model.scanning {
                        ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
                    }
                    Text(model.scanning ? "扫描中…" : "\(model.devices.count) 个键盘")
                        .font(.system(size: 10)).foregroundColor(Pal.text2)
                }

                // 扫描总览
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.12)).frame(width: 52, height: 52)
                        Image(systemName: "keyboard").font(.system(size: 22)).foregroundColor(accent)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("键盘灯光控制").font(.system(size: 14, weight: .bold))
                        Text("ROG 键盘 · OpenRGB Aura Keyboard 协议　|　通用键盘 · OpenRGB 收录库匹配")
                            .font(.system(size: 10)).foregroundColor(Pal.text2)
                        HStack(spacing: 8) {
                            Text(model.status).font(.system(size: 9.5)).foregroundColor(Pal.text3).lineLimit(1)
                            if model.busy { ProgressView().scaleEffect(0.45).frame(width: 12, height: 12) }
                        }
                    }
                    Spacer()
                    Button {
                        model.scan()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold))
                            Text("重新扫描").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(model.scanning ? Pal.card2 : accent)
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.scanning)
                }
                .padding(16).kbCard()

                // ROG 键盘
                ROGCard(model: model, accent: accent, effects: rogEffects)

                // 通用键盘
                GenericCard(model: model, accent: accent, effects: genericEffects)

                // OpenRGB 键盘支持库
                OpenRGBLibraryCard(accent: accent, devices: model.devices)
            }
            .padding(24)
        }
        .onAppear { model.scan() }
    }
}

// MARK: - ROG 键盘卡片

private struct ROGCard: View {
    @ObservedObject var model: KeyboardModel
    let accent: Color
    let effects: [ORKBAuraEffect]
    @State private var customColor = Color.red

    private let swatches: [(String, CommandColor)] = [
        ("白", .white), ("红", .red), ("橙", .orange), ("黄", .yellow), ("绿", .green),
        ("青", .cyan), ("蓝", .blue), ("紫", .purple), ("粉", .magenta), ("金", .gold)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard.fill").foregroundColor(accent)
                Text("ROG 键盘").font(.system(size: 15, weight: .heavy))
                Text("REPUBLIC OF GAMERS").font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(Pal.text3).tracking(1.0)
                Spacer()
                if model.scanning { ProgressView().scaleEffect(0.5).frame(width: 12, height: 12) }
                Text(model.rogDevices.isEmpty ? "未连接" : "\(model.rogDevices.count) 台已连接")
                    .font(.system(size: 9.5)).foregroundColor(model.rogDevices.isEmpty ? Pal.text3 : Pal.green)
            }

            if model.rogDevices.isEmpty {
                emptyState
            } else {
                deviceList
                if let dev = model.selectedROG {
                    deviceStrip(dev)
                    openRGBStrip(dev)
                    Divider().background(Pal.border)
                    controls
                }
            }
        }
        .padding(16).kbCard()
        .onAppear { customColor = Color(red: Double(model.rogColor.r) / 255,
                                        green: Double(model.rogColor.g) / 255,
                                        blue: Double(model.rogColor.b) / 255) }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "keyboard").font(.system(size: 30)).foregroundColor(Pal.text3)
            Text("未检测到 ROG 键盘")
                .font(.system(size: 12, weight: .semibold)).foregroundColor(Pal.text2)
            Text("插入 ROG 键盘（USB 线或 2.4G 接收器）后点「重新扫描」；已内置 OpenRGB 收录的 \(OpenRGBKeyboardCatalog.entries.filter { ($0.brand == "ASUS ROG" || $0.brand == "ASUS TUF") && $0.adapter == .auraKeyboard }.count) 款 ROG / TUF 键盘，按 VID 0x0B05 + PID 匹配型号")
                .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 10).fill(Pal.card2.opacity(0.45)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Pal.border.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private var deviceList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.rogDevices) { d in
                    let sel = model.selectedROGID == d.id
                    Button { model.selectedROGID = d.id } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "keyboard").font(.system(size: 10))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                                Text(d.vidpid).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                            }
                        }
                        .foregroundColor(sel ? Pal.text : Pal.text2)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(sel ? accent.opacity(0.16) : Pal.card2)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? accent : Pal.border, lineWidth: 1))
                        .cornerRadius(8)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func deviceStrip(_ dev: KeyboardDeviceInfo) -> some View {
        HStack(spacing: 8) {
            Label(dev.name, systemImage: "keyboard").font(.system(size: 11, weight: .semibold))
            Text(dev.vidpid).font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
            Spacer()
            Text(dev.controllerKind).font(.system(size: 8.5, weight: .semibold))
                .foregroundColor(accent)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(accent.opacity(0.14)).cornerRadius(5)
            Text("\(dev.interfaces.count) 接口").font(.system(size: 9)).foregroundColor(Pal.text3)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Pal.card2.opacity(0.6)).cornerRadius(8)
    }

    @ViewBuilder
    private func openRGBStrip(_ dev: KeyboardDeviceInfo) -> some View {
        if let e = dev.openRGBMatch {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical.fill").font(.system(size: 9)).foregroundColor(accent)
                Text("OpenRGB 收录").font(.system(size: 9, weight: .semibold)).foregroundColor(Pal.text2)
                Text(e.name).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Pal.text).lineLimit(1)
                Text(e.brand).font(.system(size: 8.5)).foregroundColor(Pal.text3)
                Spacer()
                Text(e.protocolName).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                Text(e.adapter.badgeText)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(e.adapter.isSupported ? .white : Pal.text2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(e.adapter.isSupported ? accent : Pal.card2)
                    .cornerRadius(4)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(accent.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(accent.opacity(0.35), lineWidth: 1))
            .cornerRadius(8)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle").font(.system(size: 9)).foregroundColor(Pal.text3)
                Text("OpenRGB 未收录该 VID/PID · 仍按 ASUS Aura Keyboard 0x51/0x2C 通用帧尝试写入")
                    .font(.system(size: 9)).foregroundColor(Pal.text3).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Pal.card2.opacity(0.35)).cornerRadius(8)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("灯光开关").font(.system(size: 11)).foregroundColor(Pal.text2)
                KBPToggle(isOn: model.rogOn, accent: accent) { model.rogOn.toggle() }
                Spacer()
                Text(model.rogOn ? "已开启" : "已关闭").font(.system(size: 10))
                    .foregroundColor(model.rogOn ? accent : Pal.text3)
            }

            Text("灯效").font(.system(size: 10.5, weight: .semibold)).foregroundColor(Pal.text2)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                ForEach(effects, id: \.id) { eff in
                    let sel = model.rogEffect == eff
                    Button { model.rogEffect = eff; model.rogOn = true } label: {
                        VStack(spacing: 3) {
                            Image(systemName: eff.icon).font(.system(size: 14))
                                .foregroundColor(sel ? accent : Pal.text2)
                            Text(eff.name).font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(sel ? Pal.text : Pal.text2)
                        }
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(sel ? accent.opacity(0.14) : Pal.card2)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? accent : Pal.border, lineWidth: 1))
                        .cornerRadius(8)
                    }.buttonStyle(.plain)
                }
            }

            Text("颜色").font(.system(size: 10.5, weight: .semibold)).foregroundColor(Pal.text2)
            HStack(spacing: 6) {
                ForEach(swatches, id: \.0) { name, c in
                    Button {
                        model.rogColor = c
                    } label: {
                        VStack(spacing: 2) {
                            Circle()
                                .fill(Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().stroke(model.rogColor == c ? Pal.text : Pal.text.opacity(0.2),
                                                         lineWidth: model.rogColor == c ? 1.5 : 1))
                            Text(name).font(.system(size: 8)).foregroundColor(Pal.text3)
                        }
                    }.buttonStyle(.plain)
                }
                Spacer()
                ColorPicker("", selection: $customColor, supportsOpacity: false)
                    .labelsHidden().scaleEffect(0.8)
                Button("应用") {
                    let c = NSColor(customColor).usingColorSpace(.sRGB) ?? .red
                    model.rogColor = CommandColor(
                        r: UInt8((c.redComponent * 255).rounded()),
                        g: UInt8((c.greenComponent * 255).rounded()),
                        b: UInt8((c.blueComponent * 255).rounded()))
                }
                .font(.system(size: 9.5, weight: .semibold)).buttonStyle(.plain).foregroundColor(accent)
            }

            HStack(spacing: 10) {
                Text("亮度").font(.system(size: 11)).foregroundColor(Pal.text2)
                Slider(value: $model.rogBrightness, in: 0...100).tint(accent)
                Text(String(format: "%.0f%%", model.rogBrightness))
                    .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2).frame(width: 38, alignment: .trailing)
            }

            HStack {
                Text("OpenRGB · ASUS Aura Keyboard 0x51/0x2C（0-100 亮度）")
                    .font(.system(size: 9)).foregroundColor(Pal.text3)
                Spacer()
                Button {
                    model.applyROG()
                } label: {
                    HStack(spacing: 5) {
                        if model.busy { ProgressView().scaleEffect(0.45).frame(width: 12, height: 12) }
                        else { Image(systemName: "paperplane.fill").font(.system(size: 10)) }
                        Text(model.busy ? "发送中…" : "应用到键盘").font(.system(size: 11, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(model.busy ? Pal.card2 : accent)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                .disabled(model.busy || model.selectedROG == nil)
            }
        }
    }
}

// MARK: - 通用键盘卡片

private struct GenericCard: View {
    @ObservedObject var model: KeyboardModel
    let accent: Color
    let effects: [ORKBAuraEffect]
    @State private var customColor = Color.cyan

    private let swatches: [(String, CommandColor)] = [
        ("白", .white), ("红", .red), ("橙", .orange), ("黄", .yellow), ("绿", .green),
        ("青", .cyan), ("蓝", .blue), ("紫", .purple), ("粉", .magenta), ("金", .gold)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb.led").foregroundColor(accent)
                Text("通用键盘 RGB 灯光控制器").font(.system(size: 15, weight: .heavy))
                Text("GENERIC HID RGB").font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(Pal.text3).tracking(1.0)
                Spacer()
                Text(model.genericDevices.isEmpty ? "未连接" : "\(model.genericDevices.count) 台键盘")
                    .font(.system(size: 9.5)).foregroundColor(model.genericDevices.isEmpty ? Pal.text3 : Pal.green)
            }

            if model.genericDevices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "lightbulb.led").font(.system(size: 30)).foregroundColor(Pal.text3)
                    Text("未检测到通用键盘").font(.system(size: 12, weight: .semibold)).foregroundColor(Pal.text2)
                    Text("插入任意非 ROG 键盘后点「重新扫描」；将自动识别 HID LampArray、厂商自定义灯光接口与标准键盘接口")
                        .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 20)
                .background(RoundedRectangle(cornerRadius: 10).fill(Pal.card2.opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Pal.border.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            } else {
                // 键盘列表
                VStack(spacing: 6) {
                    ForEach(model.genericDevices) { d in
                        let sel = model.selectedGenericID == d.id
                        Button { model.selectedGenericID = d.id } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "keyboard").font(.system(size: 13))
                                    .foregroundColor(sel ? accent : Pal.text2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    Text("\(d.vidpid) · 位置 \(d.locationText) · \(d.interfaces.count) 个 HID 接口")
                                        .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                                    if let e = d.openRGBMatch {
                                        Text("OpenRGB · \(e.brand) · \(e.protocolName) · \(e.adapter.badgeText)")
                                            .font(.system(size: 8.5)).foregroundColor(e.adapter.isSupported ? accent : Pal.text2).lineLimit(1)
                                    } else {
                                        Text("OpenRGB 未收录 · 按 HID 接口能力探测")
                                            .font(.system(size: 8.5)).foregroundColor(Pal.text3).lineLimit(1)
                                    }
                                }
                                Spacer()
                                Text(d.controllerKind).font(.system(size: 8.5, weight: .semibold))
                                    .foregroundColor(d.vendorDevice != nil || d.lampDevice != nil ? accent : Pal.text3)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background((d.vendorDevice != nil || d.lampDevice != nil) ? accent.opacity(0.14) : Pal.card2)
                                    .cornerRadius(5)
                                Image(systemName: sel ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 12)).foregroundColor(sel ? accent : Pal.text3)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(sel ? accent.opacity(0.10) : Pal.card2.opacity(0.55))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? accent.opacity(0.7) : Pal.border, lineWidth: 1))
                            .cornerRadius(8)
                        }.buttonStyle(.plain)
                    }
                }

                if let dev = model.selectedGeneric {
                    Divider().background(Pal.border)
                    // OpenRGB 匹配信息
                    if let e = dev.openRGBMatch {
                        HStack(spacing: 6) {
                            Image(systemName: "books.vertical.fill").font(.system(size: 9)).foregroundColor(accent)
                            Text("OpenRGB 收录").font(.system(size: 9, weight: .semibold)).foregroundColor(Pal.text2)
                            Text(e.name).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Pal.text).lineLimit(1)
                            Spacer()
                            Text("\(e.protocolName) · \(e.vidpid)")
                                .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3).lineLimit(1)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(accent.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(accent.opacity(0.35), lineWidth: 1))
                        .cornerRadius(8)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "questionmark.circle").font(.system(size: 9)).foregroundColor(Pal.text3)
                            Text("OpenRGB 未收录该 VID/PID · 按 HID LampArray / 厂商接口 / Aura 0xEC 回退探测")
                                .font(.system(size: 9)).foregroundColor(Pal.text3).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(Pal.card2.opacity(0.35)).cornerRadius(8)
                    }

                    // 接口信息
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text("HID 接口").font(.system(size: 10.5, weight: .semibold)).foregroundColor(Pal.text2)
                            Spacer()
                            Text(dev.controllerKind).font(.system(size: 9)).foregroundColor(accent)
                        }
                        ForEach(dev.interfaces.prefix(4)) { i in
                            HStack(spacing: 6) {
                                Circle().fill(i.isKeyboard ? Pal.green : (i.isVendor || i.isLampArray ? accent : Pal.text3))
                                    .frame(width: 5, height: 5)
                                Text(i.kindText).font(.system(size: 9.5)).foregroundColor(Pal.text2).frame(width: 92, alignment: .leading)
                                Text(i.usageText).font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
                                Spacer()
                                Text(i.reportText).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                            }
                        }
                    }
                    .padding(10).background(Pal.card2.opacity(0.4)).cornerRadius(8)

                    // 控制面板
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Text("灯光开关").font(.system(size: 11)).foregroundColor(Pal.text2)
                            KBPToggle(isOn: model.genericOn, accent: accent) { model.genericOn.toggle() }
                            Spacer()
                            Text(model.genericOn ? "已开启" : "已关闭").font(.system(size: 10))
                                .foregroundColor(model.genericOn ? accent : Pal.text3)
                        }

                        Text("灯效").font(.system(size: 10.5, weight: .semibold)).foregroundColor(Pal.text2)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                            ForEach(effects, id: \.id) { eff in
                                let sel = model.genericEffect == eff
                                Button { model.genericEffect = eff; model.genericOn = true } label: {
                                    VStack(spacing: 3) {
                                        Image(systemName: eff.icon).font(.system(size: 14))
                                            .foregroundColor(sel ? accent : Pal.text2)
                                        Text(eff.name).font(.system(size: 9.5, weight: .medium))
                                            .foregroundColor(sel ? Pal.text : Pal.text2)
                                    }
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(sel ? accent.opacity(0.14) : Pal.card2)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? accent : Pal.border, lineWidth: 1))
                                    .cornerRadius(8)
                                }.buttonStyle(.plain)
                            }
                        }

                        Text("颜色").font(.system(size: 10.5, weight: .semibold)).foregroundColor(Pal.text2)
                        HStack(spacing: 6) {
                            ForEach(swatches, id: \.0) { name, c in
                                Button { model.genericColor = c } label: {
                                    VStack(spacing: 2) {
                                        Circle()
                                            .fill(Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255))
                                            .frame(width: 20, height: 20)
                                            .overlay(Circle().stroke(model.genericColor == c ? Pal.text : Pal.text.opacity(0.2),
                                                                     lineWidth: model.genericColor == c ? 1.5 : 1))
                                        Text(name).font(.system(size: 8)).foregroundColor(Pal.text3)
                                    }
                                }.buttonStyle(.plain)
                            }
                            Spacer()
                            ColorPicker("", selection: $customColor, supportsOpacity: false)
                                .labelsHidden().scaleEffect(0.8)
                            Button("应用") {
                                let c = NSColor(customColor).usingColorSpace(.sRGB) ?? .cyan
                                model.genericColor = CommandColor(
                                    r: UInt8((c.redComponent * 255).rounded()),
                                    g: UInt8((c.greenComponent * 255).rounded()),
                                    b: UInt8((c.blueComponent * 255).rounded()))
                            }
                            .font(.system(size: 9.5, weight: .semibold)).buttonStyle(.plain).foregroundColor(accent)
                        }

                        HStack(spacing: 10) {
                            Text("亮度").font(.system(size: 11)).foregroundColor(Pal.text2)
                            Slider(value: $model.genericBrightness, in: 0...100).tint(accent)
                            Text(String(format: "%.0f%%", model.genericBrightness))
                                .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2).frame(width: 38, alignment: .trailing)
                        }

                        HStack {
                            Text(footerNote(dev))
                                .font(.system(size: 9)).foregroundColor(Pal.text3).lineLimit(1)
                            Spacer()
                            Button {
                                model.applyGeneric()
                            } label: {
                                HStack(spacing: 5) {
                                    if model.busy { ProgressView().scaleEffect(0.45).frame(width: 12, height: 12) }
                                    else { Image(systemName: "paperplane.fill").font(.system(size: 10)) }
                                    Text(model.busy ? "发送中…" : "应用到键盘").font(.system(size: 11, weight: .bold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(model.busy ? Pal.card2 : accent)
                                .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                            .disabled(model.busy || model.selectedGeneric == nil)
                        }
                    }
                }
            }

            // 控制器日志
            if !model.logLines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("控制器日志").font(.system(size: 9.5, weight: .semibold)).foregroundColor(Pal.text3)
                    ForEach(Array(model.logLines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text2)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(Pal.bg1.opacity(0.8)).cornerRadius(8)
            }
        }
        .padding(16).kbCard()
        .onAppear { customColor = Color(red: Double(model.genericColor.r) / 255,
                                        green: Double(model.genericColor.g) / 255,
                                        blue: Double(model.genericColor.b) / 255) }
    }

    private func footerNote(_ dev: KeyboardDeviceInfo) -> String {
        if let e = dev.openRGBMatch {
            return e.adapter.isSupported
                ? "OpenRGB · ASUS Aura Keyboard 0x51/0x2C · 可写入"
                : "OpenRGB 已收录 · \(e.protocolName) · 协议写入未移植"
        }
        if dev.lampDevice != nil { return "OpenRGB 未收录 · HID LampArray 接口待适配" }
        if dev.vendorDevice != nil { return "OpenRGB 未收录 · 厂商接口尝试 Aura 0xEC 探测" }
        return "OpenRGB 未收录 · 仅标准键盘接口，无 RGB 写入通道"
    }
}

// MARK: - OpenRGB 键盘支持库卡片

private struct OpenRGBLibraryCard: View {
    let accent: Color
    let devices: [KeyboardDeviceInfo]

    @State private var keyword = ""
    @State private var selectedBrand: String? = nil
    @State private var showAll = false

    private let collapsedLimit = 24

    private var filtered: [ORKBEntry] {
        OpenRGBKeyboardCatalog.search(keyword, brand: selectedBrand)
    }

    private var connectedIDs: Set<UInt32> {
        Set(devices.compactMap { $0.openRGBMatch?.id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "books.vertical.fill").foregroundColor(accent)
                Text("OpenRGB 键盘支持库").font(.system(size: 15, weight: .heavy))
                Text("OPENRGB KEYBOARD CATALOG").font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(Pal.text3).tracking(1.0)
                Spacer()
                Text("\(OpenRGBKeyboardCatalog.entries.count) 款 · \(OpenRGBKeyboardCatalog.brandCount) 品牌 · \(OpenRGBKeyboardCatalog.adapterCount) 款已适配")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text2)
            }

            Text("从 OpenRGB 项目 Controllers 检测表整理（\(OpenRGBKeyboardCatalog.sourceNote)）；连接键盘后按 VID/PID 自动匹配型号与协议。")
                .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                .fixedSize(horizontal: false, vertical: true)

            // 搜索框
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundColor(Pal.text3)
                TextField("搜索型号 / 品牌 / 协议 / VID:PID", text: $keyword)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                if !keyword.isEmpty {
                    Button { keyword = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 10)).foregroundColor(Pal.text3)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Pal.card2.opacity(0.6))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.border, lineWidth: 1))
            .cornerRadius(8)

            // 品牌筛选
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    brandChip(title: "全部", count: OpenRGBKeyboardCatalog.entries.count, selected: selectedBrand == nil) {
                        selectedBrand = nil; showAll = false
                    }
                    ForEach(OpenRGBKeyboardCatalog.brands, id: \.self) { b in
                        brandChip(title: b, count: OpenRGBKeyboardCatalog.entries(brand: b).count, selected: selectedBrand == b) {
                            selectedBrand = b; showAll = false
                        }
                    }
                }
            }

            // 结果列表
            HStack {
                Text("\(filtered.count) 款匹配").font(.system(size: 9.5)).foregroundColor(Pal.text2)
                if filtered.isEmpty {
                    Text("· 换个关键词或选择「全部」").font(.system(size: 9)).foregroundColor(Pal.text3)
                }
                Spacer()
                if filtered.count > collapsedLimit {
                    Button(showAll ? "收起" : "显示全部 \(filtered.count) 款") {
                        showAll.toggle()
                    }
                    .font(.system(size: 9.5, weight: .semibold)).buttonStyle(.plain).foregroundColor(accent)
                }
            }

            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundColor(Pal.text3)
                    Text("没有匹配的键盘型号").font(.system(size: 11, weight: .semibold)).foregroundColor(Pal.text2)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18)
                .background(Pal.card2.opacity(0.35)).cornerRadius(10)
            } else {
                let shown = showAll ? filtered : Array(filtered.prefix(collapsedLimit))
                ScrollView(showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(shown) { e in
                            entryRow(e)
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(height: min(CGFloat(shown.count) * 46, 344))
                if !showAll && filtered.count > collapsedLimit {
                    Text("还有 \(filtered.count - collapsedLimit) 款，点右上角「显示全部」或搜索品牌查看")
                        .font(.system(size: 9)).foregroundColor(Pal.text3)
                        .frame(maxWidth: .infinity).padding(.top, 4)
                }
            }
        }
        .padding(16).kbCard()
    }

    private func brandChip(title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 9.5, weight: selected ? .bold : .medium))
                Text("\(count)").font(.system(size: 8.5, design: .monospaced)).opacity(0.7)
            }
            .foregroundColor(selected ? .white : Pal.text2)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(selected ? accent : Pal.card2)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? accent : Pal.border, lineWidth: 1))
            .cornerRadius(6)
        }.buttonStyle(.plain)
    }

    private func entryRow(_ e: ORKBEntry) -> some View {
        let connected = connectedIDs.contains(e.id)
        return HStack(spacing: 8) {
            Image(systemName: e.adapter.isSupported ? "keyboard.fill" : "keyboard")
                .font(.system(size: 11)).foregroundColor(e.adapter.isSupported ? accent : Pal.text3)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(e.name).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                    if connected {
                        Text("已连接").font(.system(size: 7.5, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Pal.green).cornerRadius(3)
                    }
                }
                Text("\(e.brand) · \(e.protocolName)").font(.system(size: 8.5)).foregroundColor(Pal.text3).lineLimit(1)
            }
            Spacer()
            Text(e.vidpid).font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
            Text(e.adapter.badgeText)
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(e.adapter.isSupported ? .white : Pal.text2)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(e.adapter.isSupported ? accent : Pal.card2)
                .cornerRadius(4)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(connected ? accent.opacity(0.10) : Pal.card2.opacity(0.38))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(connected ? accent.opacity(0.6) : Pal.border.opacity(0.6), lineWidth: 1))
        .cornerRadius(6)
    }
}

// MARK: - 局部小组件

private struct KBPToggle: View {
    let isOn: Bool
    let accent: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? accent : Pal.card2)
                    .frame(width: 40, height: 22)
                    .overlay(Capsule().stroke(isOn ? accent : Pal.border, lineWidth: 1))
                Circle().fill(Color.white)
                    .frame(width: 16, height: 16)
                    .padding(.horizontal, 3)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            }
        }.buttonStyle(.plain)
    }
}

private extension View {
    func kbCard() -> some View {
        self.background(Pal.card)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Pal.border, lineWidth: 1))
            .cornerRadius(12)
    }
}
