/*
 * smb_sim.c — Intel PCH SMBus 控制器模拟器 + 内核事务逻辑对拍测试
 *
 * 模拟器实现 IO 端口寄存器模型（HSTSTS / HSTCNT / HSTCMD / HSTADD / HSTDATx / BLKDAT / AUXCTL），
 * 行为参照 Intel ICH5..ADL datasheet + Linux i2c-i801.c：
 *  - 写 HSTCNT(START) → 硬件执行事务 → 置 INTR 或错误位（NACK→DEV_ERR）
 *  - BLKDAT 窗口自动递增
 *  - I2C block read：HSTADD=addr|1，逐字节读出，LAST_BYTE 语义
 *  - SMBus block write：HSTDAT0=len，逐字节写数据
 *
 * 设备模型：
 *  - 0x50 DDR4 SPD EEPROM：byte0=0x23，支持 byte/word/i2c-block 读，写忽略
 *  - 0x77 NACK 器件（用于验证错误路径）
 * 总线上的真实器件集合与探针期望值在 main() 断言。
 */
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
typedef uint8_t  UInt8;
typedef uint32_t UInt32;
typedef int32_t  IOReturn;

#define kIOReturnSuccess         0
#define kIOReturnError           0xe00002bc
#define kIOReturnBusy            0xe00002c8
#define kIOReturnTimeout         0xe00002c2
#define kIOReturnNotResponding   0xe00002d9

// ---------------- 与内核相同的常量（复制自 AuraSMBus.cpp v6） ----------------
enum {
    kSMBusQuick        = 0x00,
    kSMBusByte         = 0x04,
    kSMBusByteData     = 0x08,
    kSMBusWordData     = 0x0C,
    kSMBusProcCall     = 0x10,
    kSMBusBlockWrite   = 0x14,
    kSMBusI2CReadBlock = 0x18,
    kSMBusBlockProc    = 0x1C,
};
#define SMB_CNT_START     0x40
#define SMB_CNT_LAST_BYTE 0x20
#define SMB_CNT_KILL      0x02
#define SMB_STS_BYTE_DONE 0x80
#define SMB_STS_INUSE     0x40
#define SMB_STS_ALERT     0x20
#define SMB_STS_FAILED    0x10
#define SMB_STS_BUS_ERR   0x08
#define SMB_STS_DEV_ERR   0x04
#define SMB_STS_INTR      0x02
#define SMB_STS_BUSY      0x01
#define SMB_STS_FLAGS     0x7E
#define SMB_STS_ERRORS    0x1C
#define SMB_HSTSTS   0
#define SMB_HSTCNT   2
#define SMB_HSTCMD   3
#define SMB_HSTADD   4
#define SMB_HSTDAT0  5
#define SMB_HSTDAT1  6
#define SMB_BLKDAT   7
#define SMB_AUXSTS   12
#define SMB_AUXCTL   13

// ---------------- 模拟器状态 ----------------
static UInt8  REG[16];
static int    blkdatIdx;           // BLKDAT 窗口指针
static UInt8  curSrcBase;          // 当前 I2C 块读的起始数据
static UInt8  spd[512];            // 0x50 器件 EEPROM
static UInt8  auraRegs[256];       // 0x72 假想 Aura MCU（可读可写）
static int    logOn = 0;
#define ADDR_SPD 0x50
#define ADDR_AURA 0x72
#define ADDR_DEAD 0x77            // 永远 NACK

static void simReset(void) {
    memset(REG, 0, sizeof(REG));
    blkdatIdx = 0;
    spd[0] = 0x23;                              // DDR4 SPD magic
    for (int i = 1; i < 512; i++) spd[i] = (UInt8)(0x23 + (i ^ 0x5A));
    for (int i = 0; i < 256; i++) auraRegs[i] = (UInt8)(i);
}

// 模拟器件 ACK 判定 + 数据源
static int devAck(UInt8 addr7) { return (addr7 == ADDR_SPD || addr7 == ADDR_AURA); }

