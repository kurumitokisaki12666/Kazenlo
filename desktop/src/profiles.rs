use super::*;
use crate::library::{self, Profile, Summary};
impl App {
    pub(super) fn backup(&mut self, path: &std::path::Path) -> Result<()> {
        if !path
            .extension()
            .is_some_and(|x| x.eq_ignore_ascii_case("kzb"))
        {
            return Err("文件扩展名必须为 .kzb".into());
        }
        let profile = Profile::load(&self.active_file()?)?;
        profile.save(path)?;
        self.notice = "已保存当前账户加密备份".into();
        Ok(())
    }
    pub(super) fn restore_backup(&mut self, path: &std::path::Path) -> Result<()> {
        if self.fetching {
            return Err("请等待更新完成".into());
        }
        let mut profile = Profile::load(path)?;
        self.validate(move |dir| {
            Engine::check(&dir, &profile.runtime(17890)?)?;
            profile.interval = 0;
            Ok(Box::new(move |app| {
                app.finish_download(library::new_path(&app.dir)?, false, Ok(profile))
            }))
        })
    }
    pub(super) fn active_summary(&self) -> String {
        let Ok(raw) = self.read_profile() else {
            return "无法读取当前配置".into();
        };
        let Ok(doc) = serde_yaml::from_str::<serde_yaml::Value>(&raw) else {
            return "配置解析失败".into();
        };
        let count = |key: &str| doc[key].as_sequence().map_or(0, Vec::len);
        let src = if self.profile.is_none() {
            "内置示例"
        } else if self
            .profiles
            .iter()
            .any(|p| Some(&p.file) == self.profile.as_ref() && p.remote)
        {
            "远程订阅"
        } else {
            "本地配置"
        };
        let port = if let Ok(Some(raw)) = self.native_source() {
            format!(
                "SOCKS5 / HTTP   {}",
                engine::NativePorts::parse(&raw)
                    .map(|p| format!("{} / {}", p.socks5.port(), p.http_connect.port()))
                    .unwrap_or_default()
            )
        } else {
            format!("Mixed   {}", doc["mixed-port"].as_u64().unwrap_or(17890))
        };
        format!(
            "{src}   ·   {port}\n\n节点    {}        策略组    {}        规则    {}",
            count("proxies"),
            count("proxy-groups"),
            count("rules")
        )
    }
    pub(super) fn card_command(&mut self, action: &str, id: &str) -> Result<()> {
        let (id, arg) = id.split_once(':').unwrap_or((id, ""));
        let path = self.managed_path(id)?;
        match action {
            "edit" => {
                let p = Profile::load(&path)?;
                let target = if p.url.is_none() {
                    id.to_owned()
                } else {
                    String::new()
                };
                if let Some(raw) = p.toml_source {
                    self.open_target("toml", raw, target)
                } else {
                    self.open_target("yaml", p.yaml, target)
                };
                Ok(())
            }
            "rename" => self.modify_profile(&format!("rename:{arg}"), path),
            "delete" | "interval" => self.modify_profile(action, path),
            _ => Err("无效配置操作".into()),
        }
    }
    pub(super) fn profile_rows(&self) -> Vec<Item> {
        let mut items = Vec::new();
        for info in &self.profiles {
            let chosen = self.profile.as_ref() == Some(&info.file);
            let id = info.file.file_stem().unwrap().to_string_lossy();
            let mut row = Item::new(
                if self.mask_hosts {
                    "••••••".to_owned()
                } else {
                    info.title.clone()
                },
                format!("{} 节点", info.count),
            )
            .act(id.to_string(), chosen);
            row.4 = Some((info.usage.clone(), info.remote, info.interval != 0));
            items.push(row);
        }
        if let Some(p) = &self.profile
            && !library::managed(p)
        {
            items.push(
                Item::new(
                    if self.mask_hosts {
                        "••••••".into()
                    } else {
                        self.profile_name()
                    },
                    "本地文件",
                )
                .act(String::new(), true),
            );
        }
        items
    }
    pub(super) fn managed_path(&self, id: &str) -> Result<PathBuf> {
        self.profiles
            .iter()
            .find(|v| v.file.file_stem().and_then(|s| s.to_str()) == Some(id))
            .map(|v| v.file.clone())
            .ok_or("配置不存在".into())
    }
    pub(super) fn active_file(&self) -> Result<PathBuf> {
        self.profile
            .clone()
            .filter(|p| library::managed(p))
            .ok_or("请先选择已导入的订阅".into())
    }
    pub(super) fn launch_download(
        &mut self,
        source: String,
        update: Option<PathBuf>,
        title: Option<String>,
    ) -> Result<()> {
        self.launch_profile(source, update, title, None)
    }
    pub(super) fn launch_profile(
        &mut self,
        source: String,
        update: Option<PathBuf>,
        title: Option<String>,
        toml_source: Option<String>,
    ) -> Result<()> {
        if self.fetching {
            return Err("正在处理另一份配置".into());
        }
        let (send, dir) = (self.send.clone(), self.dir.clone());
        let file = match update.as_ref() {
            Some(f) => f.clone(),
            None => library::new_path(&dir)?,
        };
        let proxy = self.core.as_ref().map(|c| {
            (
                c.http_addr(),
                c.credential.as_ref().map(std::sync::Arc::downgrade),
            )
        });
        self.fetching = true;
        thread::spawn(move || {
            let result = (|| {
                let previous = update.as_deref().map(Profile::load).transpose()?;
                let local = title.as_deref() == Some("本地副本")
                    && previous.as_ref().is_none_or(|p| p.url.is_none());
                let input = if local {
                    source.as_str()
                } else if let Some(p) = &previous {
                    p.url.as_deref().ok_or("仅支持远程订阅更新")?
                } else {
                    &source
                };

                if let Some(raw) = &toml_source {
                    engine::NativePorts::parse(raw)?;
                    Engine::check_toml(&dir, raw)?;
                }
                let mut profile = if local {
                    let doc: serde_yaml::Value =
                        serde_yaml::from_str(input).map_err(engine::yaml_error)?;
                    let port = doc
                        .get("mixed-port")
                        .map(|v| {
                            serde_yaml::from_value::<u16>(v.clone()).map_err(|_| "Mixed 端口无效")
                        })
                        .transpose()?;
                    Profile {
                        title: if toml_source.is_some() {
                            "TOML 副本"
                        } else {
                            "本地副本"
                        }
                        .into(),
                        toml_source,
                        yaml: input.into(),
                        overrides: None,
                        local_port: port,
                        url: None,
                        updated: library::now(),
                        count: doc["proxies"].as_sequence().map_or(0, Vec::len) as u64,
                        choices: Default::default(),
                        usage: String::new(),
                        interval: 0,
                    }
                } else {
                    Profile::import_using(
                        input,
                        previous.as_ref(),
                        title,
                        proxy.as_ref().map(|(addr, cred)| crate::http::Route {
                            addr: *addr,
                            credential: cred.as_ref(),
                        }),
                    )?
                };
                if let Some(old) = previous {
                    profile.overrides = old.overrides;
                }
                Engine::check(&dir, &profile.runtime(17890)?)?;
                Ok(profile)
            })();
            let _ = send.send(Event::Downloaded(file, update.is_some(), Box::new(result)));
        });
        Ok(())
    }
    pub(super) fn finish_download(
        &mut self,
        file: PathBuf,
        update: bool,
        r: Result<Profile>,
    ) -> Result<()> {
        self.fetching = false;
        let apply = std::mem::take(&mut self.apply_next);
        let mut p = r?;
        let active = self.profile.as_ref() == Some(&file);
        if update {
            let old = Profile::load(&file)?;
            p.overrides = old.overrides;
            p.choices = old.choices;
            p.interval = old.interval;
            p.title = old.title;
        }
        let public = p.summary(file.clone());
        if active && self.core.is_some() {
            let next = p.runtime(17890)?;
            let prev = self.read_profile()?;
            let c = self.core.as_mut().ok_or("内核已停止")?;
            c.reload(&next)?;
            if let Err(e) = p.save(&file) {
                c.reload(&prev)
                    .map_err(|_| "保存和回退失败，请停止内核检查配置")?;
                return Err(e);
            }
        } else {
            p.save(&file)?;
        }
        if !update || p.url.is_none() {
            let _ = self.view.upgrade_in_event_loop(|w| {
                w.set_editing(false);
                w.set_initial("".into());
                w.set_target_id("".into());
                w.set_draft("".into());
                w.set_fields(Default::default());
            });
        }
        self.upsert(public);
        if active {
            self.after_change()?
        }
        if !update && (apply || self.core.is_none()) {
            self.change_profile(Some(file))?;
        }
        self.notice = format!(
            "{}成功 · {} 个节点{}",
            if update { "更新" } else { "导入" },
            p.count,
            if !update && !apply && self.core.is_some() {
                "，点击名称切换"
            } else {
                ""
            }
        );
        self.log(self.notice.clone());
        Ok(())
    }
    pub(super) fn upsert(&mut self, s: Summary) {
        if let Some(v) = self.profiles.iter_mut().find(|v| v.file == s.file) {
            *v = s
        } else {
            self.profiles.push(s)
        }
    }
    pub(super) fn profile_command(&mut self, s: &str) -> Result<()> {
        if let Some(id) = s.strip_prefix("use:") {
            return self.change_profile(Some(self.managed_path(id)?));
        }
        if let Some(id) = s.strip_prefix("refresh:") {
            return self.launch_download(String::new(), Some(self.managed_path(id)?), None);
        }
        self.modify_profile(s, self.active_file()?)
    }
    fn modify_profile(&mut self, s: &str, file: PathBuf) -> Result<()> {
        if s == "delete" && self.profile.as_ref() != Some(&file) {
            fs::remove_file(&file).map_err(|_| "无法删除配置")?;
            self.profiles.retain(|v| v.file != file);
            self.notice = "已删除未使用配置".into();
            return Ok(());
        }
        if s == "delete" {
            if self.core.is_some() || self.fetching {
                return Err("请先停止内核并等待更新完成".into());
            }
            self.profile = None;
            if let Err(e) = self.save() {
                self.profile = Some(file);
                return Err(e);
            }
            if fs::remove_file(&file).is_err() {
                self.profile = Some(file);
                self.save()?;
                return Err("无法删除配置".into());
            }
            self.profiles.retain(|v| v.file != file);
            self.notice = "已删除选中的配置".into();
            return Ok(());
        }
        let mut p = Profile::load(&file)?;
        if s == "interval" {
            if p.url.is_none() {
                return Err("本地节点没有更新地址".into());
            }
            p.interval = if p.interval == 0 { 21600 } else { 0 };
            self.notice = if p.interval > 0 {
                "已开启每 6 小时自动更新"
            } else {
                "已关闭自动更新"
            }
            .into();
        } else if let Some(name) = s.strip_prefix("rename:") {
            let v = name.trim();
            if v.is_empty() || v.chars().count() > 48 || v.contains("://") {
                return Err("请输入 1 至 48 字的名称，不要填写链接".into());
            }
            p.title = v.to_owned();
        }
        p.save(&file)?;
        self.upsert(p.summary(file));
        Ok(())
    }
    pub(super) fn save_choice(&self, name: &str) -> Result<()> {
        if let Ok(path) = self.active_file() {
            let mut p = Profile::load(&path)?;
            p.choices.insert(self.group.clone(), name.to_string());
            p.save(&path)?;
        }
        Ok(())
    }
    pub(super) fn restore_choices(&mut self) -> Result<()> {
        let Some(c) = &self.core else { return Ok(()) };
        let Ok(path) = self.active_file() else {
            return Ok(());
        };
        let mut changed = false;
        for (g, n) in Profile::load(&path)?.choices {
            let row = &self.groups["proxies"][&g];
            if row["type"] == "Selector"
                && row["now"] != n
                && row["all"]
                    .as_array()
                    .is_some_and(|a| a.iter().any(|v| v == &n))
            {
                c.ctl.select(&g, &n)?;
                changed = true;
            }
        }
        if changed {
            self.refresh_groups()?;
        }
        Ok(())
    }
    pub(super) fn after_change(&mut self) -> Result<()> {
        self.cancel_measure();
        self.clear_test();
        self.group.clear();
        self.delays.clear();
        self.groups = Json::Null;
        if let Some(c) = &self.core {
            self.mode = text(&c.ctl.get("/configs")?["mode"]).into();
        }
        self.refresh_groups()?;
        self.restore_choices()
    }
    pub(super) fn activate(&mut self, path: Option<PathBuf>) -> Result<()> {
        let old = self.profile.clone();
        let prev = if self.core.is_some() {
            Some(self.read_profile()?)
        } else {
            None
        };
        self.profile = path;
        let mut restarted = false;
        let switch = (|| {
            let next = self.read_profile()?;
            let raw = self.native_source()?;
            if let Some(c) = &self.core {
                let restart = raw.is_some() || c.native.is_some() || {
                    let (config, port) = engine::configured(&next, &c.ctl, &c.prefs)?;
                    let config: Json = serde_yaml::from_str(&config).map_err(|_| "运行参数无效")?;
                    port != c.port
                        || config["authentication"].get(0).and_then(Json::as_str)
                            != c.credential.as_deref()
                };
                if restart {
                    if c.proxy || c.tun {
                        return Err("入口变更需要重启内核，请先关闭系统代理或 TUN".into());
                    }
                    restarted = true;
                    self.stop()?;
                    self.start()?;
                    return self.save();
                }
            }
            if let Some(c) = &mut self.core {
                c.reload(&next)?;
            } else {
                engine::snapshot(
                    &next,
                    &crate::controller::Controller {
                        address: "127.0.0.1:1".parse().unwrap(),
                        token: String::new(),
                    },
                )?;
            }
            if let Err(e) = self.save() {
                if let (Some(c), Some(old)) = (&mut self.core, prev) {
                    c.reload(&old)?
                }
                return Err(e);
            }
            Ok(())
        })();
        if let Err(e) = switch {
            self.profile = old;
            if restarted {
                if self.core.is_some() {
                    self.stop()?;
                }
                self.start().map_err(|_| format!("{e}，恢复原配置失败"))?;
                return Err(format!("{e}，已恢复原配置"));
            }
            return Err(e);
        }
        self.after_change()?;
        self.log("已切换配置");
        Ok(())
    }
    pub(super) fn due(&mut self) {
        if self.fetching || self.validating {
            return;
        }
        let now = library::now();
        if let Some(p) = self.profiles.iter().find(|p| {
            p.interval != 0
                && p.updated.saturating_add(p.interval) <= now
                && self.retry.get(&p.file).copied().unwrap_or_default() <= now
        }) {
            let file = p.file.clone();
            self.retry.insert(file.clone(), now + 900);
            let _ = self.launch_download(String::new(), Some(file), None);
        }
    }
}
