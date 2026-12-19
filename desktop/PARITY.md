# Windows 功能对照 · Kazenlo Rust 0.7.0

范围为同仓库 lib 下的 Flutter 桌面页面与 desktop/src 的 Rust 客户端。只列 Windows。可操作的入口与本轮实际测试分开记录。

| Flutter 来源 | Rust 版实现 | 本轮验证及差异 |
|---|---|---|
| overview.dart 活动 | 概览，60 秒点阵、上下行、跨会话累计、活动连接 | 回环传输、重启累计通过。统计页另列开始时间、运行时长、实时速度和策略峰值 |
| overview.dart 网络 | 当前选择、模式、系统代理、运行时 TUN、常用节点、测速 | 实测手动组切换。系统代理、TUN 未操作 |
| overview.dart 内存 | 工作集合计、双色分段、两个进程明细、手动修剪 | 实窗采样颜色及修剪后监听检查。工作集不等于私有提交 |
| overview.dart 入口、版本和诊断 | Mixed、控制地址、复制、版本检查、连通检测 | 内核启动与端口冲突已测。复制、外网与线上更新未测 |
| theme.dart / main.dart | 深浅及跟随 Windows、应用背景折射、实时图表透镜、静态模式 | 实窗深浅切换、玻璃开关及图表像素对照。不截取其他窗口，不复刻 Flutter 的全屏捕获路径 |
| proxies_page.dart | 分组选择、单节点与并发测速、取消、搜索、排序、记住选择 | 本地 24 个 SOCKS5 节点与独立配置切换已测。采用列表布局 |
| config_page.dart | 订阅 URL、节点、Base64、批量、导入、定时更新、改名、删除、加密备份、导出 YAML | 测试订阅拉取、失败保留、版间隔离、YAML 副本。真实账号及文件选择对话框未测 |
| config.dart / editor_draft.dart | 新建 YAML、旧 TOML 示例、另存、另存并应用、规则表格与原文 | 两种示例均实窗验证。原生 TOML 使用独立的 HTTP CONNECT 和 SOCKS5 端口，切换需停止，规则通过原文修改。原文单独保存并随本地副本加密备份，未知字段可编辑导出 |
| rules_page.dart | 搜索、按域名诊断、增删排序、恢复原规则 | 实测顺序、拒绝与回退，复杂配置使用原文 |
| connections_page.dart | 目标、协议、路径、上下行、搜索、隐私显示、断开全部 | 实测连接与转发，未专门验证断开全部 |
| logs_page.dart | 客户端、stdout、stderr 来源筛选、搜索、暂停、复制筛选结果或最近 50 条、清空 | 保留最近 150 条分类脱敏事件。相邻同类 stderr 折叠，不保留可能含敏感信息的原始日志 |
| tools_page.dart / stats_page.dart | 策略累计、峰值、小时、重置、加密检查点 | 真实进程重启及重置测试。托盘按 15 秒检查点保存 |
| network_tools_page.dart | 三个下载源、十站点检测、Gemini 双路径、出口归属地、DoH A/AAAA、规则诊断 | WinHTTP 经回环代理验证状态和流式计数，外部服务未请求。DNS 服务使用 Google，带宽报告为整次下载平均值 |
| ip_purity_page.dart | 六个第三方检测入口 | 系统浏览器打开，不提供内嵌 WebView。未打开外站 |
| rewrite_page.dart | URL、Map Local、请求与响应头、脚本、逐条开关和 YAML 管理 | 新增单项删除草稿与确认。自有 HTTPS 调试支持 HTTP/2，回环 HTTP 使用 HTTP/1.1。QuickJS 支持压缩文本正文、逐行处理和 UTC 五段 cron。无自动签发或任意系统任务 |
| settings_page.dart | 外观、启动、静默、隐私、测速、代理守卫、LAN、终端（含双端口 ALL_PROXY）、绕过、全局覆盖、诊断导出 | 静默唤醒、端口覆盖及设置校验已测。部分参数用高级 YAML；未写系统登录项或修改网络 |
| settings_page.dart 备份 | .kzb 单配置、.kzw 配置库和偏好、旧版当前订阅导入 | 加密往返及防篡改测试。新格式为同账户备份。Flutter JSON 只离线追加 profiles 及未包含的 saved，不带入旧登录项、网络选项、内核路径和定时任务 |
| app_model.dart 更新 | 正式通道客户端包校验与下载，普通权限下下次启动换核 | 本地归档、版本、摘要与回退测试。安装需手动确认，管理员仅运行随包内核 |
| main.dart 托盘 | 后台转发、单实例唤醒、停止并退出 | 150% 缩放实窗、托盘、恢复、退出清理已测 |

未迁移 Android VPN、分应用和移动端专用选项。系统网络、真实订阅、第三方服务与管理员安装未纳入本轮实测。
