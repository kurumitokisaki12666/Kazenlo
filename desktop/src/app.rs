#[path = "profiles.rs"]
mod profiles;
#[path = "tools.rs"]
pub(crate) mod tools;
use crate::{
    controller::Result,
    engine::{self, Engine},
    library, sysproxy,
    traffic::{Traffic, human},
    ui::{Desktop, Entry},
};
use serde_json::{Value as Json, json};
use slint::{ComponentHandle, ModelRc, Weak};
use std::{
    collections::{HashMap, VecDeque},
    fs,
    net::TcpStream,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc::{self, Receiver, Sender},
    },
    thread,
    time::{Duration, Instant},
};

#[derive(Default, Clone)]
struct Item(String, String, bool, String, Option<(String, bool, bool)>);
impl Item {
    fn new(name: impl Into<String>, note: impl Into<String>) -> Self {
        Self(name.into(), note.into(), false, String::new(), None)
    }
    fn act(mut self, action: impl Into<String>, chosen: bool) -> Self {
        self.2 = chosen;
        self.3 = action.into();
        self
    }
}
fn usage_parts(name: &str) -> (f32, String) {
    let pct = name
        .split(" · ")
        .find_map(|s| s.strip_suffix('%')?.parse::<f32>().ok())
        .filter(|n| n.is_finite())
        .map(|n| (n / 100.).clamp(0., 1.))
        .unwrap_or(-1.);
    (
        pct,
        name.split_once(" · 到期 ")
            .map(|(_, v)| v.trim_end_matches(" UTC").to_owned())
            .unwrap_or_default(),
    )
}
#[test]
fn real_usage_only() {
    assert_eq!(
        usage_parts("手动 · 37.5% · 到期 2030-01-01 UTC"),
        (0.375, "2030-01-01".into())
    );
    assert_eq!(usage_parts("手动").0, -1.);
    assert_eq!(usage_parts("手动 · 125%").0, 1.);
}
#[test]
fn card_keeps_identity_and_separates_expiry() {
    use slint::Model;
    let mut row = Item::new("demo", "3 节点").act("id", true);
    row.4 = Some((
        " · 已用 3 / 8 GiB · 37.50% · 到期 2030-01-01 UTC".into(),
        true,
        true,
    ));
    let cards = model(vec![row, Item::new("local", "1 节点").act("id2", false)]);
    let a = cards.row_data(0).unwrap();
    assert!(a.scheduled && a.online && a.chosen && a.action == "id");
    assert_eq!(a.usage, 0.375);
    assert_eq!(a.expires, "2030-01-01");
    assert!(!a.quota.contains("到期"));
    let b = cards.row_data(1).unwrap();
    assert!(!b.online && !b.scheduled && !b.chosen && b.usage < 0.);
}
fn model(items: Vec<Item>) -> ModelRc<Entry> {
    ModelRc::from(
        items
            .into_iter()
            .map(|Item(name, note, chosen, action, card)| {
                let (name, flag) = if action.starts_with("select:") || action.starts_with("group:")
                {
                    crate::flags::split(&name)
                } else {
                    (name, Default::default())
                };
                let (meter, online, scheduled) = card.unwrap_or_default();
                let (usage, expires) = usage_parts(&meter);
                let quota = meter
                    .split(" · 到期 ")
                    .next()
                    .unwrap_or("")
                    .trim_start_matches(" · ");
                Entry {
                    online,
                    scheduled,
                    quota: quota.into(),
                    usage,
                    expires: expires.into(),
                    delay: note
                        .strip_suffix(" ms")
                        .and_then(|n| n.parse().ok())
                        .unwrap_or_else(|| {
                            if note.contains("超时") || note.contains("失败") {
                                -1
                            } else {
                                0
                            }
                        }),
                    flag,
                    name: name.into(),
                    note: note.into(),
                    chosen,
                    action: action.into(),
                }
            })
            .collect::<Vec<_>>()
            .as_slice(),
    )
}

type Commit = Box<dyn FnOnce(&mut App) -> Result<()> + Send>;
pub enum Event {
    Validated(Result<Commit>),
    Action(String),
    Measured(u64, bool, Vec<(String, String)>),
    Open(PathBuf),
    Workspace(PathBuf, bool),
    Export(PathBuf, bool),
    WriteToml(PathBuf, String),
    Backup(PathBuf),
    UpdateInfo(Result<String>),
    ManualCore(Result<(String, bool)>),
    Downloaded(PathBuf, bool, Box<Result<crate::library::Profile>>),
    Visible(bool),
    Quit,
    Delay(u64, String, Result<u64>),
}
fn text(v: &Json) -> &str {
    v.as_str().unwrap_or("")
}
fn number(v: &Json) -> u64 {
    v.as_u64().unwrap_or(0)
}
fn system_light() -> Option<bool> {
    use windows_sys::Win32::System::Registry::*;
    let wide = |s: &str| s.encode_utf16().chain(Some(0)).collect::<Vec<_>>();
    let mut light = 0u32;
    let mut size = 4u32;
    let code = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            wide(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize").as_ptr(),
            wide("AppsUseLightTheme").as_ptr(),
            RRF_RT_REG_DWORD,
            std::ptr::null_mut(),
            std::ptr::addr_of_mut!(light).cast(),
            &mut size,
        )
    };
    (code == 0).then_some(light != 0)
}
fn mode_name(m: &str) -> &'static str {
    match m {
        "global" => "全局模式",
        "direct" => "直连模式",
        _ => "规则模式",
    }
}

