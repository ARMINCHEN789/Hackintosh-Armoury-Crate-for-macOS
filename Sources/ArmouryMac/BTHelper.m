#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

// 蓝牙电源开关小工具：在独立子进程中调用 IOBluetooth 私有电源接口，
// 避免主 App 在 TCC 拒权时被 SIGABRT 终止。
// 用法：bt-helper get        → 输出当前电源状态 0/1
//       bt-helper set <0|1>  → 设置并等待生效，输出最终状态 0/1
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        void *h = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY);
        if (!h) { fprintf(stderr, "dlopen failed\n"); return 2; }
        typedef int (*get_fn)(void);
        typedef int (*set_fn)(int);
        get_fn getPower = (get_fn)dlsym(h, "IOBluetoothPreferenceGetControllerPowerState");
        set_fn setPower = (set_fn)dlsym(h, "IOBluetoothPreferenceSetControllerPowerState");
        if (!getPower || !setPower) { fprintf(stderr, "symbol missing\n"); return 2; }

        if (argc >= 3 && strcmp(argv[1], "set") == 0) {
            int want = atoi(argv[2]) ? 1 : 0;
            setPower(want);
            for (int i = 0; i < 25; i++) {
                usleep(100000);
                if ((getPower() ? 1 : 0) == want) break;
            }
        }
        printf("%d\n", getPower() ? 1 : 0);
        fflush(stdout);
    }
    return 0;
}