// 执行事务（由写 HSTCNT START 触发）
static void simExecute(void) {
    UInt8 cnt   = REG[SMB_HSTCNT];
    UInt8 proto = (UInt8)(cnt & 0x1C);           // SMB_CMD bits[4:2]
    UInt8 addr7 = (UInt8)(REG[SMB_HSTADD] >> 1);
    int   isRead = REG[SMB_HSTADD] & 1;
    UInt8 cmd   = REG[SMB_HSTCMD];

    if (logOn) printf("    [HW] proto=0x%02X addr=0x%02X rw=%d cmd=0x%02X\n", proto, addr7, isRead, cmd);

    if (!devAck(addr7)) { REG[SMB_HSTSTS] |= SMB_STS_DEV_ERR; return; }   // NACK

    if (proto == kSMBusQuick) {
        REG[SMB_HSTSTS] |= SMB_STS_INTR;
    } else if (proto == kSMBusBlockWrite) {
        blkdatIdx = 0;                           // 写窗口从 0 开始
        REG[SMB_HSTSTS] |= SMB_STS_INTR;
    } else if (proto == kSMBusByteData) {
        if (isRead) {
            REG[SMB_HSTDAT0] = (addr7 == ADDR_SPD) ? spd[cmd] : auraRegs[cmd];
            REG[SMB_HSTDAT1] = 0;
        } else {
            if (addr7 == ADDR_AURA) auraRegs[cmd] = REG[SMB_HSTDAT0];
            // SPD 写忽略
        }
        REG[SMB_HSTSTS] |= SMB_STS_INTR;
    } else if (proto == kSMBusWordData) {
        if (isRead) {
            REG[SMB_HSTDAT0] = (addr7 == ADDR_SPD) ? spd[cmd] : auraRegs[cmd];
            REG[SMB_HSTDAT1] = (addr7 == ADDR_SPD) ? spd[(cmd + 1) & 0xFF] : auraRegs[(UInt8)(cmd + 1)];
        }
        REG[SMB_HSTSTS] |= SMB_STS_INTR;
    } else if (proto == kSMBusI2CReadBlock) {
        // 逐字节：软件每轮写 START，硬件每轮从器件当前偏移出 1 字节
        UInt8 src = (addr7 == ADDR_SPD) ? spd[cmd] : auraRegs[cmd];
        curSrcBase = src;                        // 记录起始值，BLKDAT 读窗口递增
        REG[SMB_HSTSTS] |= SMB_STS_INTR;
    } else {
        REG[SMB_HSTSTS] |= SMB_STS_FAILED;       // 不支持的协议
    }
}

// 模拟 IO 端口访问（与内核 r8/w8 对接）
static UInt8 simR8(UInt32 off) {
    if (off == SMB_BLKDAT) {
        UInt8 v = (UInt8)(curSrcBase + blkdatIdx);   // sequential read：自动递增
        if (logOn) printf("    [HW] BLKDAT[%d] -> %02X\n", blkdatIdx, v);
        blkdatIdx++;
        return v;
    }
    return REG[off];
}
static void simW8(UInt32 off, UInt8 v) {
    if (off == SMB_HSTSTS) { REG[off] &= (UInt8)~v & 0x7E; return; }      // RW1C
    if (off == SMB_BLKDAT) {
        if (logOn) printf("    [HW] BLKDAT[%d] <- %02X\n", blkdatIdx, v);
        REG[off] = v; blkdatIdx++;
        return;
    }
    REG[off] = v;
    if (off == SMB_HSTCNT && (v & SMB_CNT_START)) {
        REG[SMB_HSTSTS] |= SMB_STS_BUSY;
        REG[SMB_HSTSTS] &= (UInt8)~SMB_STS_INTR;
        simExecute();
        REG[SMB_HSTSTS] &= (UInt8)~SMB_STS_BUSY;
    }
}

