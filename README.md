<div align="center">
<img src="assets/app_icon.png" width="96" alt="Kazenlo icon">

# Kazenlo

**AvenRoute 纯 Rust 代理内核的 Windows 桌面客户端**

[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE) ![Flutter](https://img.shields.io/badge/Flutter-02569B) [![Release](https://img.shields.io/github/v/release/kurumitokisaki12666/Kazenlo)](https://github.com/kurumitokisaki12666/Kazenlo/releases)
</div>

Kazenlo 是 [AvenRoute](https://github.com/kurumitokisaki12666/AvenRoute) 纯 Rust 代理内核的 Windows x64 桌面客户端（Flutter 界面）。它负责导入订阅与配置、管理代理组和节点、诊断分流规则、启停内核，并把内核的运行状态、流量与连接情况展示出来；真正的协议与分流由内置的 AvenRoute 内核完成，不依赖外部代理程序。

## Windows x64 · [0.6.3 正式版](https://github.com/kurumitokisaki12666/Kazenlo/releases/tag/v0.6.3)

内核为 [AvenRoute 0.3.5+win.063](https://github.com/kurumitokisaki12666/AvenRoute/commit/ac25430fa0fb32c80e38bcd6bed68eb1b0457631)。本版未签名。请退出旧版并备份设置后再升级，不要同时运行两套客户端。请从可信来源获取安装包，校验 SHA-256，在受保护目录运行。安装器可选择简体中文。

- 配置页顶部可直接粘贴订阅或单个节点，支持形如 socks5://[2001:db8::1]:1080 的 IPv6 链接。批量内容请用「批量粘贴」。配置摘要默认隐藏原文，点击「编辑原文」展开。保存并应用成功后同步保存，失败时保留草稿。
- 对已启动的 YAML 配置，概览出现「热切换」时可在系统代理和 TUN 间切换。先保存并应用草稿。启用 TUN 需要管理员权限，Windows 会先检查虚拟网卡 IPv4 和 IPv6 地址是否冲突，可能需要几秒。两个地址可用并且路由就绪后，客户端才会撤销此前设置的系统代理。TUN 关闭会中断使用该虚拟网卡的连接。监听端口、认证或捕获网段等改变仍可能需要重启。
- 开启 TUN 前确认配置中的 auto-route 和 route-address。未指定 TUN 段时客户端准备自动路由，未列出网段时内核可能接管全局流量。显式关闭自动路由的配置需自行管理路由。请勿在需要维持远程连接的设备上直接试验。
- 同一台机器请只启用一个负责全局路由的 TUN。若两个预留 IPv4 网段均已被占用，内核会拒绝开卡。切换异常时先检查日志、管理员权限、wintun.dll 及捕获网段。

## 安装与使用

客户端与内核 EXE 未签名。请核对 SHA-256，仅在可信目录运行，优先使用安装版。客户端启动请求管理员权限。可写目录中的便携文件及在线更新缓存缺少与受保护安装目录等价的防替换保证，哈希无法认证发布者。

- 安装包 `Kazenlo-0.6.3-windows-x64-setup.exe` 支持简体中文，默认安装到 Program Files。
- 便携包 `Kazenlo-0.6.3-windows-x64-portable.zip` 请完整解压，保留驱动和运行库。两个版本默认共用 `%LOCALAPPDATA%\Kazenlo`。先退出旧客户端，备份设置后再升级。不要共享包含订阅或凭据的设置文件。
- 首次启动默认运行回环直连示例。导入订阅后，在「代理」页选择节点。要让遵循 Windows 代理设置的应用走代理，请手动打开「系统代理」。TUN 会更改路由，启用前阅读随附的 WINDOWS-TUN.md。
- 「检测 Gemini 连接」仅在点击时请求两次公开首页，分别走系统网络与本机 HTTP 代理，不携带登录凭据，不修改系统设置。可达不代表账号或应用登录正常。

## 设置

- **常规与测速**　设置主题、开机自启、静默启动、打开客户端时运行内核和隐私打码。可选预设测速地址，也可填入不含凭据的 HTTP(S) 地址。选择 2、3、5、8 或 10 秒，点击「保存测速设置」后下次测速生效。单独测 DIRECT 使用国内连通性地址。
- **代理与规则**　复制当前监听端口的终端命令，编辑系统代理绕过列表与 YAML 覆写。仅在可信网络开启局域网接入。关闭强制共享后仍须检查配置本身的 allow-lan 与监听地址。
- **更新与备份**　可单独关闭内核自动检查，保留手动检查。升级前先导出备份，备份可能含订阅与凭据，请妥善保管。

## 切换、测速与统计

兼容的 YAML 配置在同一内核中切换，新连接使用新策略，旧连接可能保留。监听、认证或 TUN 捕获网段改变时可能需要重启内核。每份订阅单独记忆节点选择。兼容检查被拒绝后保留旧配置，错误详情见界面或日志。

兼容模式下批量测速去重，客户端并发上限为 16，可中途停止。单节点超时默认 5 秒。概览每 2 秒取样，短柱表示下载与上传，保留 30 次速率样本。内存为 Windows 进程工作集，随系统回收而变化。

## 功能

- **配置与订阅导入**：远程 Clash/Mihomo YAML 与 Base64 订阅链接、粘贴多行分享链接（`vless://`、`vmess://`、`trojan://`、`ss://`、`hysteria2://`、`tuic://`、`socks5://`）、本地 `.yaml` / `.yml` / `.toml` 文件导入，节点自动合并进 `Proxy` / `Auto` 组；多配置以卡片形式管理，节点选择会持久化。
- **代理组与节点**：可视化代理组与节点切换、一键组内测速（并发受限，失败原因分类显示，如超时 / 认证失败 / 握手失败 / DNS 失败 / 连接拒绝），`rule` / `global` / `direct` 模式切换。
- **运行状态**：查看真实流量、连接与进程日志，日志缓冲上限 1,500 条。
- **协议支持**（由内置 AvenRoute 内核提供）：Mihomo YAML 原生导入（`mixed-port`、`allow-lan`、`mode`、`external-controller`、`dns`、`proxy-providers`、`rule-providers`、`rules`），出站协议包括 SOCKS5、HTTP/HTTPS、Shadowsocks（AEAD 与 2022）、VMess AEAD、Trojan、VLESS（XTLS Reality）、AnyTLS、Hysteria2、TUIC v5、WireGuard，以及 WS、gRPC、HTTPUpgrade、XHTTP 传输。
- **系统代理**：开启时备份原设置，关闭时恢复。异常退出后重新打开同一数据目录的客户端，检查代理状态。
- **内核更新**：从 GitHub 正式发布获取 Windows 包，校验下载大小、SHA-256 及内核和 Wintun 的 x64 PE 头。安装更新前保留可回退版本。
- **原生桌面驻留与工具箱**：内置 Windows 系统托盘最小化、单实例唤醒、开机自启与静默启动、系统代理防篡改守卫、自定义绕过列表、局域网接入（`allow-lan`）、终端代理命令一键复制、订阅流量/到期进度展示、全局声明式 YAML 覆写（`prepend-rules`）、域名规则命中诊断（`/rules` + `/rules/diagnose`）、隐私打码模式、脱敏诊断报告导出及配置快照备份恢复。
- **兼容旧配置**：保留早期 AvenRoute TOML 配置编辑与事务性回滚；切换配置失败不会让界面选中态与实际运行配置不一致。

## 构建与验证

Windows x64 构建需要 Flutter、Rust MSVC、Visual Studio C++ 及配套的 AvenRoute 0.3.5+win.063 源码。Windows 对应提交记录在 windows-avenroute.rev，发布页同时附带内核源码 ZIP。请用 -CoreSource 指定内核源码目录，脚本会从源码编译内核，并从固定校验的 0.3.4 发行包提取驱动、示例和许可证。

```powershell
.\build-windows.ps1 -Flutter "<path-to-flutter.bat>" -CoreSource "<path-to-AvenRoute>"
```

验证：

```powershell
cargo test --manifest-path native/Cargo.toml
flutter analyze
$env:KAZENLO_TEST_BUNDLE = "$PWD\build\windows\x64\runner\Release"
flutter test --concurrency=1
```

## 说明

Windows 与 Android 分别发布。Windows 请使用本页顶部的版本链接。每个 Release 的说明都会写清该版本实际验证过什么、还有什么未验证（例如管理员 TUN 实流、真实订阅节点连通性），下载前请先读对应版本的说明并核对 SHA-256。内核本身的问题与协议细节见 [AvenRoute](https://github.com/kurumitokisaki12666/AvenRoute)。

安装向导使用 [Inno Setup 简体中文语言文件](https://github.com/jrsoftware/issrc/blob/main/Files/Languages/ChineseSimplified.isl)，来源 blob `d0d44258f51aa3127fc0d1167a7c8be328a9bdcf`，见 [Inno Setup 许可](installer/Inno-LICENSE.txt)。

## 许可证

GPL-3.0，见 [LICENSE](LICENSE)。
