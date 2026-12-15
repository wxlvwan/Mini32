#include "mini.h"
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "--simulate"))
        return simulate(argc - 2, argv + 2);
    if (argc > 1 && !strcmp(argv[1], "--help")) {
        puts("Mini32 0.15.4 海信在线建神舟虚拟主屏版 | macOS 默认打开菜单栏应用，--safe 清除虚拟屏恢复并待机，--stop 停止运行中实例并还原，--inspect 只读\n"
             "离线演练 --simulate ipad +1 keep huawei +1 keep shenzhou +1 keep ipad +1 stop\n"
             "标准 ipad（1584×1100）huawei（1920×1280，兼容 start）shenzhou（1920×1080）\n"
             "大字 ipad-900（1296×900）huawei-1064（1596×1064）shenzhou-900（1600×900）\n"
             "操作 keep stop toggle reopen coexist hotplug layout-mirror layout-extend +秒数\n"
             "布局演练 --simulate hisense coexist layout-mirror pair huawei +1 keep\n"
             "共存演练 --simulate tv4k coexist pair huawei +1 keep shenzhou-900 +4 keep shenzhou +4 keep stop\n"
             "拔线沿用演练 --simulate hisense hotplug coexist pair huawei +1 unplug +4 keep hisense +3\n"
             "热插拔演练 --simulate hisense hotplug coexist shenzhou +4 keep unplug +4 hisense +3\n"
             "注入 empty placeholder physical foreign mirror badscan fail wrong zero slow lost lag retired ok nosave layoutfail\n"
             "主屏注入 nomode lowmode slowmode rejectmode wrongmode undofail othermode other4k\n"
             "共存注入 tv4k tv900 host1x hostzero host60 host5994 extra reverse hostmirror takeover replace newid host30 inactive pair unlinked badpeer stable diagnostic");
        return 0;
    }
#if defined(__APPLE__) && !defined(MINI_SIM_ONLY)
    return macEntry(argc, argv);
#else
    fputs("真实显示仅支持 macOS。请用 --simulate 演练或 --help 查看说明。\n", stderr);
    return 2;
#endif
}
