use crate::{
    controller::{Controller, Result},
    sysproxy,
};
use serde_json::json;
use serde_yaml::Value;
use std::{
    fs,
    io::{BufRead, BufReader},
    net::{SocketAddr, TcpListener, TcpStream},
    os::windows::{
        io::{AsRawHandle, FromRawHandle, OwnedHandle},
        process::CommandExt,
    },
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    thread,
    time::{Duration, Instant},
};
use windows_sys::Win32::System::JobObjects::*;

pub const VERSION: &str = "0.4.5+win.077";
pub const SAMPLE: &str = "mixed-port: 17890\nmode: rule\nrules:\n  - MATCH,DIRECT\n";

pub fn snapshot(source: &str, api: &Controller) -> Result<(String, u16)> {
    configured(source, api, &crate::prefs::Prefs::default())
}
pub fn configured(
    source: &str,
    api: &Controller,
    prefs: &crate::prefs::Prefs,
) -> Result<(String, u16)> {
    let mut doc: Value = serde_yaml::from_str(source).map_err(|e| match e.location() {
        Some(l) => format!("YAML 格式错误，第 {} 行第 {} 列", l.line(), l.column()),
        None => "无法解析 YAML".into(),
    })?;
    let root = doc
        .as_mapping_mut()
        .ok_or("需要 YAML 配置，请选择 .yaml 或 .yml")?;
    if ![
        "mixed-port",
        "socks-port",
        "port",
        "rules",
        "proxies",
        "proxy-providers",
    ]
    .iter()
    .any(|key| root.contains_key(*key))
    {
        return Err("没有找到代理配置或入口".into());
    }
    prefs.apply(root)?;
    let port = match root.get("mixed-port") {
        Some(Value::Number(n)) => n
            .as_u64()
            .and_then(|p| u16::try_from(p).ok())
            .ok_or("Mixed 端口无效")?,
        Some(Value::String(s)) => s.parse().map_err(|_| "Mixed 端口无效")?,
        None => 17890,
        _ => return Err("Mixed 端口无效".into()),
    };
    let port = if port == 0 { 17890 } else { port };
    for key in ["port", "socks-port", "redir-port"] {
        root.remove(key);
    }
    root.insert("mixed-port".into(), port.into());
    root.insert("allow-lan".into(), prefs.allow_lan.into());
    root.insert(
        "bind-address".into(),
        (if prefs.allow_lan {
            "0.0.0.0"
        } else {
            "127.0.0.1"
        })
        .into(),
    );
    root.insert("external-controller".into(), api.address.to_string().into());
    root.insert("secret".into(), api.token.clone().into());
    if doc["tun"].is_null() {
        doc["tun"] = Value::Mapping(Default::default());
    }
    if !doc["tun"].is_mapping() {
        return Err("tun 必须为 YAML 对象".into());
    }
    doc["tun"]["enable"] = false.into();
    // Auto routing is armed only on the user's explicit, confirmed TUN action.
    if doc["tun"]["auto-route"].is_null() {
        doc["tun"]["auto-route"] = true.into();
    }
    if let Some(dns) = doc["dns"].as_mapping_mut() {
        dns.remove("listen");
    }
    Ok((
        serde_yaml::to_string(&doc).map_err(|_| "无法生成运行配置")?,
        port,
    ))
}

fn job() -> Result<OwnedHandle> {
    // Only the launcher owns this non-inheritable handle. Windows reaps its children on crash.
    unsafe {
        let raw = CreateJobObjectW(std::ptr::null(), std::ptr::null());
        if raw.is_null() {
            return Err("不能创建内核进程组".into());
        }
        let handle = OwnedHandle::from_raw_handle(raw);
        let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if SetInformationJobObject(
            raw,
            JobObjectExtendedLimitInformation,
            (&info as *const _) as _,
            std::mem::size_of_val(&info) as u32,
        ) == 0
        {
            return Err("无法设置内核进程保护".into());
        }
        Ok(handle)
    }
}

