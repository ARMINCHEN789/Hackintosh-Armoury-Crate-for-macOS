import Foundation
import SwiftUI
import AppKit

// MARK: - 黑苹果体检（OpenCore / kext / SIP / NVRAM）

struct KextCheckItem: Identifiable, Hashable {
    var id: String { bundleID.isEmpty ? name : bundleID }
    var name: String          // EFI/Kexts 下的文件夹名（去掉 .kext）或 bundle 末段
    var bundleID: String
    var version: String       // EFI 里的版本
    var inKextsDir: Bool
    var inConfig: Bool        // config.plist Kernel/Add Enabled=true
    var loaded: Bool
    var loadedVersion: String
}

struct HealthCheckResult {
    var generatedAt = Date()
    var ocVersion = "—"
    var efiMounted = false
    var efiPath = "/Volumes/EFI/EFI/OC"
    var sipStatus = "—"
    var sipDetails: [String] = []
    var authenticatedRoot = "—"
    var bootArgs = "—"
    var csrConfig = "—"
    var osVersion = "—"
    var model = "—"
    var kexts: [KextCheckItem] = []
    var totalLoadedThirdParty = 0
    var configEnabledCount = 0
    var efiKextCount = 0

    /// config 已启用但内核没加载的 kext
    var notLoaded: [KextCheckItem] { kexts.filter { $0.inConfig && !$0.loaded } }
    /// EFI 目录里有但 config 未启用的 kext
    var disabledInConfig: [KextCheckItem] { kexts.filter { $0.inKextsDir && !$0.inConfig } }
    /// 内核已加载但 EFI 目录里没找到（可能在其它位置或旧残留）
    var loadedOutsideEFI: [KextCheckItem] { kexts.filter { $0.loaded && !$0.inKextsDir } }

    var overallOK: Bool {
        efiMounted && notLoaded.isEmpty
    }
}

enum HealthCheckScanner {
    static let ocVersionKey = "4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:opencore-version"
    static let efiRoot = "/Volumes/EFI/EFI/OC"

