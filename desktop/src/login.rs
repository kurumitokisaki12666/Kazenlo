use serde::Deserialize;
use serde_json::{Value, json};
use std::ptr::null_mut;
use windows_sys::Win32::Foundation::ERROR_FILE_NOT_FOUND;
use windows_sys::Win32::System::Registry::{
    HKEY, HKEY_CURRENT_USER, KEY_QUERY_VALUE, KEY_SET_VALUE, REG_SZ, RegCloseKey, RegDeleteValueW,
    RegOpenKeyExW, RegQueryValueExW, RegSetValueExW,
};

const RUN_KEY: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
const VALUE_NAME: &str = "Kazenlo";

#[derive(Deserialize)]
struct AutostartRequest {
    action: String,
    #[serde(default)]
    enabled: bool,
    #[serde(default)]
    silent: bool,
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(Some(0)).collect()
}

fn format_command(exe_path: &str, silent: bool) -> String {
    if silent {
        format!("\"{exe_path}\" --silent")
    } else {
        format!("\"{exe_path}\"")
    }
}

fn parse_command(raw: &str, exe: &str) -> (bool, bool) {
    for silent in [false, true] {
        if raw
            .trim()
            .eq_ignore_ascii_case(&format_command(exe, silent))
        {
            return (true, silent);
        }
    }
    (false, false)
}

unsafe fn read_run_value(hkey: HKEY) -> Option<String> {
    let name_w = wide(VALUE_NAME);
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

pub fn handle(raw: &str) -> Result<Value, String> {
    let req: AutostartRequest = serde_json::from_str(raw).map_err(|e| e.to_string())?;
    let key_w = wide(RUN_KEY);
    let mut hkey: HKEY = null_mut();
    let access = if req.action == "get" {
        KEY_QUERY_VALUE
    } else {
        KEY_QUERY_VALUE | KEY_SET_VALUE
    };
    let open_err =
        unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, key_w.as_ptr(), 0, access, &mut hkey) };
    if open_err != 0 {
        return Err(format!(
            "打开 Windows 启动项注册表失败（错误码 {open_err}）。"
        ));
    }

    let result = if req.action == "get" {
        let existing = unsafe { read_run_value(hkey) };
        let (enabled, silent) = existing
            .as_deref()
            .and_then(|cmd| {
                std::env::current_exe()
                    .ok()
                    .map(|exe| parse_command(cmd, &exe.to_string_lossy()))
            })
            .unwrap_or((false, false));
        Ok(json!({ "enabled": enabled, "silent": silent, "stale": existing.is_some() && !enabled }))
    } else if req.action == "set" {
        let name_w = wide(VALUE_NAME);
        if req.enabled {
            let exe = std::env::current_exe().map_err(|e| format!("无法获取当前程序路径：{e}"))?;
            let cmd = format_command(&exe.to_string_lossy(), req.silent);
            let data = wide(&cmd);
            let err = unsafe {
                RegSetValueExW(
                    hkey,
                    name_w.as_ptr(),
                    0,
                    REG_SZ,
                    data.as_ptr().cast(),
                    (data.len() * 2) as u32,
                )
            };
            if err != 0 {
                Err(format!("写入开机自启项失败（错误码 {err}）。"))
            } else {
                Ok(json!({ "enabled": true, "silent": req.silent }))
            }
        } else {
            let err = unsafe { RegDeleteValueW(hkey, name_w.as_ptr()) };
            if err != 0 && err != ERROR_FILE_NOT_FOUND {
                Err(format!("移除开机自启项失败（错误码 {err}）。"))
            } else {
                Ok(json!({ "enabled": false, "silent": false }))
            }
        }
    } else {
        Err(format!("不支持的自启操作：{}", req.action))
    };

    unsafe { RegCloseKey(hkey) };
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_and_parses_autostart_command_lines() {
        let exe = r"C:\Program Files\Kazenlo\Kazenlo.exe";
        assert_eq!(
            parse_command(
                r#""C:\Program Files\Kazenlo Rust\kazenlo-desktop.exe""#,
                exe
            ),
            (false, false)
        );
        let normal = format_command(r"C:\Program Files\Kazenlo\Kazenlo.exe", false);
        assert_eq!(normal, r#""C:\Program Files\Kazenlo\Kazenlo.exe""#);
        assert_eq!(parse_command(&normal, exe), (true, false));

        let silent = format_command(r"C:\Program Files\Kazenlo\Kazenlo.exe", true);
        assert_eq!(silent, r#""C:\Program Files\Kazenlo\Kazenlo.exe" --silent"#);
        assert_eq!(parse_command(&silent, exe), (true, true));
        assert_eq!(parse_command("   ", exe), (false, false));
    }
}
