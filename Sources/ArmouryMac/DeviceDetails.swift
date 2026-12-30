import SwiftUI

// MARK: - 通用迷你折线图（支持空缺值，用于延迟 / Wi-Fi 信号曲线）

struct TrendSparkline: View {
    let values: [Double?]
    var color: Color = Pal.cyan
    var height: CGFloat = 36
    var fixedMin: Double? = nil
    var fixedMax: Double? = nil

    var body: some View {
        let nums = values.compactMap { $0 }
        ZStack {
            if nums.count < 2 {
                RoundedRectangle(cornerRadius: 6).fill(Pal.card2.opacity(0.6))
                Text(values.isEmpty ? "等待采样…" : "采样中（\(nums.count) 个点）")
                    .font(.system(size: 9)).foregroundColor(Pal.text3)
            } else {
                Canvas { ctx, size in
                    let lo = fixedMin ?? (nums.min() ?? 0)
                    let hi = fixedMax ?? (nums.max() ?? 1)
                    let span = max(1e-6, hi - lo)
                    // 背景网格
                    for i in 0..<3 {
                        let y = size.height * CGFloat(i) / 2
                        var g = Path()
                        g.move(to: CGPoint(x: 0, y: y))
                        g.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(g, with: .color(Pal.border.opacity(0.5)), lineWidth: 0.6)
                    }
                    // 坐标映射（X 按满 120 点窗口对齐右侧，新数据从左补充）
                    let window = 120
                    let startIdx = max(0, window - values.count)
                    func point(_ i: Int, _ v: Double) -> CGPoint {
                        let x = size.width * CGFloat(startIdx + i) / CGFloat(max(1, window - 1))
                        let norm = (v - lo) / span
                        let y = size.height * (1 - CGFloat(norm)) * 0.9 + size.height * 0.05
                        return CGPoint(x: x, y: y)
                    }
                    // 分段折线 + 渐变填充
                    var segment: [CGPoint] = []
                    var segments: [[CGPoint]] = []
                    for (i, v) in values.enumerated() {
                        if let v = v { segment.append(point(i, v)) }
                        else if !segment.isEmpty { segments.append(segment); segment = [] }
                    }
                    if !segment.isEmpty { segments.append(segment) }
                    for seg in segments where seg.count >= 2 {
                        var line = Path()
                        line.move(to: seg[0])
                        for p in seg.dropFirst() { line.addLine(to: p) }
                        var area = line
                        area.addLine(to: CGPoint(x: seg.last!.x, y: size.height))
                        area.addLine(to: CGPoint(x: seg[0].x, y: size.height))
                        area.closeSubpath()
                        ctx.fill(area, with: .linearGradient(
                            Gradient(colors: [color.opacity(0.28), color.opacity(0.0)]),
                            startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
                        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        if let last = seg.last {
                            let dot = Path(ellipseIn: CGRect(x: last.x - 2, y: last.y - 2, width: 4, height: 4))
                            ctx.fill(dot, with: .color(color))
                        }
                    }
                }
            }
        }
        .frame(height: height)
    }
}

// MARK: - PCIe / NVMe 明细

struct PCIeSubSection: View {
    let accent: Color
    @State private var pcie: [PCIeDeviceInfo] = []
    @State private var nvme: [NVMeDeviceInfo] = []
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SubHeader(title: "PCIe 设备", subtitle: "PCIE · \(pcie.count) 个", accent: accent)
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
            if loading {
                EmptyHint(text: "正在读取 PCIe 拓扑…")
            } else if pcie.isEmpty {
                EmptyHint(text: "未读取到 PCIe 设备")
            } else {
                ForEach(pcie) { d in
                    pcieRow(d)
                }
            }

            SubHeader(title: "NVMe 固态硬盘", subtitle: "NVME · \(nvme.count) 块", accent: accent).padding(.top, 8)
            if loading {
                EmptyHint(text: "正在读取 NVMe 信息…")
            } else if nvme.isEmpty {
                EmptyHint(text: "未检测到 NVMe 硬盘")
            } else {
                ForEach(nvme) { d in
                    nvmeRow(d)
                }
            }
        }
        .onAppear { if loading { reload() } }
    }

    private func pcieIcon(_ d: PCIeDeviceInfo) -> String {
        let t = d.type.lowercased()
        if t.contains("gpu") { return "display" }
        if t.contains("audio") { return "speaker.wave.2" }
        if t.contains("network") || t.contains("ethernet") { return "network" }
        if t.contains("storage") || t.contains("nvme") { return "internaldrive" }
        return "cpu"
    }

