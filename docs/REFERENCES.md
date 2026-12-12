# 接口与许可核对

## 采用的路线

[Apple Quartz Display Services](https://developer.apple.com/documentation/coregraphics/quartz-display-services) 提供显示列表、模式与配置操作。[显示模式接口](https://developer.apple.com/documentation/coregraphics/cgdisplaymode?language=objc) 能分别读取逻辑尺寸和像素尺寸。[ScreenCaptureKit](https://developer.apple.com/documentation/ScreenCaptureKit?language=objc) 的重点是采集。本次查阅未找到公开、适用于在宿主 Mac 当前桌面新增独立屏幕的等效创建接口。没有把虚拟机来宾显示或视频采集当作宿主显示创建。

- 只读路径使用 CGGetOnlineDisplayList、CGDisplayCopyDisplayMode 及相关公开查询。读出的是系统报告值，不能推导 RustDesk 客户端帧率、清晰度、色彩或码率。
- 创建路径只在 src/mac.m。通过 NSClassFromString 查找 CGVirtualDisplayDescriptor、CGVirtualDisplayMode、CGVirtualDisplaySettings 和 CGVirtualDisplay。逻辑模式为 1920×1280，HiDPI 为 1，最大像素为 3840×2560。用固定非零厂商、产品和序列值，强引用持有一个对象，释放时清空引用。标识是本原型自定的，不保证与所有第三方设备唯一。
- 以上四个类为未公开接口。类名、方法签名、权限与对象生命周期可能随系统更新变化。部分方法有预检查，常规 Objective-C 异常会转为失败。二进制接口变化、系统崩溃和进程挂起无法靠异常处理兜底。没有在 macOS 27.2.1 SDK 或设备上确认。无 App Store 兼容性或稳定性承诺。
- macOS 无头时可能有系统占位屏。仅允许零块在线屏，或唯一非镜像、非零 ID、vendor 0x756e6b6e、model 0x76697274、serial 0 的疑似占位屏。这是启发式判断。不同系统可能拒绝正常无头环境，也可能遇到伪装为相同标识的设备。实体屏模拟器、采集器和其他虚拟屏通常都会阻止创建。不要靠放宽检测强行绕过。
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
