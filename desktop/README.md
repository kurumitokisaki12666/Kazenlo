# Kazenlo Windows · Rust 0.6.6 · Windows x64 本地候选版

这是独立试用版，界面用 Rust 和 Slint，转发由 AvenRoute 0.3.8+win.066 完成。只适用于 Windows x64。未签名，尚未公开发布。只从可信来源取得包，解压到受保护的目录使用。Windows 核心文件不得替换，默认核对编译时固定的内核和 Wintun 文件哈希。此检查不能为客户端本身提供签名保证。

## 试用

1. 完整解压后运行 kazenlo-desktop.exe。首次打开不会自动启动内核或修改代理。先以普通权限试用，切勿覆盖现有 Kazenlo。
2. 直接按「启动」运行本机直连示例。示例仅提供 127.0.0.1 的 HTTP CONNECT 和 SOCKS5 混合入口，端口 17890，默认直接访问目标。它不包含任何远程节点。
3. 在「配置」粘贴可信的 HTTPS 订阅链接、节点链接或 Base64 文本。「批量粘贴」也可读取多行剪贴板文本。导入前会先离线校验，缺少远程提供器缓存时再联网校验。停止时导入会选中新配置，运行时点击配置名称再切换。即使同一域名，订阅也分开保存。HTTP 明文仅建议本地测试。
4. 点击订阅下方的「立即更新」或选中它开启「定时更新」。客户端运行时每 6 小时更新，自动更新失败 15 分钟后重试。切换时尝试热加载并恢复该订阅的手动选择，如监听不兼容，请停止后再切换。更新不保证所有远端提供器都可用。
5. 「代理」先选手动策略组，再选节点。可搜索、单测、整组测速、按延迟排序或停止本轮测速。默认测速目标为 www.gstatic.com/generate_204，设置中可改，最多 12 路并发，单次目标超时 5 秒。测速会向测试站发送请求。已发出的请求可能在取消后才结束。
6. 本地 YAML 使用文件路径，每次启动重读。支持导入基本直连和拒绝规则的旧 TOML，转换到 Mixed。使用自包含配置或绝对路径。「编辑副本」会显示明文凭据，保存成独立 YAML 副本，不改源文件。工具页可备份选中订阅，配置页打开 .kzb 文件恢复为新项。恢复后定时更新默认关闭。
7. 「设置」可更换主题、轻量玻璃、随客户端启动内核、当前会话路由模式及隐藏至托盘。单击托盘图标或再次启动可恢复窗口。隐藏时暂停界面采样并收回工作集。关闭窗口或选择托盘退出将停止自带内核并尝试还原系统代理。

## 运行边界

- 独立目录 %LOCALAPPDATA%\KazenloRustPreview 保存设置、会话锁和代理恢复记录。临时 YAML 含配置和随机控制凭据，仅供内核启动，正常就绪或停止后清理。请勿分享该目录。若发生异常，重新打开程序以尝试清理。
- 运行副本默认仅开放本机 Mixed 入口。订阅固定为 17890，本地 YAML 保留非零 mixed-port，否则使用 17890。禁用单独的 HTTP、SOCKS、redir 和 DNS 监听，控制接口仅在回环地址随机端口开放。不会写回 YAML。
- 系统代理与 TUN 默认关闭。不要与其他正在接管系统网络的客户端并用。日常使用建议继续保留现有已验证版本。
- 仅当需要 TUN 时，先退出其他代理或 VPN，再从受保护的可信目录手动以管理员身份运行。没有单独提权服务。确认启用 TUN 后，如果没有指定 route-address，内核可能接管全局网络。显式 auto-route 为 false 时预览版拒绝切换。远程连接中不要尝试。
- 轻量玻璃以半透明图层和静态高光模拟，未开启实时背景折射。事件页保留最近 150 条，支持搜索、暂停和复制。仅显示脱敏后的部分内核输出类别与客户端事件。加密订阅与备份依赖 Windows DPAPI，仅供同机同账户使用。订阅 URL 与节点信息不存入设置文件。自定义测速地址会明文保存在设置，请不要填写敏感地址。
- 本版使用独立数据目录，更新旧 Rust 预览版前请先退出。安装版为简体中文，默认位于 Program Files，快捷方式名为 Kazenlo Rust。不会卸载 Flutter 版。卸载保留用户数据。
- 「工具」可从本机 Flutter 版导入当前订阅。HTTPS 来源会重新拉取，其他来源使用保存的配置文本。每次手动导入都新建独立配置。远程 HTTP 提供器缓存使用程序分配的路径。
- 「规则」可手动调整顺序、添加、删除、切换原文和按域名诊断 TCP 443。每行一条，例如 DOMAIN-SUFFIX,example.invalid,REJECT，兜底 MATCH,DIRECT 放最后。修改订阅时保存独立覆盖，更新订阅不会覆盖本地规则。恢复原规则会移除整份覆盖。本地文件编辑为新副本，入口端口变化时请先停止内核。
- 「流量统计」按本机用户跨会话累计用量与同名策略数据，保留峰值、连接计数和最近 24 个小时桶。流量有变化时每 15 秒用 DPAPI 加密保存，正常关停前再保存。异常退出可能损失最后一段采样。点两次确认清零。
- 「IP 纯度」由默认浏览器打开所选第三方站点，站点会看到浏览器的网络出口，结果由对应服务提供。浏览器不一定走当前节点，请核对浏览器代理或 TUN。
- 「HTTP 重写」在工具页添加示例，编辑 YAML 后校验并应用。先开启总开关，再按需要切换单条规则。仅处理本机代理收到的明文 HTTP 首个请求，顺序为本地响应、重定向或拒绝、请求头。支持响应头和受限脚本。不会解密 HTTPS，不执行 JavaScript、系统命令或定时任务。重写设置对当前客户端的所有配置生效。只使用可信规则。
- 「设置」可手动检查或开启每日更新。只接受 GitHub 正式版中命名匹配的 Rust Windows x64 安装包，验证来源地址、文件大小及 GitHub SHA-256，复核后放入 updates 目录。安装需自行确认。便携版不会被原地覆盖。没有更新时不会切换到 Flutter 或 Android 版本。

