# 测试记录与验收表

## 0.15.4 布局恢复同步、异步换档保护与文档统一

在 `0.15.0` 海信神舟虚拟主屏与在线同屏/扩展切换基础上，补齐布局切换与 `restore-v1` 持久化同步、海信启动自动恢复布局对齐及异步重排过渡保护：

- **`chooseLayout` 与 `restore-v1` 同步**：已开启虚拟屏恢复时在线切换海信同屏/扩展，与换档同样先解除恢复标记并进入等待新布局确认态；清除失败（`nosave`）时安全拦截并保持原状态，未确认即停止或超时不会残留旧布局恢复记录，手动点保留且刷新率核验通过后按新布局重新写回 `mi:` 或 `co:`。
- **海信启动自动恢复对齐布局**：启动读取 `restore-v1` 的 `mi:` / `co:` 时同步 `wantMirror`，海信主屏标识校验通过并稳定后，核验期最多请求一次对应 `kCGConfigureForAppOnly` 布局（神舟恢复虚拟主屏扩展或同屏，华为/iPad 恢复海信为主扩展或虚拟源同屏），进入 `LIVE` 后复位 `automatic` 标志以保持海信布局菜单可在线切换；非海信外接屏仍不主动改拓扑。
- **未镜像原始宽度回退、反向镜像防护与异步换档保护**：`setLayout` / `undoLayout` 使用海信未镜像原始宽度计算副屏横坐标并防护反向镜像，避免镜像窄幅档位后解除镜像出现坐标重叠；主动 `setLayout` 后保留 3 秒重排窗口；无头/拔线神舟接回初始镜像海信（`pair`）时保留/刷新未镜像物理模式基线，确保后续换档稳定采样不误超时；`advanceSwitch` 容忍神舟虚拟主屏退场期间海信短暂未升为主屏，待旧屏离线后再进入原主屏稳定核验。
- **菜单状态与文档统一**：`TV_ONLY`（直用海信）状态允许预先选择同屏/扩展；菜单同屏态显示「同屏镜像源」（扩展态分别显示「虚拟主屏」与「海信为主」），`coexist` 菜单标题统一；同步清理 `README.md`、`docs/TESTING.md` 与 `docs/REFERENCES.md` 中的旧版残留与失效演练命令。

Darwin arm64 上 `make check`（698 个离线模拟场景、17 项登录菜单判断、状态机不变量与 10 万次随机事件）、`make menu-test`（含反向镜像解绑与窄幅镜像坐标回退白盒测试）与 `make sanitize`（ASan + UBSan）全部通过。

## 0.15.0 海信在线建神舟虚拟主屏

勾选共存后直接选神舟标准/大字：稳定 3 秒后创建虚拟屏并请求扩展（虚拟为主）。`make check` / `make menu-test` 通过。

| 命令摘要 | 期望 |
|---|---|
| `tv4k coexist shenzhou +3 +3 keep` | `owned=34` 虚拟主屏，海信副屏，`layouts=1` |
| `tv4k coexist shenzhou-900 +3 +3 keep` | `owned=35` 大字虚拟主屏，不写海信 mode |
| `tv4k coexist shenzhou +3 +3 keep empty +60` | 拔线后仍保持神舟虚拟主屏 |

## 0.14.0 神舟虚拟主屏 + 海信副屏

在 `0.13.0` 布局选择之上，神舟无头/拔线虚拟屏接回海信时不再释放重建，而是按 `wantMirror` 请求同屏或扩展（默认扩展：虚拟为主、海信为副）。Darwin arm64 上 `make check` 与 `make menu-test` 通过；真实 HDMI 时序与电视闪烁仍待现场确认。

| 命令摘要 | 期望 |
|---|---|
| `unplug hotplug shenzhou +1 keep hisense +3` | 接回后 `owned` 仍在，虚拟主屏，海信副屏，`layouts=1` |
| `hisense hotplug coexist shenzhou +3 unplug +4 hisense +60` | 直用→拔线建屏→接回共存 LIVE，不回 DIRECT |
| `hisense hotplug coexist shenzhou +3 unplug +4 hisense host30 +60` | 海信 30 Hz 侧屏不中止神舟共存 |
| `hisense hotplug coexist shenzhou +3 unplug +4 hisense hostmirror +60` | 海信镜像残留仍立即停止 |

`make menu-test` 覆盖：拔线建神舟大字虚拟屏、接回海信为副、再拔线保留虚拟、停止清理。

## 0.13.0 海信同屏 / 扩展主动选择

在 `0.12.0` 常驻加固之上，为海信共存下的 iPad/华为增加目标布局选择。Darwin arm64 上 `make check` 与 `make menu-test` 通过；布局请求对真实 HDMI 时序与电视闪烁的影响仍待现场确认。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `hisense coexist pair huawei +1 keep` | 默认扩展：对系统已镜像拓扑请求一次解除镜像，保留扩展屏，`layouts=1` |
| `hisense coexist huawei +1 keep stop` | 已是扩展时 `layouts=0` |
| `hisense coexist layout-mirror pair huawei +1 keep` | 目标同屏且系统已镜像：不写布局，`layouts=0`，保留同屏 |
| `hisense coexist layout-mirror huawei +1` | 目标同屏且当前为扩展：一次 `setLayout`，`wantMirror=1 layout=1` |
| `hisense coexist layoutfail pair huawei +1` | 布局失败即停，`layouts=0`，诊断含拒绝原因 |
| `hisense coexist layoutfail pair huawei +1 ok hisense pair huawei +1 keep stop` | 失败后可手动再选；成功路径 `layouts` 与 `undolayouts` 成对 |