// ---------------- 内核事务逻辑（逐字复制自 v6 runTransaction / i2cReadBlock） ----------------
static bool waitHostIdle(void) {
    for (int i = 0; i < 20000; i++) { if ((simR8(SMB_HSTSTS) & SMB_STS_BUSY) == 0) return true; }
    return false;
}
static bool waitDone(void) {
    for (int i = 0; i < 60000; i++) {
        UInt8 sts = simR8(SMB_HSTSTS);
        if (sts & (SMB_STS_INTR | SMB_STS_ERRORS)) return true;
    }
    return false;
}
static IOReturn runTransaction(UInt8 protocol, UInt8 addr7, UInt8 cmd,
                               UInt8 *in, UInt32 inLen, UInt8 *out, UInt32 *outLen) {
    IOReturn ret = kIOReturnError;
    if (!waitHostIdle()) return kIOReturnBusy;
    simW8(SMB_HSTSTS, SMB_STS_FLAGS);
    {
        UInt8 rwBit = (out != NULL) ? 1 : 0;
        simW8(SMB_HSTADD, (UInt8)((addr7 << 1) | rwBit));
        simW8(SMB_HSTCMD, cmd);
        if (protocol == kSMBusBlockWrite && in && inLen > 0) {
            simW8(SMB_HSTDAT0, (UInt8)inLen);
            for (UInt32 i = 0; i < inLen && i < 32; i++) simW8(SMB_BLKDAT, in[i]);
        } else if (in && inLen >= 1) {
            simW8(SMB_HSTDAT0, in[0]);
            if (inLen >= 2) simW8(SMB_HSTDAT1, in[1]);
        }
        simW8(SMB_HSTCNT, (UInt8)(SMB_CNT_START | protocol));
        if (!waitDone()) {
            simW8(SMB_HSTCNT, SMB_CNT_KILL);
            simW8(SMB_HSTSTS, SMB_STS_FLAGS);
            return kIOReturnTimeout;
        }
        {
            UInt8 sts = simR8(SMB_HSTSTS);
            if (sts & SMB_STS_ERRORS) ret = kIOReturnNotResponding;
            else {
                ret = kIOReturnSuccess;
                if (out && outLen) {
                    if (protocol == kSMBusWordData) {
                        out[0] = simR8(SMB_HSTDAT0);
                        if (*outLen > 1) out[1] = simR8(SMB_HSTDAT1);
                        *outLen = 2;
                    } else {
                        out[0] = simR8(SMB_HSTDAT0);
                        *outLen = 1;
                    }
                }
            }
            simW8(SMB_HSTSTS, SMB_STS_FLAGS);
        }
    }
    return ret;
}
static IOReturn kI2cReadBlock(UInt8 addr7, UInt8 cmd, UInt8 *out, UInt32 want, UInt32 *got) {
    if (want > 32) want = 32;
    if (want == 0) { if (got) *got = 0; return kIOReturnSuccess; }
    IOReturn ret = kIOReturnSuccess; UInt32 done = 0;
    do {
        if (!waitHostIdle()) { ret = kIOReturnBusy; break; }
        simW8(SMB_HSTSTS, SMB_STS_FLAGS);
        simW8(SMB_HSTADD, (UInt8)((addr7 << 1) | 1));
        simW8(SMB_HSTCMD, cmd);
        for (UInt32 i = 0; i < want; i++) {
            UInt8 smbcmd = kSMBusI2CReadBlock;
            if (i == want - 1) smbcmd |= SMB_CNT_LAST_BYTE;
            simW8(SMB_HSTCNT, (UInt8)(SMB_CNT_START | smbcmd));
            if (!waitDone()) { simW8(SMB_HSTCNT, SMB_CNT_KILL); ret = kIOReturnTimeout; break; }
            UInt8 sts = simR8(SMB_HSTSTS);
            if (sts & SMB_STS_ERRORS) { ret = kIOReturnNotResponding; break; }
            out[i] = simR8(SMB_BLKDAT);
            simW8(SMB_HSTSTS, SMB_STS_FLAGS);
            done++;
        }
    } while (0);
    if (got) *got = (ret == kIOReturnSuccess) ? done : 0;
    return ret;
}

// ---------------- 测试驱动 ----------------
static int pass = 0, fail = 0;
#define CHECK(desc, cond) do { if (cond) { pass++; printf("  PASS  %s\n", desc); } else { fail++; printf("  FAIL  %s\n", desc); } } while (0)

