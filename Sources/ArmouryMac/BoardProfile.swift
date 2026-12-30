import Foundation
import IOKit

// MARK: - 主板档案（自动适配）

// macOS（尤其黑苹果）读不到真实 DMI 主板名，因此适配分两层：
//   1. 内置主板档案库：已知主板 → 完整功能面（接口数量 / 板载灯区 / 特性说明 / 产品官网），
//      型号可由用户在灯效页手动指定，保存在 UserDefaults；
//   2. 控制器实测：无论什么主板，连接时读 Aura 控制器 0xB0 配置表 + 0x82 固件，
//      按实测通道数 / LED 数量自动适配，解析失败回退安全默认值。
struct BoardProfile: Equatable {
    let hostModel: String       // SMBIOS 机型标识（如 MacPro7,1）
    let hostName: String        // 友好名称
    var boardKey: String        // 档案库 key（"auto" = 自动适配）
    let chipset: String         // 探测到的芯片组系列（如 "Z790"，探测失败为 "—"）

    var entry: Entry { Entry.by(key: boardKey) }
    var boardName: String { entry.name }
    var isKnown: Bool { boardKey != "auto" && boardKey != "other" }

    struct Entry: Identifiable, Equatable {
        let key: String
        let name: String
        let badge: String       // ROG STRIX / TUF / PRIME ...
        let argbHeaders: Int    // 5V ARGB Gen2 接口数（可定址 WS2812B 灯条，+5V/Data/GND）
        let rgbHeaders: Int     // 12V RGB 接口数
        let onboardLEDs: Int    // 板载灯效区 LED 数
        let notes: [String]     // 该板功能面说明
        let productURL: String  // 产品官网（动态链接，按型号/系列）

        var id: String { key }

