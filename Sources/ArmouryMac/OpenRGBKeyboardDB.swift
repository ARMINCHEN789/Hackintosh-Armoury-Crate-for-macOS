import Foundation

// MARK: - OpenRGB 键盘支持库（自动整理自 OpenRGB master 的 Controllers 检测表）
//
// 数据来源：https://github.com/CalcProgrammer1/OpenRGB（GPL-2.0）
// 覆盖 OpenRGB 全部键盘控制器的 HID 检测条目：VID / PID / 型号名 / 所属品牌 / 协议家族。
// adapter 表示本 App 已移植的写入协议：.auraKeyboard 对应 OpenRGB 的 ASUS Aura Keyboard 控制器
// （HID output report 0x51 0x2C ...，见 OpenRGBKeyboard.swift）；其余型号目前只做识别与信息展示。

enum ORKBAdapter: String {
    case auraKeyboard
    case none

    var isSupported: Bool { self == .auraKeyboard }
    var badgeText: String { self == .auraKeyboard ? "已适配写入" : "已收录" }
}

struct ORKBEntry: Identifiable, Hashable {
    let id: UInt32
    let name: String
    let brand: String
    let protocolName: String
    let adapter: ORKBAdapter

    init(_ vendorID: Int, _ productID: Int, _ name: String, _ brand: String, _ protocolName: String, _ adapter: ORKBAdapter) {
        self.id = UInt32((vendorID & 0xFFFF) << 16 | (productID & 0xFFFF))
        self.name = name
        self.brand = brand
        self.protocolName = protocolName
        self.adapter = adapter
    }

    var vendorID: Int { Int((id >> 16) & 0xFFFF) }
    var productID: Int { Int(id & 0xFFFF) }
    /// OpenRGB 里用 HID_PID_ANY 注册的通用设备（如 QMK Keychron），任意 PID 都算匹配
    var isAnyPID: Bool { productID == 0xFFFF }
    var vidpid: String {
        isAnyPID ? String(format: "0x%04X : 任意 PID", vendorID)
                 : String(format: "0x%04X : 0x%04X", vendorID, productID)
    }
}

enum OpenRGBKeyboardCatalog {
    static let sourceNote = "OpenRGB master · Controllers 检测表（GPL-2.0）"

