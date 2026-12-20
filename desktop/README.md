# Kazenlo Windows · 0.7.4 · Windows x64 本地候选版

这是独立试用版，界面用 Rust 和 Slint，转发由 AvenRoute 0.4.2+win.074 完成。只适用于 Windows x64。未签名，尚未公开发布。只从可信来源取得包，解压到受保护的目录使用。Windows 核心文件不得替换，默认核对编译时固定的内核和 Wintun 文件哈希。此检查不能为客户端本身提供签名保证。

## 数据目录

便携版保留 portable.enabled 标记，数据在程序旁的 Data 文件夹。请解压至自己独占可写的目录。安装版默认使用 %LOCALAPPDATA%\KazenloDesktop，已有旧预览版状态时沿用原目录。下文的数据路径以新安装为例。配置受 Windows 当前用户保护，加密备份限同机同账户。关闭窗口默认隐藏到托盘，从托盘退出才会停止内核。内存卡显示私有提交量，不代表常驻物理内存。

## 试用

1. 完整解压后运行 Kazenlo.exe。首次打开不会自动启动内核或修改代理。先以普通权限试用，切勿覆盖现有 Kazenlo。
2. 直接按「启动」运行本机直连示例。示例仅提供 127.0.0.1 的 HTTP CONNECT 和 SOCKS5 混合入口，端口 17890，默认直接访问目标。它不包含任何远程节点。
3. 内核运行时订阅请求走当前本机代理（回环地址直接访问），停止时直接访问。支持显示订阅响应头中的用量。部分分享链接无法解析时保留有效节点并标明警告数量。请在「配置」粘贴可信的 HTTPS 订阅链接、节点链接或 Base64 文本。「批量粘贴」也可读取多行剪贴板文本。导入前会先离线校验，缺少远程提供器缓存时再联网校验。停止时导入会选中新配置，运行时点击配置名称再切换。即使同一域名，订阅也分开保存。HTTP 明文仅建议本地测试。
4. 点击订阅下方的「立即更新」或选中它开启「定时更新」。客户端运行时每 6 小时更新，自动更新失败 15 分钟后重试。切换时尝试热加载并恢复该订阅的手动选择，如监听不兼容，请停止后再切换。更新不保证所有远端提供器都可用。
5. 「代理」先选手动策略组，再选节点。可搜索、单测、整组测速、按延迟排序或停止本轮测速。设置可选择 Google、Cloudflare、小米或自定义测速地址。使用 Google 或 Cloudflare 预设时 DIRECT 测试采用小米连通性地址，其他节点使用选定预设，最多 12 路并发，单次目标超时 5 秒。测速会向测试站发送请求。已发出的请求可能在取消后才结束。
6. 本地 YAML 使用文件路径，每次启动重读。支持导入基本直连和拒绝规则的旧 TOML，按原生双端口运行。使用自包含配置或绝对路径。「编辑副本」会显示明文凭据，保存成独立 YAML 副本，不改源文件。工具页可备份选中订阅，配置页打开 .kzb 文件恢复为新项。恢复后定时更新默认关闭。
7. 「设置」可更换主题、跟随 Windows、切换液体玻璃、随客户端启动内核、当前会话路由模式及隐藏至托盘。单击托盘图标或再次启动可恢复窗口。隐藏时暂停界面采样。选择托盘退出将停止自带内核并尝试还原系统代理。

## 0.7.4 操作提示

