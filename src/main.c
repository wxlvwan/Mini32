#include "mini.h"
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "--simulate"))
        return simulate(argc - 2, argv + 2);
    if (argc > 1 && !strcmp(argv[1], "--help")) {
        puts("Mini32 0.1.0 | macOS 默认打开菜单栏应用，--safe 清除自动恢复并待机，--inspect 只读\n"
             "离线演练 --simulate [操作…] 例：--simulate start +1 keep stop\n"
             "操作 start keep stop toggle reopen +秒数\n"
             "注入 empty placeholder physical foreign mirror badscan fail wrong zero slow lost ok nosave");
        return 0;
    }
#if defined(__APPLE__) && !defined(MINI_SIM_ONLY)
    return macEntry(argc, argv);
#else
    fputs("真实显示仅支持 macOS。请用 --simulate 演练或 --help 查看说明。\n", stderr);
    return 2;
#endif
}
