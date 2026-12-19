use crate::{
    controller::{Controller, Result},
    sysproxy,
};
use serde_json::json;
use serde_yaml::Value;
use std::{
    fs,
    io::{BufRead, BufReader},
    net::{TcpListener, TcpStream},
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

pub const VERSION: &str = "0.3.6+win.064";
pub const SAMPLE: &str = "mixed-port: 17890\nmode: rule\nrules:\n  - MATCH,DIRECT\n";

pub fn snapshot(source: &str, api: &Controller) -> Result<(String, u16)> {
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
    root.insert("allow-lan".into(), false.into());
    root.insert("bind-address".into(), "127.0.0.1".into());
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

fn verify(path: &Path, expected: &str) -> Result<fs::File> {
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
pub struct Engine {
    _pins: [fs::File; 2],
    child: Child,
    _job: OwnedHandle,
    pub ctl: Controller,
    pub port: u16,
    pub proxy: bool,
    pub tun: bool,
    pub authenticated: bool,
    auto_route: bool,
    home: PathBuf,
}
impl Engine {
    pub fn pid(&self) -> u32 {
        self.child.id()
    }
    pub fn alive(&mut self) -> bool {
        matches!(self.child.try_wait(), Ok(None))
    }
    pub fn start(home: &Path, source: &str) -> Result<Self> {
        let exe = std::env::current_exe()
            .map_err(|_| "找不到程序路径")?
            .with_file_name("AvenRoute.exe");
        if !exe.is_file() {
            return Err("缺少随包 AvenRoute.exe".into());
        }
        let pins = [
            verify(
                &exe,
                "cd959770fdb9adf1d550cf219c0f34a735507cf17f5ef5db796ed8bb16fc591c",
            )?,
            verify(
                &exe.with_file_name("wintun.dll"),
                "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce",
            )?,
        ];
        let listener = TcpListener::bind("127.0.0.1:0").map_err(|_| "无法分配控制端口")?;
        let mut key = [0u8; 32];
        getrandom::fill(&mut key).map_err(|_| "无法生成会话凭证")?;
        let ctl = Controller {
            address: listener.local_addr().map_err(|_| "无可用控制端口")?,
            token: key.iter().map(|v| format!("{v:02x}")).collect(),
        };
        let (config, port) = snapshot(source, &ctl)?;
        let parsed: Value = serde_yaml::from_str(&config).map_err(|_| "配置读取失败")?;
        let authenticated = parsed["authentication"]
            .as_sequence()
            .is_some_and(|v| !v.is_empty());
        let check = TcpListener::bind(("127.0.0.1", port))
            .map_err(|_| format!("端口 {port} 不可用，请检查占用或修改 mixed-port"))?;
        let handle = job()?;
        let path = home.join("session.yaml");
        let stop = home.join("stop");
        if stop.exists() {
            fs::remove_file(&stop).map_err(|_| "无法清理旧停止信号")?;
        }
        fs::write(&path, config).map_err(|_| "无法写入运行配置")?;
        drop((listener, check));
        let spawned = Command::new(&exe)
            .arg(&path)
            .current_dir(exe.parent().unwrap())
            .env("AVENROUTE_STOP_FILE", &stop)
            .env("AVENROUTE_RUNTIME_TUN", "1")
            .env_remove("AVENROUTE_TUN_ENABLE")
            .creation_flags(0x08000000)
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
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
        let mut engine = Self {
            _pins: pins,
            child,
            _job: handle,
            ctl,
            port,
            home: home.into(),
            tun: false,
            proxy: false,
            authenticated,
            auto_route: parsed["tun"]["auto-route"].as_bool().unwrap_or(false),
        };
        let (tx, rx) = std::sync::mpsc::channel();
        thread::spawn(move || {
            for line in BufReader::new(output)
                .lines()
                .map_while(std::result::Result::ok)
            {
                if line.starts_with("MIXED ") || line.starts_with("API ") {
                    let _ = tx.send(line);
                }
            }
        });
        let start = Instant::now();
        let (mut mixed, mut control) = (false, false);
        while start.elapsed() < Duration::from_secs(30) {
            if !engine.alive() {
                return Err("内核提前退出，请检查 YAML、规则引用或端口冲突".into());
            }
            if let Ok(line) = rx.recv_timeout(Duration::from_millis(80)) {
                mixed |= line == format!("MIXED 127.0.0.1:{port}");
                control |= line == format!("API http://{}", engine.ctl.address);
            }
            if mixed && control {
                let info = engine.ctl.get("/version")?;
                if info["version"] != VERSION || info["core"] != "AvenRoute" {
                    return Err("随包内核版本不匹配".into());
                }
                if TcpStream::connect(("127.0.0.1", port)).is_ok() && engine.alive() {
                    fs::remove_file(&path).map_err(|_| "无法清除临时配置")?;
                    return Ok(engine);
                }
            }
        }
        Err("等待本地入口就绪超时".into())
    }
    fn set_proxy(&mut self, enable: bool) -> Result<()> {
        if enable == self.proxy {
            return Ok(());
        }
        if enable && self.authenticated {
            return Err("该入口需要认证，不能直接设为系统代理".into());
        }
        let req = json!({"enable":enable,"server":format!("127.0.0.1:{}",self.port),"state_path":self.home.join("proxy.json")});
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
        self.set_proxy(false)?;
        if self.alive() {
            let _ = fs::write(self.home.join("stop"), b"stop");
            let start = Instant::now();
            while self.alive() && start.elapsed() < Duration::from_secs(6) {
                thread::sleep(Duration::from_millis(60));
            }
            if self.alive() {
                let _ = self.child.kill();
                let _ = self.child.wait();
                return Err("内核退出超时，已强制结束，请检查路由".into());
            }
        }
        Ok(())
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.shutdown();
        for name in ["session.yaml", "stop"] {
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
