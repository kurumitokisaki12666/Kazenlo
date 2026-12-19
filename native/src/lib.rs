#[cfg(windows)]
mod autostart;
mod backup;
#[cfg(windows)]
mod dialog;
mod diagnostics;
#[cfg(windows)]
mod http;
mod nodes;
mod override_engine;
#[cfg(windows)]
mod sysproxy;
#[cfg(windows)]
mod update;

use ipnet::IpNet;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char};
use std::net::{SocketAddr, TcpListener};
use std::panic::catch_unwind;
#[cfg(windows)]
use std::sync::OnceLock;
#[cfg(windows)]
use windows_sys::Win32::Foundation::{CloseHandle, WAIT_TIMEOUT};
#[cfg(windows)]
use windows_sys::Win32::System::JobObjects::*;
#[cfg(windows)]
use windows_sys::Win32::System::ProcessStatus::{
    K32EmptyWorkingSet, K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS_EX,
};
#[cfg(windows)]
use windows_sys::Win32::System::Threading::{
    GetCurrentProcess, OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE,
    WaitForSingleObject,
};

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Action {
    Direct,
    Reject,
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "match", rename_all = "snake_case", deny_unknown_fields)]
enum Rule {
    Domain { value: String, action: Action },
    DomainSuffix { value: String, action: Action },
    IpCidr { value: IpNet, action: Action },
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct LegacyTomlConfig {
    socks5: SocketAddr,
    http_connect: SocketAddr,
    default_action: Action,
    #[serde(default)]
    rules: Vec<Rule>,
}

fn valid_domain(value: &str) -> bool {
    let value = value.strip_suffix('.').unwrap_or(value);
    value.len() <= 253
        && value.split('.').all(|label| {
            (1..=63).contains(&label.len())
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label
                    .bytes()
                    .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-')
        })
}

fn looks_like_yaml(text: &str) -> bool {
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if trimmed.starts_with("[[") || trimmed.starts_with('[') {
            return false;
        }
        if let Some(colon) = trimmed.find(':') {
            let eq = trimmed.find('=');
            if eq.is_none() || colon < eq.unwrap() {
                return true;
            }
        }
        return false;
    }
    false
}

fn parse(text: &str) -> Result<Value, String> {
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    if looks_like_yaml(text) {
        return parse_yaml(text);
    }
    parse_legacy_toml(text)
}

fn parse_yaml(text: &str) -> Result<Value, String> {
    let mut doc: serde_yaml::Value =
        serde_yaml::from_str(text).map_err(|error| format!("YAML 解析失败：{error}"))?;
    doc.apply_merge()
        .map_err(|error| format!("YAML 锚点合并失败：{error}"))?;
    let map = doc
        .as_mapping()
        .ok_or_else(|| "Mihomo YAML 顶层必须是键值对映射。".to_owned())?;

    let get_u16 = |k: &str| -> Option<u16> {
        map.get(serde_yaml::Value::String(k.into()))
            .and_then(serde_yaml::Value::as_u64)
            .and_then(|n| u16::try_from(n).ok())
    };
    let get_str = |k: &str| -> Option<String> {
        map.get(serde_yaml::Value::String(k.into()))
            .and_then(serde_yaml::Value::as_str)
            .map(str::to_owned)
    };

    let mixed_port = get_u16("mixed-port");
    let socks_port = get_u16("socks-port");
    let http_port = get_u16("port");
    let allow_lan = map
        .get(serde_yaml::Value::String("allow-lan".into()))
        .and_then(serde_yaml::Value::as_bool)
        .unwrap_or(false);
    let mode = get_str("mode").unwrap_or_else(|| "rule".into());
    let external_controller = get_str("external-controller").filter(|s| !s.trim().is_empty());
    let secret = get_str("secret").filter(|s| !s.is_empty());
    let proxy_count = map
        .get(serde_yaml::Value::String("proxies".into()))
        .and_then(serde_yaml::Value::as_sequence)
        .map(|s| s.len())
        .unwrap_or(0);
    let group_count = map
        .get(serde_yaml::Value::String("proxy-groups".into()))
        .and_then(serde_yaml::Value::as_sequence)
        .map(|s| s.len())
        .unwrap_or(0);
    let rule_count = map
        .get(serde_yaml::Value::String("rules".into()))
        .and_then(serde_yaml::Value::as_sequence)
        .map(|s| s.len())
        .unwrap_or(0);

    Ok(json!({
        "format": "yaml",
        "has_tun": map.contains_key("tun"),
        "tun_enabled": map.get("tun").and_then(|t| t.get("enable")).and_then(serde_yaml::Value::as_bool).unwrap_or(false),
        "mixed_port": mixed_port.unwrap_or(if socks_port.is_none() && http_port.is_none() { 7890 } else { 0 }),
        "socks_port": socks_port.unwrap_or(0),
        "http_port": http_port.unwrap_or(0),
        "allow_lan": allow_lan,
        "mode": mode,
        "external_controller": external_controller,
        "secret": secret,
        "proxy_count": proxy_count,
        "group_count": group_count,
        "rule_count": rule_count,
    }))
}

