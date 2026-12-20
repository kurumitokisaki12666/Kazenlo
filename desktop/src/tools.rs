use super::*;
use crate::library::{self, Profile};

pub(crate) const SITES: [(&str, &str); 6] = [
    ("IPPure · 纯净度", "https://ippure.com/"),
    ("Ping0 · 风险与网络类型", "https://ping0.cc/"),
    ("Scamalytics · 欺诈风险", "https://scamalytics.com/ip"),
    ("IPCheck.ing · 泄漏检测", "https://ipcheck.ing/"),
    ("Sukka · 分流对照", "https://ip.skk.moe/"),
    ("BrowserLeaks · 浏览器泄漏", "https://browserleaks.com/ip"),
];

fn rules(doc: &str) -> Result<Vec<String>> {
    let mut yaml: serde_yaml::Value = serde_yaml::from_str(doc).map_err(|_| "配置格式无效")?;
    yaml.apply_merge().map_err(|_| "配置合并失败")?;
    if yaml["rules"].is_null() {
        return Ok(vec![]);
    }
    serde_yaml::from_value(yaml["rules"].clone())
        .map_err(|_| "存在复杂规则，请使用 YAML 编辑副本".into())
}
fn check_rule(line: &str) -> Result<()> {
    if line.contains(['\n', '\r', '\0']) || line.len() > 4096 {
        return Err("规则长度或字符无效".into());
    }
    let parts: Vec<_> = line.split(',').map(str::trim).collect();
    let catch = matches!(parts[0], "MATCH" | "FINAL");
    if parts.len() < if catch { 2 } else { 3 } || parts.contains(&"") || (catch && parts.len() != 2)
    {
        return Err("请填写 匹配方式,匹配值,动作 或 MATCH,动作".into());
    }
    Ok(())
}
impl App {
    pub(super) fn open_editor(&self, kind: &'static str, data: String) {
        self.open_target(kind, data, String::new())
    }
    pub(super) fn open_target(&self, kind: &'static str, data: String, target: String) {
        let page = self.page;
        let _ = self.view.upgrade_in_event_loop(move |w| {
            if w.get_page() == page {
                w.set_target_id(target.into());
                w.set_initial(data.clone().into());
                w.set_modified(false);
                w.set_kind(kind.into());
                if kind == "rules" {
                    w.set_raw_mode(false);
                    w.set_rule_lines(ModelRc::new(slint::VecModel::from(
                        data.lines()
                            .map(slint::SharedString::from)
                            .collect::<Vec<_>>(),
                    )));
                }
                w.set_draft(data.into());
                if kind != "rules" {
                    crate::forms::init(&w);
                }
                w.set_editing(true);
            }
        });
    }
    fn close_editor(&self) {
        let _ = self.view.upgrade_in_event_loop(|w| {
            w.set_editing(false);
            w.set_draft("".into());
            w.set_kind("".into());
            w.set_fields(Default::default());
            w.set_rule_lines(Default::default());
        });
    }
    pub(super) fn save_rules(&mut self, override_rules: Option<Vec<String>>) -> Result<()> {
        if self.fetching {
            return Err("请等待订阅更新完成".into());
        }
        if let Some(items) = &override_rules {
            if items.is_empty() {
                return Err("规则为空，未应用".into());
            }
            for line in items {
                check_rule(line)?;
            }
            if items
                .iter()
                .rev()
                .skip(1)
                .any(|s| matches!(s.split(',').next().map(str::trim), Some("MATCH" | "FINAL")))
            {
                return Err("兜底规则必须放在最后".into());
            }
        }
        let managed = self.active_file().ok();
        let mut profile = if let Some(file) = &managed {
            Profile::load(file)?
        } else {
            let mut p = Profile::import(&self.read_profile()?, None, Some("本地规则副本".into()))?;
            p.url = None;
            let source: serde_yaml::Value =
                serde_yaml::from_str(&p.yaml).map_err(|_| "YAML 无效")?;
            p.local_port = source["mixed-port"]
                .as_u64()
                .and_then(|v| u16::try_from(v).ok())
                .or_else(|| source["mixed-port"].as_str().and_then(|s| s.parse().ok()))
                .filter(|v| *v != 0);
            p
        };
        if profile.toml_source.is_some() && override_rules.is_some() {
            return Err("原生 TOML 请用配置页「编辑副本」修改规则".into());
        }
        profile.overrides = override_rules;
        let next = profile.runtime(17890)?;
        self.validate(move |dir| {
            Engine::check(&dir, &next)?;
            Ok(Box::new(move |app| {
                if let Some(file) = managed {
                    app.finish_download(file, false, Ok(profile))?;
                } else {
                    let file = library::new_path(&app.dir)?;
                    profile.save(&file)?;
                    app.upsert(profile.summary(file.clone()));
                    if let Err(e) = app.change_profile(Some(file.clone())) {
                        if app.profile.as_ref() != Some(&file) && fs::remove_file(&file).is_ok() {
                            app.profiles.retain(|entry| entry.file != file);
                        }
                        return Err(e);
                    }
                }
                app.close_editor();
                app.notice = if app.core.is_some() {
                    "规则已保存并加载"
                } else {
                    "已保存至配置，下次启动生效"
                }
                .into();
                Ok(())
            }))
        })
    }
    pub(super) fn restore_rewrite(&self) -> Result<()> {
        let file = self.dir.join("http.rules");
        if file.exists()
            && let Some(c) = &self.core
        {
            let value = self.rewrite_config()?;
            if value["enabled"] == false {
                return Ok(());
            }
            c.ctl.call("PUT", "/rewrite", value).map_err(
                |_| "恢复重写失败，请检查脚本和本机证书，或在「工具 → 重写」关闭总开关后再启动",
            )?;
        }
        Ok(())
    }
    pub(super) fn rewrite_config(&self) -> Result<Json> {
        let file = self.dir.join("http.rules");
        if !file.exists() {
            return Ok(
                json!({"enabled":false,"url_rewrites":[],"map_locals":[],"header_rewrites":[]}),
            );
        }
        let raw = fs::read(file).map_err(|_| "无法读取重写配置")?;
        serde_json::from_slice(&library::crypt(&raw, false)?).map_err(|_| "重写配置已损坏".into())
    }
    fn set_rewrite(&mut self, v: Json) -> Result<()> {
        if !v["enabled"].is_boolean() {
            return Err("enabled 必须是布尔值".into());
        }
        let c = self.core.as_ref().ok_or("启动后才能校验并应用重写")?;
        let old = c.ctl.get("/rewrite")?;
        let data = serde_json::to_vec(&v).map_err(|_| "重写配置格式错误")?;
        if data.len() > 60000 {
            return Err("重写配置超过 60 KB".into());
        }
        let data = library::crypt(&data, true)?;
        let tmp = self.dir.join("http.pending");
        fs::write(&tmp, data).map_err(|_| "无法暂存重写配置")?;
        let mut submitted = v;
        if submitted["enabled"] == false && submitted["mitm"].is_object() {
            submitted["mitm"]["enabled"] = json!(false);
        }
        if c.ctl.call("PUT", "/rewrite", submitted).is_err() {
            let _ = fs::remove_file(tmp);
            return Err(
                "未应用，请核对正则、脚本和标头。请确认域名及端口、证书范围和脚本格式".into(),
            );
        }
        if fs::rename(tmp, self.dir.join("http.rules")).is_err() {
            c.ctl.call("PUT", "/rewrite", old)?;
            return Err("保存失败，已撤销修改".into());
        }
        self.close_editor();
        self.notice = "重写已生效".into();
        Ok(())
    }
    pub(super) fn tools(&self, items: &mut Vec<Item>) -> String {
        match self.tool_view.as_str() {
            "stats" | "confirm" => {
                items.push(
                    Item::new(
                        "跨重启累计 · 近 24 小时趋势",
                        if self.tool_view == "confirm" {
                            "确认清零"
                        } else {
                            "清零"
                        },
                    )
                    .act("ext:reset", false),
                );
                let start = number(&self.stats["startedAtMs"]) / 1000;
                if start > 0 && self.core.is_some() {
                    let elapsed = (number(&self.stats["nowMs"]) / 1000).saturating_sub(start);
                    items.push(Item::new(
                        format!(
                            "本次统计 · {:02}:{:02}:{:02} UTC 开始",
                            start / 3600 % 24,
                            start / 60 % 60,
                            start % 60
                        ),
                        format!(
                            "已运行 {:02}:{:02}:{:02}",
                            elapsed / 3600,
                            elapsed / 60 % 60,
                            elapsed % 60
                        ),
                    ));
                    items.push(Item::new(
                        "实时速度",
                        format!(
                            "↓ {}/s    ↑ {}/s",
                            human(number(&self.stats["downRate"])),
                            human(number(&self.stats["upRate"]))
                        ),
                    ));
                }
                let mut hourly = [0u64; 24];
                for s in self.stats["policies"].as_array().into_iter().flatten() {
                    for (n, b) in hourly
                        .iter_mut()
                        .zip(s["hourly"].as_array().into_iter().flatten())
                    {
                        *n = n.saturating_add(number(b));
                    }
                    items.push(Item::new(
                        text(&s["name"]),
                        format!(
                            "↓ {}   ↑ {}",
                            human(number(&s["download"])),
                            human(number(&s["upload"]))
                        ),
                    ));
                    items.push(Item::new(
                        format!("{} 次连接", number(&s["connections"])),
                        format!(
                            "峰值 ↓ {}/s ↑ {}/s",
                            human(number(&s["peakDown"])),
                            human(number(&s["peakUp"]))
                        ),
                    ));
                }
                for (h, n) in hourly.iter().rev().enumerate() {
                    items.push(Item::new(
                        if h == 0 {
                            "本小时".into()
                        } else {
                            format!("{h} 小时前")
                        },
                        human(*n),
                    ));
                }
                format!(
                    "策略累计   ↓ {}    ↑ {}",
                    human(number(&self.stats["downloadTotal"])),
                    human(number(&self.stats["uploadTotal"]))
                )
            }
            "network" => {
                if self.measuring {
                    items.push(Item::new("网络检测进行中", "取消").act("cancel-measure", false));
                }
                if !self.risk_task {
                    for (k, v) in &self.results {
                        items.push(Item::new(k, v));
                    }
                }
                items.push(
                    Item::new("网站连通性 · 10 个站点", "开始检测").act("measure:matrix", false),
                );
                items.push(
                    Item::new("Gemini 连通性", "系统与代理对比").act("measure:gemini", false),
                );
                items.push(
                    Item::new(
                        "出口 IP 与归属地",
                        if self.core.is_some() {
                            "代理与系统对照"
                        } else {
                            "系统网络"
                        },
                    )
                    .act("measure:geo", false),
                );
                for (i, (name, _)) in crate::measure::BAND.iter().enumerate() {
                    items.push(
                        Item::new(*name, "四路 · 最多约 100 MB")
                            .act(format!("measure:speed:{i}"), false),
                    );
                }
                if self.measuring {
                    "检测中 · 请稍候"
                } else {
                    if self.core.is_some() {
                        "本机代理 · 出口对照会同时访问系统网络"
                    } else {
                        "系统网络 · 内核未运行，检测会使用当前系统出口"
                    }
                }
                .into()
            }
            "purity" => {
                items.push(
                    Item::new(
                        "IPPure · 轻量检测",
                        if self.measuring {
                            "检测中…"
                        } else {
                            "开始检测"
                        },
                    )
                    .act("measure:risk", false),
                );
                if self.measuring {
                    items.push(Item::new("正在检测", "取消").act("cancel-measure", false));
                }
                if self.risk_task && !self.results.is_empty() {
                    for (k, v) in &self.results {
                        items.push(Item::new(k, v));
                    }
                    items.push(Item::new("清除本次结果", "清除").act("ext:clear-risk", false));
                }
                if self.core.is_some() {
                    items.push(
                        Item::new(
                            "检测路径 · 点击切换",
                            if self.purity_system {
                                "系统网络"
                            } else {
                                "本机代理"
                            },
                        )
                        .act("ext:compare", false),
                    );
                }
                items.push(
                    Item::new(
                        "完整检测网页 · 额外占用内存",
                        if self.show_sites {
                            "收起"
                        } else {
                            "展开 6 站"
                        },
                    )
                    .act("ext:sites", false),
                );
                if self.show_sites {
                    for (i, (name, _)) in SITES.iter().enumerate() {
                        items.push(
                            Item::new(*name, "完整网页 · 高内存")
                                .act(format!("ext:site:{i}"), false),
                        );
                    }
                }
                if self.core.is_some() && !self.purity_system {
                    "检测 · 使用本机代理 · 站点可见出口 IP"
                } else {
                    "检测 · 使用系统网络 · 站点可见出口 IP"
                }
                .into()
            }
            "rewrite" => {
                let v = &self.rewrites;
                items.push(
                    Item::new(
                        "HTTP / HTTPS 重写",
                        if v["enabled"] == true {
                            "已开启"
                        } else {
                            "已关闭"
                        },
                    )
                    .act("ext:toggle", v["enabled"] == true),
                );
                items.push(Item::new("编辑重写配置 · YAML", "编辑").act("ext:edit", false));
                for (key, title) in [
                    ("map_locals", "本地响应"),
                    ("url_rewrites", "重定向 / 拒绝"),
                    ("header_rewrites", "请求与响应头"),
                    ("scripts", "请求与响应脚本"),
                ] {
                    items.push(Item::new(title, "添加示例").act(format!("ext:new:{key}"), false));
                    for (i, rule) in v[key].as_array().into_iter().flatten().enumerate() {
                        items.push(
                            Item::new(
                                format!("{} · {}", i + 1, text(&rule["id"])),
                                if rule["enabled"] == false {
                                    "已停用"
                                } else {
                                    "已启用"
                                },
                            )
                            .act(format!("ext:enable:{key}:{i}"), rule["enabled"] != false),
                        );
                    }
                }
                items.push(Item::new("JavaScript · 请求标头", "添加示例").act("ext:new:js", false));
                items.push(
                    Item::new(
                        "HTTPS 调试 · 域名与证书",
                        if v["mitm"]["enabled"] == true {
                            "已配置"
                        } else {
                            "配置证书与地址"
                        },
                    )
                    .act("ext:tls", false),
                );
                for (key, title) in [
                    ("request-body", "JavaScript · 请求正文"),
                    ("response-body", "JavaScript · 响应正文"),
                    ("request-stream", "JavaScript · 请求逐行"),
                    ("response-stream", "JavaScript · 响应逐行"),
                    ("cron", "定时脚本 · 固定间隔"),
                    ("calendar", "定时脚本 · Cron（UTC）"),
                ] {
                    items.push(Item::new(title, "添加示例").act(format!("ext:new:{key}"), false));
                }
                items.push(Item::new("定时任务运行情况", "查看").act("ext:jobs", false));
                "HTTP/1.1 与 HTTP/2 · 整段 1 MiB · 每行 128 KiB".into()
            }
            _ => String::new(),
        }
    }
    pub(super) fn extra(&mut self, cmd: &str) -> Result<()> {
        match cmd {
            "rules" => {
                if let Some(raw) = self.native_source()? {
                    self.open_editor("native", raw);
                    return Ok(());
                }
                let current = rules(&self.read_profile()?)?;
                self.open_editor("rules", current.join("\n"));
            }
            "original" => self.save_rules(None)?,
            "toggle" => {
                let mut v = self.rewrites.clone();
                v["enabled"] = json!(v["enabled"] != true);
                if v["enabled"] == false && self.core.is_none() {
                    let data = serde_json::to_vec(&v).map_err(|_| "配置序列化失败")?;
                    let tmp = self.dir.join("http.pending");
                    fs::write(&tmp, library::crypt(&data, true)?)
                        .and_then(|_| fs::rename(&tmp, self.dir.join("http.rules")))
                        .map_err(|_| "无法保存停用状态")?;
                    self.notice = "已停用重写，保留全部规则。可以重新启动内核。".into();
                } else {
                    self.set_rewrite(v)?;
                }
            }
            "login" | "silent" => {
                let current = crate::login::handle(r#"{"action":"get"}"#)?;
                let enabled = if cmd == "login" {
                    current["enabled"] != true
                } else {
                    true
                };
                let silent = cmd == "silent" && current["silent"] != true;
                crate::login::handle(
                    &json!({"action":"set","enabled":enabled,"silent":silent}).to_string(),
                )?;
                self.notice = "已更新登录启动设置".into();
            }
            "shell" | "cmd" | "bash" | "diagnostic" => {
                let data = if cmd != "diagnostic" {
                    let c = self.core.as_ref().ok_or("请启动内核")?;
                    if c.authenticated {
                        return Err("认证入口不生成含凭据的命令".into());
                    }
                    let http = c.http_addr();
                    shell_proxy(cmd, http, c.native.map_or(http, |n| n.socks5))
                } else {
                    format!(
                        "Kazenlo {} / bundled {} / running={} / tun={} / proxy={} / profiles={}",
                        env!("CARGO_PKG_VERSION"),
                        engine::VERSION,
                        self.core.is_some(),
                        self.core.as_ref().is_some_and(|c| c.tun),
                        self.core.as_ref().is_some_and(|c| c.proxy),
                        self.profiles.len()
                    )
                };
                arboard::Clipboard::new()
                    .and_then(|mut c| c.set_text(data))
                    .map_err(|_| "无法复制")?;
                self.notice = "已复制".into();
            }
            "sites" => self.show_sites = !self.show_sites,
            "clear-risk" => self.cancel_measure(),
            "compare" => {
                self.cancel_measure();
                self.purity_system = !self.purity_system;
                self.notice = "下次检测生效，系统网络仍可能经过已有代理或 TUN".into();
            }
            "advanced" => {
                let p = crate::prefs::Prefs::read(&self.dir)?;
                self.open_editor("prefs",format!("# delay_timeout_ms 测速 1000–15000 毫秒\n# guard 守卫仅在系统代理开启时生效，bypass 用分号分隔\n# allow_lan 局域网必须配置 authentication\n# override_yaml 可覆盖 mode、rules、dns、hosts、mixed-port 等\n# auto_kernel 每日检查，普通权限下下次启动优先使用新版\n{}",serde_yaml::to_string(&p).map_err(|_|"设置读取失败")?));
            }
            "jobs" => {
                let stats = self
                    .core
                    .as_ref()
                    .ok_or("请先启动内核")?
                    .ctl
                    .get("/rewrite/jobs")?;
                let jobs = stats.as_array().ok_or("无法读取定时任务")?;
                let (runs, errors) = jobs.iter().fold((0u64, 0u64), |(n, e), j| {
                    (n + number(&j["runs"]), e + number(&j["errors"]))
                });
                self.notice = format!(
                    "定时任务 {} 个 · 本次应用以来执行 {runs} 次，失败 {errors} 次",
                    jobs.len()
                );
            }
            "tls" => {
                let mut cfg = self.rewrites.clone();
                if cfg["mitm"]["hostnames"]
                    .as_array()
                    .is_none_or(Vec::is_empty)
                {
                    cfg["mitm"] = json!({"enabled":false,"hostnames":["127.0.0.1:8443"],"skip_server_cert_verify":false});
                }
                self.open_rewrites(cfg)?;
            }
            "edit" => self.open_rewrites(self.rewrites.clone())?,
            "reset" => {
                if self.tool_view == "confirm" {
                    let b = self.book.as_mut().ok_or("流量记录不可用")?;
                    let live = if let Some(c) = &self.core {
                        let live = c.ctl.get("/stats/policies")?;
                        c.ctl.call("DELETE", "/stats/policies", Json::Null)?;
                        live
                    } else {
                        Json::Null
                    };
                    b.reset(&live)?;
                    self.tool_view = "stats".into();
                } else {
                    self.tool_view = "confirm".into();
                }
            }
            "network" | "stats" | "purity" | "rewrite" | "home" => self.tool_view = cmd.into(),
            "migrate" => {
                let settings = self
                    .dir
                    .parent()
                    .ok_or("无法定位旧版目录")?
                    .join("Kazenlo/settings.json");
                let saved: Json =
                    serde_json::from_slice(&fs::read(settings).map_err(|_| "未找到旧版设置")?)
                        .map_err(|_| "旧设置无效")?;
                let current = saved["profiles"]
                    .as_array()
                    .and_then(|a| a.iter().find(|p| p["id"] == saved["activeProfileId"]))
                    .ok_or("未找到当前订阅")?;
                let url = text(&current["sourceUrl"]);
                let source = if url.starts_with("https://") {
                    url
                } else {
                    text(&current["text"])
                };
                self.launch_download(source.into(), None, Some("旧版当前配置".into()))?;
            }
            _ => {
                if let Some(id) = cmd.strip_prefix("site:") {
                    let (_, url) = SITES
                        .get(id.parse::<usize>().map_err(|_| "站点无效")?)
                        .ok_or("站点无效")?;
                    crate::purity::open(
                        self.dir.clone(),
                        url,
                        self.core
                            .as_ref()
                            .filter(|_| !self.purity_system)
                            .map(|c| c.http_addr()),
                        self.core
                            .as_ref()
                            .filter(|_| !self.purity_system)
                            .and_then(|c| c.credential.as_ref().map(Arc::downgrade)),
                    )?;
                } else if let Some(raw) = cmd.strip_prefix("native:") {
                    if self.core.is_some() || self.fetching {
                        return Err("请先停止内核并等待配置更新完成".into());
                    }
                    let file = self.active_file()?;
                    let mut p = Profile::load(&file)?;
                    if p.toml_source.is_none() {
                        return Err("当前配置已改变".into());
                    }
                    let yaml = library::convert_toml(raw)?;
                    engine::NativePorts::parse(raw)?;
                    let raw = raw.to_owned();
                    return self.validate(move |dir| {
                        Engine::check_toml(&dir, &raw)?;
                        Ok(Box::new(move |app| {
                            p.toml_source = Some(raw);
                            p.yaml = yaml;
                            p.overrides = None;
                            p.updated = library::now();
                            p.save(&file)?;
                            app.upsert(p.summary(file));
                            app.close_editor();
                            app.notice = "已保存原生 TOML，启动后生效".into();
                            Ok(())
                        }))
                    });
                } else if let Some(v) = cmd.strip_prefix("prefs:") {
                    let pref = crate::prefs::Prefs::parse(v.as_bytes())?;
                    let source = self.read_profile()?;
                    return self.validate(move |dir| {
                        Engine::check_with(&dir, &source, &pref)?;
                        Ok(Box::new(move |app| {
                            pref.save(&app.dir)?;
                            if let Some(c) = app.core.as_mut() {
                                c.update_bypass(&pref.bypass)?;
                                c.prefs.guard = pref.guard;
                            }
                            app.auto_kernel = pref.auto_kernel;
                            app.close_editor();
                            app.notice = "已保存，运行参数下次启动内核生效".into();
                            Ok(())
                        }))
                    });
                } else if let Some(v) = cmd.strip_prefix("save:") {
                    self.set_rewrite(serde_yaml::from_str(v).map_err(|_| "重写 YAML 无效")?)?;
                } else if let Some(v) = cmd.strip_prefix("rules:") {
                    self.save_rules(Some(
                        v.lines()
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(str::to_string)
                            .collect(),
                    ))?;
                } else if let Some(v) = cmd.strip_prefix("remove:ext:enable:") {
                    let (key, index) = v.split_once(':').ok_or("规则无效")?;
                    let mut cfg = self.rewrites.clone();
                    let list = cfg
                        .get_mut(key)
                        .and_then(|v| v.as_array_mut())
                        .ok_or("规则不存在")?;
                    let i = index.parse::<usize>().map_err(|_| "规则序号无效")?;
                    if i >= list.len() {
                        return Err("规则已变化".into());
                    }
                    list.remove(i);
                    self.notice =
                        "已从草稿移除一项。点「校验并应用」确认，取消则保留原规则。".into();
                    self.open_rewrites(cfg)?;
                } else if let Some(v) = cmd.strip_prefix("enable:") {
                    let (key, i) = v.split_once(':').ok_or("规则无效")?;
                    let mut cfg = self.rewrites.clone();
                    let row = cfg
                        .get_mut(key)
                        .and_then(|a| a.get_mut(i.parse::<usize>().ok()?))
                        .ok_or("规则不存在")?;
                    row["enabled"] = json!(row["enabled"] == false);
                    self.set_rewrite(cfg)?;
                } else if let Some(key) = cmd.strip_prefix("new:") {
                    let mut cfg = self.rewrites.clone();
                    let mut row = match key {
                        "map_locals" => {
                            json!({"status":200,"body":"OK","content_type":"text/plain"})
                        }
                        "header_rewrites" => {
                            json!({"header":"X-Example","value":"test","scope":"request","action":"set"})
                        }
                        "calendar" => {
                            json!({"name":"每工作日刷新","hook_type":"cron","cron":"0 9 * * MON-FRI","script":"js: return {'X-Refresh':String(Date.now())};"})
                        }
                        "request-body" | "response-body" | "request-stream" | "response-stream" => {
                            json!({"name":"文本替换","hook_type":key,"script":"js: return body.replaceAll('before','after');"})
                        }
                        "cron" => {
                            json!({"name":"定时刷新","hook_type":"cron","interval_seconds":60,"script":"js: return {'X-Refresh':String(Date.now())};"})
                        }
                        "js" => {
                            json!({"name":"本机示例","hook_type":"http-request","script":"js: if (method === 'GET') return {'X-Example': 'yes'};"})
                        }
                        "scripts" => {
                            json!({"name":"示例","hook_type":"http-request","script":"if method=GET set X-Example: yes"})
                        }
                        "url_rewrites" => json!({"replacement":"","mode":"reject"}),
                        _ => return Err("类型无效".into()),
                    };
                    row["pattern"] = json!("^http://example[.]invalid/");
                    let key = if matches!(
                        key,
                        "js" | "request-body"
                            | "response-body"
                            | "cron"
                            | "calendar"
                            | "request-stream"
                            | "response-stream"
                    ) {
                        row["pattern"] = json!("^https?://127[.]0[.]0[.]1:8443/");
                        "scripts"
                    } else {
                        key
                    };
                    row["id"] = json!(format!("rule-{}", library::now()));
                    row["enabled"] = json!(true);
                    if cfg[key].is_null() {
                        cfg[key] = json!([]);
                    }
                    cfg[key].as_array_mut().ok_or("重写列表无效")?.push(row);
                    self.open_rewrites(cfg)?;
                } else if let Some(host) = cmd.strip_prefix("diagnose:") {
                    let (port, host) = host.split_once(':').ok_or("请输入端口和目标")?;
                    let (host, port) = if let Some((h, p)) = host.rsplit_once(':')
                        && !h.contains(':')
                    {
                        (h, p)
                    } else {
                        (host, port)
                    };
                    let port = port
                        .parse::<u16>()
                        .ok()
                        .filter(|n| *n > 0)
                        .ok_or("端口范围 1–65535")?;
                    let q = url::form_urlencoded::byte_serialize(host.trim().as_bytes())
                        .collect::<String>();
                    let v = self
                        .core
                        .as_ref()
                        .ok_or("请启动内核")?
                        .ctl
                        .get(&format!("/rules/diagnose?host={q}&port={port}&network=tcp"))?;
                    self.notice = format!(
                        "TCP {port} · 规则 {} → {}",
                        number(&v["index"]),
                        text(&v["target"])
                    );
                }
            }
        }
        Ok(())
    }
    fn open_rewrites(&self, cfg: Json) -> Result<()> {
        self.open_editor(
            "rewrite",
            serde_yaml::to_string(&cfg).map_err(|_| "无法编辑重写")?,
        );
        Ok(())
    }
}
#[test]
fn ordered_rules() {
    assert!(check_rule("DOMAIN,example.invalid,REJECT").is_ok());
    assert!(check_rule("MATCH,").is_err());
    assert_eq!(
        rules("rules: ['DOMAIN,x,DIRECT','MATCH,REJECT']").unwrap(),
        ["DOMAIN,x,DIRECT", "MATCH,REJECT"]
    );
}

fn shell_proxy(cmd: &str, http: std::net::SocketAddr, socks: std::net::SocketAddr) -> String {
    let vars = [
        ("HTTP_PROXY", format!("http://{http}")),
        ("HTTPS_PROXY", format!("http://{http}")),
        ("ALL_PROXY", format!("socks5h://{socks}")),
    ];
    vars.into_iter()
        .map(|(key, value)| match cmd {
            "cmd" => format!("set \"{key}={value}\""),
            "bash" => format!("export {}='{value}'", key.to_ascii_lowercase()),
            _ => format!("$env:{key}='{value}'"),
        })
        .collect::<Vec<_>>()
        .join(if cmd == "cmd" { " && " } else { "; " })
}

#[test]
fn terminal_uses_active_endpoints() {
    let http = "127.0.0.1:8080".parse().unwrap();
    let socks = "[::1]:1080".parse().unwrap();
    for shell in ["cmd", "bash", "shell"] {
        let command = shell_proxy(shell, http, socks).to_ascii_lowercase();
        assert_eq!(command.matches("http://127.0.0.1:8080").count(), 2);
        assert!(command.contains("all_proxy=") && command.contains("socks5h://[::1]:1080"));
        assert!(shell_proxy(shell, http, http).contains("socks5h://127.0.0.1:8080"));
    }
}