    static let entries: [ORKBEntry] = [
        ORKBEntry(0x09DA, 0xFA10, "Bloody B820R", "A4Tech", "A4Tech HID", .none),
        ORKBEntry(0x04F2, 0x1968, "Alienware AW410K", "Alienware", "Alienware HID", .none),
        ORKBEntry(0x04F2, 0x1830, "Alienware AW510K", "Alienware", "Alienware HID", .none),
        ORKBEntry(0x04D9, 0x8008, "Anne Pro 2", "Anne Pro", "Anne Pro 2 HID", .none),
        ORKBEntry(0x04D9, 0x8009, "Anne Pro 2", "Anne Pro", "Anne Pro 2 HID", .none),
        ORKBEntry(0x04D9, 0xA292, "Anne Pro 2", "Anne Pro", "Anne Pro 2 HID", .none),
        ORKBEntry(0x04D9, 0xA293, "Anne Pro 2", "Anne Pro", "Anne Pro 2 HID", .none),
        ORKBEntry(0x3311, 0xA297, "Anne Pro 2", "Anne Pro", "Anne Pro 2 HID", .none),
        ORKBEntry(0x3938, 0x1178, "AOC GK500", "AOC", "AOC HID", .none),
        ORKBEntry(0x3938, 0x1229, "AOC GK500", "AOC", "AOC HID", .none),
        ORKBEntry(0x195D, 0x2047, "ASUS Cerberus Mech", "ASUS", "ASUS Legacy HID", .none),
        ORKBEntry(0x0B05, 0x1835, "ASUS Sagaris GK1100", "ASUS", "ASUS Legacy HID", .none),
        ORKBEntry(0x0B05, 0x1A85, "ASUS ROG Azoth 2.4GHz", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1A83, "ASUS ROG Azoth USB", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x184D, "ASUS ROG Claymore", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x193C, "ASUS ROG Falchion (Wired)", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x193E, "ASUS ROG Falchion (Wireless)", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1ACE, "ASUS ROG Omni Receiver", "ASUS ROG", "HID LampArray", .none),
        ORKBEntry(0x0B05, 0x1875, "ASUS ROG Strix Flare", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x18AF, "ASUS ROG Strix Flare CoD Black Ops 4 Edition", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x19FE, "ASUS ROG Strix Flare II", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x19FC, "ASUS ROG Strix Flare II Animate", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x18CF, "ASUS ROG Strix Flare PNK LTD", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x18F8, "ASUS ROG Strix Scope", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1AB3, "ASUS ROG Strix Scope II", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1B78, "ASUS ROG Strix Scope II 96 RX Wireless USB", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1AAE, "ASUS ROG Strix Scope II 96 Wireless USB", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1AB5, "ASUS ROG Strix Scope II RX", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x19D0, "ASUS ROG Strix Scope NX TKL Moonlight White", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x19F8, "ASUS ROG Strix Scope NX Wireless Deluxe 2.4GHz", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x19F6, "ASUS ROG Strix Scope NX Wireless Deluxe USB", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1951, "ASUS ROG Strix Scope RX", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1B12, "ASUS ROG Strix Scope RX EVA-02 Edition", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1A05, "ASUS ROG Strix Scope RX TKL Wireless Deluxe", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x190C, "ASUS ROG Strix Scope TKL", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1954, "ASUS ROG Strix Scope TKL PNK LTD", "ASUS ROG", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1945, "ASUS TUF Gaming K1", "ASUS TUF", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x194B, "ASUS TUF Gaming K3", "ASUS TUF", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1B30, "ASUS TUF Gaming K3 GEN II", "ASUS TUF", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1C5E, "ASUS TUF Gaming K3 GEN II MIKU EDITION", "ASUS TUF", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x1899, "ASUS TUF Gaming K5", "ASUS TUF", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x0B05, 0x18AA, "ASUS TUF Gaming K7", "ASUS TUF", "ASUS Aura Keyboard", .auraKeyboard),
        ORKBEntry(0x046A, 0x00CA, "Cherry Keyboard CCF MX 1.0 TKL BL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00CB, "Cherry Keyboard CCF MX 1.0 TKL NBL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00C9, "Cherry Keyboard CCF MX 8.0 TKL BL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00C3, "Cherry Keyboard G80-3000 TKL NBL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00CD, "Cherry Keyboard G80-3000 TKL NBL KOREAN", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00C5, "Cherry Keyboard G80-3000 TKL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00DE, "Cherry Keyboard G80-3000N FL RGB (EU)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00E1, "Cherry Keyboard G80-3000N FL RGB (US)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00DD, "Cherry Keyboard G80-3000N TKL RGB (EU)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00E0, "Cherry Keyboard G80-3000N TKL RGB (US)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00C7, "Cherry Keyboard MV BOARD 3.0 FL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00AB, "Cherry Keyboard MX 1.0 FL BL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00D2, "Cherry Keyboard MX 1.0 FL NBL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00D3, "Cherry Keyboard MX 1.0 FL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00AC, "Cherry Keyboard MX BOARD 1.0 TKL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00BB, "Cherry Keyboard MX BOARD 10.0 FL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00DF, "Cherry Keyboard MX BOARD 10.0N FL RGB (EU)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00E2, "Cherry Keyboard MX BOARD 10.0N FL RGB (US)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00CE, "Cherry Keyboard MX BOARD 2.0S FL NBL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x01A6, "Cherry Keyboard MX BOARD 2.0S FL RGB (EU)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00C4, "Cherry Keyboard MX BOARD 2.0S FL RGB (US)", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x0077, "Cherry Keyboard MX BOARD 3.0S FL NBL", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x0079, "Cherry Keyboard MX BOARD 3.0S FL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x0083, "Cherry Keyboard MX BOARD 3.0S FL RGB KOREAN", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x046A, 0x00B7, "Cherry Keyboard MX BOARD 8.0 TKL RGB", "Cherry", "Cherry HID", .none),
        ORKBEntry(0x2516, 0x014F, "Cooler Master CK351", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x009F, "Cooler Master CK530", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0147, "Cooler Master CK530 V2", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x007F, "Cooler Master CK550 V1 / CK552", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0145, "Cooler Master CK550 V2", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x016D, "Cooler Master CK721", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0183, "Cooler Master CK721", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x01EE, "Cooler Master CK721 LINE", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x01F2, "Cooler Master CK721 LINE", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x003B, "Cooler Master MasterKeys Pro L", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0047, "Cooler Master MasterKeys Pro L White", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x003C, "Cooler Master MasterKeys Pro S", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x016F, "Cooler Master MK721", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x01C3, "Cooler Master MK721", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x008F, "Cooler Master MK730", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0067, "Cooler Master MK750", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0069, "Cooler Master MK850", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0157, "Cooler Master SK620 Black", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0159, "Cooler Master SK620 White", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0149, "Cooler Master SK622 Black", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x014B, "Cooler Master SK622 White", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x0089, "Cooler Master SK630", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x008D, "Cooler Master SK650", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x015D, "Cooler Master SK652", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x2516, 0x01AB, "Cooler Master SK653", "Cooler Master", "Cooler Master HID", .none),
        ORKBEntry(0x1B1C, 0x1B7D, "Corsair K100 MX Red", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B7C, "Corsair K100 RGB Optical", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BC5, "Corsair K100 RGB Optical", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B3D, "Corsair K55 RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BA4, "Corsair K55 RGB PRO", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BA1, "Corsair K55 RGB PRO XT", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B6E, "Corsair K57 RGB (Wired)", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BA0, "Corsair K60 RGB PRO", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BAD, "Corsair K60 RGB PRO Low Profile", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B8D, "Corsair K60 RGB PRO SE", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BC7, "Corsair K60 RGB PRO TKL Black", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BED, "Corsair K60 RGB PRO TKL White", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B37, "Corsair K65 LUX RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BAF, "Corsair K65 Mini", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B17, "Corsair K65 RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B39, "Corsair K65 RGB RAPIDFIRE", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B3F, "Corsair K68 RED", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BA5, "Corsair K68 RED SHADOW", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B4F, "Corsair K68 RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BFD, "Corsair K70 Core RGB", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x2B01, "Corsair K70 Core RGB TKL", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B36, "Corsair K70 LUX", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B33, "Corsair K70 LUX RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BB6, "Corsair K70 PRO MINI WIRELESS Black", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BD3, "Corsair K70 PRO MINI WIRELESS White", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BD4, "Corsair K70 PRO OPX White", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B13, "Corsair K70 RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B49, "Corsair K70 RGB MK.2", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B55, "Corsair K70 RGB MK.2 Low Profile", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B6B, "Corsair K70 RGB MK.2 SE", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BC4, "Corsair K70 RGB PRO", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BC6, "Corsair K70 RGB PRO Optomechanical", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1BB3, "Corsair K70 RGB PRO V2", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B38, "Corsair K70 RGB RAPIDFIRE", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B73, "Corsair K70 RGB TKL", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1BB9, "Corsair K70 RGB TKL Champion Series", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B11, "Corsair K95 RGB", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B2D, "Corsair K95 RGB PLATINUM", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B82, "Corsair K95 RGB PLATINUM SE", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B89, "Corsair K95 RGB PLATINUM XT", "Corsair", "Corsair HID v2", .none),
        ORKBEntry(0x1B1C, 0x1B20, "Corsair Strafe", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B48, "Corsair Strafe MK.2", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x1B1C, 0x1B44, "Corsair Strafe Red", "Corsair", "Corsair HID", .none),
        ORKBEntry(0x060B, 0x7010, "Cougar 700K EVO Gaming Keyboard", "Cougar", "Cougar HID", .none),
        ORKBEntry(0x195D, 0x2061, "Dark Project KD3B V2", "Dark Project", "Dark Project HID", .none),
        ORKBEntry(0x24F0, 0x2037, "Das Keyboard 4Q RGB", "Das Keyboard", "Das Keyboard HID", .none),
        ORKBEntry(0x24F0, 0x2020, "Das Keyboard 5Q RGB", "Das Keyboard", "Das Keyboard HID", .none),
        ORKBEntry(0x24F0, 0x209A, "Das Keyboard 5QS RGB", "Das Keyboard", "Das Keyboard HID", .none),
        ORKBEntry(0x04D9, 0x0356, "Ducky One 2 RGB TKL", "Ducky", "Ducky HID", .none),
        ORKBEntry(0x04D9, 0x0245, "Ducky One Series RGB", "Ducky", "Ducky HID", .none),
        ORKBEntry(0x04D9, 0x0348, "Ducky Shine 7/Ducky One 2 RGB", "Ducky", "Ducky HID", .none),
        ORKBEntry(0x258A, 0x0029, "Everest GT-100 RGB", "Everest", "Sinowealth HID", .none),
        ORKBEntry(0x3299, 0x0012, "Endorfy Omnis", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x5004, "EVision Keyboard 0C45:5004", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x5104, "EVision Keyboard 0C45:5104", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x5204, "EVision Keyboard 0C45:5204", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x652F, "EVision Keyboard 0C45:652F", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x7672, "EVision Keyboard 0C45:7672", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x7698, "EVision Keyboard 0C45:7698", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x8513, "EVision Keyboard 0C45:8513", "EVision", "EVision HID", .none),
        ORKBEntry(0x0C45, 0x8520, "EVision Keyboard 0C45:8520", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x5000, "EVision Keyboard 320F:5000", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x502A, "EVision Keyboard 320F:502A", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x5041, "EVision Keyboard 320F:5041", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x5055, "EVision Keyboard 320F:5055", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x505B, "EVision Keyboard 320F:505B", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x5064, "EVision Keyboard 320F:5064", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x5078, "EVision Keyboard 320F:5078", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x5084, "EVision Keyboard 320F:5084", "EVision", "EVision HID", .none),
        ORKBEntry(0x320F, 0x50F6, "KeebMonkey WK870", "EVision", "EVision HID", .none),
        ORKBEntry(0x258A, 0x0049, "FL ESPORTS F11", "FL ESPORTS", "Sinowealth HID", .none),
        ORKBEntry(0x2F0E, 0x0102, "Fnatic miniStreak", "Fnatic", "Fnatic HID", .none),
        ORKBEntry(0x2F0E, 0x0101, "Fnatic Streak", "Fnatic", "Fnatic HID", .none),
        ORKBEntry(0x2F0E, 0x0105, "Fnatic Streak65", "Fnatic", "Fnatic HID", .none),
        ORKBEntry(0x3061, 0x4771, "GaiZhongGai 17 PRO", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4770, "GaiZhongGai 17+4+Touch PRO", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4772, "GaiZhongGai 20 PRO", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4701, "GaiZhongGai 42 PRO", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4700, "GaiZhongGai 68+4 PRO", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4720, "GaiZhongGai Dial", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4710, "GaiZhongGai LightBoard", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4712, "GaiZhongGai RGB HUB Blue", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x3061, 0x4711, "GaiZhongGai RGB HUB Green", "GaiZongGai", "GaiZongGai HID", .none),
        ORKBEntry(0x258A, 0x0090, "Genesis Thor 300", "Genesis", "Sinowealth HID", .none),
        ORKBEntry(0x0951, 0x1711, "HyperX Alloy Elite 2", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x058F, "HyperX Alloy Elite 2 (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x0951, 0x16BE, "HyperX Alloy Elite RGB", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x0951, 0x16DC, "HyperX Alloy FPS RGB", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x0951, 0x16E5, "HyperX Alloy Origins", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x0591, "HyperX Alloy Origins (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x0951, 0x1734, "HyperX Alloy Origins 60", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x0C8E, "HyperX Alloy Origins 60 (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x038F, "HyperX Alloy Origins 65 (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x0951, 0x16E6, "HyperX Alloy Origins Core", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x098F, "HyperX Alloy Origins Core (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x08C2, "HyperX Eve 1800 (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x03F0, 0x0CC2, "HyperX Origins 2 65 (HP)", "HyperX", "HyperX HID", .none),
        ORKBEntry(0x3402, 0x0300, "HYTE Keeb TKL", "HYTE", "HYTE HID", .none),
        ORKBEntry(0x05AC, 0x024F, "Keychron Gaming Keyboard 1", "Keychron", "Keychron HID", .none),
        ORKBEntry(0x3434, 0xFFFF, "Keychron RGB QMK/ZMK Keyboard", "Keychron", "QMK / VIA HID", .none),
        ORKBEntry(0x17EF, 0x60D5, "Lenovo Legion K500", "Lenovo", "Lenovo HID", .none),
        ORKBEntry(0x17EF, 0x619A, "Lenovo Legion K510 Mini Pro", "Lenovo", "Lenovo HID", .none),
        ORKBEntry(0x046D, 0xC336, "Logitech G213", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC232, "Logitech G813 RGB Mechanical Gaming Keyboard", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC33F, "Logitech G815 RGB Mechanical Gaming Keyboard", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC541, "Logitech G915 Wireless RGB Mechanical Gaming Keyboard", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC547, "Logitech G915 Wireless RGB Mechanical Gaming Keyboard (Receiver 2)", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC33E, "Logitech G915 Wireless RGB Mechanical Gaming Keyboard (Wired)", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC545, "Logitech G915TKL Wireless RGB Mechanical Gaming Keyboard", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x046D, 0xC343, "Logitech G915TKL Wireless RGB Mechanical Gaming Keyboard (Wired)", "Logitech", "Logitech HID++", .none),
        ORKBEntry(0x05AC, 0x0256, "VSG Mintaka", "Mintaka", "Mintaka HID", .none),
        ORKBEntry(0x1209, 0x6D06, "MNT Pocket Reform Keyboard", "MNT", "MNT HID", .none),
        ORKBEntry(0x1209, 0x6D02, "MNT Reform Keyboard", "MNT", "MNT HID", .none),
        ORKBEntry(0x3282, 0x0001, "Mountain Everest", "Mountain", "Mountain HID", .none),
        ORKBEntry(0x3282, 0x0005, "Mountain Everest 60", "Mountain", "Mountain HID", .none),
        ORKBEntry(0x3282, 0x0006, "Mountain Everest 60", "Mountain", "Mountain HID", .none),
        ORKBEntry(0x1462, 0x1601, "MSI Keyboard MS_1565", "MSI", "MSI HID", .none),
        ORKBEntry(0x2E8A, 0x0011, "Raspberry Pi 500+", "Raspberry Pi", "QMK / VIA HID", .none),
        ORKBEntry(0x1532, 0x0241, "Razer Blackwidow 2019", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0203, "Razer Blackwidow Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0209, "Razer Blackwidow Chroma Tournament Edition", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0221, "Razer Blackwidow Chroma V2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0228, "Razer Blackwidow Elite", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0211, "Razer Blackwidow Overwatch", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x024E, "Razer Blackwidow V3", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0258, "Razer Blackwidow V3 Mini (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0271, "Razer Blackwidow V3 Mini (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x025B, "Razer Blackwidow V3 Pro (Bluetooth)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x025A, "Razer Blackwidow V3 Pro (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x025C, "Razer Blackwidow V3 Pro (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0A24, "Razer Blackwidow V3 TKL", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02A5, "Razer Blackwidow V4 75% (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02D4, "Razer Blackwidow V4 Low Profile TKL (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02D2, "Razer Blackwidow V4 Low Profile TKL (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02B3, "Razer Blackwidow V4 Pro 75% (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02B4, "Razer Blackwidow V4 Pro 75% (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02D7, "Razer Blackwidow V4 TKL (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02D5, "Razer Blackwidow V4 TKL (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0293, "Razer Blackwidow V4 X", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0216, "Razer Blackwidow X Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x021A, "Razer Blackwidow X Chroma Tournament Edition", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x022A, "Razer Cynosa Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x025E, "Razer Cynosa Chroma V2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x023F, "Razer Cynosa Lite", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0204, "Razer Deathstalker Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0295, "Razer Deathstalker V2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0292, "Razer Deathstalker V2 Pro (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0290, "Razer Deathstalker V2 Pro (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0298, "Razer Deathstalker V2 Pro TKL (Wired)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0296, "Razer Deathstalker V2 Pro TKL (Wireless)", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0227, "Razer Huntsman", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0226, "Razer Huntsman Elite", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0257, "Razer Huntsman Mini", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0282, "Razer Huntsman Mini Analog", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0243, "Razer Huntsman Tournament Edition", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x026C, "Razer Huntsman V2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0266, "Razer Huntsman V2 Analog", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x026B, "Razer Huntsman V2 TKL", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02E4, "Razer Huntsman V3 HE Magnetic Mini", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02A6, "Razer Huntsman V3 Pro", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02A7, "Razer Huntsman V3 Pro TKL White", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0207, "Razer Orbweaver Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x021E, "Razer Ornata Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x025D, "Razer Ornata Chroma V2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x028F, "Razer Ornata V3", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02A1, "Razer Ornata V3 Rev2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02A3, "Razer Ornata V3 TKL", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0294, "Razer Ornata V3 X", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x02A2, "Razer Ornata V3 X Rev2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0208, "Razer Tartarus Chroma", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x0244, "Razer Tartarus Pro", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1532, 0x022B, "Razer Tartarus V2", "Razer", "Razer Chroma", .none),
        ORKBEntry(0x1A2C, 0x1511, "Red Square Keyrox TKL", "Red Square", "Red Square HID", .none),
        ORKBEntry(0x1A2C, 0x2511, "Red Square Keyrox TKL V2", "Red Square", "Red Square HID", .none),
        ORKBEntry(0x1E7D, 0x303E, "Roccat Horde Aimo", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x3124, "Roccat Magma", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x69A0, "Roccat Magma Mini", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x314C, "Roccat Pyro", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x307A, "Roccat Vulcan 100 Aimo", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x3098, "Roccat Vulcan 120-Series Aimo", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x2F4E, "Roccat Vulcan II", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x2EE2, "Roccat Vulcan II Max", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x2F09, "Roccat Vulcan II Mini", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x30F7, "Roccat Vulcan Pro", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x2FEE, "Roccat Vulcan TKL", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x1E7D, 0x311A, "Roccat Vulcan TKL Pro", "Roccat", "Roccat HID", .none),
        ORKBEntry(0x3151, 0x4003, "Akko 3068B Plus / PC75B Plus", "Royuan", "Royuan HID", .none),
        ORKBEntry(0x3151, 0x4015, "Attack Shark K86 (USB Cable)", "Royuan", "Royuan HID", .none),
        ORKBEntry(0x3151, 0x4010, "Epomaker TH80 Pro (USB Cable)", "Royuan", "Royuan HID", .none),
        ORKBEntry(0x3151, 0x4011, "Epomaker TH80 Pro (USB Dongle)", "Royuan", "Royuan HID", .none),
        ORKBEntry(0x3151, 0x5029, "Skyloong GK68HE Pro", "Royuan", "Royuan HID", .none),
        ORKBEntry(0x8089, 0x0007, "SayoDevice E1", "SayoDevice", "SayoDevice HID", .none),
        ORKBEntry(0x258A, 0x0016, "Sinowealth Keyboard", "Sinowealth", "Sinowealth HID", .none),
        ORKBEntry(0x258A, 0x010C, "Sinowealth Keyboard", "Sinowealth", "Sinowealth HID", .none),
        ORKBEntry(0x1EA7, 0x0907, "Skyloong GK104 Pro", "Skyloong", "Skyloong HID", .none),
        ORKBEntry(0x1038, 0x1202, "SteelSeries Apex (OG)/Apex Fnatic", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x161A, "SteelSeries Apex 3", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1622, "SteelSeries Apex 3 TKL", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1206, "SteelSeries Apex 350", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x161C, "SteelSeries Apex 5", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1612, "SteelSeries Apex 7", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1618, "SteelSeries Apex 7 TKL", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1620, "SteelSeries Apex 9 Mini", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1634, "SteelSeries Apex 9 TKL", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x0616, "SteelSeries Apex M750", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1610, "SteelSeries Apex Pro", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1640, "SteelSeries Apex Pro 3", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1614, "SteelSeries Apex Pro TKL", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1628, "SteelSeries Apex Pro TKL 2023 Wired", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1630, "SteelSeries Apex Pro TKL 2023 Wireless", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1632, "SteelSeries Apex Pro TKL 2023 Wireless", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1642, "SteelSeries Apex Pro TKL Gen 3 Wired", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1644, "SteelSeries Apex Pro TKL Gen 3 Wireless", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x1038, 0x1646, "SteelSeries Apex Pro TKL Gen 3 Wireless", "SteelSeries", "SteelSeries HID", .none),
        ORKBEntry(0x264A, 0x3006, "Thermaltake Poseidon Z RGB", "Thermaltake", "Thermaltake HID", .none),
        ORKBEntry(0x10F5, 0x5024, "Turtle Beach Magma", "Turtle Beach", "Roccat HID", .none),
        ORKBEntry(0x10F5, 0x501B, "Turtle Beach Vulcan II", "Turtle Beach", "Roccat HID", .none),
        ORKBEntry(0x10F5, 0x5023, "Turtle Beach Vulcan II TKL", "Turtle Beach", "Roccat HID", .none),
        ORKBEntry(0x10F5, 0x5001, "Turtle Beach Vulcan II TKL Pro", "Turtle Beach", "Roccat HID", .none),
        ORKBEntry(0x0416, 0xB23C, "Winbond Gaming Keyboard", "Winbond", "Winbond HID", .none),
        ORKBEntry(0x0416, 0xC345, "Witmod Keyboard", "Witmod", "Witmod HID", .none),
        ORKBEntry(0x31E3, 0x1300, "Wooting 60HE", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1310, "Wooting 60HE (ARM)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1311, "Wooting 60HE (ARM) (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1312, "Wooting 60HE (ARM) (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1301, "Wooting 60HE (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1302, "Wooting 60HE (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1320, "Wooting 60HE+", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1321, "Wooting 60HE+ (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1322, "Wooting 60HE+ (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1340, "Wooting 60HEv2", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1341, "Wooting 60HEv2 (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1342, "Wooting 60HEv2 (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1400, "Wooting 80HE", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1401, "Wooting 80HE (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1402, "Wooting 80HE (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1100, "Wooting One", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1101, "Wooting One (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x03EB, 0xFF01, "Wooting One (Legacy)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1102, "Wooting One (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1200, "Wooting Two", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1201, "Wooting Two (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x03EB, 0xFF02, "Wooting Two (Legacy)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1202, "Wooting Two (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1220, "Wooting Two HE", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1230, "Wooting Two HE (ARM)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1231, "Wooting Two HE (ARM) (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1232, "Wooting Two HE (ARM) (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1221, "Wooting Two HE (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1222, "Wooting Two HE (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1210, "Wooting Two Lekker Edition", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1211, "Wooting Two Lekker Edition (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1212, "Wooting Two Lekker Edition (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1510, "Wooting UwU RGB", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1511, "Wooting UwU RGB (DirectInput)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x31E3, 0x1512, "Wooting UwU RGB (No Gamepad)", "Wooting", "Wooting HID", .none),
        ORKBEntry(0x125F, 0x9418, "XPG Summoner Gaming Keyboard", "XPG", "XPG HID", .none),
        ORKBEntry(0x20A0, 0x422D, "YMDK 84", "YMDK", "QMK / VIA HID", .none),
        ORKBEntry(0x1C57, 0x7ED0, "Zalman Z Sync", "Zalman", "Zalman HID", .none),
        ORKBEntry(0x2EA8, 0x2125, "ZET Blade Optical", "ZET", "ZET HID", .none),
    ]

    private static let index: [UInt32: ORKBEntry] = {
        var map: [UInt32: ORKBEntry] = [:]
        for e in entries where map[e.id] == nil { map[e.id] = e }
        return map
    }()

    /// 按 VID/PID 匹配 OpenRGB 收录的键盘型号；未命中时回退到同厂商的任意 PID 通配条目
    static func match(vendorID: Int, productID: Int) -> ORKBEntry? {
        let v = UInt32(vendorID & 0xFFFF), p = UInt32(productID & 0xFFFF)
        return index[(v << 16) | p] ?? index[(v << 16) | 0xFFFF]
    }

    static let brands: [String] = {
        var seen = Set<String>()
        var list: [String] = []
        for e in entries where !seen.contains(e.brand) {
            seen.insert(e.brand); list.append(e.brand)
        }
        return list.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }()

    static let adapterCount: Int = entries.filter { $0.adapter.isSupported }.count
    static let brandCount: Int = Set(entries.map { $0.brand }).count

    static func entries(brand: String) -> [ORKBEntry] {
        entries.filter { $0.brand == brand }
    }

    static func search(_ keyword: String, brand: String?) -> [ORKBEntry] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { e in
            if let b = brand, e.brand != b { return false }
            if kw.isEmpty { return true }
            return e.name.lowercased().contains(kw)
                || e.brand.lowercased().contains(kw)
                || e.protocolName.lowercased().contains(kw)
                || e.vidpid.lowercased().contains(kw)
        }
    }
}