`make menu-test` 覆盖默认扩展勾选、同屏一次 `setLayout`、拔线/停止时 `undoLayout`，以及原有六档与 HDMI 菜单路径。

## 0.12.0 常驻防节流、信号还原与 --stop 应急停止

`0.11.0` 核心显示控制与三设备 HDMI 热插拔路径已由用户在本地目标 Apple Silicon Mac 实机验证并稳定运行。`0.12.0` 不改动 `src/mini.c` 核心状态机时序，聚焦于 `src/mac.m` 常驻运行可靠性与命令行应急还原加固，并在 `Makefile` 中固化消毒器检查：

- **过渡期防 App Nap 节流断言**：仅在倒计时、切换、核验、稳定与 HDMI 接管等待等过渡状态声明 `NSProcessInfo` 的 `NSActivityUserInitiatedAllowingIdleSystemSleep`，防止后台 App Nap 合并 1 秒定时器导致采样间隔超过 1.8 秒被重置；进入 `IDLE`、`LIVE`、`DIRECT`、`TV_ONLY` 等稳态或应用终止时立即释放 Activity，不阻止系统空闲休眠。`make menu-test` 白盒断言覆盖过渡态开启与稳态/停止后释放。
- **显示重排与唤醒回调补充触发**：注册 `CGDisplayRegisterReconfigurationCallback`（忽略 `kCGDisplayBeginConfigurationFlag` 起始通知，仅在重排完成时触发）与 `NSWorkspaceScreensDidWakeNotification` 作为 `TICK` 补充唤醒源，缩短拔插线或唤醒后的首次采样延迟，`make menu-test` 白盒覆盖回调驱动状态推进。
- **信号退出还原与 `--stop` 锁通信白盒测试**：主队列 `dispatch_source_t` 捕获 `SIGTERM` / `SIGINT` 执行 `QUIT` 还原退出，捕获 `SIGUSR1` 执行 `STOP` 还原待机并关闭恢复。`owner.lock` 以 `O_CLOEXEC` 打开并写入当前 PID；`stopInDirectory` 在隔离临时目录中覆盖四类白盒路径：未运行时直接清除 `restore-v1` 恢复标记、旧版空锁或无效 PID 安全拦截、通过 `proc_pidpath` 核验目标可执行文件路径结尾为 `/Mini32`（拒绝向非 Mini32 进程发信号）、锁持有者校验通过后发送 `SIGUSR1` 驱动运行中实例退回待机。全程不触碰用户真实 `~/Library/Application Support/Mini32` 目录与运行中进程。
- **固化 `make sanitize` 检查**：`Makefile` 新增 `make sanitize` 目标，启用 `-fsanitize=address,undefined -fno-sanitize-recover=all` 编译并复测离线模拟场景、状态机不变量与 macOS `menu-test`。

## 0.11.0 华为和 iPad 拔线沿用原屏，接回释放

现场诊断记录了手动选择华为后，在「待确认」期间拔掉 HDMI 的状态。海信 #3 离线，仅华为 #106 在线，逻辑尺寸 1920×1280、3840×2560 px、60 Hz。用相同编号和读数重放，0.10.0 释放了正在运行的 #106。0.11.0 开启接管后，仍持有 #106，未重复创建，原倒计时继续。手动确认后接回海信，释放一次，等待独立主屏稳定。现场接线情况由用户提供，重放和下表均为模拟。

Darwin arm64 上 `make check` 通过 724 个模拟场景、17 项登录菜单判断和 10 万次随机事件。`tests/invariants.c` 用 #106 验证误点、旧确认按钮、超时、同尺寸其他屏幕和镜像残留。`make menu-test` 用替代的显示接口验证按钮文字、菜单勾选、接回海信和再次拔线。C 模拟、状态检查和菜单测试均通过 AddressSanitizer 与 UndefinedBehaviorSanitizer 复测。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `hisense coexist pair huawei +1 unplug +4 diagnostic` | 开关关闭时保留原保护，报原主屏离线 |
| `hisense hotplug coexist pair huawei +1 unplug +3` | 在原确认期限内显示「保留当前虚拟屏」，创建一次，释放零次 |
| `hisense hotplug coexist pair huawei +43 unplug +3 keep` | 原倒计时已结束，过期确认无效 |
| `hisense hotplug coexist pair huawei +1 unplug +3 keep hisense +3` | 接回海信后无虚拟屏，只有电视在线，无模式写入 |
| `hisense hotplug coexist pair huawei +1 unplug +3 hisense +3 unplug +60` | 未确认就接回，释放一次，再拔线无新建 |
| `unplug hotplug ipad-900 +1 keep hisense +3 unplug +4` | 接回后释放，再拔线恢复 iPad 大字档，创建两次、释放一次 |
| `hisense hotplug coexist pair huawei +1 keep unplug +2 tv900 +3` | 海信使用自己的 1600×900 桌面，未写入华为分辨率 |
| `hisense hotplug coexist pair huawei +1 keep unplug +2 replace hisense +20` | 序列值冲突，释放本屏且不允许后续自动接管 |

开发时在 Darwin arm64 运行 `make check`，场景 `tablet-switch-large` 最初误把 `tv900` 的主屏编号预期为 #9。用 `./build/mini32 --simulate hisense hotplug coexist pair huawei +1 keep unplug +3 tv900 +3` 复现，模拟器在此序列保留 #3。已更正断言并保留独立的 #9 换号测试，复测通过。

## 0.10.0 神舟 HDMI 热插拔自动接管

现场记录中，神舟标准直用的海信 #3 在关机并拔下 HDMI 后消失，系统只报告 #88，逻辑尺寸和像素均为 1920×1080。以下测试按该记录构造模拟输入，未拔插实际 HDMI，也未启动真实菜单应用、改动登录项或控制 RustDesk。

