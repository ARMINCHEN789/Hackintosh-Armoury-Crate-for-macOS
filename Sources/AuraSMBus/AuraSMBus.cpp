/*
 * AuraSMBus.kext — Intel PCH SMBus 控制器内核驱动 + UserClient
 * 适配 PCH SMBus PCI ID：
 *   300 系 9DA3 / A323 · 400 系 06A3 · 500 系 43A3(桌面) / A0A3(移动)
 *   600 系 7AA3 · 700 系 7A23 · 800 系 7F23
 *
 * 用途：让用户态工具访问 SMBus 总线（扫描器件、读写寄存器），
 *       目标是控制内存条 RGB（ASUS Aura DRAM 通道）。
 * 安全：只提供总线原语，不自动写任何器件；SPD (0x50-0x57) 由调用方避免写入。
 *
 * 总线层 v6：改用 IO 端口（BAR4，Linux i2c-i801 同款布局，20+ 年真机验证）：
 *   +0  HSTSTS   +2 HSTCNT   +3 HSTCMD   +4 HSTADD
 *   +5  HSTDAT0  +6 HSTDAT1  +7 SMBBLKDAT(自动递增窗口)
 *   +12 SMBAUXSTS +13 SMBAUXCTL  +0x40 SMBHSTCFG
 * HSTCNT = START(0x40) | SMB_CMD(bits[4:2])，协议编码对齐 Linux i2c-i801.c：
 *   quick=0x00 byte=0x04 byte-data=0x08 word-data=0x0C proc-call=0x10
 *   block-data=0x14 i2c-block-data=0x18 block-proc-call=0x1C
 * HSTSTS: [7]=BYTE_DONE [6]=INUSE [5]=SMBALERT [4]=FAILED [3]=BUS_ERR
 *         [2]=DEV_ERR [1]=INTR(DONE) [0]=HOST_BUSY（RW1C：写 1 清除 1..6）
 */

#include <IOKit/IOLib.h>
#include <IOKit/IOService.h>
#include <IOKit/IOUserClient.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <mach/kmod.h>

// kmutil / OC 内核集合注入要求 kext 二进制自带 kmod_info 符号，
// 字段格式必须与 Xcode MODULE_START/STOP 生成的一致（id=-1U, reference_count=-1）
extern "C" kern_return_t AuraSMBus_module_start(struct kmod_info *ki, void *data);
extern "C" kern_return_t AuraSMBus_module_stop(struct kmod_info *ki, void *data);

kern_return_t AuraSMBus_module_start(struct kmod_info *ki, void *data) {
    IOLog("AuraSMBus: module start\n");
    return KERN_SUCCESS;
}

kern_return_t AuraSMBus_module_stop(struct kmod_info *ki, void *data) {
    IOLog("AuraSMBus: module stop\n");
    return KERN_SUCCESS;
}

extern "C" __attribute__((used)) kmod_info_t kmod_info = {
    /* next            */ NULL,
    /* info_version    */ 1,
    /* id              */ -1U,
    /* name            */ "com.vk.AuraSMBus",
    /* version         */ "1",
    /* reference_count */ -1,
    /* reference_list  */ NULL,
    /* address         */ 0,
    /* size            */ 0,
    /* hdr_size        */ 0,
    /* start           */ &AuraSMBus_module_start,
    /* stop            */ &AuraSMBus_module_stop,
};

#define LOG_PREF "AuraSMBus: "

// SMBus 协议编码（写入 HSTCNT，与 START 位 OR），对齐 Linux i2c-i801.c 真机常量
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

// HSTCNT 控制位
#define SMB_CNT_START     0x40
#define SMB_CNT_LAST_BYTE 0x20
#define SMB_CNT_KILL      0x02
// HSTSTS 状态位
#define SMB_STS_BYTE_DONE 0x80
#define SMB_STS_INUSE     0x40
#define SMB_STS_ALERT     0x20
#define SMB_STS_FAILED    0x10
#define SMB_STS_BUS_ERR   0x08
#define SMB_STS_DEV_ERR   0x04
#define SMB_STS_INTR      0x02
#define SMB_STS_BUSY      0x01
#define SMB_STS_FLAGS     0x7E      // RW1C 清除位（1..6）
#define SMB_STS_ERRORS    0x1C      // FAILED|BUS_ERR|DEV_ERR

