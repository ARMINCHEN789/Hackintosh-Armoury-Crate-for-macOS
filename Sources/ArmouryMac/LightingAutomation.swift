import Foundation
import SwiftUI
import AppKit

// MARK: - 灯效预设

struct AuraPreset: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var configs: [Int: AuraZoneConfig]
    var builtin: Bool = false
    var note: String = ""
    var icon: String = "sparkles"

    static let userDefaultsKey = "ArmouryMac.auraPresets.v1"

    static func userPresets() -> [AuraPreset] {
        guard let data = UserDefaults.standard.data(forKey: userDefaultsKey),
              let list = try? JSONDecoder().decode([AuraPreset].self, from: data) else { return [] }
        return list
    }

    static func saveUserPresets(_ list: [AuraPreset]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
        }
    }

    static let builtins: [AuraPreset] = {
        func make(_ id: String, _ name: String, effect: AuraEffect,
                  _ r: Int, _ g: Int, _ b: Int, brightness: Double, on: Bool,
                  icon: String, note: String) -> AuraPreset {
            var cfg: [Int: AuraZoneConfig] = [:]
            for z in AuraZone.allCases {
                var c = AuraZoneConfig()
                c.effect = effect.rawValue
                c.r = r; c.g = g; c.b = b
                c.brightness = brightness
                c.on = on
                cfg[z.rawValue] = c
            }
            return AuraPreset(id: id, name: name, configs: cfg, builtin: true, note: note, icon: icon)
        }
        return [
            make("builtin.office", "办公", effect: .static, 255, 255, 255,
                 brightness: 30, on: true, icon: "briefcase.fill", note: "静态白 30%"),
            make("builtin.game", "游戏", effect: .breathing, 255, 30, 30,
                 brightness: 80, on: true, icon: "gamecontroller.fill", note: "红色呼吸 80%"),
            make("builtin.movie", "观影", effect: .static, 150, 60, 255,
                 brightness: 12, on: true, icon: "film.fill", note: "暗紫微光 12%"),
            make("builtin.night", "夜间熄灯", effect: .off, 0, 0, 0,
                 brightness: 0, on: false, icon: "moon.fill", note: "全暗")
        ]
    }()
}

extension AuraModel {
    static let activePresetKey = "ArmouryMac.auraActivePreset"

    var allPresets: [AuraPreset] {
        AuraPreset.builtins + AuraPreset.userPresets()
    }

    var activePresetID: String? {
        UserDefaults.standard.string(forKey: Self.activePresetKey)
    }

    /// 应用预设：覆盖全部分区配置并立即发送
    func applyPreset(_ preset: AuraPreset) {
        var cfg: [Int: AuraZoneConfig] = [:]
        let fallback = fallbackBrightnessForPreset()
        for z in AuraZone.allCases {
            var c = preset.configs[z.rawValue] ?? AuraZoneConfig()
            // 预设里“开着但亮度 0”会导致应用后灯不亮，按最近亮度补回
            if c.on && c.brightness <= 0 && c.effect != AuraEffect.off.rawValue {
                c.brightness = fallback
            }
            cfg[z.rawValue] = c
        }
        zoneConfigs = cfg
        save()
        UserDefaults.standard.set(preset.id, forKey: Self.activePresetKey)
        applyZone(.all)
    }

    private func fallbackBrightnessForPreset() -> Double {
        let v = UserDefaults.standard.double(forKey: Self.lastBrightnessKey)
        return v > 0 ? min(100, max(5, v)) : 30
    }

    /// 把当前分区配置保存为新预设
    @discardableResult
    func savePreset(named rawName: String) -> AuraPreset {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = AuraPreset.userPresets()
        let name = trimmed.isEmpty ? "预设 \(list.count + 1)" : trimmed
        let preset = AuraPreset(id: "user." + UUID().uuidString, name: name,
                                configs: zoneConfigs, builtin: false,
                                note: "自定义", icon: "star.fill")
        list.append(preset)
        AuraPreset.saveUserPresets(list)
        UserDefaults.standard.set(preset.id, forKey: Self.activePresetKey)
        return preset
    }

    func deletePreset(_ preset: AuraPreset) {
        guard !preset.builtin else { return }
        var list = AuraPreset.userPresets()
        list.removeAll { $0.id == preset.id }
        AuraPreset.saveUserPresets(list)
        if activePresetID == preset.id {
            UserDefaults.standard.removeObject(forKey: Self.activePresetKey)
        }
    }
}

