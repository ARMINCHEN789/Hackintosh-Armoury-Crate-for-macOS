// smb_scan - 用户态 SMBus 扫描与读写工具（配合 AuraSMBus.kext）
// 用法:
//   smb_scan probe                 全总线快速探测 0x03-0x77
//   smb_scan read  <addr> <cmd>    读一个字节
//   smb_scan write <addr> <cmd> <val>   写一个字节
//   smb_scan block <addr> <cmd>    I2C 块读 (最多 32 字节)
//   smb_scan dump <addr>           常用寄存器区间只读导出
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define kUCProbe     0
#define kUCReadByte  1
#define kUCWriteByte 2
#define kUCReadBlock 3
#define kUCWriteBlock 4
#define kUCReadWord  5
#define kUCWriteWord 6

static io_connect_t openUC(void) {
    CFDictionaryRef match = IOServiceMatching("com_vk_AuraSMBusDriver");
    io_iterator_t it = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, match, &it);
    if (kr != KERN_SUCCESS || !it) { printf("未找到 AuraSMBus 驱动（kext 未加载？）\n"); return 0; }
    io_object_t svc = IOIteratorNext(it);
    IOObjectRelease(it);
    if (!svc) { printf("驱动服务不存在\n"); return 0; }
    io_connect_t conn = 0;
    kr = IOServiceOpen(svc, mach_task_self(), 0, &conn);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS) { printf("IOServiceOpen 失败: 0x%x\n", kr); return 0; }
    return conn;
}

// ---- ENE 扩展 ----
// ENERegisterRead: write-word(0x00, reg 字节交换) + read-byte(0x81)，对齐 OpenRGB ENESMBusController
static int eneRegRead(io_connect_t conn, UInt8 addr, UInt16 reg, UInt8 *out) {
    UInt16 swapped = (UInt16)(((reg << 8) & 0xFF00) | ((reg >> 8) & 0x00FF));
    UInt64 in[3] = { addr, 0x00, swapped };
    kern_return_t kr = IOConnectCallScalarMethod(conn, 6 /*kUCWriteWord*/, in, 3, NULL, NULL);
    if (kr != KERN_SUCCESS) return -0x10000;
    UInt64 rin[2] = { addr, 0x81 };
    UInt64 v = 0; UInt32 oc = 1;
    kr = IOConnectCallScalarMethod(conn, 1 /*kUCReadByte*/, rin, 2, &v, &oc);
    if (kr != KERN_SUCCESS) return -0x20000;
    if ((SInt64)v < 0) return -(int)(UInt32)v;
    *out = (UInt8)v;
    return 0;
}

// ENERegisterWrite: write-word(0x00, reg) + write-byte(0x01, val)
static int eneRegWrite(io_connect_t conn, UInt8 addr, UInt16 reg, UInt8 val) {
    UInt16 swapped = (UInt16)(((reg << 8) & 0xFF00) | ((reg >> 8) & 0x00FF));
    UInt64 in[3] = { addr, 0x00, swapped };
    kern_return_t kr = IOConnectCallScalarMethod(conn, 6 /*kUCWriteWord*/, in, 3, NULL, NULL);
    if (kr != KERN_SUCCESS) return -1;
    UInt64 win[3] = { addr, 0x01, val };
    kr = IOConnectCallScalarMethod(conn, 2 /*kUCWriteByte*/, win, 3, NULL, NULL);
    return (kr == KERN_SUCCESS) ? 0 : -1;
}

// ENERegisterWriteBlock（逐字节回退路径，与 OpenRGB 一致）：指针 + 连续 write-byte(0x01)
static int eneRegWriteBlock(io_connect_t conn, UInt8 addr, UInt16 reg, const UInt8 *buf, UInt32 len) {
    for (UInt32 i = 0; i < len; i++) {
        int rc = eneRegWrite(conn, addr, (UInt16)(reg + i), buf[i]);
        if (rc != 0) return rc;
    }
    return 0;
}

static int eneApply(io_connect_t conn, UInt8 addr) {
    return eneRegWrite(conn, addr, 0x80A0, 0x01);
}

