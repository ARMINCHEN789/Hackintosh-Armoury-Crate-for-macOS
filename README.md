# Hackintosh Armoury Crate for macOS

仿 Windows 版 Armoury Crate 的 macOS 黑苹果灯控与系统监控套件 —— SwiftUI 原生实现 + 自研 SMBus 内核驱动。

> **严格实测：ROG STRIX Z690-E GAMING WIFI 与 ROG MAXIMUS Z790 HERO 两款主板。**
> 灯光控制、系统信息、神光同步（Aura Sync）支持 **Intel Z490 ~ Z890** 全系主板（内置主板档案自动适配）。

![App](Screenshots/screenshot-03.png)

## ✨ 功能一览

- **首页**：CPU / GPU / 内存 / 风扇 / 音频 / 网络实时总览，设备卡片一览
- **系统监控**：CPU 实时负载、每核负载、历史趋势图（1 分钟 / 10 分钟 / 1 小时）、温度与散热、内存/存储/网络详情、压力测试
- **灯效 & Aura Sync**：主板灯效、12V RGB 接口、5V ADD GEN2 接口 ×N（**WS2812B** 可定址）、**内存灯效（SMBus ENE 控制器）**，15 种神光同步主题 + 1 个关闭共 16 个灯效 + 光谱调色盘 + 亮度直控 + 整体一键同步 + 温度联动灯效 / 屏幕吸附补光灯 / 定时场景 / 灯效预设
- **键盘灯效**：OpenRGB 键盘数据库内置，USB HID 直控
- **设备**：显示器 / 存储 / PCIe / 音频 / 网络 / 蓝牙 / USB / 传感器 / 雷电（USB4）全类目自动探测
- **黑苹果体检**：OpenCore / macOS / SIP / EFI 分区 / boot-args / Kext 状态一键体检，生成修复报告
- **菜单栏常驻**：Quick Menu（音频输出 / 灯效预设 / 防睡眠）、CPU 温度或风扇转速实时叠加显示
- **设置**：8 主题色（ROG / PRIME / TUF / ProArt / 极光 / 星云 / 炽橙 / 冰川）、外观跟随系统、开机自启、最小化到菜单栏

## 📸 截图

| 系统监控 | 设备 |
|---|---|
| ![监控](Screenshots/screenshot-04.png) | ![设备](Screenshots/screenshot-02.png) |

| 灯效 & Aura Sync | 主板档案自动适配（Z490~Z890） |
|---|---|
| ![灯效](Screenshots/screenshot-05.png) | ![适配](Screenshots/screenshot-06.png) |

| 黑苹果体检 | 菜单栏 |
|---|---|
| ![体检](Screenshots/screenshot-01.png) | ![菜单栏](Screenshots/screenshot-07.png) |

| 设置 |
|---|
| ![设置](Screenshots/screenshot-08.png) |

## 🖥 环境要求

- macOS 13.0+（Intel 黑苹果，x86_64）
- ASUS 主板（Z490 / Z590 / Z690 / Z790 / Z890 等，带 Aura LED USB 控制器 0x0B05:0x19AF 或兼容）
- 内存条 RGB：ENE/AUDA SMBus 控制器（需加载 AuraSMBus.kext）

## 📦 安装

### 1. 安装 App

把 `Dist/Armoury Crate for Mac.app` 拖入 `/Applications`，双击打开（首次需右键 → 打开 以绕过 Gatekeeper）。

> 替换旧版时先彻底退出旧进程（⌘Q），再打开新版。

### 2. 安装内存灯效内核驱动（可选，控制内存 RGB 需要）

驱动位置：`Dist/AuraSMBus.kext`（源码在 `Sources/AuraSMBus/`）

1. 把 `AuraSMBus.kext` 拷入 EFI 分区：
   ```bash
   sudo cp -R AuraSMBus.kext /Volumes/EFI/EFI/OC/Kexts/
   sudo chown -R 0:0 /Volumes/EFI/EFI/OC/Kexts/AuraSMBus.kext
   ```
2. 编辑 `/Volumes/EFI/EFI/OC/config.plist`，在 `Kernel` → `Add` 添加：
   | 键 | 值 |
   |---|---|
   | Arch | x86_64 |
   | BundlePath | AuraSMBus.kext |
   | ExecutablePath | Contents/MacOS/AuraSMBus |
   | PlistPath | Contents/Info.plist |
   | Enabled | true |
3. 重启生效。验证：
   ```bash
   kextstat | grep -i aura        # 应看到 com.vk.AuraSMBus
   ioreg | grep AuraSMBus          # 应看到绑定 PCI 设备
   ```