// IO 端口偏移（BAR4）
#define SMB_HSTSTS   0
#define SMB_HSTCNT   2
#define SMB_HSTCMD   3
#define SMB_HSTADD   4
#define SMB_HSTDAT0  5
#define SMB_HSTDAT1  6
#define SMB_BLKDAT   7
#define SMB_AUXSTS   12
#define SMB_AUXCTL   13
#define SMB_HSTCFG   0x40
#define SMB_AUXCTL_E32B 0x02

// external method 编号
enum {
    kUCProbe      = 0,   // (addr) -> 0 存在 / 非0 错误
    kUCReadByte   = 1,   // (addr, cmd) -> value
    kUCWriteByte  = 2,   // (addr, cmd, val) -> status
    kUCReadBlock  = 3,   // struct in {addr,cmd,len} -> struct out {status,len,data}
    kUCWriteBlock = 4,   // struct in {addr,cmd,len,data} -> status
    kUCReadWord   = 5,   // (addr, cmd) -> value
    kUCWriteWord  = 6,   // (addr, cmd, val) -> status
    kUCCount      = 7,
};

#pragma pack(push, 1)
struct SMBusBlockIn {
    UInt32 addr;
    UInt32 cmd;
    UInt32 len;            // <= 32
    UInt8  data[32];
};
struct SMBusBlockOut {
    IOReturn status;
    UInt32   len;
    UInt8    data[32];
};
#pragma pack(pop)

class com_vk_AuraSMBusDriver;

// ---------------------------------------------------------------------------
// UserClient
// ---------------------------------------------------------------------------
class com_vk_AuraSMBusUC : public IOUserClient {
    OSDeclareDefaultStructors(com_vk_AuraSMBusUC)
    typedef IOUserClient super;

private:
    task_t                  ownerTask;
    com_vk_AuraSMBusDriver *drv;

public:
    virtual bool initWithTask(task_t owningTask, void *securityToken,
                              UInt32 type, OSDictionary *properties) override;
    virtual void free(void) override;
    virtual bool handleOpen(IOService *forClient, IOOptionBits options, void *arg) override;
    virtual IOReturn clientClose(void) override;
    void setDriver(com_vk_AuraSMBusDriver *d) { drv = d; }

    static IOReturn extProbe(OSObject *target, void *ref, IOExternalMethodArguments *args);
    static IOReturn extReadByte(OSObject *target, void *ref, IOExternalMethodArguments *args);
    static IOReturn extWriteByte(OSObject *target, void *ref, IOExternalMethodArguments *args);
    static IOReturn extReadBlock(OSObject *target, void *ref, IOExternalMethodArguments *args);
    static IOReturn extWriteBlock(OSObject *target, void *ref, IOExternalMethodArguments *args);
    static IOReturn extReadWord(OSObject *target, void *ref, IOExternalMethodArguments *args);
    static IOReturn extWriteWord(OSObject *target, void *ref, IOExternalMethodArguments *args);

    virtual IOReturn externalMethod(uint32_t selector,
                                    IOExternalMethodArguments *arguments,
                                    IOExternalMethodDispatch *dispatch,
                                    OSObject *target, void *reference) override;
};

// ---------------------------------------------------------------------------
// Driver
// ---------------------------------------------------------------------------
class com_vk_AuraSMBusDriver : public IOService {
    OSDeclareDefaultStructors(com_vk_AuraSMBusDriver)
    typedef IOService super;

private:
    IOPCIDevice *pci;
    IOMemoryMap *ioMap;     // BAR4 IO 端口映射
    IOLock *lock;

    UInt8  r8(UInt32 off);
    void   w8(UInt32 off, UInt8 v);
    bool   waitHostIdle(void);
    IOReturn runTransaction(UInt8 protocol, UInt8 addr7, UInt8 cmd,
                            UInt8 *in, UInt32 inLen, UInt8 *out, UInt32 *outLen);
    bool   waitDone(void);  // 单次事务完成（INTR 或错误）

public:
    virtual bool start(IOService *provider) override;
    virtual void stop(IOService *provider) override;
    virtual IOService *probe(IOService *provider, SInt32 *score) override;
    virtual IOReturn newUserClient(task_t owningTask, void *securityID,
                                   UInt32 type, IOUserClient **handler) override;