    @ViewBuilder
    private func pcieRow(_ d: PCIeDeviceInfo) -> some View {
        let up = d.linkStatus.lowercased().contains("up")
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Pal.card2).frame(width: 38, height: 38)
                Image(systemName: pcieIcon(d)).font(.system(size: 15)).foregroundColor(accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(d.name).font(.system(size: 12, weight: .semibold))
                    if !d.slot.isEmpty { Badge(d.slot, accent: Pal.text2) }
                    if !d.linkStatus.isEmpty {
                        Badge(up ? "Link up" : d.linkStatus, accent: up ? Pal.green : Pal.text3)
                    }
                }
                if !d.linkWidth.isEmpty || !d.linkSpeed.isEmpty {
                    Text("\(d.linkWidth.isEmpty ? "—" : d.linkWidth) @ \(d.linkSpeed.isEmpty ? "—" : d.linkSpeed)")
                        .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2)
                }
                HStack(spacing: 6) {
                    if !d.type.isEmpty { Text("类型 \(d.type)") }
                    if !d.vendorID.isEmpty { Text("· 厂商 \(d.vendorID)") }
                    if !d.deviceID.isEmpty { Text("· 设备 \(d.deviceID)") }
                    if !d.driverInstalled.isEmpty { Text("· 驱动 \(d.driverInstalled == "Yes" ? "已安装" : d.driverInstalled)") }
                }
                .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }
            Spacer()
        }
        .padding(12).rogCard()
    }

    @ViewBuilder
    private func nvmeRow(_ d: NVMeDeviceInfo) -> some View {
        let smartOK = d.smart.lowercased().contains("verified")
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.12)).frame(width: 38, height: 38)
                Image(systemName: "internaldrive").font(.system(size: 15)).foregroundColor(accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(d.model).font(.system(size: 12, weight: .semibold))
                    if !d.smart.isEmpty {
                        Badge("SMART \(d.smart)", accent: smartOK ? Pal.green : Pal.amber)
                    }
                }
                if !d.linkWidth.isEmpty || !d.linkSpeed.isEmpty {
                    Text("\(d.linkWidth.isEmpty ? "—" : d.linkWidth) @ \(d.linkSpeed.isEmpty ? "—" : d.linkSpeed)\(d.trim.isEmpty ? "" : " · TRIM \(d.trim == "Yes" ? "开启" : d.trim)")")
                        .font(.system(size: 10, design: .monospaced)).foregroundColor(Pal.text2)
                }
                HStack(spacing: 6) {
                    if !d.controller.isEmpty { Text("控制器 \(d.controller)") }
                    if !d.capacity.isEmpty { Text("· 容量 \(d.capacity.components(separatedBy: " (").first ?? d.capacity)") }
                    if !d.revision.isEmpty { Text("· 固件 \(d.revision)") }
                    if !d.serial.isEmpty { Text("· SN \(d.serial)") }
                }
                .font(.system(size: 9.5)).foregroundColor(Pal.text3)
                .lineLimit(1)
            }
            Spacer()
        }
        .padding(12).rogCard()
    }

    private func reload() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let p = TelemetryEngine.scanPCIeDevices()
            let n = TelemetryEngine.scanNVMeDevices()
            DispatchQueue.main.async { pcie = p; nvme = n; loading = false }
        }
    }
}

// MARK: - 网络延迟卡片（外网 + 网关 ping）

struct LatencyCard: View {
    @ObservedObject var latency = LatencyMonitor.shared
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 12)).foregroundColor(accent)
                Text("网络延迟").font(.system(size: 12, weight: .bold))
                Text("PING · 223.5.5.5 · 每 5 秒").font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                Spacer()
                if latency.consecutiveFailures >= 3 {
                    Badge("离线", accent: Pal.red)
                } else if latency.consecutiveFailures > 0 {
                    Badge("丢包 ×\(latency.consecutiveFailures)", accent: Pal.amber)
                } else if latency.lastUpdate != nil, latency.latencyMs != nil {
                    Badge("在线", accent: Pal.green)
                }
            }
            HStack(alignment: .top, spacing: 18) {
                metric(title: "外网延迟", value: latency.latencyMs.map { String(format: "%.0f ms", $0) }
                        ?? (latency.lastUpdate == nil ? "—" : "超时"),
                       color: latencyColor(latency.latencyMs))
                metric(title: "网关延迟", value: latency.gatewayLatencyMs.map { String(format: "%.0f ms", $0) }
                        ?? (latency.gateway.isEmpty ? "—" : "超时"),
                       color: latencyColor(latency.gatewayLatencyMs))
                VStack(alignment: .leading, spacing: 2) {
                    Text("默认网关").font(.system(size: 9)).foregroundColor(Pal.text3)
                    Text(latency.gateway.isEmpty ? "—" : latency.gateway)
                        .font(.system(size: 10.5, design: .monospaced)).foregroundColor(Pal.text2)
                }
                Spacer()
            }
            TrendSparkline(values: latency.history, color: accent, height: 40)
            HStack {
                Text("最近 10 分钟（120 个采样）").font(.system(size: 8.5)).foregroundColor(Pal.text3)
                Spacer()
                if let ms = latency.history.compactMap({ $0 }).min(), let mx = latency.history.compactMap({ $0 }).max() {
                    Text(String(format: "最低 %.0f ms · 最高 %.0f ms", ms, mx))
                        .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                }
            }
        }
        .padding(12).rogCard()
    }

    private func latencyColor(_ ms: Double?) -> Color {
        guard let ms = ms else { return Pal.text3 }
        if ms < 30 { return Pal.green }
        if ms < 80 { return Pal.text }
        if ms < 150 { return Pal.amber }
        return Pal.red
    }

    @ViewBuilder
    private func metric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 9)).foregroundColor(Pal.text3)
            Text(value).font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundColor(color)
        }
    }
}