static int eneLedCount(io_connect_t conn, UInt8 addr) {
    // config_table[3] = zone0 LED 数
    UInt8 n = 0;
    if (eneRegRead(conn, addr, 0x1C03, &n) != 0 || n == 0 || n > 32) return 8; // 兜底
    return n;
}

int main(int argc, char **argv) {
    if (argc < 2) { printf("用法: smb_scan probe|read|write|word|block|dump|ene ...\n"); return 1; }
    io_connect_t conn = openUC();
    if (!conn) return 2;

    // ene <addr> id    : 只读识别（槽位/I2C地址/设备名/模式寄存器）
    if (strcmp(argv[1], "ene") == 0 && argc >= 3 && strcmp(argv[2], "id") == 0 && argc >= 4) {
        UInt8 addr = (UInt8)strtoul(argv[3], 0, 0);
        UInt8 v = 0;
        printf("== ENE 识别 @ 0x%02X（只读）==\n", addr);
        // 检测特征: 0xA0-0xAF 读回应为 0x00-0x0F
        int ok = 1;
        for (UInt16 r = 0xA0; r < 0xB0; r++) {
            int rc = eneRegRead(conn, addr, r, &v);
            if (rc != 0 || v != (r - 0xA0)) { printf("  特征寄存器 0x%02X = 0x%02X (rc=%d) 不匹配\n", r, v, rc); ok = 0; break; }
        }
        printf(ok ? "  特征寄存器 0xA0-0xAF: 匹配 ✓\n" : "  特征寄存器: 不匹配 ✗\n");
        if (eneRegRead(conn, addr, 0x80F8, &v) == 0) printf("  槽位索引:   %d\n", v);
        if (eneRegRead(conn, addr, 0x80F9, &v) == 0) printf("  I2C 地址:   0x%02X\n", v);
        if (eneRegRead(conn, addr, 0x8020, &v) == 0) printf("  Direct:     0x%02X\n", v);
        if (eneRegRead(conn, addr, 0x8021, &v) == 0) printf("  Mode:       %d\n", v);
        if (eneRegRead(conn, addr, 0x8022, &v) == 0) printf("  Speed:      0x%02X\n", v);
        printf("  设备名:     ");
        for (UInt16 i = 0; i < 16; i++) {
            UInt8 c = '?';
            if (eneRegRead(conn, addr, 0x1000 + i, &c) != 0) c = '?';
            putchar(c >= 32 && c < 127 ? c : (c == 0 ? 0 : '.'));
        }
        printf("\n");
        IOServiceClose(conn);
        return 0;
    }

    // ene <addr> cfg            只读配置表
    if (strcmp(argv[1], "ene") == 0 && argc >= 3 && strcmp(argv[2], "cfg") == 0 && argc >= 4) {
        UInt8 addr = (UInt8)strtoul(argv[3], 0, 0);
        printf("== ENE 配置表 @ 0x%02X（只读）==\n", addr);
        for (int i = 0; i < 16; i++) {
            UInt8 v = 0;
            if (eneRegRead(conn, addr, 0x1C00 + i, &v) == 0) printf("  [%02d] = %3d\n", i, v);
        }
        printf("  zone0 LED 数 = %d\n", eneLedCount(conn, addr));
        IOServiceClose(conn);
        return 0;
    }

    // ene <addr> static <rrggbb> [nled]   直连模式静态颜色
    if (strcmp(argv[1], "ene") == 0 && argc >= 4 && strcmp(argv[2], "static") == 0) {
        UInt8 addr = (UInt8)strtoul(argv[3], 0, 0);
        UInt32 rgb = (UInt32)strtoul(argc >= 5 ? argv[4] : "ff0000", 0, 16);
        int nled = (argc >= 6) ? (int)strtoul(argv[5], 0, 0) : eneLedCount(conn, addr);
        UInt8 r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;
        printf("0x%02X: direct 静态 %d 颗 LED 颜色 #%06X\n", addr, nled, rgb);
        if (eneRegWrite(conn, addr, 0x8020, 0x01) != 0) { printf("写 direct 失败\n"); IOServiceClose(conn); return 3; }
        eneApply(conn, addr);
        for (int i = 0; i < nled; i++) {
            UInt8 c[3] = { r, b, g };   // ENE 内存顺序: R, B, G
            if (eneRegWriteBlock(conn, addr, (UInt16)(0x8100 + i * 3), c, 3) != 0)
                printf("  LED %d 写色失败\n", i);
        }
        eneApply(conn, addr);
        printf("完成。\n");
        IOServiceClose(conn);
        return 0;
    }

    // ene <addr> regs    只读回读 direct 颜色区与模式寄存器（诊断用）
    if (strcmp(argv[1], "ene") == 0 && argc >= 3 && strcmp(argv[2], "regs") == 0 && argc >= 4) {
        UInt8 addr = (UInt8)strtoul(argv[3], 0, 0);
        UInt8 v = 0;
        printf("== ENE 寄存器回读 @ 0x%02X（只读）==\n", addr);
        printf("  Direct(0x8020): "); if (eneRegRead(conn, addr, 0x8020, &v) == 0) printf("0x%02X\n", v); else printf("读失败\n");
        printf("  Mode  (0x8021): "); if (eneRegRead(conn, addr, 0x8021, &v) == 0) printf("0x%02X\n", v); else printf("读失败\n");
        printf("  Apply (0x80A0): "); if (eneRegRead(conn, addr, 0x80A0, &v) == 0) printf("0x%02X\n", v); else printf("读失败\n");
        printf("  Direct 颜色区 0x8100-0x8117 (V2):\n    ");
        for (UInt16 r = 0x8100; r < 0x8118; r++) {
            if (eneRegRead(conn, addr, r, &v) != 0) printf("-- ");
            else printf("%02X ", v);
            if ((r - 0x8100) % 12 == 11) printf("\n    ");
        }
        printf("\n  Effect 颜色区 0x8160-0x8167 (V2):\n    ");
        for (UInt16 r = 0x8160; r < 0x8168; r++) {
            if (eneRegRead(conn, addr, r, &v) != 0) printf("-- ");
            else printf("%02X ", v);
        }
        printf("\n");
        IOServiceClose(conn);
        return 0;
    }

    // ene <addr> off [nled]    关灯（direct + 全黑）
    if (strcmp(argv[1], "ene") == 0 && argc >= 3 && strcmp(argv[2], "off") == 0) {
        UInt8 addr = (UInt8)strtoul(argv[3], 0, 0);
        int nled = (argc >= 5) ? (int)strtoul(argv[4], 0, 0) : eneLedCount(conn, addr);
        printf("0x%02X: 关灯（direct + %d 颗全黑）\n", addr, nled);
        int rc1 = eneRegWrite(conn, addr, 0x8020, 0x01);
        printf("  写 direct rc=%d\n", rc1);
        eneApply(conn, addr);
        for (int i = 0; i < nled; i++) {
            UInt8 c[3] = { 0, 0, 0 };
            int rc = eneRegWriteBlock(conn, addr, (UInt16)(0x8100 + i * 3), c, 3);
            if (rc != 0) printf("  LED %d 写黑失败 rc=%d\n", i, rc);
        }
        eneApply(conn, addr);
        printf("完成。\n");
        IOServiceClose(conn);
        return 0;
    }

    // ene <addr> mode <mode> [speed dir]    回内部灯效模式
    if (strcmp(argv[1], "ene") == 0 && argc >= 4 && strcmp(argv[2], "mode") == 0) {
        UInt8 addr = (UInt8)strtoul(argv[3], 0, 0);
        UInt8 mode = (UInt8)strtoul(argv[4], 0, 0);
        UInt8 speed = (argc >= 5) ? (UInt8)strtoul(argv[5], 0, 0) : 0x80; // 观测值 0x80? 先默认
        UInt8 dir   = (argc >= 6) ? (UInt8)strtoul(argv[6], 0, 0) : 0;
        printf("0x%02X: 退出 direct, mode=%d speed=0x%02X dir=%d\n", addr, mode, speed, dir);
        eneRegWrite(conn, addr, 0x8020, 0x00);   // 关 direct
        eneApply(conn, addr);
        eneRegWrite(conn, addr, 0x8021, mode);
        eneRegWrite(conn, addr, 0x8022, speed);
        eneRegWrite(conn, addr, 0x8023, dir);
        eneApply(conn, addr);
        printf("完成。\n");
        IOServiceClose(conn);
        return 0;
    }

    if (strcmp(argv[1], "probe") == 0) {
        printf("SMBus 全总线探测 (0x03-0x77)...\n");
        for (UInt64 a = 0x03; a <= 0x77; a++) {
            UInt64 out = 0;
            UInt32 ocnt = 1;
            kern_return_t kr = IOConnectCallScalarMethod(conn, kUCProbe, &a, 1, &out, &ocnt);
            if (kr == KERN_SUCCESS && out == 1) {
                printf("  ACK @ 0x%02llX\n", a);
                fflush(stdout);
            }
        }
        printf("探测完成。\n");
    } else if ((strcmp(argv[1], "read") == 0 || strcmp(argv[1], "word") == 0) && argc >= 4) {
        UInt64 in[2] = { strtoul(argv[2], 0, 0), strtoul(argv[3], 0, 0) };
        UInt64 out = 0; UInt32 ocnt = 1;
        kern_return_t kr = IOConnectCallScalarMethod(conn, strcmp(argv[1], "read") == 0 ? kUCReadByte : kUCReadWord, in, 2, &out, &ocnt);
        if (kr != KERN_SUCCESS) { printf("调用失败 0x%x\n", kr); }
        else if ((SInt64)out < 0) { printf("读失败: -0x%llx\n", -(SInt64)out); }
        else printf("0x%02llX:0x%02llX = 0x%02llX\n", in[0], in[1], out);
    } else if (strcmp(argv[1], "write") == 0 && argc >= 5) {
        UInt64 in[3] = { strtoul(argv[2], 0, 0), strtoul(argv[3], 0, 0), strtoul(argv[4], 0, 0) };
        kern_return_t kr = IOConnectCallScalarMethod(conn, kUCWriteByte, in, 3, NULL, NULL);
        printf(kr == KERN_SUCCESS ? "写入 OK\n" : "写入失败 0x%x\n", kr);
    } else if (strcmp(argv[1], "block") == 0 && argc >= 4) {
        // 与内核 SMBusBlockIn/SMBusBlockOut 布局一致（packed: UInt32 头 + 32B 数据）
#pragma pack(push, 4)
        struct { UInt32 addr, cmd, len; UInt8 data[32]; } si;
#pragma pack(pop)
        memset(&si, 0, sizeof(si));
        si.addr = (UInt32)strtoul(argv[2], 0, 0);
        si.cmd  = (UInt32)strtoul(argv[3], 0, 0);
        si.len  = 32;
#pragma pack(push, 4)
        struct { UInt32 status, len; UInt8 data[32]; } so;
#pragma pack(pop)
        memset(&so, 0, sizeof(so));
        size_t isz = sizeof(si), osz = sizeof(so);
        kern_return_t kr = IOConnectCallStructMethod(conn, kUCReadBlock, &si, isz, &so, &osz);
        if (kr != KERN_SUCCESS) { printf("调用失败 0x%x\n", kr); }
        else if (so.status != 0) { printf("读失败: -0x%x\n", so.status); }
        else {
            printf("0x%02X:0x%02X [%u] = ", si.addr, si.cmd, so.len);
            for (UInt32 i = 0; i < so.len && i < 32; i++) printf("%02X ", so.data[i]);
            printf("\n");
        }
    } else if (strcmp(argv[1], "dump") == 0 && argc >= 3) {
        UInt8 addr = (UInt8)strtoul(argv[2], 0, 0);
        printf("只读导出 0x%02X 寄存器 0x00-0x7F:\n", addr);
        for (UInt16 r = 0; r <= 0x7F; r++) {
            UInt64 in[2] = { addr, r };
            UInt64 out = 0; UInt32 ocnt = 1;
            kern_return_t kr = IOConnectCallScalarMethod(conn, kUCReadByte, in, 2, &out, &ocnt);
            if (kr == KERN_SUCCESS && (SInt64)out >= 0) {
                printf("  0x%02X = 0x%02llX\n", r, out);
                fflush(stdout);
            }
        }
    }
    IOServiceClose(conn);
    return 0;
}