pub(crate) fn verify(path: &Path, expected: &str) -> Result<fs::File> {
    use sha2::{Digest, Sha256};
    use std::os::windows::fs::OpenOptionsExt;
    let mut f = fs::OpenOptions::new()
        .read(true)
        .share_mode(1)
        .open(path)
        .map_err(|_| "无法读取随包内核或驱动，请完整解压")?;
    let mut hash = Sha256::new();
    std::io::copy(&mut f, &mut hash).map_err(|_| "无法校验内核文件")?;
    if format!("{:x}", hash.finalize()) != expected {
        return Err("随包内核或驱动哈希不匹配，已拒绝启动".into());
    }
    Ok(f)
}
#[derive(Clone, Copy, serde::Deserialize)]
pub struct NativePorts {
    pub socks5: SocketAddr,
    pub http_connect: SocketAddr,
}
impl NativePorts {
    pub fn parse(raw: &str) -> Result<Self> {
        let ports: Self = toml::from_str(raw).map_err(|_| "TOML 缺少有效监听地址")?;
        if ports.socks5 == ports.http_connect
            || [ports.socks5, ports.http_connect]
                .iter()
                .any(|a| !a.ip().is_loopback() || a.port() == 0)
        {
            return Err("请为 SOCKS5 和 HTTP CONNECT 设置两个不同的本机非零监听地址".into());
        }
        Ok(ports)
    }
}
pub struct Engine {
    _pins: [fs::File; 2],
    pub version: String,
    child: Child,
    pub events: std::sync::mpsc::Receiver<String>,
    pub dropped: std::sync::Arc<std::sync::atomic::AtomicU64>,
    _job: OwnedHandle,
    pub ctl: Controller,
    pub port: u16,
    pub native: Option<NativePorts>,
    pub proxy: bool,
    pub prefs: crate::prefs::Prefs,
    guard_at: std::time::Instant,
    pub tun: bool,
    pub authenticated: bool,
    pub credential: Option<std::sync::Arc<str>>,
    auto_route: bool,
    home: PathBuf,
}
impl Engine {
    pub fn process_handle(&self) -> windows_sys::Win32::Foundation::HANDLE {
        self.child.as_raw_handle()
    }
    pub fn pid(&self) -> u32 {
        self.child.id()
    }
    pub fn alive(&mut self) -> bool {
        matches!(self.child.try_wait(), Ok(None))
    }
    pub fn exit_code(&mut self) -> String {
        self.child
            .try_wait()
            .ok()
            .flatten()
            .and_then(|s| s.code())
            .map(|v| v.to_string())
            .unwrap_or_else(|| "未知".into())
    }
    fn files(home: &Path) -> Result<(PathBuf, [fs::File; 2], String)> {
        // A corrupt staged update must never prevent use of the pinned distribution.
        if let Ok(Some(pair)) = crate::kernel::selected(home, VERSION)
            && let Ok(binary) = verify(&pair.file, &pair.exe)
            && let Ok(driver) = verify(&pair.file.with_file_name("wintun.dll"), &pair.dll)
        {
            return Ok((pair.file, [binary, driver], pair.version));
        }
        let exe = std::env::current_exe()
            .map_err(|_| "找不到程序路径")?
            .with_file_name("AvenRoute.exe");
        if !exe.is_file() {
            return Err("缺少随包 AvenRoute.exe".into());
        }
        let pins = [
            verify(
                &exe,
                "0414eb5187a60a848d11e89ae88bd48df52c0e763c2f53be36d091ee6fdc2fde",
            )?,
            verify(
                &exe.with_file_name("wintun.dll"),
                "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce",
            )?,
        ];
        Ok((exe, pins, VERSION.to_owned()))
    }
    pub fn check_toml(home: &Path, source: &str) -> Result<()> {
        let (exe, _pins, _) = Self::files(home)?;
        let path = crate::library::new_path(home)?.with_extension("toml");
        crate::library::write_text(&path, source.strip_prefix('\u{feff}').unwrap_or(source))?;
        let status = Command::new(&exe)
            .args(["--check", "--offline", "--check-timeout", "10"])
            .arg(&path)
            .current_dir(home)
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .creation_flags(0x08000000)
            .output();
        fs::remove_file(&path).map_err(|_| "校验临时文件清理失败")?;
        let out = status.map_err(|_| "无法启动内核进行 TOML 校验")?;
        if !out.status.success() {
            let stderr = String::from_utf8_lossy(&out.stderr);
            let reason = stderr
                .lines()
                .rev()
                .find(|s| !s.trim().is_empty())
                .unwrap_or("请检查入口、DNS 和分流规则");
            return Err(format!("内核拒绝 TOML · {}", redact(reason)));
        }
        Ok(())
    }
    pub fn check(home: &Path, source: &str) -> Result<()> {
        Self::check_with(home, source, &crate::prefs::Prefs::read(home)?)
    }
    pub fn check_with(home: &Path, source: &str, prefs: &crate::prefs::Prefs) -> Result<()> {
        let (exe, _pins, _) = Self::files(home)?;
        let ctl = Controller {
            address: "127.0.0.1:1".parse().unwrap(),
            token: "check".into(),
        };
        let (config, _) = configured(source, &ctl, prefs)?;
        let path = crate::library::new_path(home)?.with_extension("validate.yaml");
        fs::write(&path, config).map_err(|_| "无法写入校验副本")?;
        let validate = |offline: bool| {
            let mut child = Command::new(&exe);
            child.arg("--check");
            if offline {
                child.arg("--offline");
            }
            child
                .args(["--check-timeout", "20"])
                .arg(&path)
                .current_dir(exe.parent().unwrap())
                .stdout(Stdio::null())
                .stderr(Stdio::piped())
                .creation_flags(0x08000000)
                .output()
        };
        let mut status = validate(true);
        // A clean installation has no provider cache. Validate the real providers
        // without persisting check-only downloads. Never ignore the second result.
        if status.as_ref().is_ok_and(|s| {
            let diagnostic = String::from_utf8_lossy(&s.stderr);
            !s.status.success()
                && (diagnostic.contains("no usable entries from")
                    || (diagnostic.contains("offline:")
                        && diagnostic.contains("requires a valid local file or cache")))
        }) {
            status = validate(false);
        }
        let _ = fs::remove_file(path);
        if let Ok(out) = &status
            && !out.status.success()
        {
            let errors = String::from_utf8_lossy(&out.stderr);
            let errors = errors.lines().last().unwrap_or_default();
            for (key, msg) in [
                (
                    "no usable entries from",
                    "提供器未返回可用规则或节点，请检查网络和缓存",
                ),
                ("provider", "提供器加载失败，检查网络和本地缓存"),
                ("reserved outbound", "节点名称占用了保留名称"),
                ("timeout", "提供器校验超时，请稍后重试"),
                ("invalid authentication", "入口认证格式无效"),
                ("unknown outbound", "分流目标不存在"),
                ("empty outbound", "节点名称为空"),
                ("invalid bind", "监听地址无效"),
            ] {
                if errors.contains(key) {
                    return Err(format!("{msg} · {}", redact(errors)));
                }
            }
            if !errors.trim().is_empty() {
                return Err(format!("校验失败 · {}", redact(errors)));
            }
        }
        if status.is_ok_and(|s| s.status.success()) {
            Ok(())
        } else {
            Err("内核校验失败，检查节点、认证和分流规则。原配置未更改。".into())
        }
    }
    pub fn reload(&mut self, source: &str) -> Result<()> {
        if self.native.is_some() {
            return Err("TOML 双端口运行中，请先停止再切换配置".into());
        }
        let (config, port) = configured(source, &self.ctl, &self.prefs)?;
        if port != self.port {
            return Err("Mixed 入口不同，请先停止再应用".into());
        }
        let parsed: Value = serde_yaml::from_str(&config).map_err(|_| "无法解析运行副本")?;
        let auth = parsed["authentication"]
            .as_sequence()
            .is_some_and(|a| !a.is_empty());
        if auth && self.proxy {
            return Err("请先关闭系统代理再应用需要认证的入口".into());
        }
        let path = self.home.join("reload.yaml");
        fs::write(&path, config).map_err(|_| "无法写入切换副本")?;
        let result = self
            .ctl
            .call("PUT", "/configs?compatible=1", json!({"path":path}));
        let _ = fs::remove_file(path);
        result?;
        self.authenticated = auth;
        self.credential = parsed["authentication"]
            .get(0)
            .and_then(Value::as_str)
            .map(std::sync::Arc::from);
        self.auto_route = parsed["tun"]["auto-route"].as_bool().unwrap_or(false);
        Ok(())
    }
    pub fn http_addr(&self) -> SocketAddr {
        self.native
            .map(|n| n.http_connect)
            .unwrap_or_else(|| SocketAddr::from(([127, 0, 0, 1], self.port)))
    }
    pub fn start(home: &Path, source: &str, raw: Option<&str>) -> Result<Self> {
        let (exe, pins, version) = Self::files(home)?;
        let listener = TcpListener::bind("127.0.0.1:0").map_err(|_| "无法分配控制端口")?;
        let mut key = [0u8; 32];
        getrandom::fill(&mut key).map_err(|_| "无法生成会话凭证")?;
        let ctl = Controller {
            address: listener.local_addr().map_err(|_| "无可用控制端口")?,
            token: key.iter().map(|v| format!("{v:02x}")).collect(),
        };
        let prefs = crate::prefs::Prefs::read(home)?;
        let host = if prefs.allow_lan {
            "0.0.0.0"
        } else {
            "127.0.0.1"
        };
        let raw = raw.map(|s| s.strip_prefix('\u{feff}').unwrap_or(s));
        let native = raw.map(NativePorts::parse).transpose()?;
        let (config, port, parsed) = if let (Some(ports), Some(text)) = (native, raw) {
            (text.to_owned(), ports.http_connect.port(), Value::Null)
        } else {
            let (cfg, port) = configured(source, &ctl, &prefs)?;
            let parsed = serde_yaml::from_str(&cfg).map_err(|_| "配置读取失败")?;
            (cfg, port, parsed)
        };
        let authenticated = parsed["authentication"]
            .as_sequence()
            .is_some_and(|v| !v.is_empty());
        let http = native
            .map(|n| n.http_connect)
            .unwrap_or_else(|| SocketAddr::from(([127, 0, 0, 1], port)));
        let check = TcpListener::bind(http)
            .map_err(|_| format!("HTTP 入口 {http} 不可用，请检查端口占用"))?;
        let socks = native
            .map(|n| {
                TcpListener::bind(n.socks5)
                    .map_err(|_| format!("SOCKS5 入口 {} 不可用，请检查端口占用", n.socks5))
            })
            .transpose()?;
        let handle = job()?;
        let path = home.join(if native.is_some() {
            "session.toml"
        } else {
            "session.yaml"
        });
        let stop = home.join("stop");
        if stop.exists() {
            fs::remove_file(&stop).map_err(|_| "无法清理旧停止信号")?;
        }
        fs::write(&path, config).map_err(|_| "无法写入运行配置")?;
        drop((listener, check, socks));
        let mut command = Command::new(&exe);
        command
            .env_remove("AVENROUTE_DESKTOP_API")
            .env_remove("AVENROUTE_DESKTOP_TOKEN");
        if native.is_some() {
            command
                .env("AVENROUTE_DESKTOP_API", ctl.address.to_string())
                .env("AVENROUTE_DESKTOP_TOKEN", &ctl.token);
        }
        let spawned = command
            .arg(&path)
            .current_dir(exe.parent().unwrap())
            .env("AVENROUTE_STOP_FILE", &stop)
            .env("AVENROUTE_LOCAL_TLS", home.join("local-tls"))
            .env("AVENROUTE_RUNTIME_TUN", "1")
            .env_remove("AVENROUTE_TUN_ENABLE")
            .creation_flags(0x08000000)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn();
        let mut child = spawned.map_err(|_| {
            let _ = fs::remove_file(&path);
            "无法启动随包内核"
        })?;
        if unsafe { AssignProcessToJobObject(handle.as_raw_handle(), child.as_raw_handle()) } == 0 {
            let _ = child.kill();
            let _ = child.wait();
            let _ = fs::remove_file(path);
            return Err("无法保护子进程，已取消启动".into());
        }
        let output = child.stdout.take().unwrap();
        let errors = child.stderr.take().unwrap();
        let (sink, events) = std::sync::mpsc::sync_channel(1024);
        let dropped = std::sync::Arc::<std::sync::atomic::AtomicU64>::default();
        let missed = dropped.clone();
        let skipped = dropped.clone();
        let out = sink.clone();
        thread::spawn(move || {
            for line in BufReader::new(errors)
                .lines()
                .map_while(std::result::Result::ok)
            {
                if sink
                    .try_send(format!("stderr · {}", redact(&line)))
                    .is_err()
                {
                    missed.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                }
            }
        });
        let mut engine = Self {
            events,
            dropped,
            _pins: pins,
            version,
            child,
            _job: handle,
            ctl,
            port,
            native,
            home: home.into(),
            tun: false,
            proxy: false,
            prefs,
            guard_at: std::time::Instant::now(),
            authenticated,
            credential: parsed["authentication"]
                .get(0)
                .and_then(Value::as_str)
                .map(std::sync::Arc::from),
            auto_route: parsed["tun"]["auto-route"].as_bool().unwrap_or(false),
        };
        let (tx, rx) = std::sync::mpsc::channel();
        thread::spawn(move || {
            for line in BufReader::new(output)
                .lines()
                .map_while(std::result::Result::ok)
            {
                if line.starts_with("MIXED ")
                    || line.starts_with("API ")
                    || line.starts_with("SOCKS5 ")
                    || line.starts_with("HTTP CONNECT ")
                {
                    let _ = tx.send(line.clone());
                }
                if out.try_send(format!("stdout · {}", redact(&line))).is_err() {
                    skipped.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                }
            }
        });
        let start = Instant::now();
        let (mut mixed, mut control, mut socks_ready) = (false, false, native.is_none());
        while start.elapsed() < Duration::from_secs(30) {
            if !engine.alive() {
                return Err("内核提前退出，请检查 YAML、规则引用或端口冲突".into());
            }
            if let Ok(line) = rx.recv_timeout(Duration::from_millis(80)) {
                if let Some(ports) = native {
                    mixed |= line == format!("HTTP CONNECT {}", ports.http_connect);
                    socks_ready |= line == format!("SOCKS5 {}", ports.socks5);
                } else {
                    mixed |= line == format!("MIXED {host}:{port}");
                }
                control |= line == format!("API http://{}", engine.ctl.address);
            }
            if mixed && control && socks_ready {
                let info = engine.ctl.get("/version")?;
                if info["version"] != engine.version || info["core"] != "AvenRoute" {
                    return Err("随包内核版本不匹配".into());
                }
                if TcpStream::connect(http).is_ok()
                    && native.is_none_or(|p| TcpStream::connect(p.socks5).is_ok())
                    && engine.alive()
                {
                    fs::remove_file(&path).map_err(|_| "无法清除临时配置")?;
                    return Ok(engine);
                }
            }
        }
        Err("等待本地入口就绪超时".into())
    }
    pub fn guard(&mut self) -> Result<()> {
        if self.proxy && self.prefs.guard && self.guard_at.elapsed().as_secs() >= 20 {
            self.guard_at = std::time::Instant::now();
            sysproxy::guard_check(
                &json!({"server":self.http_addr().to_string(),"bypass":self.prefs.bypass})
                    .to_string(),
            )?;
        }
        Ok(())
    }
    pub fn update_bypass(&mut self, bypass: &str) -> Result<()> {
        if self.proxy && self.prefs.bypass != bypass {
            let req = json!({"enable":true,"server":self.http_addr().to_string(),"bypass":bypass,"state_path":self.home.join("proxy.json")});
            sysproxy::apply(&req.to_string())?;
        }
        self.prefs.bypass = bypass.to_owned();
        Ok(())
    }
    fn set_proxy(&mut self, enable: bool) -> Result<()> {
        if enable == self.proxy {
            return Ok(());
        }
        if enable && self.authenticated {
            return Err("该入口需要认证，不能直接设为系统代理".into());
        }
        let req = json!({"enable":enable,"bypass":self.prefs.bypass,"server":self.http_addr().to_string(),"state_path":self.home.join("proxy.json")});
        if let Err(e) = sysproxy::apply(&req.to_string()) {
            if enable {
                let restore = json!({"enable":false,"state_path":self.home.join("proxy.json")});
                if self.home.join("proxy.json").exists() {
                    sysproxy::apply(&restore.to_string())?;
                }
            }
            return Err(e);
        }
        self.proxy = enable;
        Ok(())
    }
    fn set_tun(&mut self, enabled: bool) -> Result<()> {
        if enabled && !self.auto_route {
            return Err("配置已关闭自动路由，未切换。请检查 tun.auto-route".into());
        }
        if self.tun == enabled {
            return Ok(());
        }
        let res = self
            .ctl
            .call("PATCH", "/tun/windows", json!({"enabled":enabled}));
        let actual = self.ctl.get("/configs")?["tun"]["enabled"]
            .as_bool()
            .ok_or("无法确认网卡状态")?;
        self.tun = actual;
        if res?["enabled"] != enabled || actual != enabled {
            return Err("内核未确认网卡状态".into());
        }
        Ok(())
    }
    pub fn switch(&mut self, to_tun: bool) -> Result<()> {
        if to_tun {
            let next = !self.tun;
            self.set_tun(next)?;
            if next && let Err(e) = self.set_proxy(false) {
                self.set_tun(false)?;
                return Err(e);
            }
        } else {
            let next = !self.proxy;
            self.set_proxy(next)?;
            if next && let Err(e) = self.set_tun(false) {
                self.set_proxy(false)?;
                return Err(e);
            }
        }
        Ok(())
    }
    pub fn shutdown(&mut self) -> Result<()> {
        crate::purity::shutdown();
        let restore = self.set_proxy(false);
        self.credential = None;
        if self.alive() {
            let _ = fs::write(self.home.join("stop"), b"stop");
            let start = Instant::now();
            while self.alive() && start.elapsed() < Duration::from_secs(6) {
                thread::sleep(Duration::from_millis(60));
            }
            if self.alive() {
                let _ = self.child.kill();
                let _ = self.child.wait();
                return Err(format!(
                    "{}内核退出超时，已强制结束，请检查路由",
                    if restore.is_err() {
                        "系统代理还原失败，"
                    } else {
                        ""
                    }
                ));
            }
        }
        restore
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.shutdown();
        for name in ["session.yaml", "session.toml", "stop"] {
            let _ = fs::remove_file(self.home.join(name));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn parse(s: &str) -> Result<(String, u16)> {
        snapshot(
            s,
            &Controller {
                address: "127.0.0.1:32199".parse().unwrap(),
                token: "test".into(),
            },
        )
    }
    #[test]
    fn manual_routes_are_not_overridden() {
        let (s, _) = parse("mixed-port: 17890\ntun: {auto-route: false}").unwrap();
        let d: Value = serde_yaml::from_str(&s).unwrap();
        assert_eq!(d["tun"]["auto-route"], false);
        let (s, _) = parse(SAMPLE).unwrap();
        let d: Value = serde_yaml::from_str(&s).unwrap();
        assert_eq!(d["tun"]["enable"], false);
        assert_eq!(d["tun"]["auto-route"], true);
    }
    #[test]
    fn reject_bad_ports_and_empty() {
        for s in [
            "",
            "{}",
            "mixed-port: 99999",
            "mixed-port: -1",
            "mixed-port: abc",
            "tun: true\nport: 80",
        ] {
            assert!(parse(s).is_err(), "{s}")
        }
    }
    #[test]
    fn loopback_only_and_opt_in() {
        let(s,p)=parse("mixed-port: 8181\nallow-lan: true\nexternal-controller: '*:9090'\ntun: {enable: true}\ndns: {listen: '*:53'}\nport: 80").unwrap();
        let d: Value = serde_yaml::from_str(&s).unwrap();
        assert_eq!(p, 8181);
        assert_eq!(d["allow-lan"], false);
        assert_eq!(d["tun"]["enable"], false);
        assert_eq!(d["external-controller"], "127.0.0.1:32199");
        assert!(d["dns"]["listen"].is_null());
        assert!(d["port"].is_null());
    }
}

pub fn yaml_error(e: serde_yaml::Error) -> String {
    let loc = e
        .location()
        .map(|l| format!("第 {} 行，第 {} 列", l.line(), l.column()))
        .unwrap_or_default();
    format!("YAML {loc} · {}", redact(&e.to_string()))
}
fn redact(raw: &str) -> String {
    use std::sync::LazyLock;
    static MASK: LazyLock<regex::Regex> = LazyLock::new(|| {
        regex::Regex::new(r#"(?ix)
      (?:[a-z][a-z0-9+.-]*://|bearer\s+|basic\s+)[^\s]+
      |\b(?:proxy-authorization|authorization|password|passwd|secret|token|uuid|api-key|authentication|credential|private-key|cookie)["']?\s*(?:[:=]|\s)\s*(?:basic\s+|bearer\s+)?(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\[[^\]]*\]|[^\s,;}\]]+)
      |[a-z]:[\\/](?:[^\r\n:"'<>|]*[\\/])?[^\\/\s:"'<>|,;]*
      |\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b
      |(?:\d{1,3}\.){3}\d{1,3}
      |(?:[0-9a-f]{0,4}:){2,}[0-9a-f:]+
      |(?:[\w-]+\.)+[a-z]{2,}\b
      |[a-z0-9_+/=-]{32,}
    "#).unwrap()
    });
    MASK.replace_all(raw, |m: &regex::Captures<'_>| {
        let v = &m[0];
        let file = v.rsplit(['\\', '/']).next().unwrap_or("");
        if ["wintun.dll", "AvenRoute.exe", "Kazenlo.exe"]
            .iter()
            .any(|n| file.eq_ignore_ascii_case(n))
            && (v == file || v.as_bytes().get(1) == Some(&b':'))
        {
            return file.to_string();
        }
        "•••".to_string()
    })
    .chars()
    .filter(|c| !c.is_control())
    .take(400)
    .collect()
}
#[test]
fn diagnostics_mask_fields() {
    for bad in [
        "password: sample",
        "Authorization: Basic sample",
        "secret=sample",
        "uuid: sample",
        "https://test.invalid/sample",
        "token sample",
        "192.0.2.1",
        "2001:db8::1",
        "Cookie: sample",
        "00000000-0000-4000-8000-000000000000",
    ] {
        let s = redact(&format!("Wintun IPv4 address configuration failed · {bad}"));
        assert!(
            s.contains("IPv4 address configuration failed")
                && !s.contains(bad)
                && !s.contains("sample")
        );
    }
}

#[test]
fn diagnostic_context_survives() {
    for bad in [
        "password=sample",
        r#"secret="sample one""#,
        "Authorization: Basic sample",
        "token: sample",
        "https://example.invalid/sample",
        r"C:\Users\sample\local.yaml:",
    ] {
        for text in [
            format!("{bad} bind failed"),
            format!("error {bad} bind failed"),
            format!("bind failed {bad}"),
        ] {
            let output = redact(&text);
            assert!(
                output.contains("bind failed") && !output.contains("sample"),
                "{output}"
            );
        }
    }
    for name in ["wintun.dll", "AvenRoute.exe", "Kazenlo.exe"] {
        let output = redact(&format!(r"C:\Program Files\sample\{name}: not found"));
        assert!(
            output.contains(name) && output.contains("not found") && !output.contains("sample")
        );
    }
}
