use crate::{
    controller::Result,
    engine::{self, Engine},
    sysproxy,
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

#[derive(Default)]
struct Item(String, String, bool, String);
impl Item {
    fn new(name: impl Into<String>, note: impl Into<String>) -> Self {
        Self(name.into(), note.into(), false, String::new())
    }
    fn act(mut self, action: impl Into<String>, chosen: bool) -> Self {
        self.2 = chosen;
        self.3 = action.into();
        self
    }
}
fn model(items: Vec<Item>) -> ModelRc<Entry> {
    ModelRc::from(
        items
            .into_iter()
            .map(|Item(name, note, chosen, action)| {
                let (name, flag) = crate::flags::split(&name);
                Entry {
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

pub enum Event {
    Action(String),
    Open(PathBuf),
    Visible(bool),
    Quit,
    Delay(u64, String, Option<u64>),
}
fn text(v: &Json) -> &str {
    v.as_str().unwrap_or("")
}
fn number(v: &Json) -> u64 {
    v.as_u64().unwrap_or(0)
}
fn mode_name(m: &str) -> &'static str {
    match m {
        "global" => "全局模式",
        "direct" => "直连模式",
        _ => "规则模式",
    }
}

struct App {
    view: Weak<Desktop>,
    dir: PathBuf,
    send: Sender<Event>,
    core: Option<Engine>,
    profile: Option<PathBuf>,
    page: i32,
    glass: bool,
    visible: bool,
    notice: String,
    history: VecDeque<String>,
    traffic: Traffic,
    stream: Option<TcpStream>,
    groups: Json,
    group: String,
    mode: String,
    delays: HashMap<String, Option<u64>>,
    serial: u64,
    pending: usize,
    cancel: Arc<AtomicBool>,
    rules: Vec<Item>,
    connections: Vec<Item>,
    count: usize,
}
impl App {
    fn log(&mut self, s: impl Into<String>) {
        self.history.push_front(s.into());
        self.history.truncate(150);
    }
    fn profile_name(&self) -> String {
        self.profile
            .as_ref()
            .and_then(|p| p.file_name())
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "本机直连示例".into())
    }
    fn read_profile(&self) -> Result<String> {
        if let Some(p) = &self.profile {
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
            Some(Some(v)) => format!("{v} ms"),
            Some(None) => "无响应".into(),
            None => text(&self.groups["proxies"][name]["type"]).to_string(),
        };
        Item::new(name, delay).act(format!("select:{name}"), name == self.current())
    }
    fn rows(&mut self) -> (String, String, Vec<Item>) {
        let mut button = String::new();
        let mut rows = Vec::new();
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
                            format!("剩余 {}", self.pending)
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
                    rows.extend(self.members().iter().map(|n| self.node(n)));
                } else {
                    title = "启动后查看配置中的策略组和节点".into();
                }
            }
            2 => {
                title = "选择可信的本地 YAML 文件，原文件保持不变".into();
                if !running {
                    button = "选择文件".into();
                }
                rows.push(Item::new(
                    self.profile_name(),
                    if running { "使用中" } else { "待启动" },
                ));
                rows.push(
                    Item::new("本机直连示例 · Mixed 17890", "使用示例")
                        .act("sample", self.profile.is_none()),
                );
                rows.push(Item::new("仅开放本机 Mixed 入口", "不接管局域网"));
                rows.push(Item::new(
                    "独立控制端口 · 不启用独立 DNS 监听",
                    "运行时副本",
                ));
                rows.push(Item::new("代理和 TUN 均需手动开启", "启动策略"));
                rows.push(Item::new(
                    "相对路径以运行目录为准，请使用绝对路径",
                    "本地规则",
                ));
                if running {
                    rows.push(Item::new("请先停止内核再切换配置", ""));
                }
            }
            3 => {
                title = if running {
                    format!("已加载 {} 条规则 · 按配置顺序", self.rules.len())
                } else {
                    "启动后查看分流规则".into()
                };
                return (title, button, std::mem::take(&mut self.rules));
            }
            4 => {
                title = if running {
                    format!("{} 条活动连接 · 每秒更新", self.count)
                } else {
                    "内核已停止".into()
                };
                return (title, button, std::mem::take(&mut self.connections));
            }
            5 => {
                title = "客户端事件 · 仅保留最近 150 条".into();
                button = "清空".into();
                rows.extend(self.history.iter().map(|s| Item::new(s, "")));
            }
            6 => {
                title = "诊断".into();
                if let Some(c) = &self.core {
                    rows.push(Item::new("内核控制接口", "检查连接").act("ping", false));
                    rows.push(Item::new("Mixed 入口", format!("127.0.0.1:{}", c.port)));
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
                        "轻量玻璃 · 静态高光",
                        if self.glass { "已开启" } else { "已关闭" },
                    )
                    .act("glass", self.glass),
                );
                rows.push(Item::new("隐藏到系统托盘", "隐藏").act("hide", false));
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
                rows.push(Item::new("AvenRoute", engine::VERSION));
                rows.push(Item::new("Kazenlo · Rust 预览", "Slint"));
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
        let endpoint = if let Some(c) = &self.core {
            format!("{}   ·   Mixed {}", self.profile_name(), c.port)
        } else {
            self.profile_name()
        };
        let proxy = self.core.as_ref().is_some_and(|c| c.proxy);
        let tun = self.core.as_ref().is_some_and(|c| c.tun);
        let current = self.current().to_owned();
        let mut list = self.members();
        if let Some(i) = list.iter().position(|v| *v == current) {
            list.swap(0, i);
        }
        let nodes: Vec<_> = list.iter().take(4).map(|n| self.node(n)).collect();
        let mode = mode_name(&self.mode);
        let msg = self.notice.clone();
        let glass = self.glass;
        let testing = self.pending > 0;
        let page = self.page;
        let data = if page != 0 && (refresh || ![3, 4].contains(&page)) {
            Some(self.rows())
        } else {
            None
        };
        let _ = self.view.upgrade_in_event_loop(move |w| {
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
            w.set_glass(glass);
            w.set_testing(testing);
            w.set_nodes(model(nodes));
            if w.get_page() == page
                && let Some((sub, tool, rows)) = data
            {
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
    fn clear_test(&mut self) {
        self.serial += 1;
        self.cancel.store(true, Ordering::Release);
        self.pending = 0;
    }
    fn test(&mut self) -> Result<()> {
        let ctl = self.core.as_ref().ok_or("请先启动内核")?.ctl.clone();
        let targets = self.members();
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
        for _ in 0..self.pending.min(8) {
            let (s, ctl, q, cancel) = (
                self.send.clone(),
                ctl.clone(),
                queue.clone(),
                self.cancel.clone(),
            );
            thread::spawn(move || {
                while !cancel.load(Ordering::Acquire) {
                    let Some(name) = q.lock().ok().and_then(|mut it| it.next()) else {
                        break;
                    };
                    let time = ctl.delay(&name).ok();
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
            c.shutdown()
        } else {
            Ok(())
        };
        if self.core.as_mut().is_some_and(|c| c.alive()) {
            return result;
        }
        self.core = None;
        self.groups = Json::Null;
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
        let c = Engine::start(&self.dir, &self.read_profile()?)?;
        self.mode = text(&c.ctl.get("/configs")?["mode"]).into();
        self.log(format!("内核已就绪 · PID {} · Mixed {}", c.pid(), c.port));
        self.core = Some(c);
        self.refresh_groups()
    }
    fn plot(&self) {
        if self.visible && self.page == 0 {
            let data = self.traffic.clone();
            let count = self.count;
            let _ = self.view.upgrade_in_event_loop(move |w| {
                if w.get_page() == 0 {
                    data.present(&w, count)
                }
            });
        }
    }
    fn tick(&mut self) -> Result<()> {
        let Some(c) = self.core.as_mut() else {
            return Ok(());
        };
        if !c.alive() {
            self.stop()?;
            return Err("内核意外退出，已尝试恢复系统代理".into());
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
                        format!("{}   {}", text(&m["network"]), host),
                        format!(
                            "↓ {}   ↑ {}",
                            human(number(&v["download"])),
                            human(number(&v["upload"]))
                        ),
                    )
                })
                .collect();
        }
        self.plot();
        Ok(())
    }
    fn change_profile(&mut self, path: Option<PathBuf>) -> Result<()> {
        if self.core.is_some() {
            return Err("请先停止内核".into());
        }
        let prev = std::mem::replace(&mut self.profile, path);
        let result = self
            .read_profile()
            .and_then(|s| {
                engine::snapshot(
                    &s,
                    &crate::controller::Controller {
                        address: "127.0.0.1:1".parse().unwrap(),
                        token: String::new(),
                    },
                )
            })
            .and_then(|_| self.save());
        if result.is_err() {
            self.profile = prev;
        } else {
            self.log("已选择本地配置");
        }
        result
    }
    fn save(&self) -> Result<()> {
        let tmp = self.dir.join("state.new");
        fs::write(
            &tmp,
            json!({"profile":self.profile,"glass":self.glass}).to_string(),
        )
        .and_then(|_| fs::rename(tmp, self.dir.join("state.json")))
        .map_err(|_| "保存设置失败".into())
    }
    fn command(&mut self, s: &str) -> Result<()> {
        if let Some(id) = s.strip_prefix("page:") {
            self.page = id.parse().unwrap_or(0);
        } else if s == "tool" {
            match self.page {
                1 => self.test()?,
                5 => self.history.clear(),
                _ => {}
            }
        } else if s == "power" {
            if self.core.is_some() {
                self.stop()?;
            } else {
                self.start()?;
            }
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
            self.refresh_groups()?;
            self.log("已切换策略组成员");
        } else if let Some(m) = s.strip_prefix("mode:") {
            let c = self.core.as_ref().ok_or("请先启动内核")?;
            c.ctl.call("PATCH", "/configs", json!({"mode":m}))?;
            self.mode = text(&c.ctl.get("/configs")?["mode"]).to_owned();
        }
        if self.page == 3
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
    let mut app = App {
        view,
        dir,
        send,
        core: None,
        profile: saved["profile"].as_str().map(PathBuf::from),
        page: 0,
        glass: saved["glass"].as_bool().unwrap_or(true),
        visible: true,
        notice: String::new(),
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
        rules: vec![],
        connections: vec![],
        count: 0,
    };
    let backup = app.dir.join("proxy.json");
    if backup.exists() && sysproxy::recover(&json!({"state_path":backup}).to_string()).is_err() {
        app.notice = "上一次系统代理恢复失败，请检查 Windows 设置".into();
    }
    app.log("客户端已就绪");
    app.plot();
    app.present(true);
    let wake = app.dir.join("show");
    let mut next = Instant::now() + Duration::from_secs(1);
    loop {
        let mut refresh = true;
        let action = match rx.recv_timeout(next.saturating_duration_since(Instant::now())) {
            Ok(Event::Quit) | Err(mpsc::RecvTimeoutError::Disconnected) => break,
            Ok(Event::Action(s)) => {
                app.notice.clear();
                app.command(&s)
            }
            Ok(Event::Open(p)) => {
                app.notice.clear();
                app.change_profile(Some(p))
            }
            Ok(Event::Visible(v)) => {
                app.visible = v;
                app.command(&format!("page:{}", app.page))
            }
            Ok(Event::Delay(id, n, d)) => {
                if id != app.serial {
                    continue;
                }
                app.delays.insert(n, d);
                app.pending -= 1;
                if app.pending == 0 {
                    app.log("策略组测速完成");
                } else if !app.pending.is_multiple_of(8) {
                    continue;
                }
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
                let res = app.tick();
                if res.is_ok() && app.page != 4 {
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