int main(void) {
    UInt8 buf[40]; UInt32 n; IOReturn r;

    printf("== 模拟测试 1：Quick probe（全总线扫描语义）==\n");
    simReset();
    int ackCount = 0;
    for (UInt8 a = 0x03; a <= 0x77; a++) {
        r = runTransaction(kSMBusQuick, a, 0, NULL, 0, NULL, NULL);
        if (r == kIOReturnSuccess) ackCount++;
    }
    CHECK("全总线扫描 ACK 数 = 2（仅 0x50 SPD + 0x72 Aura）", ackCount == 2);
    r = runTransaction(kSMBusQuick, ADDR_DEAD, 0, NULL, 0, NULL, NULL);
    CHECK("空地址 0x77 探测返回 NotResponding(NACK)", r == kIOReturnNotResponding);
    r = runTransaction(kSMBusQuick, ADDR_SPD, 0, NULL, 0, NULL, NULL);
    CHECK("SPD 0x50 探测成功", r == kIOReturnSuccess);

    printf("== 模拟测试 2：readByte（SPD magic）==\n");
    simReset();
    n = 1;
    r = runTransaction(kSMBusByteData, ADDR_SPD, 0x00, NULL, 0, buf, &n);
    CHECK("读 SPD[0] 成功且 = 0x23 (DDR4 magic)", r == kIOReturnSuccess && buf[0] == 0x23);
    n = 1;
    r = runTransaction(kSMBusByteData, ADDR_SPD, 0x10, NULL, 0, buf, &n);
    CHECK("读 SPD[0x10] 数据正确", r == kIOReturnSuccess && buf[0] == (UInt8)(0x23 + (0x10 ^ 0x5A)));
    n = 1;
    r = runTransaction(kSMBusByteData, ADDR_DEAD, 0x00, NULL, 0, buf, &n);
    CHECK("读空地址返回 NACK", r == kIOReturnNotResponding);

    printf("== 模拟测试 3：writeByte → readByte 回读（Aura MCU 模型）==\n");
    simReset();
    { UInt8 v = 0x5A; r = runTransaction(kSMBusByteData, ADDR_AURA, 0x80, &v, 1, NULL, NULL); }
    CHECK("写 Aura 0x80=0x5A 成功", r == kIOReturnSuccess);
    n = 1;
    r = runTransaction(kSMBusByteData, ADDR_AURA, 0x80, NULL, 0, buf, &n);
    CHECK("回读 0x80 = 0x5A", r == kIOReturnSuccess && buf[0] == 0x5A);

    printf("== 模拟测试 4：readWord ==\n");
    simReset();
    n = 2;
    r = runTransaction(kSMBusWordData, ADDR_SPD, 0x07, NULL, 0, buf, &n);
    CHECK("读 word[0x07..0x08] 两字节正确",
          r == kIOReturnSuccess && n == 2 &&
          buf[0] == (UInt8)(0x23 + (0x07 ^ 0x5A)) && buf[1] == (UInt8)(0x23 + (0x08 ^ 0x5A)));

    printf("== 模拟测试 5：i2cReadBlock（SPD 32 字节 dump 语义）==\n");
    simReset();
    memset(buf, 0xEE, sizeof(buf));
    n = 32;
    r = kI2cReadBlock(ADDR_SPD, 0x00, buf, 32, &n);
    int ok = (r == kIOReturnSuccess && n == 32);
    for (UInt32 i = 0; ok && i < 32; i++)
        if (buf[i] != (UInt8)((spd[0] + i) & 0xFF)) ok = 0;
    CHECK("I2C 块读 32 字节，逐字节递增正确", ok);
    CHECK("返回长度 got=32", n == 32);

    printf("== 模拟测试 6：状态清除 / 连续事务 ==\n");
    simReset();
    r = runTransaction(kSMBusQuick, ADDR_DEAD, 0, NULL, 0, NULL, NULL);   // 制造 NACK
    r = runTransaction(kSMBusQuick, ADDR_SPD, 0, NULL, 0, NULL, NULL);    // 紧接着正常事务
    CHECK("NACK 后状态已清除，下一事务成功", r == kIOReturnSuccess);
    r = runTransaction(kSMBusQuick, ADDR_SPD, 0, NULL, 0, NULL, NULL);
    CHECK("连续第三次事务成功", r == kIOReturnSuccess);

    printf("\n结果: %d 通过, %d 失败\n", pass, fail);
    return fail ? 1 : 0;
}