- 在「配置」编辑 YAML 或 TOML 时，可把尚未完成的内容存为一份独立草稿。再次保存覆盖前一份草稿。草稿按 Windows 用户加密，关窗重启后点「恢复草稿」继续，不会影响当前运行配置。草稿未包含在工作区备份中。
- 「工具 → IP 纯度 → 轻量检测」向 [IPPure](https://ippure.com/MyIP-Info-API) 请求最多 32 KiB 的结果，显示风险分、住宅与广播标记、出口及归属。服务方可见出口 IP。隐私模式隐藏地址和归属，清除或离开页面会丢弃结果。接口没有返回有效分数时会提示，不会自动启动浏览器。需要其他站点时展开「完整检测网页」，选择站点后才创建 WebView2，可能额外占用数百 MiB。窗口上方的菜单可切换站点。最小化会请求 WebView2 使用较低内存目标。关闭时释放控制器，子进程退出可能有短暂延迟。内存卡仅在窗口打开期间合计该环境的 WebView2 进程工作集，紫色代表检测页。工作集可能重复计算共享页面，和任务管理器的专用内存口径不同。
- 「工具 → 网络测速与诊断」可在未启动内核时使用当前系统网络。内核运行时优先采用实际 HTTP 入口，Gemini 与出口归属地对照会同时使用系统网络。运行中的本机认证入口使用当前生效配置的第一组账号，系统路径不传入该账号。完整网页只自动响应同地址、同端口的 AvenRoute Basic 挑战。重载和停止时旧凭据失效，已发出的请求可能仍在完成。DNS 显示 A、AAAA 记录、TTL 和查询耗时。规则测试可输入域名和端口，例如 example.invalid:8443。
- 带宽测试并行四路下载，每 250 毫秒采样，显示首字节、速率、峰值和接收量，最多约 100 MB 或 10 秒采样。取消后不再接纳本轮结果，阻塞中的网络请求在读取返回或超时后退出。不要在计费网络上随意运行。
- 「日志」点「展开 / 折叠」切换同类连续诊断。隐私模式隐藏配置列表名称、目标和查询 IP，不会替你遮挡第三方网页或原文编辑器中的敏感内容。
- 复测命令为 py -B actions_windows.py <exe>。真实检测需要明确运行 py -B purity_windows.py <exe> --live 0 1 2 3 4 5 0，检测顺序为 IPPure、Ping0、Scamalytics、IPCheck.ing、Sukka、BrowserLeaks、IPPure。仅记录 UI 自动化匹配标记和进程计数，不保存网页或 IP。


- 在设置页右上角选择「高级设置」。点击开关和选项轮换可选值，覆盖项重置后跟随配置。DNS、hosts 与 tun 按层合并，列表替换。prepend-rules 将个人规则插到覆盖后列表前端，不允许 MATCH 或 FINAL。tun.enable 请在概览确认操作。DNS 和 hosts 可添加字段及子项，左侧类型按钮切换文本、数字、开关、列表、分组或空值。先选类型再输入。认证按用户名和密码用冒号连接。原文会显示凭据，避免分享。覆盖参数在下次启动生效。
- 「配置 → 新建 TOML」或「编辑副本」可修改双端口和默认动作，点击「+ 规则」后选择匹配方式和动作，上下箭头决定顺序。「规则 → 编辑规则」修改当前 TOML，保存前须停止内核。若要保留旧版本请使用编辑副本。遇到特殊 TOML 可切换原文，保留原始文件。调整内联规则会改为双中括号格式，编辑时格式和行间注释位置可能变化。
- 「重写」编辑页点「表单」可分字段修改脚本、URL 和本地响应，也可切回原文。表单编辑会重新序列化 YAML，注释不随表单保存。
- 内核版本通知默认关闭。开启后启动时和每六小时只检查正式版元数据。手动更新核对最新 Windows 附件，确认后下载、校验并在下次启动使用。要回退请在高级设置关闭手动内核和每日自动换核。管理员只使用随包内核。
- forms_windows.py 在临时目录用停机配置测试保存与取消。purity::embedded_loopback_proxy 验证 WebView2 访问本机模拟代理，目标为保留测试域名，测试代理拒绝转发。


- 概览显示界面、内核和检测页进程的私有提交量。手动修剪只请求 Windows 修剪这两个进程的工作集，不会强制回收仍在使用的分配。点击监听入口可复制地址。TOML 模式分别显示 HTTP 和 SOCKS5。
- 点击「连通检测」进入网络工具。网站、带宽、IP、DNS 均由用户手动触发。测速会下载对应大小的数据，流式计数。Gemini 会比较 Windows 默认网络与本机代理，默认网络可能已受系统代理或 TUN 影响。IP 归属地、DNS 查询会向对应第三方服务发送请求。
- 配置列表底部可以从 YAML 或旧 TOML 示例新建。编辑副本时可以另存并应用，保留原订阅。运行中入口变化仍需手动停止。导出 YAML 为明文，可能含密码，请妥善保管。
- 设置可用 .kzw 备份所有已导入的加密配置、节点选择与偏好。停止内核后选择受信备份，恢复会追加配置并替换外观、测速及高级偏好。为避免意外更改网络，恢复不切换配置，不导入运行状态，代理守卫、局域网、自动换核及导入配置的定时更新需手动重新开启。独立外部 YAML、流量、登录项和重写文件不在备份范围。选择旧版 JSON 仅离线追加配置，保留有效 HTTPS 订阅来源，不改变现有偏好或当前配置。
- 参见 PARITY.md 的 Flutter Windows 功能对照与差异。cards_windows.py 仅移动隔离测试窗口至当前鼠标下并复位，drafts_windows.py 只使用示例文件。

## 运行边界

- 独立目录 %LOCALAPPDATA%\KazenloDesktop 保存设置、会话锁和代理恢复记录。临时 YAML 含配置和随机控制凭据，仅供内核启动，正常就绪或停止后清理。请勿分享该目录。若发生异常，重新打开程序以尝试清理。
- YAML 运行副本默认仅开放本机 Mixed 入口。订阅固定为 17890，本地 YAML 保留非零 mixed-port，否则使用 17890。禁用单独的 HTTP、SOCKS、redir 和 DNS 监听，控制接口仅在回环地址随机端口开放。不会写回 YAML。
- 系统代理与 TUN 默认关闭。不要与其他正在接管系统网络的客户端并用。日常使用建议继续保留现有已验证版本。
- 仅当需要 TUN 时，先退出其他代理或 VPN，再从受保护的可信目录手动以管理员身份运行。没有单独提权服务。确认启用 TUN 后，如果没有指定 route-address，内核可能接管全局网络。显式 auto-route 为 false 时预览版拒绝切换。远程连接中不要尝试。
- 液体玻璃使用 Rust 在应用背景上计算折射和柔化，鼠标移入点阵图可通过局部透镜放大实时流量。设置中可以关闭，不抓取系统桌面。事件页保留最近 1500 条，支持按来源筛选、搜索、暂停、复制全部筛选结果或最近 50 条。仅显示脱敏后的部分内核输出类别与客户端事件。加密订阅与备份依赖 Windows DPAPI，仅供同机同账户使用。订阅 URL 与节点信息不存入设置文件。自定义测速地址会明文保存在设置，请不要填写敏感地址。
- 本版使用独立数据目录，更新旧 Rust 预览版前请先退出。安装版为简体中文，默认位于 Program Files，快捷方式名为 Kazenlo。不会卸载 Flutter 版。卸载保留用户数据。
- 「工具」可从本机 Flutter 版导入当前订阅。HTTPS 来源会重新拉取，其他来源使用保存的配置文本。每次手动导入都新建独立配置。远程 HTTP 提供器缓存使用程序分配的路径。
- 「规则」可手动调整顺序、添加、删除、切换原文和按域名及自选端口诊断 TCP（默认 443）。每行一条，例如 DOMAIN-SUFFIX,example.invalid,REJECT，兜底 MATCH,DIRECT 放最后。修改订阅时保存独立覆盖，更新订阅不会覆盖本地规则。恢复原规则会移除整份覆盖。本地文件编辑为新副本，入口端口变化时请先停止内核。
- 「流量统计」按本机用户跨会话累计用量与同名策略数据，保留峰值、连接计数和最近 24 个小时桶。流量有变化时每 15 秒用 DPAPI 加密保存，正常关停前再保存。异常退出可能损失最后一段采样。点两次确认清零。
- 「IP 纯度」点击站点后才创建内置 WebView2 独立窗口，使用 InPrivate 模式，可后退、重新检测。需安装 Microsoft Edge WebView2 Runtime。一次打开一个站点，切换路径后请关闭检测窗口并重新打开。代理路径走本机 HTTP 端口，实际出口由分流决定。系统网络仍可能经过现有代理或 TUN。检测方可见出口 IP，结果按第三方页面展示，不生成本地评分。弹窗、下载及权限申请已禁用，部分站点的交互可能受限。
- 「HTTP 重写」在工具页添加示例，编辑 YAML 后校验并应用。先开启总开关，再按需要切换单条规则。默认只处理明文 HTTP 首个请求，顺序为本地响应、重定向或拒绝、请求头。支持响应头和受限脚本。可选域名 HTTPS 调试、受限 JavaScript 和定时标头任务，不提供系统命令。重写设置对当前客户端的所有配置生效。只使用可信规则。
- 「设置」可手动检查或开启每日更新。只接受 GitHub 正式版中命名匹配的 Windows x64 安装包，验证来源地址、文件大小及 GitHub SHA-256，复核后放入 updates 目录。安装需自行确认。便携版不会被原地覆盖。没有更新时不会切换到 Flutter 或 Android 版本。

## 新增设置与脚本

- 登录启动使用独立的 Kazenlo 登录项，可选静默托盘。普通权限使用。PowerShell、CMD、Bash 命令只复制到剪贴板。脱敏诊断不包含目标、配置名和凭据。
- 「高级设置」用表单或原文编辑加密保存的 YAML，代理相关变更下次启动内核时生效。delay_timeout_ms 范围 1000–15000。guard 仅在本软件接管系统代理期间每 20 秒检查。bypass 用分号分隔，留空使用默认值。allow_lan 默认关闭，开启时 Mixed 将监听全部 IPv4 接口，必须有有效 authentication，注意防火墙和网络信任范围。
- override_yaml 按顶层字段替换，支持 mode、rules、ipv6、log-level、unified-delay、tcp-concurrent、find-process-mode、hosts、authentication、dns、mixed-port。不要分享设置编辑器内容。
- 「自动换核」默认关闭。开启后每天检查 GitHub AvenRoute 最新稳定版，仅支持符合约定的 Windows x64 ZIP。下载时校验来源、大小和 SHA-256，提取 x64 EXE 与驱动并用 DPAPI 保存摘要。下次启动逐文件复核并锁定，核对控制接口版本。不会热替换运行中进程。更新失败可关闭自动换核后重新启动，恢复随包版本。用户级缓存不提供管理员信任，管理员运行时始终使用随包版。该机制依赖 GitHub 发布者账号及当前 Windows 账户安全，不等同于代码签名。
- 「工具 → HTTP 重写」新增脚本示例。hook_type 可用 http-request 或 http-response，pattern 为完整 URL 正则。旧式 script 每行一条，支持 set、delete 及可选方法或状态码条件。单条脚本最多 8192 字节，最多 32 个启用脚本、合计 128 条语句。示例如下，分别放在请求和响应脚本中。

```text
if method=GET set X-Example: yes
```

```text
if status=200 delete X-Example
```

## 源码构建

使用 Windows x64、Rust MSVC stable、Visual Studio C++。在仓库 desktop 目录执行以下命令。源码 ZIP 省略旧版二进制测试样本，编译无需该文件。完整测试前请从 Kazenlo 提交 7e6d6c375 的 vendor 目录取 AvenRoute-0.2.6-windows-x86_64.zip，执行 `./prepare-test-fixture.ps1 -Archive <本地文件路径>`。将环境变量 KAZENLO_TEST_CORE 设为随包 AvenRoute.exe 的绝对路径以运行中文认证集成测试。Rust 代码复用上级目录 native/src 下的对话框与系统代理模块，以及 assets 下的图标与彩色国旗字体。

```powershell
cargo fmt --all -- --check
cargo clippy --release --locked --all-targets -- -D warnings
cargo test --release --locked
cargo build --release --locked
```

把本次随包 AvenRoute.exe 与 wintun.dll 放在生成的 EXE 旁。换核或自行构建内核时，需核对 desktop/avenroute.rev 和两个文件的 SHA-256，并同步更新 src/engine.rs 中的版本和哈希，重新构建。不可用其他版本的内核替代。

在本地交互式 Windows 桌面执行 py smoke_windows.py <完整 EXE 路径>。该测试用独立临时配置目录及本机回环，自动操作预览窗口，测试端口占用、HTTP CONNECT、SOCKS5、策略切换、重启、隐藏、恢复与关闭。另运行 py subscriptions_windows.py <完整 EXE 路径> 检查订阅与节点。history_windows.py、tools_windows.py 和 node_probe_windows.py 使用相同参数，gateway_windows.py 参数是内核路径。不要在测试期间操作预览窗口。

客户端和内核的许可见 LICENSE，国旗字体来源及许可见 FLAGS-LICENSE.md，Wintun 许可见 WINTUN-LICENSE.txt。

## TOML 原文

在「配置」打开 UTF-8 TOML 或从示例开始。编辑后点「导出」，在文件对话框选择 .toml 目标，覆盖前确认。语法错误会报告行列。原文直接写入，不经 YAML 序列化。包含未知字段的 TOML 也能保存。文件可能含敏感值，请保存在个人目录。

「校验并另存」会校验旧版 AvenRoute TOML 与运行副本，并将原文和副本一同保存在本机加密配置中。选择该项后点「编辑副本」重新打开原文。「另存并应用」会切换配置。启动时将原文作为 .toml 交给内核，直接监听 socks5 和 http_connect，不启动 Mixed。两个入口须为不同的回环地址且端口非零。启动前检查占用，收到两个地址和控制 API 的就绪通知后再分别探测。系统代理使用 HTTP 入口。切换到 TOML 或从 TOML 切走前请停止内核。规则页可在停止后保存到当前配置，旧规则覆盖需先恢复。导出 YAML 保留兼容副本，YAML 专属覆盖不应用于原生 TOML。旧版已丢失原文的导入项需重新打开原始文件。

## 本机 HTTPS 调试与 JavaScript

仅对自己管理且授权调试的测试服务开启。工具 → HTTP 重写 → HTTPS 调试可添加配置，在编辑器中修改后保存。证书由用户提供，客户端与内核都不会安装系统证书。请在 %LOCALAPPDATA%\KazenloDesktop\local-tls 目录放置 server.pem（服务端证书链）、server-key.pem（对应 PEM 私钥）和 origin-ca.pem（验证测试源站的一张 CA 证书）。限定目录访问权限，不要把私钥放入配置、备份或日志。测试客户端应单独信任测试证书，证书需匹配目标域名或回环 IP。仅使用明确知道内容的本地脚本。

示例适用于由本机客户端经 CONNECT 访问的自有 127.0.0.1:8443 服务。需要 DIRECT 路由、明确的小写域名或回环 IP 和端口、相同的 Host 标头。支持 HTTP/1.1 单次交换与 HTTP/2 多路复用。空闲 60 秒关闭，不支持协议升级或通配拦截。无匹配时照常透传。关闭前将 mitm.enabled 改回 false。更换证书后重新应用配置。若证书移走导致无法恢复，在停机状态进入「工具 → HTTP 重写」关闭总开关后再启动，原有规则仍保留。

~~~yaml
enabled: true
mitm:
  enabled: true
  hostnames: ["127.0.0.1:8443"]
  skip_server_cert_verify: false
scripts:
  - id: demo
    name: 本机响应
    pattern: '^https://127[.]0[.]0[.]1:8443/'
    hook_type: http-response
    script: |
      js:
      if (status === 200) return {"X-Result": "ok", "X-Old": null};
~~~

js: 后为同步函数体，请求提供 method 字符串，响应提供 status 数字。标头脚本不提供正文、原始标头、文件或网络接口。返回对象最多含 16 个 X- 标头，字符串为设置，null 为删除，不返回值则不修改。每次新建 QuickJS 环境，标头脚本堆限额 2 MiB，执行中断检查预算 30 毫秒，最多 4 个并发执行。执行失败会拒绝请求或中止响应。运行时与内核共用进程，资源限制不等于进程隔离。

## 域名、正文和定时任务

在「工具 → 重写」添加示例，修改 YAML 后应用。mitm.hostnames 最多 16 个精确地址，如 localhost:8443，每项须包含端口，默认 HTTPS 也写 :443。所有地址必须由同一张已提供的证书覆盖。证书不匹配时拒绝应用整组规则。仅适用于从回环接入、经 DIRECT 出站的 HTTP CONNECT。未命中名单的连接按原路径透传。内核不签发证书、不自动信任证书、不跳过上游验证。仅用于自己的测试服务，避免对敏感流量启用正文脚本。

请求和响应正文示例可加到 scripts 数组。以下正则仅匹配测试地址，改为实际测试域名时也需同步更新证书与 hostnames。

~~~yaml
  - id: input
    name: 修改请求
    hook_type: request-body
    pattern: '^https://localhost:8443/demo$'
    script: |
      js: return body.replaceAll('before', 'after');
  - id: output
    name: 修改响应
    hook_type: response-body
    pattern: '^https://localhost:8443/demo$'
    script: |
      js: return body.replaceAll('after', '完成');
  - id: refresh
    name: 定期刷新标头
    hook_type: cron
    interval_seconds: 60
    pattern: '^https://localhost:8443/demo$'
    script: |
      js: return {'X-Refresh': String(Date.now())};
~~~

正文脚本接受 body 字符串，返回字符串。仅用于自己有权调试的文本流量，避免涉及凭据。明文 HTTP 只对回环 IP 生效。CONNECT 解密需自备证书、回环接入及 DIRECT 路由。TLS 两侧独立通过 ALPN 协商 HTTP/2 或 HTTP/1.1，HTTP/2 每连接最多 16 个并发流。HTTP/1.1 客户端每次交换后关闭连接。调试正文仍不纳入普通中继计数。

- request-body 和 response-body 处理 UTF-8 文本和 JSON，解压后及改写后各限 1 MiB。支持 gzip、deflate（zlib 格式）、br，改写后以原编码重新压缩，重算长度并去除旧摘要和 ETag。不要同时配置命中同一方向的整段与逐行规则。
- request-stream、response-stream 按行读取，有完整一行即交给脚本，保留 CRLF、LF、空行和文件末尾未换行记录。每行含换行最多 128 KiB，没有整条消息总长度限制。SSE 与 NDJSON 在匹配正文规则时自动逐行处理。脚本收到整行，含 SSE 的 data 前缀。流式消息解压后按未压缩数据发送。脚本没有跨行共享状态。
- 同时最多 8 个正文转换。每次 JS 调用使用新环境，正文堆上限 12 MiB，执行中断预算 120 毫秒。超限、非法 UTF-8、分段响应、不支持的编码及脚本错误会中止相应请求或流。范围请求、二进制和超大单行不适用。
- 重写页支持单条「删除…」，先在 YAML 草稿预览，取消保留原配置，校验并应用后生效。

### 终端命令

PowerShell、CMD、Bash 命令分别使用当前 HTTP 与 SOCKS5 入口。HTTP_PROXY 和 HTTPS_PROXY 指向 HTTP 入口，ALL_PROXY 使用 socks5h。Mixed 模式共用端口。仅生成命令，复制不会改变网络。

### Cron

每项仅填写 interval_seconds（1 至 86400 秒）或 cron 其中之一，最多 8 个任务。间隔任务约 1 秒后首次执行。日历任务用 UTC 五段，依次为分钟、小时、日、月、星期。支持星号、列表、范围、步长、英文月份和星期缩写，星期日为 0 或 7。日和星期同时指定时任一匹配即触发。当前配置存续期间同一分钟只执行一次，不补跑休眠期间的任务。重新应用会重置状态。未提供秒字段、时区设置或任意系统命令。结果仅刷新匹配请求的 X- 标头。失败清空结果。示例可加入 scripts 数组。

~~~yaml
  - id: weekday
    name: 工作日刷新
    hook_type: cron
    cron: "*/15 9-17 * * MON-FRI"
    pattern: '^https://localhost:8443/demo$'
    script: |
      js: return {'X-Refresh': String(Date.now())};
~~~

运行 py -B dual_windows.py 客户端路径 检查双端口。运行 py -B tls_windows.py 内核路径 和 py -B streams_windows.py 内核路径 检查域名、压缩、HTTP/2、流式与调度，需要 OpenSSL 和 Node.js。所有证书仅在临时目录创建。