// MARK: - Wi-Fi 信号曲线卡片

struct WiFiSignalCard: View {
    @ObservedObject var wifi = LatencyMonitor.shared
    let accent: Color

    private var rssi: Double? { wifi.wifiRssi }
    private var quality: (label: String, pct: Double, color: Color) {
        guard let r = rssi else { return ("—", 0, Pal.text3) }
        let pct = max(0, min(1, (r + 100) / 65))
        if r >= -55 { return ("极佳", pct, Pal.green) }
        if r >= -67 { return ("良好", pct, Pal.green) }
        if r >= -75 { return ("一般", pct, Pal.amber) }
        return ("较弱", pct, Pal.red)
    }

    var body: some View {
        if wifi.wifiInterface.isEmpty && wifi.wifiHistory.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "wifi").font(.system(size: 12)).foregroundColor(Pal.cyan)
                    Text("Wi-Fi 信号").font(.system(size: 12, weight: .bold))
                    Text("\(wifi.wifiInterface.isEmpty ? "—" : wifi.wifiInterface)\(wifi.wifiChannel.isEmpty ? "" : " · 信道 \(wifi.wifiChannel)")")
                        .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                    Spacer()
                    if rssi != nil { Badge(quality.label, accent: quality.color) }
                }
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("信号强度").font(.system(size: 9)).foregroundColor(Pal.text3)
                        Text(rssi.map { String(format: "%.0f dBm", $0) } ?? "—")
                            .font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundColor(quality.color)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("噪声").font(.system(size: 9)).foregroundColor(Pal.text3)
                        Text(wifi.wifiNoise.map { String(format: "%.0f dBm", $0) } ?? "—")
                            .font(.system(size: 10.5, design: .monospaced)).foregroundColor(Pal.text2)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("协商速率").font(.system(size: 9)).foregroundColor(Pal.text3)
                        Text(wifi.wifiRate.map { String(format: "%.0f Mbps", $0) } ?? "—")
                            .font(.system(size: 10.5, design: .monospaced)).foregroundColor(Pal.text2)
                    }
                    Spacer()
                }
                ProgressBar(value: quality.pct, color: quality.color, height: 4)
                TrendSparkline(values: wifi.wifiHistory, color: quality.color == Pal.text3 ? accent : quality.color,
                          height: 38, fixedMin: -95, fixedMax: -25)
                HStack {
                    Text("最近 10 分钟信号曲线（-95 ~ -25 dBm）").font(.system(size: 8.5)).foregroundColor(Pal.text3)
                    Spacer()
                    if let mn = wifi.wifiHistory.compactMap({ $0 }).min(), let mx = wifi.wifiHistory.compactMap({ $0 }).max() {
                        Text(String(format: "最低 %.0f · 最高 %.0f dBm", mn, mx))
                            .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3)
                    }
                }
            }
            .padding(12).rogCard()
        }
    }
}

// MARK: - USB 拓扑树

struct USBTreeSubSection: View {
    let accent: Color
    @State private var tree: [USBNode] = []
    @State private var loading = true

    private struct FlatRow: Identifiable {
        let id: String
        let node: USBNode
        let depth: Int
    }

    private func flatten(_ nodes: [USBNode], depth: Int) -> [FlatRow] {
        var out: [FlatRow] = []
        for n in nodes {
            out.append(FlatRow(id: n.id, node: n, depth: depth))
            out.append(contentsOf: flatten(n.children, depth: depth + 1))
        }
        return out
    }