    static func run() -> HealthCheckResult {
        var r = HealthCheckResult()
        r.generatedAt = Date()
        r.osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        r.model = (sysctlString("hw.model") ?? "Mac")
        r.efiPath = efiRoot
        r.efiMounted = FileManager.default.fileExists(atPath: efiRoot + "/config.plist")

        // OpenCore 版本（NVRAM）
        let oc = rigShell("/usr/sbin/nvram", [ocVersionKey]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let tab = oc.range(of: "\t") {
            let v = oc[tab.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { r.ocVersion = v }
        }

        // boot-args / csr-active-config
        let ba = rigShell("/usr/sbin/nvram", ["boot-args"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let tab = ba.range(of: "\t") {
            let v = ba[tab.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            r.bootArgs = v.isEmpty ? "（空）" : v
        } else {
            r.bootArgs = "（空）"
        }
        let csr = rigShell("/usr/sbin/nvram", ["csr-active-config"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let tab = csr.range(of: "\t") {
            let v = csr[tab.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            r.csrConfig = prettyCSR(v)
        } else {
            r.csrConfig = "0x00000000"
        }

        // SIP
        let sipOut = rigShell("/usr/bin/csrutil", ["status"])
        for raw in sipOut.split(separator: "\n") {
            let line = String(raw)
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("System Integrity Protection status:") {
                r.sipStatus = t.components(separatedBy: ":").dropFirst().joined(separator: ":")
                    .trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("\t") || line.hasPrefix("    ") {
                let tt = t.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
                if tt.contains(":") { r.sipDetails.append(tt) }
            }
        }
        if r.sipStatus == "—" { r.sipStatus = "读取失败" }

        // Authenticated Root
        let arOut = rigShell("/usr/bin/csrutil", ["authenticated-root", "status"])
        for raw in arOut.split(separator: "\n") {
            let t = String(raw).trimmingCharacters(in: .whitespaces)
            if let rng = t.range(of: "Authenticated Root status:") {
                r.authenticatedRoot = t[rng.upperBound...].trimmingCharacters(in: .whitespaces)
            }
        }
        if r.authenticatedRoot == "—" { r.authenticatedRoot = "未知" }

        // 已加载 kext（kmutil）
        var loaded: [String: String] = [:]          // bundleID -> version
        var loadedLower: [String: (String, String)] = [:] // 小写 bundleID 末段 -> (bundleID, version)
        let km = rigShell("/usr/bin/kmutil", ["showloaded", "--list-only"])
        for raw in km.split(separator: "\n") {
            let tokens = raw.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard let pi = tokens.firstIndex(where: { $0.hasPrefix("(") && $0.hasSuffix(")") }), pi >= 1 else { continue }
            let bundle = tokens[pi - 1]
            let ver = String(tokens[pi].dropFirst().dropLast())
            guard bundle.contains("."), !bundle.hasPrefix("com.apple.") else { continue }
            loaded[bundle] = ver
            let tail = bundle.split(separator: ".").last.map(String.init) ?? bundle
            loadedLower[tail.lowercased()] = (bundle, ver)
        }
        r.totalLoadedThirdParty = loaded.count

        // EFI/Kexts 目录
        var efiItems: [KextCheckItem] = []
        var efiSeenBundles = Set<String>()
        if r.efiMounted {
            let dir = efiRoot + "/Kexts"
            if let names = try? FileManager.default.contentsOfDirectory(atPath: dir) {
                for n in names.sorted() where n.hasSuffix(".kext") {
                    let infoPath = dir + "/" + n + "/Contents/Info.plist"
                    var bundle = ""
                    var ver = "—"
                    if let dict = NSDictionary(contentsOfFile: infoPath) as? [String: Any] {
                        bundle = (dict["CFBundleIdentifier"] as? String) ?? ""
                        ver = (dict["CFBundleShortVersionString"] as? String)
                            ?? (dict["CFBundleVersion"] as? String) ?? "—"
                    }
                    let short = String(n.dropLast(5))
                    var item = KextCheckItem(name: short, bundleID: bundle, version: ver,
                                             inKextsDir: true, inConfig: false, loaded: false, loadedVersion: "")
                    if let lv = loaded[bundle] {
                        item.loaded = true
                        item.loadedVersion = lv
                        efiSeenBundles.insert(bundle)
                    } else {
                        // bundleID 不一致时按名字兜底匹配
                        let key = short.lowercased()
                            .replacingOccurrences(of: "sensor", with: "")
                        if let hit = loadedLower[key] ?? loadedLower[short.lowercased()] {
                            item.loaded = true
                            item.loadedVersion = hit.1
                            efiSeenBundles.insert(hit.0)
                        }
                    }
                    efiItems.append(item)
                }
            }
            r.efiKextCount = efiItems.count

            // config.plist Kernel/Add
            if let dict = NSDictionary(contentsOfFile: efiRoot + "/config.plist") as? [String: Any],
               let kernel = dict["Kernel"] as? [String: Any],
               let add = kernel["Add"] as? [[String: Any]] {
                var enabledNames = Set<String>()
                for entry in add {
                    let path = (entry["BundlePath"] as? String) ?? ""
                    let name = path.hasSuffix(".kext") ? String(path.dropLast(5)) : path
                    let enabled = (entry["Enabled"] as? Bool) ?? false
                    if enabled { enabledNames.insert(name.lowercased()) }
                }
                for i in efiItems.indices {
                    efiItems[i].inConfig = enabledNames.contains(efiItems[i].name.lowercased())
                }
            }
        }
        r.configEnabledCount = efiItems.filter { $0.inConfig }.count

        // 已加载但 EFI 目录里没找到的 kext
        var others: [KextCheckItem] = []
        for (bundle, ver) in loaded where !efiSeenBundles.contains(bundle) {
            let tail = bundle.split(separator: ".").last.map(String.init) ?? bundle
            others.append(KextCheckItem(name: tail, bundleID: bundle, version: ver,
                                        inKextsDir: false, inConfig: false, loaded: true, loadedVersion: ver))
        }
        others.sort { $0.name.lowercased() < $1.name.lowercased() }
        efiItems.sort { a, b in
            if a.loaded != b.loaded { return a.loaded && !b.loaded }
            return a.name.lowercased() < b.name.lowercased()
        }
        r.kexts = efiItems + others
        return r
    }

    /// `%03%0a%00%00` → `0x0A03`
    private static func prettyCSR(_ s: String) -> String {
        let hex = s.replacingOccurrences(of: "%", with: "")
        // 字节序：%03 %0a %00 %00 实际是 little-endian 0x0A03
        if hex.count >= 8 {
            let bytes = stride(from: 0, to: 8, by: 2).map { String(hex.dropFirst($0).prefix(2)) }
            let rev = bytes.reversed().joined()
            return "0x" + rev.uppercased()
        }
        return s
    }

    private static func sysctlString(_ key: String) -> String? {
        var size = 0
        sysctlbyname(key, nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname(key, &buf, &size, nil, 0)
        return String(cString: buf)
    }
}

// MARK: - 硬件报告导出

enum HardwareReportExporter {
    static func makeReport() -> String {
        let p = TelemetryEngine.shared.profile
        let t = TelemetryEngine.shared.current
        let hc = HealthCheckScanner.run()
        var lines: [String] = []
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        lines.append("Armoury Crate for Mac · 硬件体检报告")
        lines.append("生成时间: \(df.string(from: Date()))")
        lines.append("")
        lines.append("═══ 系统 ═══")
        lines.append("机型标识符: \(p.model)")
        lines.append("macOS: \(p.macOS) (\(p.build))")
        lines.append("内核: \(p.kernel)")
        lines.append("启动时长: \(t.uptimeText)")
        lines.append("引导: \(p.bootloader) · 系统固件 \(p.firmwareVersion) · OS Loader \(p.osLoader) · \(p.bootMode)")
        lines.append("OpenCore: \(hc.ocVersion)")
        lines.append("")
        lines.append("═══ 硬件 ═══")
        lines.append("处理器: \(p.cpu) (\(p.cores) 核 / \(p.threads) 线程, 基准 \(String(format: "%.2f", p.baseGHz)) GHz)")
        lines.append("内存: \(p.memoryTotalGB.oneText) GB · \(p.memorySpeed)")
        lines.append("显卡: \(p.gpu) · \(p.vramTotalGB.oneText) GB 显存")
        lines.append("主板: \(p.boardName) · 芯片组 \(p.chipset)")
        lines.append("显示器: \(p.display)" + (p.displayUI.isEmpty ? "" : " · HiDPI \(p.displayUI)"))
        lines.append("")
        lines.append("═══ 黑苹果体检 ═══")
        lines.append("EFI 挂载: \(hc.efiMounted ? "已挂载 /Volumes/EFI" : "未挂载（无法检查 EFI kexts）")")
        lines.append("SIP: \(hc.sipStatus)")
        for d in hc.sipDetails { lines.append("  · \(d)") }
        lines.append("Authenticated Root: \(hc.authenticatedRoot)")
        lines.append("boot-args: \(hc.bootArgs)")
        lines.append("csr-active-config: \(hc.csrConfig)")
        lines.append("已加载第三方 kext: \(hc.totalLoadedThirdParty) 个")
        if !hc.kexts.isEmpty {
            lines.append("")
            lines.append(String(format: "%-28@ %-10@ %-8@ %-8@ %@", "KEXT" as NSString, "版本" as NSString, "配置" as NSString, "内核" as NSString, "Bundle ID" as NSString))
            for k in hc.kexts {
                let cfg = k.inKextsDir ? (k.inConfig ? "启用" : "未启用") : "—"
                let ld = k.loaded ? "已加载" : "未加载"
                lines.append(String(format: "%-28@ %-10@ %-8@ %-8@ %@",
                                    k.name as NSString, (k.version.isEmpty ? "—" : k.version) as NSString,
                                    cfg as NSString, ld as NSString, k.bundleID as NSString))
            }
        }
        lines.append("")
        lines.append("═══ 当前传感器 ═══")
        lines.append("CPU 温度: \(t.cpuTemp.map { String(format: "%.0f°C", $0) } ?? "—") · 功耗 \(t.cpuPower.map { String(format: "%.1f W", $0) } ?? "—")")
        lines.append("GPU 温度: \(t.gpuTemp.map { String(format: "%.0f°C", $0) } ?? "—") · 功耗 \(t.gpuPower.map { String(format: "%.0f W", $0) } ?? "—")")
        let fans = t.fanRPMs.map { String(format: "%.0f", $0) }.joined(separator: " / ")
        lines.append("风扇转速: \(fans.isEmpty ? "—" : fans) RPM")
        lines.append("")
        lines.append("═══ 网络接口 ═══")
        for n in TelemetryEngine.scanNetworkInterfaces() where n.isActive {
            lines.append("\(n.name) \(n.mediaLabel) · IP \(n.ip) · MAC \(n.mac) · \(n.router.isEmpty ? "" : "网关 \(n.router) ")\(n.linkSpeed)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 写入 ~/Desktop/ArmouryCrate-Report-YYYYMMDD-HHmmss.txt，返回路径
    static func export() -> String? {
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "ArmouryCrate-Report-\(df.string(from: Date())).txt"
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop").appendingPathComponent(name)
        do {
            try makeReport().write(to: url, atomically: true, encoding: .utf8)
            return url.path
        } catch {
            // 桌面不可写时退回临时目录
            let alt = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
            try? makeReport().write(to: alt, atomically: true, encoding: .utf8)
            return FileManager.default.fileExists(atPath: alt.path) ? alt.path : nil
        }
    }
}

// MARK: - 体检页

final class HealthCheckModel: ObservableObject {
    @Published var result: HealthCheckResult?
    @Published var loading = true
    @Published var exportPath: String?
    @Published var exportMessage: String?

    func refresh() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = HealthCheckScanner.run()
            DispatchQueue.main.async {
                self?.result = r
                self?.loading = false
            }
        }
    }

    func exportReport() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let path = HardwareReportExporter.export()
            DispatchQueue.main.async {
                self?.exportPath = path
                self?.exportMessage = path == nil ? "导出失败" : "报告已保存到 \(path ?? "")"
            }
        }
    }
}

struct HealthCheckView: View {
    let accent: Color
    @StateObject private var model = HealthCheckModel()

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("黑苹果体检").font(.system(size: 26, weight: .heavy))
                    Text("HACKINTOSH HEALTH CHECK").font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Pal.text3).tracking(1.5)
                    Spacer()
                    Button {
                        model.refresh()
                    } label: {
                        HStack(spacing: 4) {
                            if model.loading { ProgressView().controlSize(.mini).scaleEffect(0.6) }
                            else { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                            Text(model.loading ? "检测中…" : "重新检测").font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(accent)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(accent.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(accent.opacity(0.45), lineWidth: 1))
                        .cornerRadius(7)
                    }.buttonStyle(.plain).disabled(model.loading)
                }

                if let r = model.result {
                    overview(r)
                    kextTable(r)
                    footer(r)
                } else {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在检查 OpenCore / kext / SIP / NVRAM…").font(.system(size: 10)).foregroundColor(Pal.text3)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                }
            }
            .padding(24)
        }
        .onAppear { if model.result == nil { model.refresh() } }
    }

    private func overview(_ r: HealthCheckResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("系统概况").font(.system(size: 13, weight: .bold))
                Spacer()
                statusPill(r.overallOK ? "状态正常" : "有待处理项",
                           color: r.overallOK ? Pal.green : Pal.amber)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 8) {
                kv("OpenCore 版本", r.ocVersion, good: r.ocVersion != "—")
                kv("macOS", r.osVersion, good: true)
                kv("机型标识符", r.model, good: true)
                kv("EFI 分区", r.efiMounted ? "已挂载 /Volumes/EFI" : "未挂载（无法检查 EFI）",
                   good: r.efiMounted)
                kv("SIP", r.sipStatus, good: r.sipStatus.lowercased().contains("disabled"))
                kv("Authenticated Root", r.authenticatedRoot, good: true)
                kv("boot-args", r.bootArgs, good: true)
                kv("csr-active-config", r.csrConfig, good: true)
            }
            if !r.sipDetails.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(r.sipDetails, id: \.self) { d in
                        HStack(spacing: 6) {
                            Circle().fill(Pal.text3).frame(width: 3, height: 3)
                            Text(d).font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16).rogCard()
    }

    private func kextTable(_ r: HealthCheckResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Kext 状态").font(.system(size: 13, weight: .bold))
                Text("EFI \(r.efiKextCount) 个 · 配置启用 \(r.configEnabledCount) · 已加载第三方 \(r.totalLoadedThirdParty)")
                    .font(.system(size: 9)).foregroundColor(Pal.text3)
                Spacer()
                if !r.notLoaded.isEmpty {
                    statusPill("\(r.notLoaded.count) 个启用未加载", color: Pal.amber)
                }
            }
            // 表头
            HStack(spacing: 8) {
                Text("KEXT").frame(maxWidth: .infinity, alignment: .leading)
                Text("版本").frame(width: 54, alignment: .leading)
                Text("配置").frame(width: 44, alignment: .center)
                Text("内核").frame(width: 56, alignment: .center)
            }
            .font(.system(size: 8.5, weight: .semibold)).foregroundColor(Pal.text3)
            .padding(.horizontal, 10)

            if r.kexts.isEmpty {
                Text("未发现 EFI kexts（EFI 未挂载且无法读取 kmutil）").font(.system(size: 10)).foregroundColor(Pal.text3)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(r.kexts.enumerated()), id: \.element.id) { i, k in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(k.loaded ? Pal.green : (k.inConfig ? Pal.amber : Pal.text3))
                                .frame(width: 6, height: 6)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(k.name).font(.system(size: 11, weight: .semibold))
                                Text(k.bundleID.isEmpty ? "—" : k.bundleID)
                                    .font(.system(size: 8, design: .monospaced)).foregroundColor(Pal.text3).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(k.version).font(.system(size: 9.5, design: .monospaced)).foregroundColor(Pal.text2)
                                .frame(width: 54, alignment: .leading)
                            Group {
                                if k.inKextsDir {
                                    Text(k.inConfig ? "启用" : "未启用")
                                        .foregroundColor(k.inConfig ? Pal.text2 : Pal.text3)
                                } else {
                                    Text("—").foregroundColor(Pal.text3)
                                }
                            }
                            .font(.system(size: 9)).frame(width: 44, alignment: .center)
                            Group {
                                Text(k.loaded ? "已加载" : "未加载")
                                    .foregroundColor(k.loaded ? Pal.green : (k.inConfig ? Pal.amber : Pal.text3))
                            }
                            .font(.system(size: 9, weight: k.inConfig && !k.loaded ? .semibold : .regular))
                            .frame(width: 56, alignment: .center)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        if i < r.kexts.count - 1 {
                            Rectangle().fill(Pal.border.opacity(0.4)).frame(height: 0.5).padding(.horizontal, 10)
                        }
                    }
                }
                .background(Pal.card2.opacity(0.45)).cornerRadius(8)
            }

            if !r.notLoaded.isEmpty {
                note("以下 kext 在 config.plist 中已启用但内核未加载：\(r.notLoaded.map(\.name).joined(separator: "、"))。若刚更新过 plist 需重启生效；若重启后仍未加载，检查依赖 kext 是否先加载、或 IOPCIMatch 是否匹配本机。",
                     color: Pal.amber)
            }
            if !r.disabledInConfig.isEmpty {
                note("EFI/Kexts 中存在但 config 未启用：\(r.disabledInConfig.map(\.name).joined(separator: "、"))。", color: Pal.text3)
            }
            if !r.loadedOutsideEFI.isEmpty {
                note("内核已加载但不在当前 EFI/Kexts 目录：\(r.loadedOutsideEFI.map(\.name).joined(separator: "、"))（可能是旧缓存或其他路径加载）。", color: Pal.text3)
            }
        }
        .padding(16).rogCard()
    }

    private func footer(_ r: HealthCheckResult) -> some View {
        HStack(spacing: 10) {
            Button {
                model.exportReport()
            } label: {
                Label("生成硬件报告", systemImage: "doc.text")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(accent.opacity(0.14))
                    .foregroundColor(accent)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(accent.opacity(0.5), lineWidth: 1))
                    .cornerRadius(8)
            }.buttonStyle(.plain)
            if let msg = model.exportMessage {
                Text(msg).font(.system(size: 9.5)).foregroundColor(Pal.text2).lineLimit(2)
                if let p = model.exportPath {
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                    }.buttonStyle(.plain).font(.system(size: 9.5, weight: .semibold)).foregroundColor(accent)
                }
            } else {
                Text("导出系统 / 硬件 / 体检 / kext 状态 / 网络接口信息为 txt，便于留档或求助")
                    .font(.system(size: 9)).foregroundColor(Pal.text3)
            }
            Spacer()
            Text("检测于 " + timeText(r.generatedAt)).font(.system(size: 8.5)).foregroundColor(Pal.text3)
        }
        .padding(12).rogCard()
    }

    private func kv(_ key: String, _ value: String, good: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(good ? Pal.green : Pal.amber).frame(width: 5, height: 5)
            Text(key).font(.system(size: 9.5)).foregroundColor(Pal.text3).frame(width: 108, alignment: .leading)
            Text(value).font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(good ? Pal.text : Pal.amber).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Pal.card2.opacity(0.45)).cornerRadius(6)
    }

    private func statusPill(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.14)).cornerRadius(5)
    }

    private func note(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 9)).foregroundColor(color)
            Text(text).font(.system(size: 9)).foregroundColor(Pal.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
    }

    private func timeText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }
}
