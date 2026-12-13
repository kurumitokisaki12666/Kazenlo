use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::fs;
use std::path::Path;
use std::ptr::{null, null_mut};
use std::sync::{Mutex, OnceLock};
use windows_sys::Win32::Foundation::ERROR_FILE_NOT_FOUND;
use windows_sys::Win32::Networking::WinInet::{
    INTERNET_OPTION_REFRESH, INTERNET_OPTION_SETTINGS_CHANGED, InternetSetOptionW,
};
use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, KEY_QUERY_VALUE, KEY_SET_VALUE, REG_DWORD, REG_SZ, RegCloseKey,
    RegDeleteValueW, RegOpenKeyExW, RegQueryValueExW, RegSetValueExW,
};

const INTERNET_SETTINGS: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
const PROXY_BYPASS: &str =
    "localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>";

#[derive(Deserialize)]
struct SysProxyRequest {
    enable: bool,
    server: Option<String>,
    state_path: Option<String>,
    bypass: Option<String>,
}

#[derive(Deserialize)]
struct GuardRequest {
    server: String,
    bypass: Option<String>,
}

#[derive(Deserialize)]
struct RecoverRequest {
    state_path: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct ProxySnapshot {
    enable: Option<u32>,
    server: Option<String>,
    override_list: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct SavedSysProxy {
    original: ProxySnapshot,
    owned_server: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum RestoreAction {
    Restore(ProxySnapshot),
    SkipExternalChange,
    DisableOnly,
}

fn saved_state() -> &'static Mutex<Option<SavedSysProxy>> {
    static STATE: OnceLock<Mutex<Option<SavedSysProxy>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn compute_restore_action(
    saved: Option<&SavedSysProxy>,
    current_server: Option<&str>,
) -> RestoreAction {
    match saved {
        Some(prev) => {
            if current_server == Some(prev.owned_server.as_str()) {
                RestoreAction::Restore(prev.original.clone())
            } else {
                RestoreAction::SkipExternalChange
            }
        }
        None => RestoreAction::DisableOnly,
    }
}

fn persist_backup(path: &Path, saved: &SavedSysProxy) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let tmp = path.with_extension("tmp");
    let data = serde_json::to_vec(saved).map_err(|e| e.to_string())?;
    fs::write(&tmp, data).map_err(|e| format!("写入系统代理备份失败：{e}"))?;
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("保存系统代理备份失败：{e}")
    })
}

fn load_backup(path: &Path) -> Option<SavedSysProxy> {
    let raw = fs::read(path).ok()?;
    serde_json::from_slice(&raw).ok()
}

