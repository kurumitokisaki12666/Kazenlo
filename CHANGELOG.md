# Kazenlo

## Rust Desktop 0.7.3 Windows x64 本地候选

- 原生 IPPure 风险分与隐私遮罩，完整网页仅手动展开。网络诊断、测速及内置检测支持本机认证代理，重载后撤销旧凭据。新增测速预设、DIRECT 国内测试、嵌套覆写、前置规则和手动 TUN 参数。随包内核不变。

## Rust Desktop 0.7.2 Windows x64 本地候选

- 内存概览加入内置 IP 检测的独立 WebView2 进程工作集。检测页支持站点菜单，最小化时降低内存目标。补齐加密独立草稿、日志展开、订阅名称打码、DNS TTL 与耗时、双路径归属地、四路实时带宽和取消，修正跨配置检测结果残留。内核版本不变。

## Rust Desktop 0.7.1 Windows x64 本地候选

- 内置 WebView2 IP 检测，增加系统网络对照、后退与重检。高级设置、TOML 原生规则、重写脚本支持表单与原文。补齐规则状态筛选与自定义端口、测速错误分类、手动换核和六小时版本通知。内核仍为 AvenRoute 0.4.1+win.070，不改变 Flutter 或 Android。

## Rust Desktop 0.7.0 Windows x64 本地候选

- 更新 AvenRoute 0.4.1+win.070，加入 HTTP/2、压缩、流式正文、UTC 五段 cron、单项删除确认和实时统计。Flutter 与 Android 版本不变。

## Rust Desktop 0.6.9 Windows x64 本地候选

- AvenRoute 0.4.0+win.069，原生 TOML 双端口、指定自有域名 HTTPS 调试、文本正文和间隔脚本。Flutter 和 Android 版本不变。

## Rust Desktop 0.6.8 Windows x64 本地候选

- AvenRoute 0.3.9+win.068，增加回环 HTTPS 调试、QuickJS 请求和响应标头脚本、停机时关闭重写。
- TOML 文件支持保留原文、语法定位、原子另存和运行副本双重校验。Flutter 和 Android 版本不变。

## 0.6.4 Windows x64 候选版

- 配套 AvenRoute 0.3.6+win.064，合入安全修复，降低多连接 TUN 缓冲占用。
- Windows 使用内置彩色旗帜字体，授权见 assets/FLAGS-LICENSE.md。活动卡显示当前模式，内存统一在独立卡片显示。
- 桌面工具保留统计、测速。规则、连接和日志从底栏进入。隐藏依赖 Android 或尚未接入转发的功能。默认关闭桌面背景光带与玻璃抓帧。

## 0.6.3 (Windows x64, build 58)

- IPv6 订阅与分享链接可从同一入口导入，修正方括号及 SS 尾斜杠处理，新增 AnyTLS 分享链接。
- 配套 Windows 内核支持运行中切换 TUN，先确认新路径再切换。无法切换时保留具体原因。
- 修复系统代理在 Windows 网卡地址仍在检测时提前关闭的问题。IPv4 和 IPv6 均可用后再安装接管路由。概览优先显示控制接口端口，复制保留完整 URL。
- Wintun 建卡时避开已有网卡的 IPv4 地址段，未配置 DNS 劫持时保留系统 DNS。兼容旧版和候选版的配置迁移。
- 内核更新器识别 Windows 随包构建号，保留上游正式版本格式检查，避免错误降级。
- 控制接口收到分段发送的未授权请求时会先完整回复 401，避免连接提前重置。
- 配置原文按需显示，编辑后延迟解析，减少全窗特效和无关流量刷新。保存并应用与单独应用各自保留语义。

## 0.6.2 (Windows x64, build 57)

- 设置分为常规与测速、代理与规则、更新与备份。可保存测速地址、超时、启动内核及自动检查偏好。
- 终端命令只使用实际监听端口。局域网接入和恢复备份前增加确认，运行中应用共享或 YAML 覆写失败时回退。
- 对齐随包 AvenRoute 0.3.4 的版本显示和选择。提供未签名的简体中文安装包和便携包。

## 0.6.1 (Android arm64 candidate, build 56)

- Render the home screen directly. Reuse the theme palette and simplify glass surfaces across tabs.
- Keep unsubmitted Android edits in encrypted local drafts. Reopen the same editor to resume. Explicit cancellation discards the draft.

## 0.6.0 (Android arm64 candidate, build 53)

- Move Android VPN and AvenRoute ownership into the private :vpn service process. Retire the Flutter UI on background and reconnect over Binder on return.
- Use one shared Aurora backdrop, a Prism glass connection panel and adaptive quality with manual overrides. Distinguish per-process RSS from PSS sampling.
- Validate TLS for subscriptions and speed tests. Do not retry a failed proxied subscription directly.
- Add emulator coverage for VPN consent, UI retirement, PID continuity and disconnect. Physical arm64 measurements and the 500 ms cold-start target remain open.

## 0.5.2 (Android candidate)

- Require a dedicated certificate for distribution. The Android debug key is no longer used for release builds.
- Bind core ownership to the app process, retain session data in memory only and verify the controller on Activity recreation.
- Pass IPv6 state to AvenRoute 0.3.5, default to MTU 1400 and merge DNS game filters when unspecified.
- Save YAML by profile identity, support clearing subscription metadata and confirm private QR sharing after capacity checks.

Existing debug-signed v0.5.1 installations cannot assume in-place updates with a different signing identity. Test migration and back up user data privately before any uninstall. Do not distribute unsigned builds.