## 新增设置与脚本

- 登录启动使用独立的 Kazenlo Rust 登录项，可选静默托盘。普通权限使用。PowerShell、CMD、Bash 命令只复制到剪贴板。脱敏诊断不包含目标、配置名和凭据。
- 「高级设置」编辑加密保存的 YAML，代理相关变更下次启动内核时生效。delay_timeout_ms 范围 1000–15000。guard 仅在本软件接管系统代理期间每 20 秒检查。bypass 用分号分隔，留空使用默认值。allow_lan 默认关闭，开启时 Mixed 将监听全部 IPv4 接口，必须有有效 authentication，注意防火墙和网络信任范围。
- override_yaml 按顶层字段替换，支持 mode、rules、ipv6、log-level、unified-delay、tcp-concurrent、find-process-mode、hosts、authentication、dns、mixed-port。不要分享设置编辑器内容。
- 「自动换核」默认关闭。开启后每天检查 GitHub AvenRoute 最新稳定版，仅支持符合约定的 Windows x64 ZIP。下载时校验来源、大小和 SHA-256，提取 x64 EXE 与驱动并用 DPAPI 保存摘要。下次启动逐文件复核并锁定，核对控制接口版本。不会热替换运行中进程。更新失败可关闭自动换核后重新启动，恢复随包版本。用户级缓存不提供管理员信任，管理员运行时始终使用随包版。该机制依赖 GitHub 发布者账号及当前 Windows 账户安全，不等同于代码签名。
- 「工具 → HTTP 重写」新增脚本示例。hook_type 可用 http-request 或 http-response，pattern 为完整 URL 正则。script 每行一条，支持 set、delete 及可选方法或状态码条件。单条脚本最多 8192 字节，最多 32 个启用脚本、合计 128 条语句。示例如下，分别放在请求和响应脚本中。

```text
if method=GET set X-Example: yes
```

```text
if status=200 delete X-Example
```

## 源码构建

使用 Windows x64、Rust MSVC stable、Visual Studio C++。在仓库 desktop 目录执行以下命令。Rust 代码复用上级目录 native/src 下的对话框与系统代理模块，以及 assets 下的图标与彩色国旗字体。

```powershell
cargo fmt --all -- --check
cargo clippy --release --locked --all-targets -- -D warnings
cargo test --release --locked
cargo build --release --locked
```

把本次随包 AvenRoute.exe 与 wintun.dll 放在生成的 EXE 旁。换核或自行构建内核时，需核对 desktop/avenroute.rev 和两个文件的 SHA-256，并同步更新 src/engine.rs 中的版本和哈希，重新构建。不可用其他版本的内核替代。

在本地交互式 Windows 桌面执行 py smoke_windows.py <完整 EXE 路径>。该测试用独立临时配置目录及本机回环，自动操作预览窗口，测试端口占用、HTTP CONNECT、SOCKS5、策略切换、重启、隐藏、恢复与关闭。另运行 py subscriptions_windows.py <完整 EXE 路径> 检查订阅与节点。history_windows.py、tools_windows.py 和 node_probe_windows.py 使用相同参数，gateway_windows.py 参数是内核路径。不要在测试期间操作预览窗口。

客户端和内核的许可见 LICENSE，国旗字体来源及许可见 FLAGS-LICENSE.md，Wintun 许可见 WINTUN-LICENSE.txt。