fn parse_legacy_toml(text: &str) -> Result<Value, String> {
    let config: LegacyTomlConfig = toml::from_str(text).map_err(|error| error.to_string())?;
    if !config.socks5.ip().is_loopback() || !config.http_connect.ip().is_loopback() {
        return Err("SOCKS5 和 HTTP CONNECT 必须使用本机回环地址。".into());
    }
    if config.socks5 == config.http_connect && config.socks5.port() != 0 {
        return Err("SOCKS5 和 HTTP CONNECT 需要使用不同端口。".into());
    }
    for (index, rule) in config.rules.iter().enumerate() {
        match rule {
            Rule::Domain { value, .. } | Rule::DomainSuffix { value, .. }
                if !valid_domain(value) =>
            {
                return Err(format!(
                    "第 {} 条规则包含无效域名。请使用 ASCII 或 Punycode。",
                    index + 1
                ));
            }
            _ => {}
        }
    }
    let mut val = serde_json::to_value(config).map_err(|error| error.to_string())?;
    if let Some(obj) = val.as_object_mut() {
        obj.insert("format".into(), json!("toml"));
    }
    Ok(val)
}

unsafe fn json_call(
    input: *const c_char,
    callback: impl FnOnce(&str) -> Result<Value, String> + std::panic::UnwindSafe,
) -> *mut c_char {
    let result = catch_unwind(|| {
        if input.is_null() {
            return Err("缺少参数。".into());
        }
        let input = unsafe { CStr::from_ptr(input) };
        callback(input.to_str().map_err(|error| error.to_string())?)
    })
    .unwrap_or_else(|_| Err("Rust 模块执行失败。".into()));
    let envelope = match result {
        Ok(value) => json!({"value": value}),
        Err(error) => json!({"error": error}),
    };
    CString::new(envelope.to_string()).unwrap().into_raw()
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_parse(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, parse) }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_release(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, update::stage) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Ok(json!({"available": false}))) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_import_nodes(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, nodes::import_nodes) }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_fetch_sub(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, nodes::fetch_subscription) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Err("此平台请使用 Dart SubscriptionFetcher 拉取订阅。".into())) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_sysproxy(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, sysproxy::apply) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Ok(json!({"ok": true}))) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_sysproxy_recover(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, sysproxy::recover) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Ok(json!({"recovered": false}))) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_sysproxy_guard(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, sysproxy::guard_check) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Ok(json!({"drifted": false}))) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_autostart(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, autostart::handle) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Ok(json!({"enabled": false, "silent": false}))) }
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_merge_yaml(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, override_engine::handle) }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_sanitize_diag(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, diagnostics::handle) }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_backup_export(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, backup::export_settings) }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_backup_import(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, backup::import_settings) }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_port(input: *const c_char) -> *mut c_char {
    unsafe {
        json_call(input, |endpoint| {
            let endpoint = endpoint
                .parse::<SocketAddr>()
                .map_err(|error| error.to_string())?;
            let error = TcpListener::bind(endpoint)
                .err()
                .and_then(|error| error.raw_os_error());
            Ok(json!({"error_code": error}))
        })
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_dialog(input: *const c_char) -> *mut c_char {
    #[cfg(windows)]
    {
        unsafe { json_call(input, dialog::choose) }
    }
    #[cfg(not(windows))]
    {
        unsafe { json_call(input, |_| Ok(json!({"path": null}))) }
    }
}

fn process_memory(raw: &str) -> Result<Value, String> {
    #[derive(Deserialize)]
    struct Request {
        pid: u32,
    }
    let req: Request = serde_json::from_str(raw).map_err(|e| e.to_string())?;
    #[cfg(windows)]
    {
        let handle = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, req.pid) };
        if handle.is_null() {
            return Err(format!("无法查询进程 {} 的内存信息。", req.pid));
        }
        let mut counters = PROCESS_MEMORY_COUNTERS_EX::default();
        counters.cb = std::mem::size_of::<PROCESS_MEMORY_COUNTERS_EX>() as u32;
        let ok = unsafe {
            K32GetProcessMemoryInfo(
                handle,
                (&mut counters as *mut PROCESS_MEMORY_COUNTERS_EX).cast(),
                counters.cb,
            )
        };
        unsafe { CloseHandle(handle) };
        if ok == 0 {
            return Err(format!("读取进程 {} 内存计数器失败。", req.pid));
        }
        Ok(json!({
            "working_set_bytes": counters.WorkingSetSize as u64,
            "private_bytes": counters.PrivateUsage as u64,
        }))
    }
    #[cfg(unix)]
    {
        let text = std::fs::read_to_string(format!("/proc/{}/status", req.pid))
            .map_err(|e| format!("无法读取进程 {} 内存信息：{e}", req.pid))?;
        let mut rss_kb: u64 = 0;
        let mut anon_kb: u64 = 0;
        for line in text.lines() {
            if let Some(rest) = line.strip_prefix("VmRSS:") {
                rss_kb = rest
                    .split_whitespace()
                    .next()
                    .and_then(|s| s.parse().ok())
                    .unwrap_or(0);
            } else if let Some(rest) = line.strip_prefix("RssAnon:") {
                anon_kb = rest
                    .split_whitespace()
                    .next()
                    .and_then(|s| s.parse().ok())
                    .unwrap_or(0);
            }
        }
        let working = rss_kb * 1024;
        let private = if anon_kb > 0 { anon_kb * 1024 } else { working };
        Ok(json!({
            "working_set_bytes": working,
            "private_bytes": private,
        }))
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_memory(input: *const c_char) -> *mut c_char {
    unsafe { json_call(input, process_memory) }
}

#[unsafe(no_mangle)]
extern "C" fn kazenlo_trim_memory() -> i32 {
    #[cfg(windows)]
    {
        let ok = unsafe { K32EmptyWorkingSet(GetCurrentProcess()) };
        i32::from(ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn kazenlo_free(value: *mut c_char) {
    if !value.is_null() {
        unsafe { drop(CString::from_raw(value)) };
    }
}

#[unsafe(no_mangle)]
extern "C" fn kazenlo_alive(pid: u32) -> i32 {
    #[cfg(windows)]
    {
        let process = unsafe { OpenProcess(PROCESS_SYNCHRONIZE, 0, pid) };
        if process.is_null() {
            return 0;
        }
        let alive = unsafe { WaitForSingleObject(process, 0) == WAIT_TIMEOUT };
        unsafe { CloseHandle(process) };
        i32::from(alive)
    }
    #[cfg(unix)]
    {
        if pid == 0 {
            return 0;
        }
        let rc = unsafe { libc::kill(pid as libc::pid_t, 0) };
        if rc == 0 {
            return 1;
        }
        let err = std::io::Error::last_os_error().raw_os_error().unwrap_or(0);
        i32::from(err == libc::EPERM)
    }
}

#[unsafe(no_mangle)]
extern "C" fn kazenlo_install_job() -> i32 {
    #[cfg(windows)]
    {
        static JOB: OnceLock<i32> = OnceLock::new();
        *JOB.get_or_init(|| unsafe {
            let job = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if job.is_null() {
                return std::io::Error::last_os_error().raw_os_error().unwrap_or(1);
            }
            let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            let configured = SetInformationJobObject(
                job,
                JobObjectExtendedLimitInformation,
                (&info as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
                std::mem::size_of_val(&info) as u32,
            );
            if configured == 0 || AssignProcessToJobObject(job, GetCurrentProcess()) == 0 {
                let error = std::io::Error::last_os_error().raw_os_error().unwrap_or(1);
                CloseHandle(job);
                return error;
            }
            0
        })
    }
    #[cfg(not(windows))]
    {
        0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_real_toml_and_yaml_examples() {
        let toml_text = include_str!("../../vendor/avenroute.example.toml");
        let validated = parse(toml_text).unwrap();
        assert_eq!(validated["format"], "toml");
        assert_eq!(validated["rules"][0]["match"], "domain_suffix");

        let yaml_text = include_str!("../../vendor/avenroute.example.yaml");
        let y = parse(yaml_text).unwrap();
        assert_eq!(y["format"], "yaml");
        assert_eq!(y["mixed_port"], 7890);
        assert!(y["proxy_count"].as_u64().unwrap() >= 5);
    }

    #[test]
    fn rejects_invalid_domain_cidr_and_nonlocal_listeners() {
        let text = include_str!("../../vendor/avenroute.example.toml");
        assert!(parse(&text.replace("example.invalid", "-bad.invalid")).is_err());
        assert!(parse(&text.replace("192.0.2.0/24", "192.0.2.0/80")).is_err());
        assert!(parse(&text.replace("127.0.0.1:1080", "0.0.0.0:1080")).is_err());
    }

    #[test]
    fn reads_current_process_memory() {
        let info = process_memory(&json!({"pid": std::process::id()}).to_string()).unwrap();
        assert!(info["working_set_bytes"].as_u64().unwrap() > 0);
        assert!(info["private_bytes"].as_u64().unwrap() > 0);
    }
}
