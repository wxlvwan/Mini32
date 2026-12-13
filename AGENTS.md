# Mini32 独立项目

为 Apple Silicon Mac mini 的无头 RustDesk 使用场景维护单屏原型。先读 README.md，中文报告。此目录就是项目根目录，不需要访问其他项目或旧软件。

- 默认验证入口为 `make check`，只编译模拟后端和测试。修改后运行该目标。出现失败时列出复现命令、失败断言和环境。
- 仅在用户要求 macOS 构建与只读检查时使用 `make mac-check`。它在本项目 build 内生成本地 ad hoc 应用，再以 --inspect 只读查询。不可把 Linux 模拟、语法检查或编译成功描述为真机验证。
- 真实显示试用由用户在有现场接屏退路时手动操作。常规测试不启动菜单应用、不创建或切换真实显示、不注册登录项、不操作 RustDesk 或其他软件。
- 保持单进程、无网络及遥测、无需管理员权限，不改 Gatekeeper 或 SIP。不得自动镜像、改主屏、释放别人的显示对象或在创建失败后循环重试。
- src/main.c 为入口，src/mini.c 为共享状态机，src/sim.c 为模拟后端，src/mac.m 为 AppKit 与私有 API 边界。变更逻辑时同步补 tests 和 docs/TESTING.md。虚拟屏三选一，iPad 1584×1100、华为 1920×1280、神舟 1920×1080，均为 2 倍 HiDPI、60 Hz。保留无头保护，先确认旧屏离线再创建新屏。