    IOReturn probeAddr(UInt8 addr7);
    IOReturn readByte(UInt8 addr7, UInt8 cmd, UInt8 *out);
    IOReturn writeByte(UInt8 addr7, UInt8 cmd, UInt8 val);
    IOReturn readWord(UInt8 addr7, UInt8 cmd, UInt16 *out);
    IOReturn writeWord(UInt8 addr7, UInt8 cmd, UInt16 val);
    IOReturn i2cReadBlock(UInt8 addr7, UInt8 cmd, UInt8 *out, UInt32 want, UInt32 *got);
    IOReturn blockWrite(UInt8 addr7, UInt8 cmd, const UInt8 *data, UInt32 len);
};

OSDefineMetaClassAndStructors(com_vk_AuraSMBusDriver, IOService)
OSDefineMetaClassAndStructors(com_vk_AuraSMBusUC, IOUserClient)

// --------------------------- Driver ---------------------------

UInt8 com_vk_AuraSMBusDriver::r8(UInt32 off) { return pci->ioRead8((UInt16)off, ioMap); }
void  com_vk_AuraSMBusDriver::w8(UInt32 off, UInt8 v) { pci->ioWrite8((UInt16)off, v, ioMap); }

IOService *com_vk_AuraSMBusDriver::probe(IOService *provider, SInt32 *score) {
    IOLog(LOG_PREF "probe() called, provider=%s\n", provider->getName());
    return super::probe(provider, score);
}

bool com_vk_AuraSMBusDriver::start(IOService *provider) {
    IOLog(LOG_PREF "start() entered\n");
    if (!super::start(provider)) { IOLog(LOG_PREF "super::start failed\n"); return false; }
    pci = OSDynamicCast(IOPCIDevice, provider);
    if (!pci) { IOLog(LOG_PREF "provider is not IOPCIDevice\n"); return false; }

    pci->retain();
    pci->setIOEnable(true);
    pci->setMemoryEnable(true);
    IOSleep(10);

    // IO 端口走 BAR4（cfg 0x20）；布局同 Linux i2c-i801
    ioMap = pci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress4);
    if (!ioMap) {
        IOLog(LOG_PREF "failed to map BAR4 IO ports\n");
        pci->release();
        pci = NULL;
        return false;
    }
    {
        UInt8 hststs = r8(SMB_HSTSTS);
        UInt8 hstcfg = r8(SMB_HSTCFG);
        IOLog(LOG_PREF "IO ports mapped len %llu HSTSTS=%02X HSTCFG=%02X\n",
              (unsigned long long)ioMap->getLength(), hststs, hstcfg);
        if (!(hstcfg & 0x01))
            IOLog(LOG_PREF "warning: HSTCFG HST_EN bit clear — host controller may be disabled\n");
    }

    lock = IOLockAlloc();
    registerService();
    return true;
}

void com_vk_AuraSMBusDriver::stop(IOService *provider) {
    if (lock) { IOLockFree(lock); lock = NULL; }
    if (ioMap) { ioMap->release(); ioMap = NULL; }
    if (pci) { pci->setMemoryEnable(false); pci->setIOEnable(false); pci->release(); pci = NULL; }
    IOLog(LOG_PREF "stopped\n");
    super::stop(provider);
}

IOReturn com_vk_AuraSMBusDriver::newUserClient(task_t owningTask, void *securityID,
                                               UInt32 type, IOUserClient **handler) {
    IOReturn ret = kIOReturnError;
    com_vk_AuraSMBusUC *uc = new com_vk_AuraSMBusUC;
    if (uc) {
        if (uc->initWithTask(owningTask, NULL, type, NULL) &&
            uc->attach(this) &&
            uc->start(this)) {
            uc->setDriver(this);
            *handler = uc;
            ret = kIOReturnSuccess;
        } else {
            uc->release();
        }
    }
    return ret;
}