pub(crate) struct App {
    validating: bool,
    view: Weak<Desktop>,
    dir: PathBuf,
    send: Sender<Event>,
    core: Option<Engine>,
    profile: Option<PathBuf>,
    profiles: Vec<crate::library::Summary>,
    retry: HashMap<PathBuf, u64>,
    apply_next: bool,
    expand_logs: bool,
    log_source: usize,
    measure_id: u64,
    measure_cancel: Arc<AtomicBool>,
    measuring: bool,
    results: Vec<(String, String)>,
    tool_view: String,
    book: Option<crate::history::Book>,
    stats: Json,
    rewrites: Json,
    checking: bool,
    automatic: bool,
    notify_kernel: bool,
    next_notice: u64,
    auto_kernel: bool,
    mask_hosts: bool,
    next_check: u64,
    auto_start: bool,
    paused: Option<VecDeque<String>>,
    fetching: bool,
    search: String,
    sort_delay: bool,
    probe: String,
    page: i32,
    glass: bool,
    light: bool,
    system_theme: bool,
    theme_poll: u64,
    visible: bool,
    notice: String,
    history: VecDeque<String>,
    traffic: Traffic,
    stream: Option<TcpStream>,
    groups: Json,
    group: String,
    mode: String,
    delays: HashMap<String, Result<u64>>,
    serial: u64,
    pending: usize,
    cancel: Arc<AtomicBool>,
    rule_filter: u8,
    purity_system: bool,
    risk_task: bool,
    show_sites: bool,
    rules: Vec<Item>,
    connections: Vec<Item>,
    count: usize,
}
pub(crate) fn mutates_config(s: &str) -> bool {
    matches!(
        s.split(':').next(),
        Some(
            "ext"
                | "use"
                | "refresh"
                | "power"
                | "sample"
                | "open"
                | "Open"
                | "delete"
                | "import"
                | "draft"
                | "toml"
                | "copy-draft"
                | "copy-toml"
                | "apply-toml"
                | "card"
                | "replace"
                | "apply-draft"
                | "rename"
                | "scheduled"
                | "restore-workspace"
                | "new-yaml"
                | "new-toml"
                | "edit"
                | "paste"
                | "save"
                | "tool"
                | "stash"
                | "interval"
                | "restore-draft"
                | "write-toml"
        )
    )
}
#[test]
fn validation_interlock() {
    for c in [
        "open",
        "sample",
        "delete",
        "import:test",
        "draft:test",
        "toml:test",
        "apply-draft:test",
        "apply-toml:test",
        "card:delete:a",
        "replace:a",
        "power",
        "use:x",
        "refresh:x",
        "ext:save:x",
    ] {
        assert!(mutates_config(c))
    }
    assert!(!mutates_config("page:3"));
}
impl App {
    fn in_log(&self, s: &str) -> bool {
        let out = s.contains("stdout ·");
        let err = s.contains("stderr ·");
        match self.log_source {
            1 => !out && !err,
            2 => out,
            3 => err,
            _ => true,
        }
    }
    fn log(&mut self, s: impl Into<String>) {
        let stamp = crate::library::now() % 86400;
        self.history.push_front(format!(
            "{:02}:{:02}:{:02}   {}",
            stamp / 3600,
            stamp / 60 % 60,
            stamp % 60,
            s.into()
        ));
        self.history.truncate(1500);
    }
    fn profile_name(&self) -> String {
        if let Some(v) = self
            .profiles
            .iter()
            .find(|v| Some(&v.file) == self.profile.as_ref())
        {
            return v.title.clone();
        }
        self.profile
            .as_ref()
            .and_then(|p| p.file_name())
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "本机直连示例".into())
    }
    fn native_source(&self) -> Result<Option<String>> {
        let Some(file) = self.profile.as_ref().filter(|p| library::managed(p)) else {
            return Ok(None);
        };
        let p = library::Profile::load(file)?;
        if p.toml_source.is_some() && p.overrides.is_some() {
            return Err("此 TOML 有旧版规则覆盖，请先恢复原规则或导出 YAML".into());
        }
        Ok(p.toml_source)
    }
    fn read_profile(&self) -> Result<String> {
        if let Some(p) = &self.profile {
            if crate::library::managed(p) {
                return crate::library::Profile::load(p)?.runtime(17890);
            }
            if fs::metadata(p)
                .map_err(|_| "配置文件已移走，请重新选择")?
                .len()
                > 8 * 1024 * 1024
            {
                return Err("配置超过 8 MiB".into());
            }
            fs::read_to_string(p).map_err(|_| "请使用 UTF-8 编码的 YAML 文件".into())
        } else {
            Ok(engine::SAMPLE.into())
        }
    }
    fn members(&self) -> Vec<String> {
        self.groups["proxies"][&self.group]["all"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|s| s.as_str().map(str::to_owned))
            .collect()
    }
    fn current(&self) -> &str {
        if self.core.is_none() {
            return "未连接";
        }
        if self.mode == "direct" {
            return "DIRECT";
        }
        if self.group.is_empty() {
            return if self.profile.is_none() {
                "DIRECT"
            } else {
                "按配置"
            };
        }
        text(&self.groups["proxies"][&self.group]["now"])
    }
    fn node(&self, name: &str) -> Item {
        let delay = match self.delays.get(name) {
            Some(Ok(v)) => format!("{v} ms"),
            Some(Err(e)) => e.clone(),
            None => text(&self.groups["proxies"][name]["type"]).to_string(),
        };
        Item::new(name, delay).act(format!("select:{name}"), name == self.current())
    }
    fn rows(&mut self) -> (String, String, Vec<Item>) {
        let mut button = String::new();
        let mut rows: Vec<Item> = Vec::new();
        let mut title = String::new();
        let running = self.core.is_some();
        match self.page {
            1 => {
                if running {
                    title = if self.group.is_empty() {
                        "当前配置没有手动选择组".into()
                    } else {
                        format!("策略组 · {}", self.group)
                    };
                    if !self.group.is_empty() {
                        button = if self.pending > 0 {
                            format!("停止 · {}", self.pending)
                        } else {
                            "全部测速".into()
                        };
                    }
                    for g in self.groups["groupOrder"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(Json::as_str)
                    {
                        rows.push(
                            Item::new(g, text(&self.groups["proxies"][g]["type"]))
                                .act(format!("group:{g}"), g == self.group),
                        );
                    }
                    let mut members = self.members();
                    if self.sort_delay {
                        members.sort_by_key(|n| {
                            self.delays
                                .get(n)
                                .and_then(|r| r.as_ref().ok())
                                .copied()
                                .unwrap_or(u64::MAX)
                        });
                    }
                    rows.extend(members.iter().map(|n| self.node(n)));
                } else {
                    title = "启动后查看配置中的策略组和节点".into();
                }
            }
            2 => {
                title = if self.fetching {
                    "正在下载并校验，当前代理保持运行…"
                } else {
                    "订阅与本地配置 · 仅导入可信来源"
                }
                .into();
                button = "本地文件".into();
                rows = self.profile_rows();
            }
            3 => {
                button = "编辑规则".into();
                title = if running {
                    format!("已加载 {} 条规则 · 按配置顺序", self.rules.len())
                } else {
                    "启动后查看分流规则".into()
                };
                let visible = self
                    .rules
                    .iter()
                    .filter(|r| match self.rule_filter {
                        1 => r.1 != "未启用",
                        2 => r.1 == "未启用",
                        _ => true,
                    })
                    .cloned()
                    .collect();
                return (title, button, visible);
            }
            4 => {
                if running {
                    button = "断开全部".into();
                }
                title = if running {
                    if self.count > self.connections.len() {
                        format!(
                            "{} 条活动连接 · 显示前 {} 条",
                            self.count,
                            self.connections.len()
                        )
                    } else {
                        format!("{} 条活动连接 · 每秒更新", self.count)
                    }
                } else {
                    "内核已停止".into()
                };
                return (title, button, self.connections.clone());
            }
            5 => {
                title = format!(
                    "{} · UTC · 最近 1500 条",
                    ["全部来源", "客户端", "stdout", "stderr"][self.log_source]
                );
                button = "清空".into();
                if self.expand_logs {
                    title.push_str(" · 已展开");
                }
                let mut prior = None;
                let mut repeats = 0;
                for s in self
                    .paused
                    .as_ref()
                    .unwrap_or(&self.history)
                    .iter()
                    .filter(|s| self.in_log(s))
                {
                    let label = s.get(11..).unwrap_or(s);
                    if !self.expand_logs
                        && prior == Some(label)
                        && label.starts_with("stderr ·")
                        && let Some(last) = rows.last_mut()
                    {
                        repeats += 1;
                        last.1 = format!("连续 {repeats} 条 · 展开");
                        last.3 = "expand-log".into();
                        continue;
                    }
                    prior = Some(label);
                    repeats = 1;
                    rows.push(Item::new(s, ""));
                }
            }
            6 => {
                if self.tool_view != "home" {
                    title = self.tools(&mut rows);
                    return (title, "返回工具".into(), rows);
                }
                title = "工具与诊断".into();
                for (name, action, note) in [
                    ("流量统计", "stats", "策略与 24 小时"),
                    ("IP 纯度", "purity", "轻量评分 · 6 个网页"),
                    ("HTTP 重写", "rewrite", "管理规则"),
                    ("网络测速与诊断", "network", "带宽 · 网站 · IP · DNS"),
                    ("从 Flutter 版导入当前订阅", "migrate", "重新拉取"),
                ] {
                    rows.push(Item::new(name, note).act(format!("ext:{action}"), false));
                }
                if self.active_file().is_ok() {
                    rows.push(
                        Item::new("备份当前订阅 · 仅本机当前 Windows 账户可用", "保存 .kzb")
                            .act("backup", false),
                    );
                }
                if let Some(c) = &self.core {
                    rows.push(Item::new("内核控制接口", "检查连接").act("ping", false));
                    if let Some(n) = c.native {
                        rows.push(Item::new("SOCKS5 入口", n.socks5.to_string()));
                    }
                    rows.push(Item::new(
                        if c.native.is_some() {
                            "HTTP CONNECT"
                        } else {
                            "Mixed 入口"
                        },
                        c.http_addr().to_string(),
                    ));
                    rows.push(Item::new("内核进程", format!("PID {}", c.pid())));
                    rows.push(
                        Item::new("当前策略组 · 通过各节点访问测试站", "测速").act("test", false),
                    );
                } else {
                    rows.push(Item::new("启动内核后可检查本机连接", ""));
                }
            }
            7 => {
                title = "外观与运行设置".into();
                rows.push(
                    Item::new(
                        "液体玻璃 · 背景折射",
                        if self.glass { "已开启" } else { "已关闭" },
                    )
                    .act("glass", self.glass),
                );
                rows.push(Item::new("隐藏到系统托盘", "隐藏").act("hide", false));
                rows.push(
                    Item::new("界面外观", if self.light { "浅色" } else { "深色" })
                        .act("theme", false),
                );
                rows.push(
                    Item::new(
                        "跟随 Windows 外观",
                        if self.system_theme {
                            "开启"
                        } else {
                            "关闭"
                        },
                    )
                    .act("system-theme", self.system_theme),
                );
                if running {
                    for m in ["rule", "global", "direct"] {
                        rows.push(
                            Item::new(mode_name(m), "当前会话")
                                .act(format!("mode:{m}"), self.mode == m),
                        );
                    }
                } else {
                    rows.push(Item::new("出站模式", "启动后可切换"));
                }
                rows.push(
                    Item::new(
                        "打开客户端时启动内核",
                        if self.auto_start {
                            "已开启"
                        } else {
                            "已关闭"
                        },
                    )
                    .act("startup", self.auto_start),
                );
                rows.push(
                    Item::new(
                        "隐藏连接目标、订阅名称和查询 IP",
                        if self.mask_hosts {
                            "已开启"
                        } else {
                            "关闭"
                        },
                    )
                    .act("privacy", self.mask_hosts),
                );
                let login = crate::login::handle(r#"{"action":"get"}"#).unwrap_or_default();
                let on = login["enabled"] == true;
                rows.push(
                    Item::new(
                        if login["stale"] == true {
                            "修复旧版登录启动路径"
                        } else {
                            "登录 Windows 后启动"
                        },
                        if on { "已开启" } else { "关闭" },
                    )
                    .act("ext:login", on),
                );
                if on {
                    rows.push(
                        Item::new(
                            "登录后隐藏到托盘",
                            if login["silent"] == true {
                                "已开启"
                            } else {
                                "关闭"
                            },
                        )
                        .act("ext:silent", login["silent"] == true),
                    );
                }
                for (shell, action) in [("PowerShell", "shell"), ("CMD", "cmd"), ("Bash", "bash")] {
                    rows.push(
                        Item::new("复制终端代理命令", shell).act(format!("ext:{action}"), false),
                    );
                }
                rows.push(Item::new("复制脱敏诊断信息", "复制").act("ext:diagnostic", false));
                rows.push(
                    Item::new("备份所有已导入配置与设置", "加密 .kzw").act("save-workspace", false),
                );
                rows.push(
                    Item::new("恢复设置并追加配置 · 须停止内核", "选择 .kzw / JSON")
                        .act("restore-workspace", false),
                );
                rows.push(Item::new("导出脱敏诊断", "文本文件").act("export-log", false));
                rows.push(Item::new("Kazenlo", env!("CARGO_PKG_VERSION")));
                rows.push(
                    Item::new(
                        "自动检查并下载 Windows 更新",
                        if self.automatic { "每日" } else { "关闭" },
                    )
                    .act("auto-update", self.automatic),
                );
                rows.push(Item::new("更新目录", "打开").act("folder", false));
                rows.push(Item::new(
                    "AvenRoute",
                    self.core
                        .as_ref()
                        .map(|c| c.version.as_str())
                        .unwrap_or(engine::VERSION),
                ));
                rows.push(
                    Item::new(
                        "自动换核 · 普通权限，下次启动切换",
                        if self.auto_kernel { "每日" } else { "关闭" },
                    )
                    .act("kernel-auto", self.auto_kernel),
                );
                rows.push(
                    Item::new(
                        "检查 Windows 更新及已开启的内核通道",
                        if self.checking {
                            "检查中…"
                        } else {
                            "检查更新"
                        },
                    )
                    .act("check", false),
                );
                rows.push(
                    Item::new(
                        "仅检查内核版本 · 启动及每 6 小时",
                        if self.notify_kernel {
                            "开启"
                        } else {
                            "关闭"
                        },
                    )
                    .act("notice-auto", self.notify_kernel),
                );
                rows.push(Item::new("检查内核版本 · 不下载", "检查").act("notice-now", false));
                rows.push(
                    Item::new("手动更新内核 · 普通权限，校验后下次启动使用", "确认更新")
                        .act("manual-core", false),
                );
                rows.push(Item::new("测速地址", &self.probe));
                for (name, url) in [
                    ("Google · 默认", "http://www.gstatic.com/generate_204"),
                    ("Cloudflare", "https://cp.cloudflare.com/generate_204"),
                    ("小米", "http://connect.rom.miui.com/generate_204"),
                ] {
                    rows.push(
                        Item::new(
                            format!("测速预设 · {name}"),
                            if self.probe == url {
                                "当前"
                            } else {
                                "使用"
                            },
                        )
                        .act(format!("probe:{url}"), self.probe == url),
                    );
                }
                let mut groups: [Vec<Item>; 4] = Default::default();
                for item in rows.drain(..) {
                    let group = match item.3.as_str() {
                        "glass" | "theme" | "system-theme" => 0,
                        "hide" | "startup" | "ext:login" | "ext:silent" => 1,
                        "privacy" | "ext:shell" | "ext:cmd" | "ext:bash" => 2,
                        a if a.starts_with("probe:")
                            || a.starts_with("mode:")
                            || matches!(item.0.as_str(), "测速地址" | "出站模式") =>
                        {
                            2
                        }
                        _ => 3,
                    };
                    groups[group].push(item);
                }
                for (label, items) in ["外观与主题", "启动与托盘", "网络与代理", "更新与诊断"]
                    .into_iter()
                    .zip(groups)
                {
                    rows.push(Item::new(label, "").act("section", false));
                    rows.extend(items);
                }
            }
            _ => {}
        }
        (title, button, rows)
    }
    fn present(&mut self, refresh: bool) {
        if !self.visible {
            return;
        }
        let running = self.core.is_some();
        let socks = self
            .core
            .as_ref()
            .and_then(|c| c.native)
            .map(|n| n.socks5.to_string())
            .unwrap_or_default();
        let (mixed, control, kernel) = self
            .core
            .as_ref()
            .map(|c| {
                (
                    if c.native.is_some() {
                        c.http_addr().to_string()
                    } else {
                        format!(
                            "{}:{}",
                            if c.prefs.allow_lan {
                                "0.0.0.0"
                            } else {
                                "127.0.0.1"
                            },
                            c.port
                        )
                    },
                    c.ctl.address.to_string(),
                    c.version.clone(),
                )
            })
            .unwrap_or_else(|| (String::new(), String::new(), engine::VERSION.into()));
        let endpoint = if self.mask_hosts {
            "隐私显示".to_owned()
        } else if let Some(c) = &self.core {
            if let Some(n) = c.native {
                format!(
                    "{} · SOCKS5 {} · HTTP {}",
                    self.profile_name(),
                    n.socks5.port(),
                    n.http_connect.port()
                )
            } else {
                format!("{}   ·   Mixed {}", self.profile_name(), c.port)
            }
        } else {
            self.profile_name()
        };
        let proxy = self.core.as_ref().is_some_and(|c| c.proxy);
        let tun = self.core.as_ref().is_some_and(|c| c.tun);
        let current = self.current().to_owned();
        let mut list = if self.page == 0 {
            self.members()
        } else {
            Vec::new()
        };
        if let Some(i) = list.iter().position(|v| *v == current) {
            list.swap(0, i);
        }
        let nodes: Vec<_> = list.iter().take(4).map(|n| self.node(n)).collect();
        let mode = mode_name(&self.mode);
        let privacy = self.mask_hosts;
        let summary = if self.page == 2 && refresh {
            Some(self.active_summary())
        } else {
            None
        };
        let msg = self.notice.clone();
        let fetching = self.fetching;
        let validating = self.validating;
        let sorted = self.sort_delay;
        let managed = self.active_file().is_ok();
        let can_refresh = self
            .profiles
            .iter()
            .any(|v| v.remote && Some(&v.file) == self.profile.as_ref());
        let glass = self.glass;
        let light = self.light;
        let paused = self.paused.is_some();
        let testing = self.pending > 0;
        let measuring = self.measuring;
        let network = self.tool_view == "network";
        let page = self.page;
        let data = if page != 0 && (refresh || ![3, 4].contains(&page)) {
            let (sub, tool, mut rows) = self.rows();
            if !self.search.is_empty() && [1, 3, 4, 5].contains(&page) {
                rows.retain(|r| {
                    r.0.to_lowercase().contains(&self.search)
                        || r.1.to_lowercase().contains(&self.search)
                });
            }
            Some((sub, tool, rows))
        } else {
            None
        };
        let _ = self.view.upgrade_in_event_loop(move |w| {
            w.set_network(network);
            w.set_measuring(measuring);
            w.set_socks(socks.into());
            w.set_mixed(mixed.into());
            w.set_control(control.into());
            w.set_kernel(kernel.into());
            w.set_endpoint(endpoint.into());
            w.set_running(running);
            w.set_busy(false);
            w.set_status(if running { "运行中" } else { "已停止" }.into());
            w.set_proxy(proxy);
            w.set_tun(tun);
            let (current, flag) = crate::flags::split(&current);
            w.set_current_flag(flag);
            w.set_current(current.into());
            w.set_mode(mode.into());
            w.set_message(msg.into());
            crate::title_theme(light);
            w.global::<crate::ui::Palette>().set_light(light);
            w.set_glass(glass);
            w.set_paused(paused);
            w.set_testing(testing);
            w.set_fetching(fetching);
            w.set_validating(validating);
            w.set_privacy(privacy);
            if let Some(s) = summary {
                w.set_summary(s.into());
            }
            w.set_sorted(sorted);
            w.set_managed(managed);
            w.set_remote(can_refresh);
            w.set_nodes(model(nodes));
            if w.get_page() == page
                && let Some((sub, tool, rows)) = data
            {
                w.set_groups_len(
                    rows.iter()
                        .take_while(|r| r.3.starts_with("group:"))
                        .count() as i32,
                );
                w.set_entries(model(rows));
                w.set_subtitle(sub.into());
                w.set_tool(tool.into());
            }
        });
    }
    fn refresh_groups(&mut self) -> Result<()> {
        let Some(c) = &self.core else { return Ok(()) };
        self.groups = c.ctl.get("/proxies")?;
        if self.groups["proxies"][&self.group]["all"].is_null() {
            let groups = self.groups["groupOrder"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Json::as_str);
            self.group = groups
                .clone()
                .find(|g| self.groups["proxies"][*g]["type"] == "Selector")
                .or_else(|| groups.into_iter().next())
                .unwrap_or("")
                .to_owned();
        }
        Ok(())
    }
    fn cancel_measure(&mut self) {
        self.measure_cancel.store(true, Ordering::Release);
        self.measure_id += 1;
        self.measuring = false;
        self.results.clear()
    }
    fn clear_test(&mut self) {
        self.serial += 1;
        self.cancel.store(true, Ordering::Release);
        self.pending = 0;
    }
    fn test(&mut self) -> Result<()> {
        self.test_targets(self.members())
    }
    fn test_targets(&mut self, targets: Vec<String>) -> Result<()> {
        let ctl = self.core.as_ref().ok_or("请先启动内核")?.ctl.clone();
        let probe = self.probe.clone();
        let timeout = crate::prefs::Prefs::read(&self.dir)?.delay_timeout_ms;
        if targets.is_empty() {
            return Err("当前配置没有可测速的策略组".into());
        }
        if self.pending > 0 {
            return Ok(());
        }
        self.clear_test();
        self.cancel = Arc::new(AtomicBool::new(false));
        self.pending = targets.len();
        let serial = self.serial;
        let queue = Arc::new(std::sync::Mutex::new(targets.into_iter()));
        for _ in 0..self.pending.min(12) {
            let (s, ctl, q, cancel) = (
                self.send.clone(),
                ctl.clone(),
                queue.clone(),
                self.cancel.clone(),
            );
            let url = probe.clone();
            thread::spawn(move || {
                while !cancel.load(Ordering::Acquire) {
                    let Some(name) = q.lock().ok().and_then(|mut it| it.next()) else {
                        break;
                    };
                    let target = if name.eq_ignore_ascii_case("DIRECT")
                        && matches!(
                            url.as_str(),
                            "http://www.gstatic.com/generate_204"
                                | "https://cp.cloudflare.com/generate_204"
                        ) {
                        "http://connect.rom.miui.com/generate_204"
                    } else {
                        &url
                    };
                    let time = ctl.delay(&name, target, timeout);
                    if s.send(Event::Delay(serial, name, time)).is_err() {
                        break;
                    }
                }
            });
        }
        Ok(())
    }
    fn stop(&mut self) -> Result<()> {
        self.clear_test();
        self.stream = None;
        let result = if let Some(c) = self.core.as_mut() {
            if c.alive()
                && let Some(book) = self.book.as_mut()
                && let Err(e) = c
                    .ctl
                    .get("/stats/policies")
                    .and_then(|live| book.save(&live, true))
            {
                self.notice = e;
            }
            c.shutdown()
        } else {
            Ok(())
        };
        if self.core.as_mut().is_some_and(|c| c.alive()) {
            return result;
        }
        self.cancel_measure();
        self.core = None;
        self.book = crate::history::Book::open(&self.dir).ok();
        self.groups = Json::Null;
        self.stats = Json::Null;
        self.group.clear();
        self.delays.clear();
        self.mode.clear();
        self.connections.clear();
        self.rules.clear();
        self.count = 0;
        self.traffic = Traffic::default();
        self.plot();
        self.log("内核已停止");
        result
    }
    fn start(&mut self) -> Result<()> {
        self.cancel_measure();
        let raw = self.native_source()?;
        let c = Engine::start(&self.dir, &self.read_profile()?, raw.as_deref())?;
        if c.version == crate::engine::VERSION
            && self.dir.join("kernel.kzp").exists()
            && !matches!(
                crate::kernel::selected(&self.dir, crate::engine::VERSION),
                Ok(None)
            )
        {
            self.log("暂存内核校验失败，已回退到随包内核");
            self.notice = "暂存内核不可用，已使用随包内核".into();
        }
        self.mode = text(&c.ctl.get("/configs")?["mode"]).into();
        self.log(format!(
            "内核已就绪 · PID {} · {}",
            c.pid(),
            if c.native.is_some() {
                "TOML 双端口"
            } else {
                "Mixed"
            }
        ));
        self.core = Some(c);
        if let Err(e) = self.restore_rewrite() {
            self.stop()?;
            return Err(e);
        }
        self.after_change()
    }
    fn memory(&self, trim: bool) -> Result<()> {
        use windows_sys::Win32::System::{ProcessStatus::*, Threading::GetCurrentProcess};
        fn sample(h: windows_sys::Win32::Foundation::HANDLE, trim: bool) -> Result<usize> {
            let mut data = PROCESS_MEMORY_COUNTERS_EX::default();
            unsafe {
                if trim && K32EmptyWorkingSet(h) == 0 {
                    return Err("工作集释放失败".into());
                }
                if K32GetProcessMemoryInfo(
                    h,
                    (&raw mut data).cast(),
                    std::mem::size_of_val(&data) as u32,
                ) == 0
                {
                    return Err("内存采样失败".into());
                }
            }
            Ok(data.PrivateUsage)
        }
        let core = if let Some(c) = &self.core {
            sample(c.process_handle(), trim)?
        } else {
            0
        };
        let ui = sample(unsafe { GetCurrentProcess() }, trim)?;
        let web = crate::purity::private_commit();
        let total = core + ui + web;
        let _ = self.view.upgrade_in_event_loop(move |w| {
            let mib = |v: usize| format!("{:.1} MiB", v as f64 / 1048576.);
            w.set_mem_core(mib(core).into());
            w.set_mem_ui(mib(ui).into());
            w.set_mem_web(if web > 0 {
                mib(web).into()
            } else {
                Default::default()
            });
            w.set_web_fraction(web as f32 / total.max(1) as f32);
            let tenth = |n: usize| (n as f64 * 10. / 1048576.).round() as u64;
            w.set_mem_total(
                format!(
                    "{:.1} MiB",
                    (tenth(core) + tenth(ui) + tenth(web)) as f64 / 10.
                )
                .into(),
            );
            w.set_fraction(core as f32 / total.max(1) as f32);
        });
        Ok(())
    }
    fn plot(&self) {
        if self.visible && self.page == 0 {
            let data = self.traffic.clone();
            let count = self.count;
            let totals = self.book.as_ref().map(|b| data.totals(b));
            let _ = self.view.upgrade_in_event_loop(move |w| {
                if w.get_page() == 0 {
                    data.present(&w, count);
                    if let Some([d, u]) = totals {
                        w.set_total_down(human(d).into());
                        w.set_total_up(human(u).into());
                    }
                }
            });
        }
    }
    fn stats_view(&self, live: Json) -> Json {
        let mut next = self
            .book
            .as_ref()
            .map(|b| b.view(&live))
            .unwrap_or_else(|| live.clone());
        if live["startedAtMs"].is_number() {
            next["startedAtMs"] = live["startedAtMs"].clone();
            next["nowMs"] = live["nowMs"].clone();
            let ms = number(&live["nowMs"]).saturating_sub(number(&self.stats["nowMs"]));
            if (250..=5000).contains(&ms) && self.stats["startedAtMs"] == live["startedAtMs"] {
                for (key, rate) in [("downloadTotal", "downRate"), ("uploadTotal", "upRate")] {
                    next[rate] = json!(
                        number(&next[key])
                            .saturating_sub(number(&self.stats[key]))
                            .saturating_mul(1000)
                            / ms
                    );
                }
            }
        }
        next
    }
    fn tick(&mut self) -> Result<()> {
        if self.visible && self.system_theme && library::now() >= self.theme_poll {
            self.theme_poll = library::now() + 5;
            if let Some(light) = system_light()
                && self.light != light
            {
                self.light = light;
                self.present(true);
            }
        }
        if self.visible && self.page == 0 {
            self.memory(false)?;
        }
        let Some(c) = self.core.as_mut() else {
            return Ok(());
        };
        if !c.alive() {
            let code = c.exit_code();
            self.stop()?;
            return Err(format!("内核意外退出 · 退出码 {code}，已尝试恢复系统代理"));
        }
        c.guard()?;
        let show = self.visible && self.page == 6 && self.tool_view == "stats";
        let save = self.book.as_ref().is_some_and(|b| b.next <= library::now());
        if save || show {
            if save && let Some(b) = self.book.as_mut() {
                b.next = library::now() + 15;
            }
            let live = c.ctl.get("/stats/policies")?;
            if save && let Some(b) = self.book.as_mut() {
                b.save(&live, false)?;
            }
            if show {
                let next = self.stats_view(live);
                if next["nowMs"] != self.stats["nowMs"]
                    || next["policies"] != self.stats["policies"]
                    || next["downloadTotal"] != self.stats["downloadTotal"]
                    || next["uploadTotal"] != self.stats["uploadTotal"]
                {
                    self.stats = next;
                    self.present(true);
                }
                return Ok(());
            }
        }
        if !self.visible || ![0, 4].contains(&self.page) {
            return Ok(());
        }
        let snap = c
            .ctl
            .poll(&mut self.stream)
            .or_else(|_| c.ctl.poll(&mut self.stream))?;
        self.count = snap["connections"].as_array().map_or(0, Vec::len);
        self.traffic.update(
            Instant::now(),
            number(&snap["downloadTotal"]),
            number(&snap["uploadTotal"]),
        );
        if self.page == 4 {
            self.connections = snap["connections"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|v| {
                    let m = &v["metadata"];
                    let host = m["host"]
                        .as_str()
                        .filter(|s| !s.is_empty())
                        .unwrap_or(text(&m["destinationIP"]));
                    Item::new(
                        format!(
                            "{}   {}    {}",
                            text(&m["network"]),
                            if self.mask_hosts {
                                "••••••"
                            } else {
                                host
                            },
                            if self.mask_hosts {
                                String::new()
                            } else {
                                v["chains"]
                                    .as_array()
                                    .into_iter()
                                    .flatten()
                                    .filter_map(Json::as_str)
                                    .collect::<Vec<_>>()
                                    .join(" → ")
                            }
                        ),
                        format!(
                            "↓ {}   ↑ {}",
                            human(number(&v["download"])),
                            human(number(&v["upload"]))
                        ),
                    )
                    .act(format!("disconnect:{}", text(&v["id"])), false)
                })
                .collect();
        }
        self.plot();
        Ok(())
    }
    fn change_profile(&mut self, path: Option<PathBuf>) -> Result<()> {
        self.activate(path)
    }
    fn workspace(&mut self, path: &std::path::Path, export: bool) -> Result<()> {
        let legacy = !export
            && path
                .extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("json"));
        if !legacy
            && !path
                .extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("kzw"))
        {
            return Err("请选择 .kzw 备份".into());
        }
        if self.fetching || self.checking {
            return Err("请等待更新完成".into());
        }
        let old = crate::prefs::Prefs::read(&self.dir)?;
        if export {
            crate::vault::Backup {
                format: 1,
                profiles: self
                    .profiles
                    .iter()
                    .map(|p| library::Profile::load(&p.file))
                    .collect::<Result<Vec<_>>>()?,
                prefs: old,
                light: self.light,
                glass: self.glass,
                mask_hosts: self.mask_hosts,
                probe: self.probe.clone(),
            }
            .save(path)?;
            self.notice = "已备份配置库与偏好，仅限本机当前账户".into();
            return Ok(());
        }
        if self.core.is_some() {
            return Err("请先停止内核再恢复备份".into());
        }
        if legacy {
            let paths = crate::vault::flutter(path, &self.dir)?;
            self.notice = format!("已离线追加 {} 份旧版配置，未改变任何网络设置", paths.len());
            for file in paths {
                self.upsert(library::Profile::load(&file)?.summary(file));
            }
            return Ok(());
        }
        let b = crate::vault::Backup::load(path)?;
        let paths = b.restore(&self.dir)?;
        let previous = (
            self.light,
            self.glass,
            self.mask_hosts,
            self.probe.clone(),
            self.auto_kernel,
        );
        (
            self.light,
            self.glass,
            self.mask_hosts,
            self.probe,
            self.auto_kernel,
        ) = (b.light, b.glass, b.mask_hosts, b.probe, false);
        if let Err(e) = b.prefs.save(&self.dir).and_then(|_| self.save()) {
            (
                self.light,
                self.glass,
                self.mask_hosts,
                self.probe,
                self.auto_kernel,
            ) = previous;
            for f in paths {
                let _ = fs::remove_file(f);
            }
            old.save(&self.dir)?;
            return Err(e);
        }
        for (p, file) in b.profiles.iter().zip(paths) {
            self.upsert(p.summary(file));
        }
        self.notice = format!(
            "已追加 {} 个配置，未切换当前配置。请手动检查更新和网络开关",
            b.profiles.len()
        );
        Ok(())
    }
    fn save(&self) -> Result<()> {
        let tmp = crate::library::new_path(&self.dir)?.with_extension("state.new");
        fs::write(
            &tmp,
            json!({"profile":self.profile,"light":self.light,"system_theme":self.system_theme,"glass":self.glass,"probe":self.probe,"start":self.auto_start,"mask_hosts":self.mask_hosts,"automatic":self.automatic,"notify_kernel":self.notify_kernel,"next_check":self.next_check}).to_string(),
        )
        .and_then(|_| {
            for attempt in 0..6{
                match fs::rename(&tmp,self.dir.join("state.json")){
                    Err(e) if e.kind()==std::io::ErrorKind::PermissionDenied && attempt<5=>std::thread::sleep(std::time::Duration::from_millis(12)),
                    result=>return result
                }
            }
            unreachable!()
        }).inspect_err(|_|{let _=fs::remove_file(&tmp);})
        .map_err(|_| "保存设置失败".into())
    }
    fn validate(
        &mut self,
        check: impl FnOnce(PathBuf) -> Result<Commit> + Send + 'static,
    ) -> Result<()> {
        if self.fetching || self.validating {
            return Err("请等待上次校验完成".into());
        }
        self.validating = true;
        let send = self.send.clone();
        let dir = self.dir.clone();
        let original = self.profile.clone();
        let before = self.read_profile().ok();
        self.notice = "正在校验配置…".into();
        thread::spawn(move || {
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| check(dir)))
                .unwrap_or_else(|_| Err("校验线程异常退出".into()))
                .map(|commit| {
                    Box::new(move |app: &mut App| {
                        if app.profile != original || app.read_profile().ok() != before {
                            return Err("校验期间配置已更改，请重试".into());
                        }
                        commit(app)
                    }) as Commit
                });
            let _ = send.send(Event::Validated(result));
        });
        Ok(())
    }
    fn command(&mut self, s: &str) -> Result<()> {
        if (self.validating || self.fetching) && mutates_config(s) {
            return Err("正在校验，请稍候".into());
        }
        if self.tool_view == "purity" && (s == "tool" || s.starts_with("page:")) {
            self.show_sites = false;
            if self.risk_task {
                self.cancel_measure();
            }
        }
        if s == "cancel-measure" {
            self.cancel_measure();
            self.results = vec![("检测".into(), "已取消".into())];
        } else if let Some(task) = s.strip_prefix("measure:") {
            if self.measuring {
                return Err("已有检测进行中".into());
            }

            if task == "gemini" && self.core.is_none() {
                return Err("双路径检测需要先启动内核".into());
            }
            let task = if let Some(q) = task.strip_prefix("dns:") {
                let host = q.trim();
                if host.len() > 253
                    || host.is_empty()
                    || !host
                        .bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'-')
                {
                    return Err("请输入有效域名，国际域名请用 Punycode".into());
                }
                format!("dns:{host}")
            } else {
                task.to_owned()
            };
            let risk = task == "risk";
            let route = self.core.as_ref().filter(|_| !risk || !self.purity_system);
            let addr = route
                .map(|c| c.http_addr())
                .unwrap_or_else(|| ([127, 0, 0, 1], 0).into());
            let credential = route.and_then(|c| c.credential.as_ref().map(Arc::downgrade));
            if route.is_some_and(|c| c.authenticated) && credential.is_none() {
                return Err("入口认证不可用".into());
            }
            self.risk_task = risk;
            self.cancel_measure();
            self.measure_cancel = Arc::new(AtomicBool::new(false));
            let (id, mask, send, cancel) = (
                self.measure_id,
                self.mask_hosts,
                self.send.clone(),
                self.measure_cancel.clone(),
            );
            self.results.clear();
            self.measuring = true;
            thread::spawn(move || {
                let endpoint = crate::http::Route {
                    addr,
                    credential: credential.as_ref(),
                };
                let result = if let Some(site) = task
                    .strip_prefix("speed:")
                    .and_then(|i| i.parse::<usize>().ok())
                    .and_then(|i| crate::measure::BAND.get(i))
                {
                    crate::measure::speed(*site, endpoint, cancel, |rows| {
                        let _ = send.send(Event::Measured(id, false, rows));
                    })
                } else {
                    crate::measure::query(&task, endpoint, mask)
                };
                let _ = send.send(Event::Measured(id, true, result));
            });
        } else if let Some(cmd) = s.strip_prefix("ext:") {
            self.extra(cmd)?;
        } else if s == "network-overview" {
            self.page = 6;
            self.tool_view = "network".into();
            self.search.clear();
        } else if let Some(id) = s.strip_prefix("page:") {
            if self.core.is_some() && self.groups.is_null() {
                self.refresh_groups()?;
            }
            self.tool_view = "home".into();
            self.page = id.parse().unwrap_or(0);
            self.search.clear();
        } else if s == "refresh-groups" {
            self.refresh_groups()?;
        } else if let Some(n) = s.strip_prefix("rule-filter:") {
            self.rule_filter = n.parse().unwrap_or(0);
        } else if s == "trim" {
            self.memory(true)?;
            self.notice = "已请求释放两个进程的空闲工作集，活跃页面会重新载入".into();
        } else if s == "copy-control" || s == "copy-mixed" || s == "copy-socks" {
            let c = self.core.as_ref().ok_or("未监听")?;
            let data = if s == "copy-socks" {
                c.native.ok_or("未监听")?.socks5.to_string()
            } else if s == "copy-control" {
                c.ctl.address.to_string()
            } else {
                c.http_addr().to_string()
            };
            arboard::Clipboard::new()
                .and_then(|mut c| c.set_text(data))
                .map_err(|_| "复制失败")?;
            self.notice = "已复制本机访问地址".into();
        } else if s == "privacy" {
            self.cancel_measure();
            self.results.clear();
            self.mask_hosts = !self.mask_hosts;
            self.save()?;
        } else if s == "folder" {
            let dir = self.dir.join("updates");
            fs::create_dir_all(&dir).map_err(|_| "无法创建目录")?;
            let root = std::env::var_os("SystemRoot").ok_or("找不到系统目录")?;
            std::process::Command::new(PathBuf::from(root).join("explorer.exe"))
                .arg(dir)
                .spawn()
                .map_err(|_| "无法打开更新目录")?;
        } else if s == "auto-update" {
            self.automatic = !self.automatic;
            self.next_check = 0;
            self.save()?;
        } else if s == "notice-auto" {
            self.notify_kernel = !self.notify_kernel;
            self.next_notice = 0;
            self.save()?;
        } else if matches!(s, "notice-now" | "manual-core") {
            if self.checking {
                return Err("正在检查更新".into());
            }
            let installing = s == "manual-core";
            self.checking = true;
            self.next_notice = crate::library::now() + 21600;
            let home = self.dir.clone();
            let send = self.send.clone();
            thread::spawn(move || {
                let _ = send.send(if installing {
                    Event::ManualCore(crate::kernel::check(&home))
                } else {
                    Event::UpdateInfo(crate::kernel::notify(&home))
                });
            });
        } else if s == "kernel-auto" {
            let mut p = crate::prefs::Prefs::read(&self.dir)?;
            p.auto_kernel = !p.auto_kernel;
            p.manual_kernel = false;
            p.save(&self.dir)?;
            self.auto_kernel = p.auto_kernel;
            if p.auto_kernel {
                self.next_check = 0;
            }
            self.save()?;
            self.notice = "下次启动生效，关闭自动换核将回到随包版".into();
        } else if (s == "check" || s == "scheduled") && !self.checking {
            let client = self.automatic || s == "check";
            let kernel = self.auto_kernel;
            let home = self.dir.clone();
            let send = self.send.clone();
            let dir = self.dir.join("updates");
            self.next_check = crate::library::now() + 86400;
            self.save()?;
            self.checking = true;
            thread::spawn(move || {
                let mut notes = Vec::new();
                if kernel {
                    notes.push(
                        crate::kernel::check(&home)
                            .map(|(msg, _)| msg)
                            .unwrap_or_else(|s| s),
                    );
                }
                if client {
                    notes.push(crate::upgrade::check(dir).unwrap_or_else(|s| s));
                }
                let v = Ok(notes.join(" · "));
                let _ = send.send(Event::UpdateInfo(v));
            });
        } else if s == "expand-log" {
            self.expand_logs = !self.expand_logs;
        } else if let Some(v) = s.strip_prefix("stash:") {
            library::draft(&self.dir, Some(v.split_once(':').ok_or("草稿格式错误")?))?;
            self.notice = "本机草稿已加密保存 · 未切换配置".into();
        } else if s == "restore-draft" {
            let (kind, data) = library::draft(&self.dir, None)?;
            self.open_editor(kind, data);
        } else if s == "pause" {
            self.paused = if self.paused.is_some() {
                None
            } else {
                Some(self.history.clone())
            };
        } else if s == "log-filter" {
            self.log_source = (self.log_source + 1) % 4;
        } else if s == "copy-log" || s == "last-log" {
            let data = self
                .paused
                .as_ref()
                .unwrap_or(&self.history)
                .iter()
                .filter(|s| self.in_log(s) && s.to_lowercase().contains(&self.search))
                .take(if s == "last-log" { 50 } else { 1500 })
                .cloned()
                .collect::<Vec<_>>()
                .join("\n");
            if data.is_empty() {
                return Err("没有可复制的事件".into());
            }
            arboard::Clipboard::new()
                .and_then(|mut c| c.set_text(data))
                .map_err(|_| "剪贴板不可用")?;
            self.notice = "已复制筛选后的脱敏事件".into();
        } else if s == "startup" {
            self.auto_start = !self.auto_start;
            self.save()?;
        } else if let Some(args) = s.strip_prefix("card:") {
            let (action, id) = args.split_once(':').ok_or("无效操作")?;
            self.card_command(action, id)?;
        } else if let Some(args) = s.strip_prefix("replace:") {
            let (id, rest) = args.split_once(':').ok_or("配置不存在")?;
            let (kind, raw) = rest.split_once(':').ok_or("缺少配置")?;
            let file = self.managed_path(id)?;
            if library::Profile::load(&file)?.url.is_some() {
                return Err("远程订阅请另存副本".into());
            }
            let (yaml, toml) = match kind {
                "toml" => (library::convert_toml(raw)?, Some(raw.to_string())),
                "draft" => (raw.to_string(), None),
                _ => return Err("配置类型无效".into()),
            };
            self.launch_profile(yaml, Some(file), Some("本地副本".into()), toml)?;
        } else if s == "edit" {
            if let Some(p) = self.profile.as_ref().filter(|p| library::managed(p))
                && let Some(raw) = library::Profile::load(p)?.toml_source
            {
                self.open_editor("toml", raw);
                return Ok(());
            }
            let doc = self.read_profile()?;
            self.open_editor("yaml", doc);
        } else if s == "new-yaml" {
            self.open_editor("yaml", engine::SAMPLE.into());
        } else if s == "new-toml" {
            self.open_editor("toml","socks5 = \"127.0.0.1:1080\"\nhttp_connect = \"127.0.0.1:8080\"\ndefault_action = \"direct\"\n\n[[rules]]\nmatch = \"domain_suffix\"\nvalue = \"example.invalid\"\naction = \"reject\"\n".into());
        } else if let Some(raw) = s
            .strip_prefix("toml:")
            .or_else(|| s.strip_prefix("copy-toml:"))
            .or_else(|| s.strip_prefix("apply-toml:"))
        {
            if s.starts_with("apply-toml:") && self.core.is_some() {
                return Err("请先停止内核，或仅另存 TOML".into());
            }
            self.launch_profile(
                library::convert_toml(raw)?,
                None,
                Some("本地副本".into()),
                Some(raw.into()),
            )?;
            self.apply_next = s.starts_with("apply-toml:");
        } else if let Some(raw) = s
            .strip_prefix("draft:")
            .or_else(|| s.strip_prefix("copy-draft:"))
            .or_else(|| s.strip_prefix("apply-draft:"))
        {
            let doc: serde_yaml::Value = serde_yaml::from_str(raw).map_err(engine::yaml_error)?;
            if !doc.is_mapping() {
                return Err("需要 YAML 对象".into());
            }
            self.launch_download(raw.into(), None, Some("本地副本".into()))?;
            self.apply_next = s.starts_with("apply-draft:");
        } else if s == "paste" {
            self.open_editor("batch", String::new());
        } else if let Some(raw) = s.strip_prefix("import:") {
            self.launch_download(raw.to_string(), None, None)?;
        } else if s.starts_with("use:")
            || s.starts_with("refresh:")
            || s.starts_with("rename:")
            || matches!(s, "delete" | "interval")
        {
            self.profile_command(s)?;
        } else if let Some(query) = s.strip_prefix("find:") {
            self.search = query.to_lowercase();
        } else if s == "sort" {
            self.sort_delay = !self.sort_delay;
        } else if s == "cancel" {
            self.clear_test();
            self.notice = "测速已停止".into();
        } else if let Some(target) = s.strip_prefix("one:select:") {
            self.test_targets(vec![target.into()])?;
        } else if let Some(url) = s.strip_prefix("probe:") {
            if self.pending > 0 {
                return Err("测速中，请先停止测速".into());
            }
            let u = url::Url::parse(url.trim()).map_err(|_| "请输入有效的测速 URL")?;
            if !matches!(u.scheme(), "http" | "https")
                || u.host().is_none()
                || u.password().is_some()
                || !u.username().is_empty()
                || u.query().is_some()
                || u.fragment().is_some()
            {
                return Err("仅允许不含凭据、参数或片段的 HTTP(S) 测速地址".into());
            }
            self.probe = u.to_string();
            self.save()?;
            self.notice = "已保存测速地址".into();
        } else if let Some(id) = s.strip_prefix("disconnect:") {
            let id = id.parse::<u64>().map_err(|_| "无效连接")?;
            self.core.as_ref().ok_or("请先启动内核")?.ctl.call(
                "DELETE",
                &format!("/connections/{id}"),
                Json::Null,
            )?;
            self.tick()?;
        } else if s == "close-all" {
            self.core.as_ref().ok_or("请先启动内核")?.ctl.call(
                "DELETE",
                "/connections",
                Json::Null,
            )?;
            self.tick()?;
        } else if s == "tool" {
            match self.page {
                1 if self.pending > 0 => self.clear_test(),
                1 => self.test()?,
                3 => self.extra("rules")?,
                6 => self.tool_view = "home".into(),
                4 => return self.command("close-all"),
                5 => {
                    self.paused = None;
                    self.history.clear()
                }
                _ => {}
            }
        } else if s == "power" {
            if self.core.is_some() {
                self.stop()?;
            } else {
                self.start()?;
            }
        } else if s == "system-theme" {
            self.system_theme = !self.system_theme;
            if self.system_theme {
                self.light = system_light().ok_or("读取系统外观失败")?;
            }
            self.save()?;
        } else if s == "theme" {
            self.system_theme = false;
            self.light = !self.light;
            self.save()?;
        } else if s == "glass" {
            self.glass = !self.glass;
            self.save()?;
        } else if s == "sample" {
            self.change_profile(None)?;
        } else if s == "test" {
            self.test()?;
        } else if s == "proxy" || s == "tun" {
            let c = self.core.as_mut().ok_or("请先启动内核")?;
            c.switch(s == "tun")?;
            self.log("已确认网络模式切换");
        } else if s == "ping" {
            self.core
                .as_ref()
                .ok_or("请先启动内核")?
                .ctl
                .get("/version")?;
            self.notice = "本机控制接口正常".into();
        } else if let Some(name) = s.strip_prefix("group:") {
            self.group = name.to_owned();
            self.clear_test();
        } else if let Some(name) = s.strip_prefix("select:") {
            if self.groups["proxies"][&self.group]["type"] != "Selector" {
                return Err("该组自动选择节点，请切换到手动组".into());
            }
            let c = self.core.as_ref().ok_or("请先启动内核")?;
            c.ctl.select(&self.group, name)?;
            self.groups["proxies"][&self.group]["now"] = name.into();
            self.save_choice(name)?;
            self.log("已切换策略组成员");
        } else if let Some(m) = s.strip_prefix("mode:") {
            let c = self.core.as_ref().ok_or("请先启动内核")?;
            c.ctl.call("PATCH", "/configs", json!({"mode":m}))?;
            self.mode = text(&c.ctl.get("/configs")?["mode"]).to_owned();
        }
        if self.page == 6 {
            if self.tool_view == "rewrite" {
                self.rewrites = self.rewrite_config()?;
            }
            if matches!(self.tool_view.as_str(), "stats" | "confirm") {
                let live = if let Some(c) = &self.core {
                    c.ctl.get("/stats/policies")?
                } else {
                    Json::Null
                };
                self.stats = self.stats_view(live);
            }
        }
        if self.page == 3
            && !s.starts_with("find:")
            && let Some(c) = &self.core
        {
            let res = c.ctl.get("/rules")?;
            self.rules = res["rules"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|v| {
                    Item::new(
                        format!("{}   {}", text(&v["type"]), text(&v["payload"])),
                        if v["active"] == false {
                            "未启用"
                        } else {
                            text(&v["proxy"])
                        },
                    )
                })
                .collect();
        }
        if s.starts_with("page:") || s == "power" {
            self.tick()?;
            if self.core.is_none() {
                self.plot();
            }
        }
        Ok(())
    }
}
pub fn run(view: Weak<Desktop>, dir: PathBuf, send: Sender<Event>, rx: Receiver<Event>) {
    let saved: Json = fs::read(dir.join("state.json"))
        .ok()
        .and_then(|d| serde_json::from_slice(&d).ok())
        .unwrap_or_default();
    let recovered = crate::prefs::Prefs::recover(&dir);
    let mut app = App {
        validating: false,
        profiles: crate::library::scan(&dir),
        apply_next: false,
        expand_logs: false,
        log_source: 0,
        measure_id: 0,
        measure_cancel: Arc::new(AtomicBool::new(false)),
        measuring: false,
        results: vec![],
        tool_view: "home".into(),
        stats: Json::Null,
        rewrites: Json::Null,
        checking: false,
        mask_hosts: saved["mask_hosts"].as_bool().unwrap_or(false),
        notify_kernel: saved["notify_kernel"] == true,
        next_notice: 0,
        auto_kernel: crate::prefs::Prefs::read(&dir).is_ok_and(|p| p.auto_kernel),
        automatic: saved["automatic"].as_bool().unwrap_or(false),
        next_check: saved["next_check"].as_u64().unwrap_or(0),
        auto_start: saved["start"].as_bool().unwrap_or(false),
        paused: None,
        fetching: false,
        retry: HashMap::new(),
        search: String::new(),
        sort_delay: false,
        probe: saved["probe"]
            .as_str()
            .unwrap_or("http://www.gstatic.com/generate_204")
            .to_owned(),
        view,
        book: crate::history::Book::open(&dir).ok(),
        dir,
        send,
        core: None,
        profile: saved["profile"].as_str().map(PathBuf::from),
        page: 0,
        system_theme: saved["system_theme"] == true,
        theme_poll: 0,
        light: saved["light"].as_bool().unwrap_or(false),
        glass: saved["glass"].as_bool().unwrap_or(true),
        visible: true,
        notice: if recovered {
            "高级设置损坏，已备份并恢复默认设置".into()
        } else {
            String::new()
        },
        history: VecDeque::new(),
        traffic: Traffic::default(),
        stream: None,
        groups: Json::Null,
        group: String::new(),
        mode: String::new(),
        delays: HashMap::new(),
        serial: 0,
        pending: 0,
        cancel: Arc::default(),
        rule_filter: 0,
        purity_system: false,
        risk_task: false,
        show_sites: false,
        rules: vec![],
        connections: vec![],
        count: 0,
    };
    let backup = app.dir.join("proxy.json");
    if backup.exists() && sysproxy::recover(&json!({"state_path":backup}).to_string()).is_err() {
        app.notice = "上一次系统代理恢复失败，请检查 Windows 设置".into();
    }
    app.log("客户端已就绪");
    if app.auto_start
        && app.notice.is_empty()
        && let Err(e) = app.start()
    {
        app.log(e.clone());
        app.notice = e;
    }
    if app.book.is_none() {
        app.notice = "流量记录不可用，原文件已保留".into();
    }
    app.plot();
    app.present(true);
    let wake = app.dir.join("show");
    let mut last_progress = Instant::now();
    let mut next = Instant::now() + Duration::from_secs(1);
    loop {
        let mut refresh = true;
        let action = match rx.recv_timeout(next.saturating_duration_since(Instant::now())) {
            Ok(Event::Quit) | Err(mpsc::RecvTimeoutError::Disconnected) => break,
            Ok(Event::Action(s)) => {
                app.notice.clear();
                app.command(&s)
            }
            Ok(Event::Validated(result)) => {
                app.validating = false;
                app.notice.clear();
                result.and_then(|commit| commit(&mut app))
            }
            Ok(Event::Measured(id, done, rows)) => {
                if app.measure_id != id {
                    continue;
                }
                app.measuring = !done;
                app.results = rows;
                if app.page != 6 || !matches!(app.tool_view.as_str(), "network" | "purity") {
                    continue;
                }
                Ok(())
            }
            Ok(Event::Open(_) | Event::Workspace(_, false)) if app.validating || app.fetching => {
                Err("正在校验，请稍候".into())
            }
            Ok(Event::Workspace(path, export)) => app.workspace(&path, export),
            Ok(Event::WriteToml(path, raw)) => library::write_text(&path, &raw)
                .map(|_| app.notice = "TOML 原文已保存 · 未切换配置".into()),
            Ok(Event::Export(p, log)) => (|| {
                let doc = if log {
                    format!(
                        "Kazenlo {} / bundled {} / profiles {} / running {}\n{}",
                        env!("CARGO_PKG_VERSION"),
                        engine::VERSION,
                        app.profiles.len(),
                        app.core.is_some(),
                        app.history.iter().cloned().collect::<Vec<_>>().join("\n")
                    )
                } else {
                    app.read_profile()?
                };
                fs::write(p, doc).map_err(|_| "导出失败")?;
                app.notice = "已导出".into();
                Ok(())
            })(),
            Ok(Event::Backup(p)) => app.backup(&p),
            Ok(Event::Open(p)) => {
                app.notice.clear();
                if p.extension().is_some_and(|x| x.eq_ignore_ascii_case("kzb")) {
                    app.restore_backup(&p)
                } else if p.extension().is_some_and(|x| x.eq_ignore_ascii_case("kz")) {
                    Err("请用 .kzb 备份恢复，不能直接打开内部文件".into())
                } else if p
                    .extension()
                    .and_then(|v| v.to_str())
                    .is_some_and(|v| v.eq_ignore_ascii_case("toml"))
                {
                    crate::library::legacy(&p).map(|raw| app.open_editor("toml", raw))
                } else {
                    app.change_profile(Some(p))
                }
            }
            Ok(Event::ManualCore(v)) => {
                app.checking = false;
                v.and_then(|(msg, updated)| {
                    if updated {
                        let mut pref = crate::prefs::Prefs::read(&app.dir)?;
                        pref.manual_kernel = true;
                        pref.save(&app.dir)?;
                    }
                    app.notice = msg;
                    Ok(())
                })
            }
            Ok(Event::UpdateInfo(v)) => {
                app.checking = false;
                v.map(|message| {
                    app.log(message.clone());
                    app.notice = message
                })
            }
            Ok(Event::Downloaded(f, u, r)) => app.finish_download(f, u, *r),
            Ok(Event::Visible(v)) => {
                app.visible = v;
                if v {
                    app.command(&format!("page:{}", app.page))
                } else {
                    app.stream = None;
                    app.rules = Vec::new();
                    app.connections = Vec::new();
                    app.groups = Json::Null;
                    app.stats = Json::Null;
                    app.rewrites = Json::Null;
                    app.clear_test();
                    Ok(())
                }
            }
            Ok(Event::Delay(id, n, d)) => {
                if id != app.serial {
                    continue;
                }
                app.delays.insert(n, d);
                app.pending -= 1;
                if app.pending == 0 {
                    app.log("策略组测速完成");
                } else if last_progress.elapsed() < Duration::from_millis(120) {
                    continue;
                }
                last_progress = Instant::now();
                refresh = false;
                Ok(())
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {
                next = Instant::now() + Duration::from_secs(1);
                if fs::remove_file(&wake).is_ok() {
                    app.visible = true;
                    let _ = app.view.upgrade_in_event_loop(|w| {
                        let _ = w.show();
                    });
                    let _ = app.command(&format!("page:{}", app.page));
                    app.present(true);
                }
                let previous = app.fetching;
                let mut dirty = false;
                if !app.validating {
                    app.due();
                }
                if app.notify_kernel && !app.checking && crate::library::now() >= app.next_notice {
                    let _ = app.command("notice-now");
                    dirty = true;
                }
                if (app.automatic || app.auto_kernel)
                    && !app.checking
                    && crate::library::now() >= app.next_check
                {
                    let _ = app.command("scheduled");
                    dirty = true;
                }
                if let Some(c) = &app.core {
                    let lost = c.dropped.swap(0, std::sync::atomic::Ordering::Relaxed);
                    if lost > 0 {
                        app.log(format!("日志队列繁忙，跳过 {lost} 行"))
                    }
                }
                while let Some(event) = app.core.as_ref().and_then(|c| c.events.try_recv().ok()) {
                    app.log(event);
                    dirty |= app.page == 5 && app.paused.is_none();
                }
                let res = app.tick();
                if !dirty && res.is_ok() && app.page != 4 && app.fetching == previous {
                    continue;
                }
                res
            }
        };
        if let Err(e) = action {
            app.log(e.clone());
            app.notice = e;
        }
        app.present(refresh);
    }
    let _ = app.stop();
}
