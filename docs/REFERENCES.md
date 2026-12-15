# 接口与许可核对

## 采用的路线

登录项使用 Apple [SMAppService.mainAppService](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp?language=objc)。用户点击菜单时才[注册](https://developer.apple.com/documentation/servicemanagement/smappservice/3945413-registerandreturnerror?language=objc)或[注销](https://developer.apple.com/documentation/servicemanagement/smappservice/unregister%28%29?language=objc)主应用。仅在用户登录后生效，不另装后台进程。是否获准由系统决定。

[Apple Quartz Display Services](https://developer.apple.com/documentation/coregraphics/quartz-display-services) 提供显示列表、模式与配置操作。[显示模式接口](https://developer.apple.com/documentation/coregraphics/cgdisplaymode?language=objc) 能分别读取逻辑尺寸和像素尺寸。[ScreenCaptureKit](https://developer.apple.com/documentation/ScreenCaptureKit?language=objc) 的重点是采集。本次查阅未找到公开、适用于在宿主 Mac 当前桌面新增独立屏幕的等效创建接口。没有把虚拟机来宾显示或视频采集当作宿主显示创建。

- 0.15.4 海信启动自动恢复（`restore-v1` 的 `mi:` / `co:`）在加载偏好时同步 `wantMirror`，核验期仅对已核验海信 + 本进程虚拟屏按已记录的同屏或扩展最多请求一次 `kCGConfigureForAppOnly` 布局（使神舟自动恢复仍保持虚拟主屏，华为/iPad 按记录恢复扩展或同屏；非海信外接屏仍绝不主动改拓扑）。在线切换海信布局（`chooseLayout`）与换档同样遵循“先清除 `restore-v1`，重新点保留且刷新率核验通过后再按新布局写回”的恢复不变量。`setLayout` / `undoLayout` 在海信处于镜像态时回退使用会话记录的海信未镜像原始宽度计算副屏横坐标（并先解除反向镜像），避免镜像窄幅档位后解除镜像出现桌面重叠。
- 0.15.0 海信已在线时选神舟两档也直接创建虚拟主屏，并按布局将海信置于扩展副屏或同屏（默认扩展）；不再走直用/临时改海信分辨率。拔线保留虚拟主屏，无需先开 HDMI 热插拔。
- 0.14.0 神舟虚拟主屏可与海信副屏共存。无头或 HDMI 拔线后已持有神舟虚拟屏时，接回海信**不释放**虚拟对象；按会话内 `wantMirror` 最多请求一次布局：同屏时海信镜像虚拟屏；扩展时虚拟屏置于原点为主、海信在其右侧为副。拔线后继续保留虚拟主屏。海信侧刷新率/像素异常不再单独中止神舟共存；镜像残留、未激活、额外屏、坏扫描与标识替换仍立即停止。布局偏好仍仅会话内有效。
- 0.13.0 在海信共存且档位为 iPad/华为、非自动恢复、非 HDMI 接管时，允许用户选择目标布局。默认扩展。核验期若观测拓扑与目标不符，通过 [CGBeginDisplayConfiguration](https://developer.apple.com/documentation/coregraphics/cgbegindisplayconfiguration(_:))、[CGConfigureDisplayMirrorOfDisplay](https://developer.apple.com/documentation/coregraphics/cgconfiguredisplaymirrorofdisplay(_:_:_:))、[CGConfigureDisplayOrigin](https://developer.apple.com/documentation/coregraphics/cgconfiguredisplayorigin(_:_:_:_:)) 与 [CGCompleteDisplayConfiguration](https://developer.apple.com/documentation/coregraphics/cgcompletedisplayconfiguration(_:_:))（`kCGConfigureForAppOnly`）**最多请求一次**：同屏时海信镜像本进程虚拟屏；扩展时解除镜像并将海信置于原点 (0,0)、虚拟屏置于其右侧。调用前复查恰好两块在线且身份匹配。失败即停，不循环重试。停止、退出、换档或拔线释放前调用对称还原；进程常驻的 `--stop` 不能只靠 AppOnly 自动回退。首版布局偏好仅会话内有效，不写入 `restore-v1`。自动恢复仍按已记录的 `mi:`/`co:` 核验，不主动改拓扑去凑记录（0.15.4 起海信自动恢复亦按已记录的 `mi:`/`co:` 请求一次布局）。神舟直用/大字临时切换路径不主动建虚拟屏。
- 0.12.0 仅在倒计时、核验、稳定与接管等待等过渡状态通过 `NSProcessInfo` 声明 `NSActivityUserInitiatedAllowingIdleSystemSleep`，防止后台 App Nap 合并定时器导致采样间隔超过 1.8 秒重置；进入稳态或待机立即释放，不阻止系统休眠。同时注册 `CGDisplayRegisterReconfigurationCallback`（忽略 `kCGDisplayBeginConfigurationFlag`）与 `NSWorkspaceScreensDidWakeNotification` 作为 `TICK` 补充唤醒源。进程生命周期与应急控制方面，通过主队列 `dispatch_source_t` 捕获 `SIGTERM` / `SIGINT` 执行 `QUIT` 还原退出，捕获 `SIGUSR1` 执行 `STOP` 还原待机；`owner.lock` 以 `O_CLOEXEC` 打开并写入当前 PID，`--stop` 在确认锁被占用后通过 `proc_pidpath` 校验目标可执行文件路径结尾为 `/Mini32` 再发送 `SIGUSR1`。
- 只读路径使用 CGGetOnlineDisplayList、CGDisplayCopyDisplayMode 及相关公开查询。读出的是系统报告值，不能推导 RustDesk 客户端帧率、清晰度、色彩或码率。
- 创建路径只在 src/mac.m。通过 NSClassFromString 查找 CGVirtualDisplayDescriptor、CGVirtualDisplayMode、CGVirtualDisplaySettings 和 CGVirtualDisplay。每次只提交 src/mini.c 中选定的一档逻辑模式，HiDPI 为 1，最大像素宽、高均为逻辑值的两倍。每档使用固定的产品和序列值。无头华为沿用 0.1.0 的标识。0.4.1 起，共存模式的产品和序列值各加 16，避免与无头档共用同一个标识。系统是否会保留或重排桌面仍需现场核实。强引用只持有一个对象，切换时先清空引用并确认旧屏离线。标识是本原型自定的，不保证与所有第三方设备唯一。
- 0.11.0 将同一热插拔偏好扩展至华为和 iPad 的两档。拔线时仅跟踪本进程已持有的虚拟显示对象，由在线编号、主屏、活动状态、镜像状态、逻辑尺寸、像素和刷新率共同核验。当前对象不重建，原确认期限不延长。接回海信时释放本进程持有的对象，等待系统恢复电视自身模式。华为和 iPad 的虚拟分辨率只适用于虚拟屏，绝不作为物理模式提交。已确认档位只在当前会话内用于下一次拔线。
- 0.10.0 用应用偏好 `HDMIHandoffEnabled` 保存神舟接管开关。依据系统在线列表推断离线和接回，无法直接判断电缆是否拔下。仅对已知海信型号开放直用接管。先前见过该屏时核对厂商、型号和序列值，允许屏幕编号变化。无头起步时只能识别型号。标识相同的设备可能无法区分。等待期间至少三次有效采样跨越 3 秒，超过 1.8 秒未采样则重新计时。等待总时限 10 秒，动作前再读一次。自动接管不提交物理模式，断开时释放旧模式引用。接管开关不发起登录项注册。
- 0.9.0 增加手动切换海信自身分辨率的分支。仅对外接屏厂商号 0x20A3、产品号 47 开放，来自本机 HISENSE 的 EDID。厂商号和产品号标识型号，不能唯一识别一台设备，因此每次提交与恢复前还核对本次会话中的屏幕编号、厂商、型号、序列值，以及是否独自在线、处于活动状态且未镜像。
- [CGDisplayCopyAllDisplayModes](https://developer.apple.com/documentation/coregraphics/cgdisplaycopyalldisplaymodes(_:_:)) 的返回值用于筛选，默认列表没有符合条件的模式时才再查包含重复低分辨率项的列表。每项核对逻辑尺寸、两倍像素、刷新率、桌面可用标志和隔行标志。通过 [CGDisplaySetDisplayMode](https://developer.apple.com/documentation/coregraphics/cgdisplaysetdisplaymode(_:_:_:)) 设置进程生命周期内的临时模式。没有永久写入显示配置，也不调用重排主屏或镜像的接口。主动恢复使用本次切换前保留的模式对象。停止或离开该档位后释放引用，不跨进程保存。
- 0.8.0 在共存换档或从待机选择神舟时，核对原主屏的标识、活动状态、镜像、逻辑尺寸、像素尺寸和刷新率。至少三次有效采样跨越 3 秒，间隔超过 1.8 秒重新计时。与原刷新率允许相差 0.02 Hz，4K 上神舟另要求 60 ± 0.1 Hz。满足目标时直接使用原主屏，没有创建、修改或释放该屏的操作。上述时间与容差均为本项目的保护措施，无法判定实际 HDMI 信号或电视面板是否闪烁。
- 0.7.0 在主菜单按设备排列六个操作，保留原有档位的标识。iPad 大字档使用后缀 5 和恢复键 `ipad-900`，华为大字档使用后缀 6 和 `huawei-1064`。在保持标准档比例且双倍像素宽高都是 8 的倍数的前提下，选用接近 1.2 倍的尺寸。这个选值便于对照，不代表系统或远程软件规定了像素对齐要求。
- 0.6.1 将神舟两个尺寸改为主菜单上的独立操作，移除 0.6.0 的子菜单。标准档沿用标识后缀 3 和恢复键 `shenzhou`，大字档使用后缀 4 和 `shenzhou-900`。共存时两者均按原规则加 16。两档单独核验，互斥使用。macOS 可能为新标识选择不同的显示方式，应用不会强制镜像。
- 以上四个类为未公开接口。类名、方法签名、权限与对象生命周期可能随系统更新变化。部分方法有预检查，常规 Objective-C 异常会转为失败。二进制接口变化、系统崩溃和进程挂起无法靠异常处理兜底。没有在 macOS 27.2.1 SDK 或设备上确认。无 App Store 兼容性或稳定性承诺。
- macOS 无头时可能有系统占位屏。默认无头模式仅允许零块在线屏，或唯一非镜像、非零 ID、vendor 0x756e6b6e、model 0x76697274、serial 0 的疑似占位屏。这是启发式判断。不同系统可能拒绝正常无头环境，也可能遇到伪装为相同标识的设备。实体屏模拟器、采集器和其他虚拟屏通常都会阻止创建。不要靠放宽检测强行绕过。
- 勾选共存后，允许一个原有主屏。检查其活动状态、非镜像、非零 ID、非零厂商、非 Mini32 厂商，并排除 unkn 厂商及 virt 型号。该规则不能鉴别所有第三方虚拟屏，也不能保证所有 HDMI 模拟器均可识别。仅开启恢复时，本地记录厂商、型号和序列值，不持久化系统显示编号。启动时校验标识，当前会话再固定系统编号。
- 系统同屏通过 [CGDisplayMirrorsDisplay](https://developer.apple.com/documentation/coregraphics/cgdisplaymirrorsdisplay(_:)) 和 [CGDisplayPrimaryDisplay](https://developer.apple.com/documentation/coregraphics/cgdisplayprimarydisplay(_:)) 识别。[CGDisplayIsActive](https://developer.apple.com/documentation/coregraphics/cgdisplayisactive(_:)) 说明硬件镜像中仅主屏活动。要求恰好两块在线屏、两者都是镜像成员、原屏标识不变且虚拟屏是活动主屏。若来源编号未返回，原屏必须是非活动成员。0.13.0 起，仅对已核验海信 + 本进程虚拟屏可按用户选择请求同屏或扩展；0.15.0 起神舟扩展以虚拟屏为主、海信为副。其它主屏仍只接受系统已形成的拓扑，不以独立 API 改主屏。0.9.0 只在不存在镜像时才允许手动切换海信桌面模式。具体显示方式见 [Apple 使用手册](https://support.apple.com/zh-cn/guide/mac-help/mchlb5f905a1/mac)。
- 0.5.0 的恢复记录使用 `mi:` 表示已确认的同屏，`co:` 仍专用于扩展。两种格式均不保存系统屏幕编号。自动核验的显示方式若与记录不符，释放虚拟屏并清除恢复状态。
- 手动共存试屏的前 3 秒内，仅在屏幕编号仍属于预期主屏与新屏时，允许等待主屏短暂消失、标识全空、未激活、主屏标记或镜像状态恢复。此时无法保留、切换或开启恢复。不会接纳新编号或改写主屏信息。与默认无头检查、登录恢复或保留后检查互相独立。
- 诊断在清理前从当前快照生成，只存内存。手动点复制才将文本、Mini32 版本和系统版本写入剪贴板。不会主动发送或读取剪贴板。
- 系统没有给此实现提供原子化的检查和创建。程序在创建前复查，之后约每秒轮询，不能排除热插拔时短暂出现两屏或系统自行选择主屏。占位屏若未退场，核验不通过则释放本屏。检测到冲突时从不移除别人的显示对象。
- 单实例锁限定同一用户、同一主目录。没有跨用户守护进程。快速用户切换、睡眠、App Nap 和窗口服务器重启均可能影响时序，不能保证连续可用。

## 公开先例

| 项目或资料 | 核对结果 | 本项目如何使用 |
|---|---|---|
| [DeskPad](https://github.com/Stengo/DeskPad) · [许可原文](https://github.com/Stengo/DeskPad/blob/main/LICENSE.md) | MIT，虚拟显示器供屏幕共享 | 了解可行性，没有引入窗口镜像或代码依赖 |
| [vdisplay](https://github.com/pacifistazero/vdisplay) · [许可原文](https://github.com/pacifistazero/vdisplay/blob/main/LICENSE) | MIT，免费虚拟显示器、HiDPI、配置管理 | 核对功能范围，未集成其代码、配置或二进制 |
| [Chromium 显示测试工具](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/display/mac/test/virtual_display_util_mac.mm) · [项目许可](https://chromium.googlesource.com/chromium/src/+/HEAD/LICENSE) | BSD 三条款，测试工具使用上述私有类 | 交叉核对消息签名、HiDPI 尺寸关系和 virt 标识，控制器及用户界面独立实现 |
| [M4 无头环境报告](https://www.picklog.cc/blog/headless-mac-mini-dummy-display) | 第三方观察到 unkn 与 virt 组合 | 仅作启发式线索，不能视作平台契约 |

原型源码以 MIT 提供，未打包第三方项目源码或二进制。若未来合入第三方实现，应单独按相应版本的许可保留版权、许可、免责声明并满足其他条款。