bool com_vk_AuraSMBusDriver::waitHostIdle(void) {
    for (int i = 0; i < 20000; i++) {
        if ((r8(SMB_HSTSTS) & SMB_STS_BUSY) == 0) return true;
        IODelay(10);
    }
    return false;
}

bool com_vk_AuraSMBusDriver::waitDone(void) {
    for (int i = 0; i < 60000; i++) {
        UInt8 sts = r8(SMB_HSTSTS);
        if (sts & (SMB_STS_INTR | SMB_STS_ERRORS)) return true;
        IODelay(5);
    }
    return false;
}

IOReturn com_vk_AuraSMBusDriver::runTransaction(UInt8 protocol, UInt8 addr7, UInt8 cmd,
                                                UInt8 *in, UInt32 inLen,
                                                UInt8 *out, UInt32 *outLen) {
    IOReturn ret = kIOReturnError;
    IOLockLock(lock);

    if (!waitHostIdle()) { ret = kIOReturnBusy; goto out; }

    // 清状态位（RW1C）
    w8(SMB_HSTSTS, SMB_STS_FLAGS);
    IODelay(5);

    {
        UInt8 rwBit = (out != NULL) ? 1 : 0;
        w8(SMB_HSTADD, (UInt8)((addr7 << 1) | rwBit));
        w8(SMB_HSTCMD, cmd);

        if (protocol == kSMBusBlockWrite && in && inLen > 0) {
            w8(SMB_HSTDAT0, (UInt8)inLen);             // 块长度在 HSTDAT0
            for (UInt32 i = 0; i < inLen && i < 32; i++)
                w8(SMB_BLKDAT, in[i]);                 // BLKDAT 自动递增窗口
        } else if (in && inLen >= 1) {
            w8(SMB_HSTDAT0, in[0]);
            if (inLen >= 2) w8(SMB_HSTDAT1, in[1]);
        }

        w8(SMB_HSTCNT, (UInt8)(SMB_CNT_START | protocol));

        if (!waitDone()) {
            w8(SMB_HSTCNT, SMB_CNT_KILL);              // 强制终止当前事务
            IODelay(20);
            w8(SMB_HSTSTS, SMB_STS_FLAGS);
            ret = kIOReturnTimeout;
            goto out;
        }

        {
            UInt8 sts = r8(SMB_HSTSTS);
            if (sts & SMB_STS_ERRORS) {
                ret = kIOReturnNotResponding;          // NACK / 总线错误
            } else {
                ret = kIOReturnSuccess;
                if (out && outLen) {
                    if (protocol == kSMBusBlockWrite || protocol == kSMBusI2CReadBlock) {
                        UInt32 n = r8(SMB_HSTDAT0);    // 长度在 HSTDAT0
                        if (n > 32) n = 32;
                        UInt32 want = *outLen;
                        if (n > want) n = want;
                        for (UInt32 i = 0; i < n; i++) out[i] = r8(SMB_BLKDAT);
                        *outLen = n;
                    } else if (protocol == kSMBusWordData) {
                        out[0] = r8(SMB_HSTDAT0);
                        if (*outLen > 1) out[1] = r8(SMB_HSTDAT1);
                        *outLen = 2;
                    } else {
                        out[0] = r8(SMB_HSTDAT0);
                        *outLen = 1;
                    }
                }
            }
            w8(SMB_HSTSTS, SMB_STS_FLAGS);
        }
    }

out:
    IOLockUnlock(lock);
    return ret;
}

IOReturn com_vk_AuraSMBusDriver::probeAddr(UInt8 addr7) {
    return runTransaction(kSMBusQuick, addr7, 0, NULL, 0, NULL, NULL);
}

IOReturn com_vk_AuraSMBusDriver::readByte(UInt8 addr7, UInt8 cmd, UInt8 *out) {
    UInt32 n = 1;
    return runTransaction(kSMBusByteData, addr7, cmd, NULL, 0, out, &n);
}

IOReturn com_vk_AuraSMBusDriver::writeByte(UInt8 addr7, UInt8 cmd, UInt8 val) {
    UInt8 d = val;
    return runTransaction(kSMBusByteData, addr7, cmd, &d, 1, NULL, NULL);
}