fn remove_backup(path: &Path) {
    let _ = fs::remove_file(path);
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

unsafe fn read_reg_dword(hkey: HKEY, name: &str) -> Option<u32> {
    let mut val: u32 = 0;
    let mut size: u32 = 4;
    let mut kind: u32 = 0;
    let name_w = wide(name);
    let err = unsafe {
        RegQueryValueExW(
            hkey,
            name_w.as_ptr(),
            null_mut(),
            &mut kind,
            (&mut val as *mut u32).cast(),
            &mut size,
        )
    };
    if err == 0 && kind == REG_DWORD {
        Some(val)
    } else {
        None
    }
}

unsafe fn read_reg_string(hkey: HKEY, name: &str) -> Option<String> {
    let name_w = wide(name);
    let mut kind: u32 = 0;
    let mut size: u32 = 0;
    let err = unsafe {
        RegQueryValueExW(
            hkey,
            name_w.as_ptr(),
            null_mut(),
            &mut kind,
            null_mut(),
            &mut size,
        )
    };
    if err != 0 || kind != REG_SZ || size == 0 {
        return None;
    }
    let mut buf = vec![0u16; (size as usize).div_ceil(2)];
    let err = unsafe {
        RegQueryValueExW(
            hkey,
            name_w.as_ptr(),
            null_mut(),
            &mut kind,
            buf.as_mut_ptr().cast(),
            &mut size,
        )
    };
    if err != 0 || kind != REG_SZ {
        return None;
    }
    let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
    Some(String::from_utf16_lossy(&buf[..len]))
}

unsafe fn read_snapshot(hkey: HKEY) -> ProxySnapshot {
    ProxySnapshot {
        enable: unsafe { read_reg_dword(hkey, "ProxyEnable") },
        server: unsafe { read_reg_string(hkey, "ProxyServer") },
        override_list: unsafe { read_reg_string(hkey, "ProxyOverride") },
    }
}

unsafe fn write_reg_dword(hkey: HKEY, name: &str, value: u32) -> u32 {
    let name_w = wide(name);
    unsafe {
        RegSetValueExW(
            hkey,
            name_w.as_ptr(),
            0,
            REG_DWORD,
            (&value as *const u32).cast(),
            4,
        )
    }
}

unsafe fn write_reg_string(hkey: HKEY, name: &str, value: &str) -> u32 {
    let name_w = wide(name);
    let val_w = wide(value);
    unsafe {
        RegSetValueExW(
            hkey,
            name_w.as_ptr(),
            0,
            REG_SZ,
            val_w.as_ptr().cast(),
            (val_w.len() * 2) as u32,
        )
    }
}

unsafe fn delete_reg_value(hkey: HKEY, name: &str) -> u32 {
    let name_w = wide(name);
    let err = unsafe { RegDeleteValueW(hkey, name_w.as_ptr()) };
    if err == ERROR_FILE_NOT_FOUND { 0 } else { err }
}

unsafe fn write_snapshot(hkey: HKEY, snap: &ProxySnapshot) -> u32 {
    let mut err = unsafe { write_reg_dword(hkey, "ProxyEnable", snap.enable.unwrap_or(0)) };
    if err == 0 {
        err = match snap.server.as_deref() {
            Some(s) => unsafe { write_reg_string(hkey, "ProxyServer", s) },
            None => unsafe { delete_reg_value(hkey, "ProxyServer") },
        };
    }
    if err == 0 {
        err = match snap.override_list.as_deref() {
            Some(o) => unsafe { write_reg_string(hkey, "ProxyOverride", o) },
            None => unsafe { delete_reg_value(hkey, "ProxyOverride") },
        };
    }
    err
}

fn notify_wininet() {
    unsafe {
        InternetSetOptionW(null(), INTERNET_OPTION_SETTINGS_CHANGED, null(), 0);
        InternetSetOptionW(null(), INTERNET_OPTION_REFRESH, null(), 0);
    }
}

pub fn recover(input: &str) -> Result<Value, String> {
    let req: RecoverRequest = serde_json::from_str(input).map_err(|e| e.to_string())?;
    let path = Path::new(&req.state_path);
    let Some(saved) = load_backup(path) else {
        return Ok(json!({ "recovered": false, "skipped_external": false }));
    };

    let mut hkey: HKEY = null_mut();
    let subkey = wide(INTERNET_SETTINGS);
    let status = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            KEY_QUERY_VALUE | KEY_SET_VALUE,
            &mut hkey,
        )
    };
    if status != 0 {
        return Err(format!(
            "启动恢复时无法打开 Windows Internet Settings 注册表项（{status}）。"
        ));
    }

    let current_server = unsafe { read_reg_string(hkey, "ProxyServer") };
    let (recovered, skipped_external, err) =
        match compute_restore_action(Some(&saved), current_server.as_deref()) {
            RestoreAction::Restore(orig) => {
                let err = unsafe { write_snapshot(hkey, &orig) };
                (err == 0, false, err)
            }
            RestoreAction::SkipExternalChange => (false, true, 0),
            RestoreAction::DisableOnly => (false, false, 0),
        };
    unsafe { RegCloseKey(hkey) };

    if err != 0 {
        return Err(format!("启动恢复系统代理失败（{err}）。"));
    }
    remove_backup(path);
    if recovered {
        notify_wininet();
    }
    Ok(json!({
        "recovered": recovered,
        "skipped_external": skipped_external,
    }))
}

pub fn guard_check(input: &str) -> Result<Value, String> {
    let req: GuardRequest = serde_json::from_str(input).map_err(|e| e.to_string())?;
    let mut hkey: HKEY = null_mut();
    let subkey = wide(INTERNET_SETTINGS);
    let status = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            KEY_QUERY_VALUE | KEY_SET_VALUE,
            &mut hkey,
        )
    };
    if status != 0 {
        return Err(format!("代理守卫读取注册表失败（{status}）。"));
    }
    let enabled = unsafe { read_reg_dword(hkey, "ProxyEnable") }.unwrap_or(0);
    let current = unsafe { read_reg_string(hkey, "ProxyServer") };
    let drifted = enabled != 1 || current.as_deref() != Some(req.server.as_str());
    let mut repaired = false;
    if drifted {
        let bypass = req
            .bypass
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(PROXY_BYPASS);
        let err = unsafe {
            let mut err = write_reg_dword(hkey, "ProxyEnable", 1);
            if err == 0 {
                err = write_reg_string(hkey, "ProxyServer", &req.server);
            }
            if err == 0 {
                err = write_reg_string(hkey, "ProxyOverride", bypass);
            }
            err
        };
        repaired = err == 0;
    }
    unsafe { RegCloseKey(hkey) };
    if repaired {
        notify_wininet();
    }
    Ok(json!({ "drifted": drifted, "repaired": repaired }))
}