        static let catalog: [Entry] = [
            Entry(key: "auto", name: "自动适配（按控制器实测）", badge: "AUTO",
                  argbHeaders: 0, rgbHeaders: 0, onboardLEDs: 8, notes: [
                "连接后自动读取 AURA 控制器配置表，通道数与 LED 数量按实测适配",
                "适用于任何 ASUS / 支持 Aura 0xEC 协议的主板",
            ], productURL: "https://www.asus.com/motherboards/"),
            // ---- Z890 系列（LGA1851 · Intel Core Ultra 第 2 代）----
            Entry(key: "maximus-z890-extreme", name: "ROG MAXIMUS Z890 EXTREME", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z890 旗舰 MAXIMUS · 24+1+2+2(110A) 供电模组",
                "5 英寸全彩 LiveDash LCD 屏 + I/O 装甲 Aura 灯效，板载灯区跟随 CH0",
                "5V ARGB Gen2 接口 ×3 · 12V RGB 接口 ×1",
                "双 PCIe 5.0 x16 · 3×PCIe 5.0 M.2 · DDR5 9200+ MT/s · Wi-Fi 7",
                "10G + 2.5G 双网口 · 双雷电接口 · 支持 LGA1851 Core Ultra (第 2 代)",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-maximus/rog-maximus-z890-extreme"),
            Entry(key: "maximus-z890-hero", name: "ROG MAXIMUS Z890 HERO", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "旗舰 MAXIMUS · 22+1+2+2 供电模组 · 双 ProCool II 供电接口",
                "I/O 区 Polymo 动态灯效 2.0（跟随 CH0）",
                "5V ARGB Gen2 接口 ×3 · 12V RGB 接口 ×1",
                "PCIe 5.0 x16 · 6×M.2（3×PCIe 5.0）· DDR5 9200+ MT/s（NitroPath 内存优化）",
                "Wi-Fi 7 · 2.5G + 5G 双网口 · 双雷电 4 · SupremeFX ALC4082 + ESS ES9219 Quad DAC",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-maximus/rog-maximus-z890-hero"),
            Entry(key: "maximus-z890-apex", name: "ROG MAXIMUS Z890 APEX", badge: "ROG MAXIMUS",
                  argbHeaders: 2, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "超频旗舰 APEX · 24+1+2+2(110A) 供电 · 2×DIMM 内存超频设计",
                "板载 Aura 灯区跟随 CH0；5V ARGB Gen2 ×2 · 12V RGB ×1",
                "双 PCIe 5.0 x16 · 多 M.2 · DDR5 9600+ MT/s (OC) · Wi-Fi 7",
                "面向极限超频的 Extreme OC Kit（Probelt / LN2 模式等）",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-maximus/rog-maximus-z890-apex"),
            Entry(key: "strix-z890e", name: "ROG STRIX Z890-E GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "板载 Aura / Polymo 灯区（VRM 散热片 + PCH）跟随 CH0",
                "5V ARGB Gen2 接口 ×3 · 12V RGB 接口 ×1",
                "18+1+2+2(110A) 供电 · 7×M.2（3×PCIe 5.0）· DDR5 9200+ MT/s (OC)",
                "Wi-Fi 7 · Realtek 5G 网卡 · 双雷电 4 · SupremeFX ALC4080",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z890-e-gaming-wifi"),
            Entry(key: "strix-z890a", name: "ROG STRIX Z890-A GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "白色主题 PCB · 板载 Aura / Polymo 灯效跟随 CH0",
                "5V ARGB Gen2 接口 ×3 · 12V RGB 接口 ×1",
                "16+1+2+2(90A) 供电 · 5×M.2（1×PCIe 5.0）· DDR5 · Wi-Fi 7 · 2.5G 网卡",
                "双雷电 4 · PCIe 5.0 x16 SafeSlot（Q-Release Slim）",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z890-a-gaming-wifi"),
            Entry(key: "strix-z890f", name: "ROG STRIX Z890-F GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "板载 Aura 灯区跟随 CH0；5V ARGB Gen2 ×3 · 12V RGB ×1",
                "16+1+2+2 供电 · PCIe 5.0 x16 · 4×M.2 · DDR5 · Wi-Fi 7 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z890-f-gaming-wifi"),
            Entry(key: "tuf-z890", name: "TUF GAMING Z890-PLUS WIFI", badge: "TUF",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "板载 Aura 灯区（PCH 散热片）跟随 CH0；ARGB Gen2 ×3 / RGB ×1",
                "16+1+2+1(80A) 供电 · 4×M.2（1×PCIe 5.0）· DDR5 9066+ MT/s (OC)",
                "雷电 4 · Wi-Fi 7 · Intel 2.5G 网卡 · 显卡易拆键 / M.2 快拆装甲",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z890-plus-wifi/"),
            Entry(key: "prime-z890", name: "PRIME Z890-P WIFI", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×3 / RGB ×1",
                "4×M.2 · DDR5 · Wi-Fi 7 · Intel 2.5G 网卡 · 面向内容创作与日常办公",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z890-p-wifi/"),
            // ---- Z790 系列（LGA1700 · 第 12/13/14 代酷睿）----
            Entry(key: "maximus-z790-extreme", name: "ROG MAXIMUS Z790 EXTREME", badge: "ROG MAXIMUS",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z790 旗舰 EXTREME · 24+1(105A) 供电模组",
                "2 英寸 LiveDash OLED 屏 + 板载 Polymo 动态灯效（跟随 CH0）",
                "5V ARGB Gen2 ×1（另有 1×6-pin ARGB Gen2，可拆 2 路）· 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · Wi-Fi 6E · 5×M.2 · DDR5",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z790-extreme-model/"),
            Entry(key: "maximus-z790-dark-hero", name: "ROG MAXIMUS Z790 DARK HERO", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z790 旗舰暗黑版 · 全黑金属散热装甲",
                "板载 Polymo 动态灯效（I/O 装甲 + PCH）跟随 CH0",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · 多 M.2 · Wi-Fi 7 · 5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z790-dark-hero/"),
            Entry(key: "maximus-z790-hero", name: "ROG MAXIMUS Z790 HERO", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "旗舰 MAXIMUS 系列 · 20+1 供电模组(90A) · 双 ProCool II 供电接口",
                "板载 Polymo 动态灯效（I/O 散热装甲），跟随 CH0",
                "5V ARGB Gen2 接口 ×3 · 12V RGB 接口 ×1",
                "PCIe 5.0 ×2 SafeSlot · DDR5 7800+ MT/s · Wi-Fi 6E · Intel 2.5G · 雷电 4",
                "SupremeFX ALC4082 + ESS ES9218 Quad DAC 音效",
            ], productURL: "https://rog.asus.com/cn/motherboards/rog-maximus/rog-maximus-z790-hero-model"),
            Entry(key: "maximus-z790-formula", name: "ROG MAXIMUS Z790 FORMULA", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z790 水冷旗舰 FORMULA · VRM 一体式水冷散热（EK 联合设计）",
                "板载 Polymo 动态灯效 2.0（I/O 装甲 + PCH）跟随 CH0",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "双雷电 4 · 5G + 2.5G 双网口 · Wi-Fi 7 · DDR5 · PCIe 5.0",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-maximus/rog-maximus-z790-formula/"),
            Entry(key: "maximus-z790-apex", name: "ROG MAXIMUS Z790 APEX", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "超频旗舰 APEX · 2×DIMM 内存超频设计（1DPC）",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 8000+ MT/s (OC) · PCIe 5.0 · 面向极限超频",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z790-apex-model/"),
            Entry(key: "maximus-z790-apex-encore", name: "ROG MAXIMUS Z790 APEX ENCORE", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "超频旗舰 APEX ENCORE · 2×DIMM（1DPC）· 另有 CAMM2 内存版本",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 8400+ MT/s (OC) · PCIe 5.0 · 强化超频供电与按键",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z790-apex-encore/"),
            Entry(key: "maximus-z790-hero-btf", name: "ROG MAXIMUS Z790 HERO BTF", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "BTF 背插设计 · 主板供电 / 显卡供电接口移至背面，正面无线缆",
                "板载 Polymo 灯效跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 7 · 5G 网卡 · 需搭配 BTF 机箱与显卡",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-maximus/rog-maximus-z790-hero-btf/"),
            Entry(key: "z790e", name: "ROG STRIX Z790-E GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "板载 Aura 灯区（PCH 散热片 + I/O 上盖）跟随 CH0",
                "5V ARGB Gen2 接口 ×3 · 12V RGB 接口 ×1",
                "PCIe 5.0 · DDR5 · Wi-Fi 6E · Intel 2.5G · 雷电 4",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z790-e-gaming-wifi"),
            Entry(key: "strix-z790-e-ii", name: "ROG STRIX Z790-E GAMING WIFI II", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 E 二代 · 18+1 供电模组 · ATX 大板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 7 · 2.5G 网卡 · 多 M.2",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z790-e-gaming-wifi-ii/"),
            Entry(key: "strix-z790-f", name: "ROG STRIX Z790-F GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 F · ATX 电竞主板 · 16+1 供电模组",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6E · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z790-f-gaming-wifi-model/"),
            Entry(key: "strix-z790-f-ii", name: "ROG STRIX Z790-F GAMING WIFI II", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 F 二代 · ATX 电竞主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 7 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z790-f-gaming-wifi-ii/"),
            Entry(key: "z790a", name: "ROG STRIX Z790-A GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×3 / RGB ×1",
                "DDR5 · Wi-Fi 6E · Intel 2.5G",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z790-a-gaming-wifi"),
            Entry(key: "strix-z790-a-ii", name: "ROG STRIX Z790-A GAMING WIFI II", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 A 二代 · 白色 / 银白主题 PCB",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 7 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z790-a-gaming-wifi-ii/"),
            Entry(key: "strix-z790-a-d4", name: "ROG STRIX Z790-A GAMING WIFI D4", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 A · DDR4 内存版本",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z790-a-gaming-wifi-d4-model/"),
            Entry(key: "strix-z790-h", name: "ROG STRIX Z790-H GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 H · 中高端定位 · 黑色主题",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z790-h-gaming-wifi-model/"),
            Entry(key: "strix-z790-i", name: "ROG STRIX Z790-I GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 I · Mini-ITX 小板 · 2×DIMM",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×1 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6E · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z790-i-gaming-wifi-model/"),
            Entry(key: "tuf-z790", name: "TUF GAMING Z790-PLUS WIFI", badge: "TUF",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×3 / RGB ×1",
                "DDR5 · Wi-Fi 6 · Intel 2.5G",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z790-plus-wifi/"),
            Entry(key: "tuf-z790-d4", name: "TUF GAMING Z790-PLUS WIFI D4", badge: "TUF",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "电竞特工 PLUS · DDR4 内存版本",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z790-plus-wifi-d4/"),
            Entry(key: "tuf-z790-pro", name: "TUF GAMING Z790-PRO WIFI", badge: "TUF",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "电竞特工 PRO · 16+1(80A) 供电模组",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 7 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z790-pro-wifi/"),
            Entry(key: "prime-z790-p", name: "PRIME Z790-P WIFI", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · ATX 主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×2",
                "DDR5 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z790-p-wifi/"),
            Entry(key: "prime-z790-a", name: "PRIME Z790-A WIFI", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · 白色 / 银色主题散热装甲",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · 4×M.2 · Wi-Fi 6E · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z790-a-wifi/"),
            Entry(key: "prime-z790-v", name: "PRIME Z790-V WIFI", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "PRIME V 系列 · 性价比 ATX 主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z790-v-wifi/"),
            Entry(key: "proart-z790-creator", name: "ProArt Z790-CREATOR WIFI", badge: "ProArt",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "ProArt 创艺国度 · 面向内容创作者",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · DDR5 · 多 M.2",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/proart/proart-z790-creator-wifi/"),
            // ---- Z690 系列（LGA1700 · 第 12 代酷睿）----
            Entry(key: "maximus-z690-extreme", name: "ROG MAXIMUS Z690 EXTREME", badge: "ROG MAXIMUS",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z690 旗舰 EXTREME · 高规格供电模组（双 8-pin ProCool II）",
                "2 英寸 LiveDash OLED 屏 + 板载 Polymo 灯效（跟随 CH0）",
                "5V ARGB Gen2 ×1 · 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · Wi-Fi 6E · 5×M.2 · DDR5",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z690-extreme-model/"),
            Entry(key: "maximus-z690-extreme-glacial", name: "ROG MAXIMUS Z690 EXTREME GLACIAL", badge: "ROG MAXIMUS",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z690 旗舰全水冷版 · VRM 与 CPU 全覆式水冷头（EK 联合设计）",
                "2 英寸 LiveDash OLED + 板载 Polymo 灯效（跟随 CH0）",
                "5V ARGB Gen2 ×1 · 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · Wi-Fi 6E · DDR5",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z690-extreme-glacial-model/"),
            Entry(key: "maximus-z690-hero", name: "ROG MAXIMUS Z690 HERO", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z690 旗舰 HERO · 20+1 供电模组 · 双 ProCool II",
                "板载 Polymo 动态灯效（I/O 装甲）跟随 CH0",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6E · 2.5G 网卡 · 双雷电 4",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z690-hero-model/"),
            Entry(key: "maximus-z690-formula", name: "ROG MAXIMUS Z690 FORMULA", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z690 水冷旗舰 FORMULA · VRM 水冷散热（EK CrossChill III）",
                "板载 Polymo 动态灯效 2.0 跟随 CH0",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "双雷电 4 · 5G + 2.5G 双网口 · Wi-Fi 6E · DDR5 · PCIe 5.0",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z690-formula-model/"),
            Entry(key: "maximus-z690-apex", name: "ROG MAXIMUS Z690 APEX", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "超频旗舰 APEX · 2×DIMM（1DPC）· DDR5 6600+ MT/s (OC)",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "PCIe 5.0 · 面向极限超频的供电与调压设计",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-z690-apex-model/"),
            Entry(key: "z690e", name: "ROG STRIX Z690-E GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "板载 Aura 灯区（PCH 散热片 + I/O 上盖）跟随 CH0",
                "5V ARGB Gen2 接口 ×3（本控制器暴露 CH1 / CH2，共 2 路可控）",
                "12V RGB 接口 ×2，跟随主板板载区同步",
                "支持 14 种内置灯效 + Direct 直控、PolymoSync 显卡同步",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z690-e-gaming-wifi"),
            Entry(key: "strix-z690-f", name: "ROG STRIX Z690-F GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 F · ATX 电竞主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6E · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z690-f-gaming-wifi-model/"),
            Entry(key: "strix-z690-g", name: "ROG STRIX Z690-G GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 G · mATX 紧凑板型",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z690-g-gaming-wifi-model/"),
            Entry(key: "strix-z690-i", name: "ROG STRIX Z690-I GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 I · Mini-ITX 小板 · 2×DIMM",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×1 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6E · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z690-i-gaming-wifi-model/"),
            Entry(key: "z690a", name: "ROG STRIX Z690-A GAMING WIFI D4", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×3 / RGB ×2",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-z690-a-gaming-wifi-d4"),
            Entry(key: "strix-z690-a", name: "ROG STRIX Z690-A GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 A · DDR5 内存版本（白色 / 银白主题）",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z690-a-gaming-wifi-model/"),
            Entry(key: "tuf-z690", name: "TUF GAMING Z690-PLUS WIFI", badge: "TUF",
                  argbHeaders: 3, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×3 / RGB ×2",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z690-plus-wifi/"),
            Entry(key: "tuf-z690-d4", name: "TUF GAMING Z690-PLUS WIFI D4", badge: "TUF",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "电竞特工 PLUS · DDR4 内存版本",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 5.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z690-plus-wifi-d4/"),
            Entry(key: "prime-z690", name: "PRIME Z690-P WIFI", badge: "PRIME",
                  argbHeaders: 2, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×2 / RGB ×1",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z690-p-wifi/"),
            Entry(key: "prime-z690-a", name: "PRIME Z690-A", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · ATX 主板（白色 / 银色散热装甲）",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR5 · PCIe 5.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z690-a/"),
            Entry(key: "prime-z690-p-d4", name: "PRIME Z690-P D4", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · DDR4 内存版本",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 5.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z690-p-d4/"),
            Entry(key: "proart-z690-creator", name: "ProArt Z690-CREATOR WIFI", badge: "ProArt",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "ProArt 创艺国度 · 面向内容创作者",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · DDR5 · PCIe 5.0",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/proart/proart-z690-creator-wifi/"),
            // ---- Z590 系列（LGA1200 · 第 10/11 代酷睿）----
            Entry(key: "maximus-xiii-extreme", name: "ROG MAXIMUS XIII EXTREME", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z590 旗舰 EXTREME · 18+2(90A) 供电模组",
                "2 英寸 LiveDash OLED 屏 + 全板 Aura 灯效（跟随 CH0）",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · Wi-Fi 6E · 4×M.2 · DDR4",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xiii-extreme-model/"),
            Entry(key: "maximus-xiii-extreme-glacial", name: "ROG MAXIMUS XIII EXTREME GLACIAL", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z590 旗舰全水冷版 · VRM 与 CPU 全覆式水冷头",
                "LiveDash OLED 屏 + 板载 Aura 灯效（跟随 CH0）",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "双雷电 4 · 10G + 2.5G 双网口 · Wi-Fi 6E · DDR4",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xiii-extreme-glacial-model/"),
            Entry(key: "maximus-xiii-hero", name: "ROG MAXIMUS XIII HERO", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z590 旗舰 HERO · 强供电模组 · ProCool II",
                "板载 Aura 灯效（I/O 与 PCH 装甲）跟随 CH0",
                "5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 4.0 · Wi-Fi 6 · 2.5G 网卡 · 雷电 4 接针",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xiii-hero-model/"),
            Entry(key: "maximus-xiii-apex", name: "ROG MAXIMUS XIII APEX", badge: "ROG MAXIMUS",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z590 超频旗舰 APEX · 强化供电与超频设计",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 5000+ MT/s (OC) · PCIe 4.0 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xiii-apex-model/"),
            Entry(key: "strix-z590-e", name: "ROG STRIX Z590-E GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 E · ATX 电竞主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 4.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z590-e-gaming-wifi-model/"),
            Entry(key: "strix-z590-f", name: "ROG STRIX Z590-F GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 F · ATX 电竞主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 4.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z590-f-gaming-wifi-model/"),
            Entry(key: "strix-z590-a", name: "ROG STRIX Z590-A GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 A · 白色 / 银白主题",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 4.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z590-a-gaming-wifi-model/"),
            Entry(key: "strix-z590-i", name: "ROG STRIX Z590-I GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 I · Mini-ITX 小板 · 2×DIMM",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×1 · 12V RGB ×1",
                "DDR4 · PCIe 4.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z590-i-gaming-wifi-model/"),
            Entry(key: "tuf-z590", name: "TUF GAMING Z590-PLUS WIFI", badge: "TUF",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "电竞特工 PLUS · ATX 主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 4.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z590-plus-wifi/"),
            Entry(key: "prime-z590-p", name: "PRIME Z590-P", badge: "PRIME",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · ATX 主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 4.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z590-p/"),
            Entry(key: "prime-z590-a", name: "PRIME Z590-A", badge: "PRIME",
                  argbHeaders: 3, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · 白色 / 银色主题散热装甲",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×3 · 12V RGB ×1",
                "DDR4 · PCIe 4.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z590-a/"),
            Entry(key: "prime-z590m-plus", name: "PRIME Z590M-PLUS", badge: "PRIME",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · mATX 紧凑板型",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 4.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z590m-plus/"),
            // ---- Z490 系列（LGA1200 · 第 10 代酷睿）----
            Entry(key: "maximus-xii-extreme", name: "ROG MAXIMUS XII EXTREME", badge: "ROG MAXIMUS",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "Z490 旗舰 EXTREME · 16 供电级模组",
                "LiveDash OLED 屏 + 全板 Aura 灯效（跟随 CH0）",
                "5V ARGB Gen2 ×2 · 12V RGB ×2",
                "10G + 2.5G 双网口 · Wi-Fi 6 · 4×M.2 · DDR4 4800+ MT/s (OC)",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xii-extreme-model/"),
            Entry(key: "maximus-xii-hero", name: "ROG MAXIMUS XII HERO (WI-FI)", badge: "ROG MAXIMUS",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "Z490 旗舰 HERO · 16 供电级模组 · Wi-Fi 6 (AX201)",
                "I/O 装甲与 PCH 区 Aura 灯效（跟随 CH0）",
                "5V ARGB Gen2 ×2 · 12V RGB ×2",
                "Intel 1Gb + Marvell 5Gb 双网口 · DDR4 4666+ MT/s (OC) · 3×M.2",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xii-hero-wi-fi-model/"),
            Entry(key: "maximus-xii-formula", name: "ROG MAXIMUS XII FORMULA", badge: "ROG MAXIMUS",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "Z490 水冷旗舰 FORMULA · EK CrossChill III VRM 水冷",
                "板载 Aura 灯效跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "10G + 2.5G 双网口 · Wi-Fi 6 (AX201) · 3×M.2 · DDR4",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xii-formula-model/"),
            Entry(key: "maximus-xii-apex", name: "ROG MAXIMUS XII APEX", badge: "ROG MAXIMUS",
                  argbHeaders: 2, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "Z490 超频旗舰 APEX · X 形 PCB · 专为超频优化",
                "板载 Aura 灯效跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×1",
                "DDR4 5000+ MT/s (OC) · 3×M.2 · 2.5G 网卡 · Wi-Fi 6",
            ], productURL: "https://rog.asus.com/motherboards/rog-maximus/rog-maximus-xii-apex-model/"),
            Entry(key: "strix-z490-e", name: "ROG STRIX Z490-E GAMING", badge: "ROG STRIX",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "猛禽 E · ATX 电竞主板 · 强化供电与散热",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 3.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z490-e-gaming-model/"),
            Entry(key: "strix-z490-f", name: "ROG STRIX Z490-F GAMING", badge: "ROG STRIX",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "猛禽 F · ATX 电竞主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 3.0 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z490-f-gaming-model/"),
            Entry(key: "strix-z490-a", name: "ROG STRIX Z490-A GAMING", badge: "ROG STRIX",
                  argbHeaders: 1, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "猛禽 A · 白色 / 银白主题",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×1 · 12V RGB ×2",
                "DDR4 · PCIe 3.0 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z490-a-gaming-model/"),
            Entry(key: "strix-z490-i", name: "ROG STRIX Z490-I GAMING", badge: "ROG STRIX",
                  argbHeaders: 1, rgbHeaders: 1, onboardLEDs: 8, notes: [
                "猛禽 I · Mini-ITX 小板 · 2×DIMM",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×1 · 12V RGB ×1",
                "DDR4 · PCIe 3.0 · Wi-Fi 6 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z490-i-gaming-model/"),
            Entry(key: "strix-z490-g", name: "ROG STRIX Z490-G GAMING", badge: "ROG STRIX",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "猛禽 G · mATX 紧凑板型",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 3.0 · 2.5G 网卡",
            ], productURL: "https://rog.asus.com/motherboards/rog-strix/rog-strix-z490-g-gaming-model/"),
            Entry(key: "tuf-z490", name: "TUF GAMING Z490-PLUS (WI-FI)", badge: "TUF",
                  argbHeaders: 2, rgbHeaders: 1, onboardLEDs: 4, notes: [
                "电竞特工 PLUS · ATX 主板",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×1",
                "DDR4 · PCIe 3.0 · 2.5G 网卡 · Wi-Fi 6",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/tuf-gaming/tuf-gaming-z490-plus/"),
            Entry(key: "prime-z490-a", name: "PRIME Z490-A", badge: "PRIME",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · 白色 / 银色主题散热装甲",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×2 · 12V RGB ×2",
                "DDR4 · PCIe 3.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com.cn/motherboards-components/motherboards/prime/prime-z490-a/"),
            Entry(key: "prime-z490m-plus", name: "PRIME Z490M-PLUS", badge: "PRIME",
                  argbHeaders: 1, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "PRIME 大师系列 · mATX 紧凑板型",
                "板载 Aura 灯区跟随 CH0 · 5V ARGB Gen2 ×1 · 12V RGB ×2",
                "DDR4 · PCIe 3.0 · 2.5G 网卡",
            ], productURL: "https://www.asus.com/motherboards-components/motherboards/prime/prime-z490m-plus/"),
            // ---- AMD 系列 ----
            Entry(key: "x570e", name: "ROG STRIX X570-E GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 8, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×2 / RGB ×2",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-x570-e-gaming-wifi"),
            Entry(key: "b550f", name: "ROG STRIX B550-F GAMING WIFI", badge: "ROG STRIX",
                  argbHeaders: 2, rgbHeaders: 2, onboardLEDs: 4, notes: [
                "板载 Aura 灯区跟随 CH0；ARGB Gen2 ×2 / RGB ×2",
            ], productURL: "https://rog.asus.com.cn/motherboards/rog-strix/rog-strix-b550-f-gaming-wifi"),
            Entry(key: "other", name: "其它 / 未知主板（通用 Aura 档案）", badge: "GENERIC",
                  argbHeaders: 0, rgbHeaders: 0, onboardLEDs: 8, notes: [
                "按 AURA 控制器实测通道数与 LED 数量自动适配",
                "标准 0xEC 协议：CH0 板载 · CH1/CH2 5V ARGB",
            ], productURL: "https://www.asus.com/motherboards/"),
        ]

        static func by(key: String) -> Entry {
            catalog.first { $0.key == key } ?? catalog[0]
        }
    }

    // MARK: 探测

    static func load() -> BoardProfile {
        let host = hostInfo()
        let key = UserDefaults.standard.string(forKey: "ArmouryMac.boardKey") ?? "auto"
        let chip = probeChipset()
        return BoardProfile(hostModel: host.model, hostName: host.name, boardKey: key, chipset: chip)
    }

    static func hostInfo() -> (model: String, name: String) {
        let model = sysctlString("hw.model") ?? "Mac"
        let known: [String: String] = [
            "MacPro7,1": "Mac Pro (2019)", "MacPro6,1": "Mac Pro (2013)",
            "iMacPro1,1": "iMac Pro", "iMac20,1": "iMac 27\"", "iMac19,1": "iMac 27\"",
            "MacBookPro16,1": "MacBook Pro 16\"", "MacBookAir9,1": "MacBook Air",
            "Macmini8,1": "Mac mini (2018)",
        ]
        return (model, known[model] ?? model)
    }

    /// 通过 PCH PCI 设备 ID 探测芯片组系列（黑苹果读不到 DMI 时的补充手段）。
    /// 依据 Intel PCH SMBus / LPC controller device ID 映射芯片组代次。
    static func probeChipset() -> String {
        // PCH SMBus controller device ID → 芯片组系列
        // 700 系 (Z790/B760 等): SMBus 7A23 / LPC 7A04
        // 600 系 (Z690/B660 等): SMBus 7AA3 / LPC 7A84 (Intel 600 系 PCH 数据手册确认)
        // 500 系 (Z590/B550 等): SMBus 43A3 / A0A3
        // 400 系 (Z490 等):     SMBus 9DA3 / A3A3
        // 300 系 (Z390 等):     SMBus A323
        let lpc = pciDeviceID(vendor: 0x8086, classCode: 0x0C0500)   // SMBus
                  ?? pciDeviceID(vendor: 0x8086, classCode: 0x060100) // LPC bridge
        guard let did = lpc else { return "—" }
        switch did {
        case 0x7F23:
            // 800 系 PCH（Arrow Lake-S，LGA1851）：SMBus 7F23 · LPC 7F04(Z890)/7F06(B860)/7F07(H810)...
            if let lpcDID = pciDeviceID(vendor: 0x8086, classCode: 0x060100) {
                switch lpcDID {
                case 0x7F04: return "Z890"
                case 0x7F06: return "B860"
                case 0x7F07: return "H810"
                case 0x7F03: return "Q870"
                case 0x7F08: return "W880"
                default: return "Intel 800 系 PCH"
                }
            }
            return "Intel 800 系 PCH"
        case 0x7A23, 0x7A04, 0x7A08, 0x7A0C, 0x7A10, 0x7A14, 0x7A18, 0x7A1C, 0x7A20, 0x7A28, 0x7A2C:
            // 600/700 系 PCH —— 用 LPC 进一步区分 Z690(7A84) vs Z790(7A04)
            if let lpcDID = pciDeviceID(vendor: 0x8086, classCode: 0x060100) {
                switch lpcDID {
                case 0x7A04, 0x7A02, 0x7A06: return "Z790"
                case 0x7A84, 0x7A82, 0x7A86: return "Z690"
                default: return "Intel 700 系 PCH"
                }
            }
            return "Intel 700 系 PCH"
        case 0x43A3, 0xA0A3, 0x06A3: return "Z590"
        case 0x9DA3, 0xA3A3: return "Z490"
        case 0xA323: return "Z390"
        case 0x9D4B, 0xA152: return "Z370"
        default: return "—"
        }
    }

    /// 在 IORegistry 中按 vendor + classCode 查找 PCI 设备 ID（黑苹果通用）。
    private static func pciDeviceID(vendor: UInt32, classCode: UInt32) -> UInt32? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOPCIDevice"),
            &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }
        while true {
            let entry = IOIteratorNext(iterator)
            if entry == 0 { break }
            defer { IOObjectRelease(entry) }
            var propsUnmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsUnmanaged,
                                                    kCFAllocatorDefault, 0) == kIOReturnSuccess,
                  let props = propsUnmanaged?.takeRetainedValue() as? [String: Any] else { continue }
            let vid = (props["vendor-id"] as? Data)?.withUnsafeBytes { $0.load(as: UInt16.self) }
            let did = (props["device-id"] as? Data)?.withUnsafeBytes { $0.load(as: UInt16.self) }
            let cc: UInt32 = {
                if let v = props["class-code"] as? UInt32 { return v }
                if let d = props["class-code"] as? Data { return d.withUnsafeBytes { $0.load(as: UInt32.self) } }
                return 0
            }()
            if vid == UInt16(vendor & 0xFFFF) && (cc & 0xFFFFFF) == (classCode & 0xFFFFFF) {
                return did.map { UInt32($0) }
            }
        }
        return nil
    }

    func withKey(_ key: String) -> BoardProfile {
        var p = self
        p.boardKey = key
        return p
    }
}

private func sysctlString(_ key: String) -> String? {
    var size = 0
    guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size + 1)
    guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}