Darwin arm64 上执行 `make check`，597 个模拟场景、17 项登录菜单判断和 10 万次随机事件通过。`make menu-test` 通过，使用模拟偏好和替代显示接口，覆盖菜单勾选、倒计时、已确认大字档断线、丢弃旧模式引用、接回标准档和等待时取消。C 模拟与菜单测试均通过 AddressSanitizer 和 UndefinedBehaviorSanitizer 复测。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `hisense coexist shenzhou +3 unplug +90` | 默认关闭。主屏丢失后停止，创建次数为零 |
| `hisense hotplug coexist shenzhou +3 unplug +4` | #88 稳定 3 秒后创建一次。标准档独自在线，3840×2160 px，60 Hz，未开启启动恢复 |
| `hisense hotplug coexist shenzhou-900 +4 keep unplug +4 tv4k +3` | 大字虚拟屏接管后接回海信 #9，自动直用标准档。仅最初手动大字写入一次，无自动改分辨率或撤销 |
| `unplug hotplug shenzhou +1 keep hisense +3` | 从无头启动，手动保留后接回海信。释放一次，直用标准档 |
| `hisense hotplug coexist shenzhou +3 unplug +2 hisense +3` | 短暂断开后未创建虚拟屏，回到直用 |
| `hisense hotplug coexist shenzhou +3 unplug +4 lag hisense +5 retired +3` | 旧虚拟屏离线之后才开始计时，回到直用，无重复创建 |
| `hisense hotplug coexist shenzhou +3 unplug +2 stop +60` | 中途停止，后续不自动创建 |
| `hisense hotplug coexist shenzhou +3 fail unplug +90` | 创建失败只清理一次，不重试 |

另覆盖同一时刻重复事件、长采样间隔、最后复查时屏幕改变、未确认试用、其他显示器、镜像、多屏、刷新率未知、偏好写入失败、重开应用以及多轮插拔。`hotplug` 表示开关状态，`takeover` 仅表示正在接管，完成后回到 0。

## 0.9.0 海信两档直用与自动还原

0.8.0 实机反馈中，神舟标准档直用主屏后正常，大字档仍会触发电视持续闪烁。系统设置中已有 1600×900 和另列的 1600×900（低分辨率）。0.9.0 只使用 macOS 枚举出的 2 倍像素候选，不创建第二个神舟镜像源。硬件输出时序和桌面像素应分别看待。是否消除实际闪烁仍待现场确认。