IOReturn com_vk_AuraSMBusDriver::readWord(UInt8 addr7, UInt8 cmd, UInt16 *out) {
    UInt8 b[2] = {0, 0};
    UInt32 n = 2;
    IOReturn r = runTransaction(kSMBusWordData, addr7, cmd, NULL, 0, b, &n);
    if (r == kIOReturnSuccess) *out = (UInt16)(b[0] | (b[1] << 8));
    return r;
}

IOReturn com_vk_AuraSMBusDriver::writeWord(UInt8 addr7, UInt8 cmd, UInt16 val) {
    UInt8 d[2] = { (UInt8)(val & 0xFF), (UInt8)(val >> 8) };
    return runTransaction(kSMBusWordData, addr7, cmd, d, 2, NULL, NULL);
}

IOReturn com_vk_AuraSMBusDriver::i2cReadBlock(UInt8 addr7, UInt8 cmd, UInt8 *out, UInt32 want, UInt32 *got) {
    if (want > 32) want = 32;
    if (want == 0) { if (got) *got = 0; return kIOReturnSuccess; }

    IOLockLock(lock);
    IOReturn ret = kIOReturnSuccess;
    UInt32 done = 0;

    do {
        if (!waitHostIdle()) { ret = kIOReturnBusy; break; }
        w8(SMB_HSTSTS, SMB_STS_FLAGS);
        IODelay(5);

        w8(SMB_HSTADD, (UInt8)((addr7 << 1) | 1));     // read
        w8(SMB_HSTCMD, cmd);                           // 器件寄存器地址

        for (UInt32 i = 0; i < want; i++) {
            UInt8 smbcmd = kSMBusI2CReadBlock;
            if (i == want - 1) smbcmd |= SMB_CNT_LAST_BYTE;
            w8(SMB_HSTCNT, (UInt8)(SMB_CNT_START | smbcmd));
            if (!waitDone()) {
                w8(SMB_HSTCNT, SMB_CNT_KILL);
                IODelay(20);
                ret = kIOReturnTimeout;
                break;
            }
            UInt8 sts = r8(SMB_HSTSTS);
            if (sts & SMB_STS_ERRORS) { ret = kIOReturnNotResponding; break; }
            out[i] = r8(SMB_BLKDAT);
            w8(SMB_HSTSTS, SMB_STS_FLAGS);
            done++;
        }
    } while (0);

    if (got) *got = (ret == kIOReturnSuccess) ? done : 0;
    IOLockUnlock(lock);
    return ret;
}

IOReturn com_vk_AuraSMBusDriver::blockWrite(UInt8 addr7, UInt8 cmd, const UInt8 *data, UInt32 len) {
    if (len > 32) return kIOReturnInvalid;
    return runTransaction(kSMBusBlockWrite, addr7, cmd, (UInt8 *)data, len, NULL, NULL);
}

// --------------------------- UserClient ---------------------------

bool com_vk_AuraSMBusUC::initWithTask(task_t owningTask, void *securityToken,
                                      UInt32 type, OSDictionary *properties) {
    if (!super::initWithTask(owningTask, securityToken, type, properties)) return false;
    ownerTask = owningTask;
    drv = NULL;   // handleOpen 时由 forClient 绑定
    return true;
}

void com_vk_AuraSMBusUC::free(void) { super::free(); }

bool com_vk_AuraSMBusUC::handleOpen(IOService *forClient, IOOptionBits options, void *arg) {
    drv = OSDynamicCast(com_vk_AuraSMBusDriver, forClient);
    return drv != NULL;
}

IOReturn com_vk_AuraSMBusUC::clientClose(void) {
    if (drv) drv->close(this);
    return kIOReturnSuccess;
}