pub fn apply(input: &str) -> Result<Value, String> {
    let req: SysProxyRequest = serde_json::from_str(input).map_err(|e| e.to_string())?;
    let mut hkey: HKEY = null_mut();
    let subkey = wide(INTERNET_SETTINGS);
    let status = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            KEY_QUERY_VALUE | KEY_SET_VALUE,
            &mut hkey,
        )
    };
    if status != 0 {
        return Err(format!(
            "无法打开 Windows Internet Settings 注册表项（{status}）。"
        ));
    }

    let mut restored = false;
    let mut skipped_external = false;
    let res = if req.enable {
        let server = req.server.as_deref().unwrap_or("127.0.0.1:7890");
        let mut guard = saved_state().lock().unwrap_or_else(|e| e.into_inner());
        let saved_entry = if let Some(existing) = guard.as_mut() {
            existing.owned_server = server.to_owned();
            existing.clone()
        } else if let Some(disk_saved) = req
            .state_path
            .as_deref()
            .and_then(|p| load_backup(Path::new(p)))
        {
            let updated = SavedSysProxy {
                original: disk_saved.original,
                owned_server: server.to_owned(),
            };
            *guard = Some(updated.clone());
            updated
        } else {
            let snapshot = unsafe { read_snapshot(hkey) };
            let fresh = SavedSysProxy {
                original: snapshot,
                owned_server: server.to_owned(),
            };
            *guard = Some(fresh.clone());
            fresh
        };
        drop(guard);

        if let Some(state_path) = req.state_path.as_deref() {
            if let Err(err) = persist_backup(Path::new(state_path), &saved_entry) {
                unsafe { RegCloseKey(hkey) };
                return Err(err);
            }
        }

        let bypass = req
            .bypass
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(PROXY_BYPASS);
        let err = unsafe {
            let mut err = write_reg_dword(hkey, "ProxyEnable", 1);
            if err == 0 {
                err = write_reg_string(hkey, "ProxyServer", server);
            }
            if err == 0 {
                err = write_reg_string(hkey, "ProxyOverride", bypass);
            }
            err
        };
        if err != 0 {
            // Roll back partial registry writes immediately
            let _ = unsafe { write_snapshot(hkey, &saved_entry.original) };
        }
        err
    } else {
        let mem_saved = saved_state()
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take();
        let disk_saved = req
            .state_path
            .as_deref()
            .and_then(|p| load_backup(Path::new(p)));
        let saved = mem_saved.or(disk_saved);
        let current_server = unsafe { read_reg_string(hkey, "ProxyServer") };
        let err = match compute_restore_action(saved.as_ref(), current_server.as_deref()) {
            RestoreAction::Restore(orig) => {
                restored = true;
                unsafe { write_snapshot(hkey, &orig) }
            }
            RestoreAction::SkipExternalChange => {
                skipped_external = true;
                0
            }
            RestoreAction::DisableOnly => unsafe { write_reg_dword(hkey, "ProxyEnable", 0) },
        };
        if err == 0 {
            if let Some(state_path) = req.state_path.as_deref() {
                remove_backup(Path::new(state_path));
            }
        }
        err
    };

    unsafe {
        RegCloseKey(hkey);
    }

    if res != 0 {
        return Err(format!("写入系统代理注册表失败（{res}）。"));
    }

    if !skipped_external {
        notify_wininet();
    }

    Ok(json!({
        "enabled": req.enable,
        "server": req.server,
        "restored": restored,
        "skipped_external": skipped_external,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn restores_original_proxy_only_when_still_owned_by_kazenlo() {
        let orig = ProxySnapshot {
            enable: Some(1),
            server: Some("127.0.0.1:10809".into()),
            override_list: Some("localhost;<local>".into()),
        };
        let saved = SavedSysProxy {
            original: orig.clone(),
            owned_server: "127.0.0.1:7890".into(),
        };

        assert_eq!(
            compute_restore_action(Some(&saved), Some("127.0.0.1:7890")),
            RestoreAction::Restore(orig)
        );
        assert_eq!(
            compute_restore_action(Some(&saved), Some("127.0.0.1:9999")),
            RestoreAction::SkipExternalChange
        );
        assert_eq!(
            compute_restore_action(None, Some("127.0.0.1:7890")),
            RestoreAction::DisableOnly
        );
    }

    #[test]
    fn backup_file_roundtrips_for_crash_recovery() {
        let path = std::env::temp_dir().join(format!(
            "kazenlo-sysproxy-backup-test-{}.json",
            std::process::id()
        ));
        let saved = SavedSysProxy {
            original: ProxySnapshot {
                enable: Some(1),
                server: Some("127.0.0.1:10809".into()),
                override_list: Some("localhost".into()),
            },
            owned_server: "127.0.0.1:7890".into(),
        };
        persist_backup(&path, &saved).unwrap();
        let loaded = load_backup(&path).unwrap();
        assert_eq!(loaded, saved);
        remove_backup(&path);
        assert!(load_backup(&path).is_none());
    }
}