Darwin arm64 上执行 \`make check\`，513 个模拟场景、17 项登录菜单判断和 10 万次随机事件通过。执行 \`make menu-test\`，在内存中检查六行选档、主屏倒计时、停止和保留，以及换回其他档位。测试编译时使用 \`tests/display-stub.h\` 替代实际显示查询和切换接口，覆盖默认列表、展开列表、低分辨率重名、59.94 Hz 和 60 Hz 选择、系统拒绝、部分生效、读回错误、换屏及引用释放。C 模拟和 AppKit 菜单测试均通过 AddressSanitizer 与 UndefinedBehaviorSanitizer 复测。

| 模拟参数（接在 \`./build/mini32 --simulate\` 后） | 验收条件 |
|---|---|
| \`tv4k coexist shenzhou-900 +4 keep\` | 主屏 1600×900 / 3200×1800 px，在线 1，无虚拟屏，切换一次 |
| \`tv4k coexist shenzhou-900 +49\` | 未确认，自动恢复到 1920×1080 / 3840×2160 px，切换和还原各一次 |
| \`tv4k coexist shenzhou-900 +4 keep shenzhou +3\` | 恢复原模式，标准档直用，创建次数为零 |
| \`tv4k coexist pair huawei +1 keep shenzhou-900 +4 keep ipad +4\` | 华为先离线，大字使用海信。还原主屏后再创建 iPad |
| \`tv4k coexist lowmode shenzhou-900 +60\` | 只有 1 倍像素时不写入，不回退到镜像 |
| \`tv4k coexist wrongmode shenzhou-900 +60\` | 设置返回成功但未读到目标像素，撤销一次，无创建重试 |
| \`tv4k coexist shenzhou-900 +4 keep replace +60\` | 原屏身份变化，禁止将原模式应用到其他屏幕 |
| \`tv4k coexist shenzhou-900 +4 undofail stop diagnostic\` | 无法确认还原时提示检查主屏，不显示已恢复 |
| \`tv4k coexist shenzhou-900 +4 keep reopen +60\` | 正常退出显式还原。重开待机，不自动更改电视分辨率 |

\`writes\` 统计目标模式提交次数，\`undos\` 统计原模式提交次数，\`mode=1\` 表示持有原模式引用。这些计数独立于虚拟屏的创建和释放。

### 开发记录

Darwin arm64 的 \`make menu-test\` 首次编译中，模拟变量 \`fraction\` 与 CarbonCore 旧枚举同名，编译器报 \`redefinition of 'fraction' as different kind of symbol\`，未进入运行时断言。将测试变量命名为 \`fractionalMode\` 后重新构建通过。

## 0.8.0 共存换档与神舟直用主屏

现场反馈中，海信在旧版神舟两档下可能持续闪烁，RustDesk 画面仍正常。0.6.1 也出现过从 iPad 或华为切到神舟后闪烁。0.8.0 在尺寸已匹配时绕开额外的虚拟镜像。系统模式读数只能验证软件行为，不能确定电视、HDMI 或系统镜像的具体故障原因。

在 Darwin arm64 上执行 `make check`，通过 443 个模拟场景、17 项登录菜单判断和 100000 次随机事件。使用 AddressSanitizer 和 UndefinedBehaviorSanitizer 复测通过。执行 `make menu-test`，在内存中检查 AppKit 六行选择动作、风险提示、等待期间的禁用状态、直用勾选、反复进入大字档时的确认要求及顶部停止按钮。全程使用模拟显示后端。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 通过条件 |
|---|---|
| `tv4k coexist shenzhou +3 +900` | 直用主屏，在线 1，创建与释放均为 0 |
| `tv4k coexist pair huawei +1 keep shenzhou +2` | 等待主屏稳定，创建 1 次，释放 1 次 |
| `tv4k coexist pair ipad-900 +1 keep shenzhou +3` | 直用主屏，创建 1 次，释放 1 次。四个 iPad、华为档位均有覆盖 |
| `tv4k coexist pair huawei +1 keep lag shenzhou +7 retired +2` | 旧屏滞留的时间不计入连续稳定时间，仍在等待 |
| `tv4k coexist pair ipad +1 keep shenzhou +2 host30 +1 host60 +2` | 刷新率变化后重新计时，不提前放行 |
| `tv4k host30 coexist shenzhou-900 +60` | 待机，创建次数为 0。4K 的未知刷新率也应被拦截 |
| `tv4k coexist pair shenzhou-900 +49` | 未保留，超时释放，恢复关闭 |
| `physical coexist pair shenzhou-900 +4 keep toggle reopen tv4k +60` | 加载原共存恢复记录后发现 4K 主屏，取消恢复，累计创建 1 次 |
| `tv4k coexist pair ipad +1 keep toggle shenzhou-900 +2 stop +60` | 停止后不创建下一块屏，也不恢复旧档 |

还核对了重复事件、采样中断、最终扫描模式改变、旧屏离线超时和直用期间的热插拔。旧屏离线和原主屏稳定各有独立的 10 秒期限。直用状态不会调用虚拟屏创建接口，也不会释放原主屏。以下旧版记录保留当时的演练时序，当前共存换档应额外留出稳定时间。

## 0.7.0 iPad 和华为大字档

在 Darwin arm64 上，`make check` 通过 369 个模拟场景、17 项登录菜单判断和 10 万次随机事件。用 AddressSanitizer 和 UndefinedBehaviorSanitizer 复测通过。六档在无头、共存扩展和系统已镜像三种情况下分别覆盖 30 个切换方向。另测同一设备两档独立确认、同屏恢复、旧屏滞留、等待超时、30 Hz、误报 1 倍像素和创建失败不重试。

`make menu-test` 在内存中使用 AppKit 菜单和模拟屏幕，核对六行名称、顺序、像素提示、动作和标签。使用原主屏 #3 依次切换三台设备的标准和大字档，检查首次确认及切回后勾选状态。各设备的两个尺寸必须直接可点击，互不遮挡。没有启动菜单应用或创建真实显示。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `physical ipad-900` | 默认无头保护拦截，创建次数为零 |
| `physical coexist pair ipad +1 keep ipad-900 +1` | 切到 1296×900 / 2592×1800 px，60 Hz，单独待确认 |
| `physical coexist pair huawei +1 keep huawei-1064 +1` | 切到 1596×1064 / 3192×2128 px，60 Hz，单独待确认 |
| `physical coexist pair ipad-900 +1 keep huawei-1064 +1 keep shenzhou-900 +1 keep ipad-900 +60` | 再次核验 iPad 大字档后保持，创建四次、释放三次 |
| `physical coexist pair huawei +1 keep toggle huawei-1064 +1 keep reopen +16` | 恢复华为大字档同屏，保留原主屏 |

**现场待验证。** 先确认能在现场接回显示器，关闭虚拟屏自动恢复。勾选共存后分别对比同一设备的标准和大字档。核对线上尺寸、双倍像素、60 Hz、同屏状态、45 秒确认计时和远程重连。iPad 和华为的大字档保留各自宽高比，海信两侧可能有黑边。若只要同屏而 macOS 给出扩展，可停止或等待超时释放。

## 0.6.1 神舟主菜单直接选择

0.6.0 的现场截图显示待机、共存已勾选、#3 主屏在线，iPad 和华为可选，但「神舟」子菜单整行禁用。旧测试只检查尺寸与状态变化，没有覆盖子菜单入口。0.6.1 取消父菜单，四个尺寸直接使用同一选择动作。屏幕保护规则保持原样。

- `make check` 在 Darwin arm64 上通过 256 个离线场景和 10 万次随机事件。此入口依旧只用 C 模拟后端。
- `make menu-test` 在 Apple Silicon Mac 上用应用的菜单构造与事件处理方法，在内存中创建 AppKit 菜单。使用模拟屏幕、模拟释放和模拟偏好，不调用应用入口或创建状态栏图标，也不访问真实显示后端或注册登录项。核对四个主菜单项的标题、顺序、目标、动作、标签，以及没有子菜单。
- 模拟 #3 主屏 1920×1080 / 3840×2160 px，60 Hz。默认无头保护下四项禁用，勾选共存后四项可用。按「神舟 大字 → 神舟 标准 → 神舟 大字」依次调用对应行的选择方法。核验中四项禁用，核验通过后仅当前行带勾且禁用，另一神舟尺寸可切换。停止后回到无头保护。上述菜单测试已通过。
- 现场仍需核对菜单实际绘制和点击效果，以及 Mac、电视和 RustDesk 同屏时的清晰度。测试不启动菜单应用，不代替现场试屏。

## 0.6.0 神舟标准档与大字档

Darwin arm64 上执行 `make check`，通过 256 个模拟场景、17 项登录菜单判断和 10 万次随机事件。AddressSanitizer 和 UndefinedBehaviorSanitizer 复测通过。四个尺寸覆盖无头、共存扩展、系统已镜像三种场景下的全部 12 个切换方向。固定断言检查旧版神舟标识与恢复记录、两档均为 16∶9、大字档读回的双倍像素以及截断档名拒绝。没有创建或切换真实屏幕。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `physical shenzhou-900 +60` | 默认无头保护拦截，创建次数为零 |
| `physical coexist pair shenzhou +1 keep shenzhou-900 +1` | 标准档已释放，大字档独立待确认，1600×900 / 3200×1800 px，60 Hz |
| `physical coexist pair shenzhou +1 keep lag shenzhou-900 +9` | 切换中，已释放一次，旧屏仍在线时没有第二次创建 |
| `physical coexist pair shenzhou +1 keep shenzhou-900 +1 keep shenzhou +60` | 重新核验已确认的标准档，保持中，三次创建、两次释放 |
| `physical coexist pair shenzhou +1 keep toggle shenzhou-900 +1 keep reopen +16` | 恢复大字档同屏。对调两档则恢复标准档 |
| `physical coexist pair shenzhou +1 keep toggle shenzhou-900 +46` | 超时释放，未启用恢复，原主屏仍在线，无重试 |

**现场对照待验证。** 先确认现场能接回实体屏，保持自动恢复关闭。检查有实体屏时未勾选共存的四个尺寸选项都禁用。勾选共存后检查主菜单中的两行神舟选项，先选标准再选大字，首次进入各自的「待确认」后分别核对显示方式、像素和刷新率。只有符合预期才保留。切回标准时同一时刻只允许一块 Mini32 屏，只有对应尺寸的一行被勾选。若 macOS 为新尺寸选择扩展而用户只要同屏，停止或等待超时。不要据模拟结果判定真实镜像可用。

保持神舟 1920×1080、Windows 125%、RustDesk 全屏适应窗口和编码设置相同，Mac 浏览器对照页缩放设为 100%。分别记录 11、12 px 阅读舒适度、表格可见行列、滚动流畅度、海信两侧黑边和断连重连情况。

## 0.5.0 系统已有镜像与确认计时

0.4.1 的现场诊断显示华为 #36 为活动镜像主屏，原屏 #3 为非活动镜像成员。两行均为 1920×1280 / 3840×2560 px，60 Hz。旧版在核验阶段拒绝了这组镜像。0.5.0 用上述读数、合成的厂商型号重放这一情况。未实际创建显示器。

Darwin arm64 下 `make check` 通过 212 个模拟场景、17 项登录菜单判断和 10 万次随机事件。新增固定断言核对 #36 和 #3 的顺序、镜像来源未知或明确、45 秒截止前确认、过期点击及错误镜像来源。以 AddressSanitizer 和 UndefinedBehaviorSanitizer 复测通过。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `physical coexist pair huawei +12 keep` | 状态从核验进入待确认，仍可在 12 秒时保留同屏 |
| `physical coexist pair huawei +46 diagnostic` | 进入待确认后 45 秒没保留，释放一次，无自动重试 |
| `physical coexist pair huawei +1 keep lag ipad +3 retired +1 keep` | 原镜像仍在时等待，旧屏退场且原屏恢复后才创建 iPad |
| `physical coexist pair badpeer huawei +3` | 来源指向其他屏，拒绝保留 |
| `physical coexist wrong pair huawei +10` | 1 倍像素不通过，30 Hz 或未知刷新率也不通过 |
| `physical coexist pair huawei +1 keep toggle reopen +16` | 同一原屏和镜像方式可恢复，同屏与扩展不得互相代替 |
| `physical coexist huawei +1 keep ipad +1 keep huawei pair +10` | 华为仅确认过扩展，回到华为同屏需要重新确认 |

`pair` 模拟系统已有的一组镜像，原屏在旧虚拟屏离线后恢复为主屏。`unlinked` 模拟镜像来源编号未返回，`badpeer` 模拟来源指向其他编号。以下旧版记录保留用于对照。

## 0.4.1 共存试屏回退

Darwin arm64。0.4.0 的模拟命令 `physical coexist huawei takeover +1` 会在首次主屏标记变化时释放虚拟屏，返回 `host=0`。同版本创建被拒、尺寸核验失败、未确认也都会清空共存选择。这些现象能在离线模拟复现，现场触发条件还需回退前的读数。

`make check` 通过 172 个场景，含新增 32 项，以及 17 项登录菜单判断、主屏与恢复开关检查和 10 万次随机事件。新增 C 断言覆盖主屏 #3、双倍像素、标识全空、3 秒边界、重复 ID、释放前诊断、序列号排除及下次手动创建时清空诊断。AddressSanitizer 和 UndefinedBehaviorSanitizer 复测通过。

| 模拟参数（接在 `./build/mini32 --simulate` 后） | 验收条件 |
|---|---|
| `physical coexist huawei takeover +2 stable keep` | 等待原主屏恢复，创建一次，保持两屏，华为 3840×2560 px |
| `physical coexist huawei hostmirror +3 stable +60 diagnostic` | 持续异常时释放，不重建，仍可读到镜像原因 |
| `physical coexist huawei takeover extra` | 若出现其他屏幕编号，立即停止 |
| `physical coexist wrong huawei +10 stable diagnostic` | 已回退，保留失败时的 1920×1280 px 读数 |
| `physical coexist fail huawei stable +60` | 创建失败后待机，host=9、restore=0，记录失败阶段 |
| `physical coexist huawei +46` | 确认超时仅释放本屏，明确提示未点保留 |
| `physical coexist huawei +1 keep takeover` | 进入保持后冲突立即释放，清除共存选择 |
| `physical coexist huawei +1 keep toggle reopen +15 takeover` | 自动恢复冲突时立即停止，不套用手动等待时间 |

`stable` 清除注入的异常并恢复单一外接主屏。`diagnostic` 输出失败前的快照。离线测试不操作真实屏幕、登录项、剪贴板或远程软件。

## 0.4.0 共存模式与登录项

Darwin arm64。执行 `make check` 通过 140 个场景、17 项登录菜单判断、主屏匹配与恢复记录检查、原有无头状态机的 10 万次随机事件。以 AddressSanitizer 和 UndefinedBehaviorSanitizer 重跑，未报告错误。另在独立目录执行 `make app`，包内模拟通过且本地签名完整。未打开菜单、改变真实屏幕、注册登录项或操作远程软件。

| 模拟命令（接在 `./build/mini32 --simulate` 后） | 预期 |
|---|---|
| `physical huawei` | 默认拒绝建屏 |
| `physical coexist huawei +1 keep ipad +1 keep shenzhou +1 keep` | 主屏 #9 保留，Mini32 只持有神舟，创建 3 次、释放 2 次 |
| `physical coexist ipad +1 keep lag huawei +3 retired +1 keep` | 等旧屏离线再创建，期间只有原主屏和待退出的旧屏 |
| `physical reverse host30 coexist ipad +1 keep toggle` | 首行主屏为 30 Hz，读取 Mini32 自己的 60 Hz，允许恢复 |
| `physical coexist huawei +1 keep toggle reopen newid +16` | 同一标识换了系统编号仍能恢复 |
| `physical coexist huawei +1 keep toggle reopen replace +16` | 原主屏标识改变，放弃恢复 |
| `physical coexist huawei +1 keep lag ipad extra +60` | 新增第三块屏时取消切换，不创建 iPad |

共存新增 51 个场景，包括各档普通像素拦截、六个方向、失去主屏、镜像、释放超时、屏幕顺序反转和恢复。登录项未识别时，0.4.0 允许明确点击后尝试注册一次，系统状态变化后丢弃旧点击。测试只检查动作选择，不证明系统注册一定成功。

## 0.3.0 登录自启动（历史记录）

在 Darwin arm64 环境执行 `make check`，17 项登录菜单判断、89 个场景和 10 万次事件通过。执行 `make app` 完成 Apple Silicon 构建、本地签名校验和包内 89 个模拟场景。未启动图形界面、注册或取消真实登录项，也未创建真实虚拟屏。

- 登录项与虚拟屏恢复相互独立。测试遍历登录项的未注册、已启用、待批准、不可用四种状态，交叉比对菜单显示值和点击时系统值，再检查未知状态。若状态发生变化，点击只刷新显示，避免反向操作。待批准或不可用时只提供打开设置的入口。
- `--simulate`、`--help` 和 `--inspect` 在进入图形控制器前返回。启动、定时器、显示状态机、停止和退出不调用登录项注册或注销方法。模拟不代表系统已批准本地签名的应用。

## 0.2.0 历史离线验证

Darwin arm64，Apple clang 21.0.0，C11。项目根目录运行 `make check`。89 个场景、10 万次固定种子随机事件通过。测试后端共模拟获取和释放各 14907 次，随机事件中进入等待旧屏离线状态 1462 次。另做了 Objective-C 语法检查和 Info.plist 格式检查。没有执行 `make mac-check`，没有运行菜单应用或访问真实显示器。

- `tests/scenarios.sh` 通过 `--simulate` 测试六个切换方向、首次确认和回切、普通 1 倍模式拦截、旧屏延迟离线、取消、创建设备失败、热插拔及按档恢复。模拟后端在同时持有两个对象、旧屏未离线就创建、未清恢复偏好就创建等情况下直接终止。
- `tests/invariants.c` 独立给出三套尺寸，逐一交叉核对，单独让像素宽或高不达标，检查状态、档位、持有计数与恢复偏好。固定回归场景覆盖核验期间收到过期点击和镜像冲突的组合。
- 另外用 `-fsanitize=address,undefined -fno-sanitize-recover=all` 编译模拟入口和断言测试，复跑以上两组用例，未报告错误。
- `reopen` 只重置内存状态。模拟不验证磁盘写入、菜单交互、私有接口、实际屏幕像素或 RustDesk 画面。旧版 Linux 记录仅对应 0.1.0。

### 可复现演练

```sh
make check
./build/mini32 --simulate ipad +1 keep huawei +1 keep shenzhou +1 keep ipad +60
./build/mini32 --simulate huawei +1 keep lag ipad +9 ok +1 keep
./build/mini32 --simulate huawei +1 keep lag ipad physical ok +60
./build/mini32 --simulate ipad +1 keep toggle shenzhou +1 keep reopen +16
```

四次演练依次应得到 iPad 保持中（创建 4 次、释放 3 次）、旧屏消失后才创建 iPad、接回实体屏后待机（仅创建 1 次）、重新打开后恢复神舟。等待期间 `owned=0` 仅表示已放弃引用，在线列表仍可能显示旧屏。

### 开发中发现并修正的断言

同一 Darwin arm64 环境下，`make build/invariants && ./build/invariants` 曾触发 `assert(!allocated)`。在核验中忽略后续选屏时也跳过了状态检查。现在先处理热插拔、镜像和期限，再丢弃过期点击。补充固定测试后，`make check` 曾触发 `assert(m.phase == CHECKING)`，原因是测试沿用了双屏输入，已在独立用例前恢复单一占位屏。两条命令均已复测通过。

## 目标 Mac 现场回归验收表

`0.11.0` 核心显示控制、海信直用与 HDMI 热插拔自动接管路径已在本地目标 Mac 实机验证并稳定运行。下表供升级替换本地 `0.15.4` `Mini32.app` 后验证海信神舟虚拟主屏、布局选择与恢复、`--stop` 与信号还原，或日后升级 macOS 系统、更换显示设备时回归核对。正式回归前请选择有现场接屏退路的维护时段，在保存工作且允许中断的会话中进行，记录 Mac 型号、系统构建号、SDK、RustDesk 两端版本及时间。出现黑屏、异常新增屏幕或系统异常立即停止，按 README 恢复。

| 回归项 | 操作 | 通过标准 |
|---|---|---|
| 海信布局扩展 | 接海信，勾共存，保持默认「海信布局 · 扩展」，选华为标准 | 核验后为扩展：海信主屏，Mini32 副屏，1920×1280 / 3840×2560 px、60 Hz。停止后拓扑还原，电视可用 |
| 海信布局同屏 | 同上，先点「海信布局 · 同屏」再选华为标准；两端正常后保留同屏 | 虚拟屏为镜像源，海信镜像同一桌面。停止后解除镜像并还原。记录 RustDesk 与电视前可见性 |
| `--stop` 在线应急还原 | 运行 `0.15.4` 保持虚拟屏与海信主动布局，在终端执行包内 `Mini32 --stop` | 运行中实例立即释放虚拟屏、还原海信布局，清除 `restore-v1` 并退回待机，进程保持菜单在线 |
| `--stop` 未运行清标记 | 退出应用并在存在 `restore-v1` 时执行包内 `Mini32 --stop`，随后正常打开应用 | 命令返回成功并清除 `restore-v1`，不启动界面；后续正常打开应用处于待机，不触发自动恢复 |
| 信号退出还原 | 运行 `0.15.4` 保持虚拟屏与海信主动布局，向该进程发送 `SIGTERM` | 应用正常退出前释放本进程虚拟屏并还原海信布局，保留用户原有启动恢复偏好 |
| 菜单入口 | 在 arm64 Mac 使用包内 --inspect，现场手动打开应用 | 菜单可用，全新使用默认没有自动创建或登录项 |
| 仅应用自启动 | 先把应用放到固定位置。保持实体屏在线，手动勾选登录自启动，核对系统设置并在允许中断时重新登录 | 菜单与系统状态一致，登录后只有一个 Mini32，未创建虚拟屏。待批准状态不能显示为已启用 |
| 取消登录项 | 从菜单取消，或在系统设置中更改后重新展开菜单 | 菜单按系统值更新，未改变虚拟屏恢复偏好。不在后台重新注册。退出前确认系统登录项已取消 |
| 无头模式两个开关同时开启 | 先验证无头恢复，再启用应用自启动并重新登录。另一次保持 HDMI 设备在线 | 无头时倒计时 15 秒后仅尝试一次。检测到 HDMI 显示器时不建屏且清除虚拟屏恢复，保留应用登录项 |
| 登录项未识别 | 如果显示未识别，查看「在访达中显示当前 Mini32.app」指向的位置，主动尝试一次，复核系统列表 | 未授权或失败不显示已启用。手动在「登录时打开」中添加正确应用，重新登录验证，不重复添加 |
| 华为待确认时拔线 | 开启接管和共存，点华为标准。待确认时拔线，核对在线列表，在原倒计时内点「保留当前虚拟屏」 | 只剩原编号的华为屏，1920×1280 / 3840×2560 px、60 Hz，确认后保持。接回海信只剩电视，记录实际桌面尺寸 |
| 华为和 iPad 已确认后拔线 | 两台各选已确认的标准或大字档。拔线、接回、再次拔线 | 第一次拔线不重复创建，接回时显示直用海信且没有选中任何虚拟档。再拔线后恢复相应档位，核对 RustDesk 能否重连 |
| 未确认就接回 | 华为或 iPad 处于无头待确认时接回海信 | 释放试用屏，回到待机，下次拔线不自动建屏 |
| 海信神舟虚拟主屏（标准/大字） | 接海信勾共存，保持默认扩展分别选神舟标准或神舟大字并在 45 秒内点保留；再在线切「海信布局 · 同屏」保留并切回「扩展」保留 | 默认扩展时在线 2，神舟虚拟屏为主屏（1920×1080 / 3840×2160 px 或 1600×900 / 3200×1800 px，2 倍 HiDPI、60 Hz），海信为扩展副屏且不改海信自身模式；在线切同屏与切回扩展均正常核验确认，记录 RustDesk 重连耗时及电视有无闪烁 |
| 神舟拔线保留与接回共存 | 神舟虚拟主屏保持中拔下 HDMI 观察在线列表；开启 HDMI 热插拔自动接管后接回海信 | 拔线后直接保留原神舟虚拟主屏，不断开重建；开启热插拔后接回海信仍保留神舟虚拟主屏，海信按所选布局回到扩展副屏或同屏 |
| 无头神舟起步接回海信 | 无头状态下开启 HDMI 热插拔自动接管，选神舟标准或大字并保留，再接回海信 | 接回海信后不释放神舟虚拟主屏，海信按所选布局加入为扩展副屏或同屏 |
| 华为/iPad 与神舟互切 | 海信共存（默认扩展）下从华为或 iPad（海信为主）切到神舟（虚拟为主），保留后再切回华为或 iPad | 每次切换先还原布局并等旧屏离线、海信独立稳定 3 秒后再建新屏，全程最多一块虚拟屏；切回华为/iPad 后默认保持扩展（海信为主）而非误变镜像 |
| 非海信匹配屏直用（可选） | 接非海信的 1920×1080 / 3840×2160 px、60 Hz 外接主屏，勾共存选神舟标准 | 等待主屏稳定后显示「直用主屏」，在线 1，无虚拟屏，无需确认，退出直用不影响原屏 |
| 系统同屏 | 现场有退路，接电视后勾选共存与「海信布局 · 同屏」，选华为。等菜单显示待确认，再点保留同屏 | 核验期间不出现确认倒计时。待确认有 45 秒，保留后电视与远程端同一桌面。查看华为双倍像素和 60 Hz，换档后仅一块虚拟屏，停止后原屏可用 |
| 共存回退诊断 | 在原主屏有现场退路时选择华为。若退回，先点「复制上次失败诊断」，不要连续重试 | 确认顶部为 v0.15.4。手动尝试失败后共存勾选保留，华为勾选消失。诊断有目标和当时读数，原主屏可用，未自动重新建屏 |
| 共存扩展 | 接海信勾共存并保持默认扩展选华为或 iPad（或非海信主屏由系统给出扩展时选虚拟档），在远程客户端选择扩展屏 | 原主屏保持为主屏，无镜像。只有一个 Mini32 扩展屏，各档尺寸及 60 Hz 核验通过。45 秒内可保留，停止后只剩原主屏 |
| 共存异常 | 在有现场退路时检查原主屏断开或变化的处理 | 只释放 Mini32 的对象，不自动转入无头建屏 |
| 共存恢复 | 主动保留并启用恢复后重开。另用不同标识主屏复测 | 同一主屏可恢复，换屏不建屏，失败后不重试 |
| 默认无头保护 | 保持 HISENSE 实体屏在线，记录原主屏、镜像状态和全部 ID，查看菜单，再重开 | 三台设备的标准档和大字档全部禁用，屏幕数量和主屏不变，无自动镜像。其他第三方虚拟屏在线也应阻断 |
| 无头基线 | 在独立测试环境，现场具备接屏退路后进入无头状态，记下 --inspect 与系统显示设置 | 零屏或单一已知占位特征才可尝试。未知组合阻断，先记录而不修改识别门槛 |
| 无头六种尺寸首次创建 | 逐台选择 iPad、华为、神舟的标准和大字两档，分别记录系统设置、--inspect 和 RustDesk 画面，45 秒内保留 | 唯一活动主屏，无镜像。逻辑和像素应分别为 iPad 标准 1584×1100 / 3168×2200、iPad 大字 1296×900 / 2592×1800、华为标准 1920×1280 / 3840×2560、华为大字 1596×1064 / 3192×2128、神舟标准 1920×1080 / 3840×2160、神舟大字 1600×900 / 3200×1800。刷新率 59.90–60.10 Hz。未知刷新率按「未核验」记 |
| 无头单选往返 | 确认六种尺寸后，依次切换 iPad 标准 → iPad 大字 → 华为大字 → 华为标准 → 神舟标准 → 神舟大字 → 华为大字 → iPad 大字 → iPad 标准，记录每次系统列表和重连耗时 | 先断开旧屏，只有一项勾选，核验成功直接保持。没有第二块 Mini32 屏。停用并重选后恢复首次确认 |
| 中途取消 | 若看到「切换中」则点停止。另在首次选新屏时不确认 | 停止后不再创建，超时后释放新屏。两种情况都不自动重建旧屏 |
| 幂等与进程锁 | 连续尝试创建、再用 Finder 打开，另在终端直接运行同一包的主程序 | 同一用户只有一份持有者，无第二个虚拟屏，第二个进程无法获得锁 |
| 手动失败回退 | 先停止，试用一次不保留。然后再次手动创建、停止两次 | 试用约 45 秒到期释放，旧桌面可重新接入，停止无额外变化。若系统拒绝创建或模式不匹配，最多约 10 秒后应解除持有且未写恢复标记 |
| 关闭自动接管时的热插拔 | 分别在保持中、切换时接回实体屏 | 检测后取消待切换项、释放本屏并停止恢复。六个尺寸选项全部禁用。实体屏可用，程序无镜像或主屏设置动作。记录系统是否曾短暂重排 |
| 无头重连 | 重新无头创建并保留，断开 RustDesk 客户端后等 1 分钟再连，重复三轮，另做一次长时断连 | 不手动重建即可操作，ID 在同一会话保持，画面尺寸正确，不能只根据菜单判通过。实际串流帧率另记 |
| 恢复关闭 | 不勾选恢复时重开应用，另做一次有现场人员的正常重启和解锁登录 | 未主动添加登录项时程序不自行注册。即使系统重新打开窗口也应待机 |
| 无头恢复开启 | 用户主动开启恢复后，从 iPad 切换到神舟并保留，退出再重开。一次在 15 秒内点停止，另一次重新开启后让倒计时走完 | 取消时不创建。放行时仅尝试一次，恢复神舟并核验双倍像素，RustDesk 可用。另接实体屏重试，必须拒绝并清除恢复标记。旧版空标记对应华为 |
| 恢复故障 | 用演练的 fail、wrong、nosave 检查失败路径。在真实测试会话中退出后用 --safe 重开，并移除登录项 | 真实 --safe 保持待机。模拟失败应清理并报告。若实际私有类初始化失败，单独记录释放结果，不用模拟代替 |
| 退出与清理 | 退出应用，使用 --inspect 检查，确认系统登录项已移除，必要时检查个人应用支持目录 | 应用专属屏消失，系统占位屏可能重现，未改其他显示配置 |

建议每次记录「步骤、期望、实际、是否通过、恢复耗时」，对外分享前删去其他设备和会话信息。以上验收未覆盖快速用户切换、睡眠唤醒、系统更新和多用户并发，这些仍需单独评估。