// MARK: - 灯效自动化（温度联动 / 定时场景 / 锁屏与休眠熄灯）

final class LightingAutomation {
    static let shared = LightingAutomation()

    static let tempLinkKey = "ArmouryMac.auraTempLink"
    static let scheduleEnabledKey = "ArmouryMac.auraScheduleEnabled"
    static let dayStartKey = "ArmouryMac.auraScheduleDayStart"        // 分钟数，默认 7:00
    static let nightStartKey = "ArmouryMac.auraScheduleNightStart"    // 分钟数，默认 23:00
    static let dayPresetKey = "ArmouryMac.auraScheduleDayPreset"      // "current" / "off" / preset id
    static let nightPresetKey = "ArmouryMac.auraScheduleNightPreset"
    static let offOnScreenSleepKey = "ArmouryMac.auraOffOnScreenSleep"

    private var timers: [Timer] = []
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private var lastTempKey = ""
    private var lastPhase = ""
    private var screenOffApplied = false

    func start() {
        guard !started else { return }
        started = true
        let t1 = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.evaluateTemperatureLink()
        }
        t1.tolerance = 0.5
        let t2 = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.evaluateSchedule()
        }
        t2.tolerance = 2
        timers = [t1, t2]
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenDidSleep()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenDidWake()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenDidSleep()
        })
        observers.append(ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screenDidWake()
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.evaluateTemperatureLink()
            self?.evaluateSchedule(force: true)
        }
    }

    func stop() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        let ws = NSWorkspace.shared.notificationCenter
        observers.forEach { ws.removeObserver($0) }
        observers.removeAll()
        started = false
    }

    /// 界面里改了定时 / 预设设置后立即重新评估
    func reevaluateNow() {
        lastPhase = ""
        evaluateSchedule()
    }

    /// 用户手动改灯效 / 颜色 / 亮度时调用：若温度联动开着则自动退出，避免手动选择被温度覆盖掉
    func manualOverride() {
        guard UserDefaults.standard.bool(forKey: Self.tempLinkKey) else { return }
        UserDefaults.standard.set(false, forKey: Self.tempLinkKey)
        lastTempKey = ""
    }

    /// 应用预设按钮（手动触发，非定时任务）时调用
    static func noteManualPreset() {
        shared.manualOverride()
    }

    // MARK: 温度联动

    /// 温度 → (灯效, 颜色, 说明)：<50 绿静态 / <65 黄 / <78 橙 / <85 红呼吸 / ≥85 红闪烁
    static func tempLinkRule(temp: Double) -> (effect: AuraEffect, color: CommandColor, label: String) {
        switch temp {
        case ..<50: return (.static, CommandColor(r: 0, g: 220, b: 90), "凉爽")
        case ..<65: return (.static, CommandColor(r: 255, g: 200, b: 0), "温热")
        case ..<78: return (.static, CommandColor(r: 255, g: 120, b: 0), "偏热")
        case ..<85: return (.breathing, CommandColor(r: 255, g: 30, b: 30), "高温")
        default: return (.flashing, CommandColor(r: 255, g: 0, b: 0), "告警")
        }
    }

    static func tempLinkLabel(temp: Double) -> String {
        let r = tempLinkRule(temp: temp)
        return "\(r.label) · \(Int(temp))°C"
    }

    private func evaluateTemperatureLink() {
        let d = UserDefaults.standard
        let aura = AuraModel.shared
        guard d.bool(forKey: Self.tempLinkKey) else {
            if !lastTempKey.isEmpty {
                lastTempKey = ""
                // 关闭温度联动：恢复用户保存的灯效配置
                DispatchQueue.main.async { aura.applyZone(.all) }
            }
            return
        }
        guard aura.connected else { return }
        let t = TelemetryEngine.shared.current
        guard let temp = t.cpuTemp ?? t.gpuTemp else { return }
        let rule = Self.tempLinkRule(temp: temp)
        let key = "\(rule.effect.rawValue)-\(rule.color.hexString)"
        guard key != lastTempKey else { return }
        lastTempKey = key
        aura.sendOverride(effect: rule.effect, color: rule.color, brightness: 100)
        aura.status = "温度联动 · \(rule.label) \(Int(temp))°C"
    }

    // MARK: 定时场景

    static func minutesOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    static func formatMinutes(_ m: Int) -> String {
        String(format: "%02d:%02d", (m / 60) % 24, m % 60)
    }

    /// 当前属于 "day" 还是 "night" 时段（支持跨午夜）
    func currentPhase(now: Date = Date()) -> String {
        let d = UserDefaults.standard
        let day = d.object(forKey: Self.dayStartKey) as? Int ?? 7 * 60
        let night = d.object(forKey: Self.nightStartKey) as? Int ?? 23 * 60
        let nowM = Self.minutesOfDay(now)
        if day == night { return "day" }
        if day < night { return (nowM >= day && nowM < night) ? "day" : "night" }
        return (nowM >= day || nowM < night) ? "day" : "night"
    }

    private func evaluateSchedule(force: Bool = false) {
        let d = UserDefaults.standard
        guard d.bool(forKey: Self.scheduleEnabledKey) else {
            lastPhase = ""
            return
        }
        let aura = AuraModel.shared
        guard aura.connected else { return }
        let phase = currentPhase()
        if phase == lastPhase && !force { return }
        lastPhase = phase
        let presetID = phase == "day"
            ? (d.string(forKey: Self.dayPresetKey) ?? "current")
            : (d.string(forKey: Self.nightPresetKey) ?? "off")
        if presetID == "current" { return }
        if presetID == "off" {
            aura.sendOverride(effect: .off, color: CommandColor(r: 0, g: 0, b: 0))
            aura.status = phase == "day" ? "定时 · 日间熄灯" : "定时 · 夜间熄灯"
            return
        }
        if let p = aura.allPresets.first(where: { $0.id == presetID }) {
            aura.applyPreset(p)
            aura.status = "定时切换 · \(p.name)"
        }
    }

    // MARK: 锁屏 / 显示器休眠熄灯

    private func screenDidSleep() {
        guard UserDefaults.standard.bool(forKey: Self.offOnScreenSleepKey) else { return }
        let aura = AuraModel.shared
        guard aura.connected, !screenOffApplied else { return }
        screenOffApplied = true
        aura.sendOverride(effect: .off, color: CommandColor(r: 0, g: 0, b: 0))
    }

    private func screenDidWake() {
        guard screenOffApplied else { return }
        screenOffApplied = false
        let aura = AuraModel.shared
        guard aura.connected else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            aura.applyZone(.all)
            if UserDefaults.standard.bool(forKey: Self.tempLinkKey) {
                self?.lastTempKey = ""
                self?.evaluateTemperatureLink()
            }
        }
    }
}