IOReturn com_vk_AuraSMBusUC::externalMethod(uint32_t selector,
                                            IOExternalMethodArguments *arguments,
                                            IOExternalMethodDispatch *dispatch,
                                            OSObject *target, void *reference) {
    static const IOExternalMethodDispatch methods[kUCCount] = {
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extProbe,      1, 0, 1, 0 },
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extReadByte,   2, 0, 1, 0 },
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extWriteByte,  3, 0, 0, 0 },
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extReadBlock,  0, sizeof(SMBusBlockIn), 0, sizeof(SMBusBlockOut) },
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extWriteBlock, 0, sizeof(SMBusBlockIn), 0, 0 },
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extReadWord,   2, 0, 1, 0 },
        { (IOExternalMethodAction)&com_vk_AuraSMBusUC::extWriteWord,  3, 0, 0, 0 },
    };
    if (selector >= kUCCount) return kIOReturnUnsupported;
    // 关键：target 必须传 this —— 框架会把它原样传给方法函数，
    // 传 NULL 会导致方法里 OSDynamicCast 失败而永远返回 kIOReturnNotReady
    return super::externalMethod(selector, arguments,
                                 (IOExternalMethodDispatch *)&methods[selector],
                                 this, NULL);
}

#define UC(target) (OSDynamicCast(com_vk_AuraSMBusUC, target))
#define DRV(uc) ((uc && uc->drv) ? uc->drv : NULL)

IOReturn com_vk_AuraSMBusUC::extProbe(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    IOReturn r = d->probeAddr((UInt8)(args->scalarInput[0] & 0x7F));
    args->scalarOutput[0] = (r == kIOReturnSuccess) ? 1 : 0;
    return kIOReturnSuccess;
}

IOReturn com_vk_AuraSMBusUC::extReadByte(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    UInt8 v = 0;
    IOReturn r = d->readByte((UInt8)(args->scalarInput[0] & 0x7F),
                             (UInt8)(args->scalarInput[1] & 0xFF), &v);
    args->scalarOutput[0] = (r == kIOReturnSuccess) ? (UInt64)v : (UInt64)(-r);
    return kIOReturnSuccess;
}

IOReturn com_vk_AuraSMBusUC::extWriteByte(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    return d->writeByte((UInt8)(args->scalarInput[0] & 0x7F),
                        (UInt8)(args->scalarInput[1] & 0xFF),
                        (UInt8)(args->scalarInput[2] & 0xFF));
}

IOReturn com_vk_AuraSMBusUC::extReadWord(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    UInt16 v = 0;
    IOReturn r = d->readWord((UInt8)(args->scalarInput[0] & 0x7F),
                             (UInt8)(args->scalarInput[1] & 0xFF), &v);
    args->scalarOutput[0] = (r == kIOReturnSuccess) ? (UInt64)v : (UInt64)(-r);
    return kIOReturnSuccess;
}

IOReturn com_vk_AuraSMBusUC::extWriteWord(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    return d->writeWord((UInt8)(args->scalarInput[0] & 0x7F),
                        (UInt8)(args->scalarInput[1] & 0xFF),
                        (UInt16)(args->scalarInput[2] & 0xFFFF));
}

IOReturn com_vk_AuraSMBusUC::extReadBlock(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    SMBusBlockIn in;
    memset(&in, 0, sizeof(in));
    {
        UInt32 n = args->structureInputSize < sizeof(in) ? args->structureInputSize : sizeof(in);
        memcpy(&in, args->structureInput, n);
    }
    SMBusBlockOut out;
    memset(&out, 0, sizeof(out));
    UInt32 want = in.len > 32 ? 32 : in.len;
    UInt32 got = 0;
    out.status = d->i2cReadBlock((UInt8)(in.addr & 0x7F), (UInt8)(in.cmd & 0xFF), out.data, want, &got);
    out.len = got;
    args->structureOutputSize = sizeof(out);
    memcpy(args->structureOutput, &out, sizeof(out));
    return kIOReturnSuccess;
}

IOReturn com_vk_AuraSMBusUC::extWriteBlock(OSObject *target, void *ref, IOExternalMethodArguments *args) {
    com_vk_AuraSMBusUC *uc = UC(target);
    com_vk_AuraSMBusDriver *d = DRV(uc);
    if (!d) return kIOReturnNotReady;
    SMBusBlockIn in;
    memset(&in, 0, sizeof(in));
    {
        UInt32 n = args->structureInputSize < sizeof(in) ? args->structureInputSize : sizeof(in);
        memcpy(&in, args->structureInput, n);
    }
    return d->blockWrite((UInt8)(in.addr & 0x7F), (UInt8)(in.cmd & 0xFF), in.data, in.len);
}