    private var rows: [FlatRow] { flatten(tree, depth: 0) }
    private var controllerCount: Int { rows.filter { $0.node.isController }.count }
    private var deviceCount: Int { rows.filter { !$0.node.isController }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SubHeader(title: "USB 拓扑", subtitle: "USB · \(controllerCount) 控制器 / \(deviceCount) 设备", accent: accent)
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
            if loading {
                EmptyHint(text: "正在读取 USB 拓扑…")
            } else if tree.isEmpty {
                EmptyHint(text: "未读取到 USB 控制器")
            } else {
                VStack(spacing: 4) {
                    ForEach(rows) { row in
                        rowView(row)
                    }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.system(size: 10)).foregroundColor(Pal.text3)
                Text("数据源：IOKit IOUSB 层级（控制器 → 集线器 → 设备），速率由 USBSpeed 换算。")
                    .font(.system(size: 9.5)).foregroundColor(Pal.text3)
            }.padding(.horizontal, 4).padding(.top, 2)
        }
        .onAppear { if loading { reload() } }
    }

    private func icon(for node: USBNode) -> String {
        if node.isController { return "square.stack.3d.up.fill" }
        if node.vendorID == 0x0B05 && node.productID == 0x19AF { return "sparkles" }
        if node.vendorID == 0x345F && node.productID == 0x9132 { return "display" }
        if node.name.localizedCaseInsensitiveContains("hub") { return "point.3.connected.trianglepath.dotted" }
        if node.name.localizedCaseInsensitiveContains("bluetooth") { return "wave.3.right" }
        if node.name.localizedCaseInsensitiveContains("keyboard") { return "keyboard" }
        if node.name.localizedCaseInsensitiveContains("audio") { return "speaker.wave.2" }
        return "bolt.horizontal.circle"
    }

    private func speedColor(_ s: String) -> Color {
        if s.contains("Gb/s") { return Pal.cyan }
        if s.contains("480") { return Pal.green }
        return Pal.text2
    }

    @ViewBuilder
    private func rowView(_ row: FlatRow) -> some View {
        let n = row.node
        let special = (n.vendorID == 0x0B05 && n.productID == 0x19AF) || (n.vendorID == 0x345F && n.productID == 0x9132)
        HStack(spacing: 10) {
            if row.depth > 0 {
                // 层级引导线
                HStack(spacing: 0) {
                    ForEach(0..<row.depth, id: \.self) { _ in
                        Rectangle().fill(Pal.border.opacity(0.6)).frame(width: 1)
                            .frame(maxHeight: .infinity)
                            .padding(.leading, 9).padding(.trailing, 8)
                    }
                }
                .frame(height: 22)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(n.isController ? accent.opacity(0.12) : (special ? accent.opacity(0.14) : Pal.card2))
                    .frame(width: 30, height: 30)
                Image(systemName: icon(for: n))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(n.isController || special ? accent : Pal.text2)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(n.isController ? "\(n.name) 控制器" : (n.name.hasPrefix("IOUSBHostDevice") ? "USB 复合设备" : n.name))
                        .font(.system(size: 11.5, weight: n.isController ? .bold : .semibold))
                        .lineLimit(1)
                    if n.vendorID == 0x0B05 && n.productID == 0x19AF { Badge("AURA 可控", accent: accent) }
                    if n.vendorID == 0x345F && n.productID == 0x9132 { Badge("副屏", accent: Pal.cyan) }
                }
                HStack(spacing: 4) {
                    if n.isController {
                        Text(n.className).font(.system(size: 9, design: .monospaced)).foregroundColor(Pal.text3)
                    } else {
                        if !n.vendor.isEmpty { Text(n.vendor).font(.system(size: 9.5)).foregroundColor(Pal.text3) }
                        if n.vendorID != 0 {
                            Text(String(format: "%04X:%04X", n.vendorID, n.productID))
                                .font(.system(size: 8.5, design: .monospaced)).foregroundColor(Pal.text3.opacity(0.9))
                        }
                    }
                }
                .lineLimit(1)
            }
            Spacer()
            if !n.speedLabel.isEmpty && !n.isController {
                Text(n.speedLabel)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(speedColor(n.speedLabel))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(speedColor(n.speedLabel).opacity(0.12)).cornerRadius(4)
            }
        }
        .padding(.vertical, 7).padding(.trailing, 10).padding(.leading, row.depth == 0 ? 10 : 6)
        .background(row.depth == 0 ? Pal.card2.opacity(0.55) : Pal.card)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Pal.border.opacity(0.8), lineWidth: 0.8))
        .cornerRadius(9)
    }

    private func reload() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let t = TelemetryEngine.scanUSBTTree()
            DispatchQueue.main.async { tree = t; loading = false }
        }
    }
}