4. 驱动绑定 Intel PCH SMBus 控制器（`pci8086,7aa3`，兼容 43a3 / a0a3 / 9da3 / a323），Z490~Z890 的 PCH SMBus 布局一致，理论上全系可用。

> ⚠️ 黑苹果 kext 需在 OpenCore 中注入；不装驱动时 App 其他功能不受影响，仅内存灯效分区显示"驱动未加载"。

## 🚀 下载

前往 [Releases](../../releases) 下载 **v1.0**：
- `ArmouryCrate-for-macOS.app.zip` — 主 App
- `AuraSMBus.kext.zip` — SMBus 内核驱动
- `Hackintosh-Armoury-Crate-for-macOS-v1.0.zip` — 全量打包（App + 驱动 + 源码 + 文档）

## 🔨 从源码构建

```bash
# App（依赖 Xcode Command Line Tools）
cd Sources/ArmouryMac
./build.sh        # 产物: build/Armoury Crate for Mac.app

# AuraSMBus 驱动
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
cd Sources/AuraSMBus
clang++ -c -x c++ -O2 -fno-builtin -fno-rtti -fno-exceptions -mkernel -fapple-kext \
  -arch x86_64 -nostdinc++ -DKERNEL -DKERNEL_PRIVATE \
  -isysroot "$SDK" -I"$SDK/System/Library/Frameworks/Kernel.framework/Headers" \
  AuraSMBus.cpp -o AuraSMBus.o
ld -kext -arch x86_64 -o AuraSMBus AuraSMBus.o $(clang -print-file-name=libclang_rt.cc_kext.a)
# 按上面 Info.plist 的目录结构手工组成 .kext

# 总线工具（调试用）
clang -O2 -arch arm64e -arch x86_64 -framework IOKit -framework CoreFoundation smb_scan.c -o smb_scan
./smb_scan probe              # 全总线探测
./smb_scan ene id 0x71        # 只读识别内存 RGB 控制器
```

## 🧩 技术要点

- **灯效写入**：Aura LED 控制器（0x0B05:0x18F3/0x19AF）65 字节 0xEC HID Report；启动后通过 `0x31 + 0xB1` 读取固件通道表自动建立「逻辑分区 → 硬件 direct/effect 通道」映射，兼容 Z490~Z890 不同固件的通道顺序。例如实测 `AULA3-AR32-0309`（ROG STRIX Z690-E GAMING WIFI）为 effect 通道 0~3 = FIXED 板载（1+1+1+17=20 灯，12V RGB 接口共用）、4~6 = ADD GEN2_1/2/3（**5V WS2812B** 可定址灯条，+5V / Data / Ground 三针，各 120 灯），对应 direct 通道 4 = 板载、0/1/2 = ADD GEN2_1/2/3。WS2812B 的数据时序由主板 Aura 控制器产生，macOS 侧按通道逐帧写入 RGB 即可；`0x35` 切换固件内置模式（0=关 / 0x01=静态 / 0x0B=光谱波浪 / 0xFF=Direct），`0x36` 写颜色（16 位 LED 掩码），`0x3F` 提交，`0x40` Direct 帧
- **内存灯效**：PCH SMBus（Intel pci8086,7aa3）上的 ENE AUDA0-E6K5 控制器；寄存器指针 write-word（0x00，16 位地址字节交换）+ read/write-byte（0x81/0x01）+ 生效写 0x80A0=0x01
  - V1 固件（DIMM_LED-01xx）颜色区 0x8000/0x8010，V2 固件（AUDA0-E6K5）颜色区 **0x8100/0x8160**，App 自动识别
- **主板档案**：内置 Z490~Z890 主板 profiles（接口数 / 板载灯区 / 按键布局 / 官网链接），接入即自动适配
- **灯效模式**：15 种神光同步主题（静态 / 呼吸 / 闪烁 / 光谱循环 / 彩虹 / 光谱呼吸 / 追逐渐变 / 光谱追逐渐变 / 追逐 / 光谱追逐 / 光谱波浪 / 彩虹脉冲 / 星空 / 雨滴 / 音乐）+ 关闭按钮，共 16 个；参数与 Windows Armoury Crate 的 MBLEDSDK 语义一致

## 📋 免责声明

本项目为社区开源的黑苹果工具，与 ASUS / Armoury Crate 官方无关。内核驱动仅操作 PCH SMBus 总线上的 RGB 控制器，不读写 SPD / 不超频；使用风险自负，请备份好 EFI 后再注入 kext。

## 🙏 致谢

- [OpenRGB](https://gitlab.com/CalcProgrammer1/OpenRGB) — ENE SMBus 寄存器协议参考（GPL-2.0）
- [VirtualSMC / Lilu](https://github.com/acidanthera) 等黑苹果社区 — Kext 生态