// MARK: - 灯效预设 + 自动化界面（灯效页）

struct LightingAutomationCard: View {
    let accent: Color
    @ObservedObject private var aura = AuraModel.shared
    @ObservedObject private var telemetry = TelemetryEngine.shared
    @AppStorage(LightingAutomation.tempLinkKey) private var tempLink = false
    @AppStorage(LightingAutomation.offOnScreenSleepKey) private var offOnSleep = false
    @AppStorage(LightingAutomation.scheduleEnabledKey) private var scheduleEnabled = false
    @AppStorage(LightingAutomation.dayPresetKey) private var dayPreset = "current"
    @AppStorage(LightingAutomation.nightPresetKey) private var nightPreset = "off"
    @AppStorage(LightingAutomation.dayStartKey) private var dayStart = 7 * 60
    @AppStorage(LightingAutomation.nightStartKey) private var nightStart = 23 * 60
    @State private var presetName = ""
    @State private var savedHint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // —— 预设 ——
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars").foregroundColor(accent)
                Text("灯效预设").font(.system(size: 15, weight: .heavy))
                Spacer()
                TextField("预设名称（可留空）", text: $presetName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10))
                    .frame(width: 130)
                Button("保存当前") {
                    let p = aura.savePreset(named: presetName)
                    presetName = ""
                    savedHint = "已保存「\(p.name)」"
                }
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(accent.opacity(0.14))
                .foregroundColor(accent)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(accent.opacity(0.45), lineWidth: 1))
                .cornerRadius(7).buttonStyle(.plain)
            }
            if !savedHint.isEmpty {
                Text(savedHint).font(.system(size: 9)).foregroundColor(Pal.green)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(aura.allPresets) { p in
                    presetTile(p)
                }
            }

            Divider().background(Pal.border)

            // —— 温度联动 ——
            HStack(spacing: 8) {
                Image(systemName: "thermometer.medium").foregroundColor(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("温度联动灯效").font(.system(size: 12, weight: .bold))
                    Text("<50°C 绿静态 · 50–65 黄 · 65–78 橙 · 78–85 红呼吸 · ≥85 红闪烁")
                        .font(.system(size: 9)).foregroundColor(Pal.text3)
                }
                Spacer()
                if let temp = telemetry.current.cpuTemp ?? telemetry.current.gpuTemp {
                    Text(LightingAutomation.tempLinkLabel(temp: temp))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(accent)
                }
                Toggle("", isOn: $tempLink).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }

            // —— 锁屏 / 休眠熄灯 ——
            HStack(spacing: 8) {
                Image(systemName: "moon.zzz.fill").foregroundColor(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("锁屏 / 显示器休眠时熄灯").font(.system(size: 12, weight: .bold))
                    Text("唤醒或解锁后自动恢复当前灯效").font(.system(size: 9)).foregroundColor(Pal.text3)
                }
                Spacer()
                Toggle("", isOn: $offOnSleep).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }

            // —— 定时场景 ——
            HStack(spacing: 8) {
                Image(systemName: "clock.fill").foregroundColor(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("定时场景").font(.system(size: 12, weight: .bold))
                    Text("按日间 / 夜间时段自动切换预设 · 当前时段：\(LightingAutomation.shared.currentPhase() == "day" ? "日间" : "夜间")")
                        .font(.system(size: 9)).foregroundColor(Pal.text3)
                }
                Spacer()
                Toggle("", isOn: $scheduleEnabled).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if scheduleEnabled {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Text("日间从").font(.system(size: 9.5)).foregroundColor(Pal.text2).frame(width: 40, alignment: .leading)
                        DatePicker("", selection: dateBinding($dayStart), displayedComponents: .hourAndMinute)
                            .labelsHidden().scaleEffect(0.85).frame(width: 64)
                        presetPicker($dayPreset)
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Text("夜间从").font(.system(size: 9.5)).foregroundColor(Pal.text2).frame(width: 40, alignment: .leading)
                        DatePicker("", selection: dateBinding($nightStart), displayedComponents: .hourAndMinute)
                            .labelsHidden().scaleEffect(0.85).frame(width: 64)
                        presetPicker($nightPreset)
                        Spacer()
                    }
                    Text("跨午夜自动按夜间→日间处理；不会修改已保存的分区配置以外的东西，预设切换会直接写入灯效。")
                        .font(.system(size: 8.5)).foregroundColor(Pal.text3)
                }
                .padding(.leading, 24)
            }
        }
        .padding(16).rogCard()
    }

    private func presetTile(_ p: AuraPreset) -> some View {
        let active = aura.activePresetID == p.id
        return ZStack(alignment: .topTrailing) {
            Button {
                LightingAutomation.noteManualPreset()
                aura.applyPreset(p)
                savedHint = "已应用预设「\(p.name)」"
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: p.icon).font(.system(size: 14)).foregroundColor(active ? accent : Pal.text2)
                    Text(p.name).font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(active ? Pal.text : Pal.text2).lineLimit(1)
                    Text(p.note).font(.system(size: 8)).foregroundColor(Pal.text3).lineLimit(1)
                }
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(active ? accent.opacity(0.14) : Pal.card2)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? accent : Pal.border, lineWidth: 1))
                .cornerRadius(8)
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
            // 删除按钮放在外层 ZStack，避免嵌套在 Button 里点不到
            if !p.builtin {
                Button {
                    aura.deletePreset(p)
                    savedHint = "已删除预设「\(p.name)」"
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundColor(Pal.text3)
                        .padding(4)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func presetPicker(_ selection: Binding<String>) -> some View {
        Picker("", selection: selection) {
            Text("保持当前灯效").tag("current")
            Text("熄灯").tag("off")
            ForEach(aura.allPresets) { p in Text(p.name).tag(p.id) }
        }
        .labelsHidden().pickerStyle(.menu).frame(width: 130)
        .onChange(of: selection.wrappedValue) { _ in
            LightingAutomation.shared.reevaluateNow()
        }
    }

    private func dateBinding(_ binding: Binding<Int>) -> Binding<Date> {
        Binding<Date>(
            get: {
                let cal = Calendar.current
                var c = cal.dateComponents([.year, .month, .day], from: Date())
                c.hour = (binding.wrappedValue / 60) % 24
                c.minute = binding.wrappedValue % 60
                return cal.date(from: c) ?? Date()
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                binding.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                LightingAutomation.shared.reevaluateNow()
            })
    }
}
