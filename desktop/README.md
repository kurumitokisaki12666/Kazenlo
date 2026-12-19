# Kazenlo Windows · Rust 预览版

这是独立试用版，界面用 Rust 和 Slint，转发由 AvenRoute 0.3.6+win.064 完成。只适用于 Windows x64。未签名，尚未公开发布。只从可信来源取得包，解压到受保护的目录使用。Windows 核心文件不得替换，预览版只接受本次验证的内核和 Wintun 文件哈希。此检查不能为客户端本身提供签名保证。

## 试用

1. 完整解压后运行 kazenlo-desktop.exe。首次打开不会自动启动内核或修改代理。先以普通权限试用，切勿覆盖现有 Kazenlo。
2. 直接按「启动」运行本机直连示例。示例仅提供 127.0.0.1 的 HTTP CONNECT 和 SOCKS5 混合入口，端口 17890，默认直接访问目标。它不包含任何远程节点。
3. 使用自己的配置时，停止内核后在「配置」选择可信的 UTF-8 Mihomo YAML 文件。记住的是源路径，启动时重新读取。请选择自包含文件或使用绝对路径，文件型规则与 Provider 的相对路径基于预览版数据目录。避免选择来源不明或含敏感文件路径的配置。
4. 「代理」选择策略组，再选手动组成员。「常用节点」展示当前策略组中正在选择的成员及前几项。实际转发仍由规则决定。测速会通过当前组成员请求 www.gstatic.com/generate_204，最多八路并发。只有点击后才会发起这项检测。
5. 「设置」可切换当前会话的路由模式、关闭轻量玻璃、隐藏到托盘。单击托盘图标或再次启动程序可恢复窗口。关闭主窗口或从托盘退出将停止自带内核并尝试还原本程序接管的系统代理。

## 运行边界

- 独立目录 %LOCALAPPDATA%\KazenloRustPreview 保存设置、会话锁和代理恢复记录。临时 YAML 含配置和随机控制凭据，仅供内核启动，正常就绪或停止后清理。请勿分享该目录。若发生异常，重新打开程序以尝试清理。
- 运行副本仅开放本机 Mixed 入口。保留非零 mixed-port，否则使用 17890。禁用单独的 HTTP、SOCKS、redir 和 DNS 监听，控制接口仅在回环地址随机端口开放。不会写回 YAML。
- 系统代理与 TUN 默认关闭。未做本预览版的真实注册表与管理员网卡切换验收。不要与其他正在接管系统网络的客户端并用。日常使用建议继续保留现有已验证版本。
- 仅当需要 TUN 时，先退出其他代理或 VPN，再从受保护的可信目录手动以管理员身份运行。没有单独提权服务。确认启用 TUN 后，如果没有指定 route-address，内核可能接管全局网络。显式 auto-route 为 false 时预览版拒绝切换。远程连接中不要尝试。
- 轻量玻璃以半透明图层和静态高光模拟，未开启实时背景折射。当前只有深色。日志仅记录客户端事件。订阅管理、TOML、完整日志、更新器与安装升级仍使用原客户端。本预览使用独立的配置和会话，未迁移旧数据。

## 源码构建

使用 Windows x64、Rust MSVC stable、Visual Studio C++。在仓库 desktop 目录执行以下命令。Rust 代码复用上级目录 native/src 下的对话框与系统代理模块，以及 assets 下的图标与彩色国旗字体。

```powershell
cargo fmt --all -- --check
cargo clippy --release --locked --all-targets -- -D warnings
cargo test --release --locked
cargo build --release --locked
```

把本次随包 AvenRoute.exe 与 wintun.dll 放在生成的 EXE 旁。换核或自行构建内核时，需核对 windows-avenroute.rev 和两个文件的 SHA-256，并同步更新 src/engine.rs 中的版本和哈希，重新构建。不可用其他版本的内核替代。

在本地交互式 Windows 桌面执行 py smoke_windows.py <完整 EXE 路径>。该测试用独立临时配置目录及本机回环，自动操作预览窗口，测试端口占用、HTTP CONNECT、SOCKS5、策略切换、重启、隐藏、恢复与关闭。不要在测试期间操作预览窗口。

客户端和内核的许可见 LICENSE，国旗字体来源及许可见 FLAGS-LICENSE.md，Wintun 许可见 WINTUN-LICENSE.txt。
