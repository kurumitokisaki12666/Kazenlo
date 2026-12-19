use serde_json::{Value, json};
use windows_sys::Win32::System::Threading::GetCurrentProcessId;
use windows_sys::Win32::UI::Controls::Dialogs::*;
use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

pub fn choose(input: &str) -> Result<Value, String> {
    let save = !matches!(input, "open" | "open-desktop" | "open-workspace");
    let mut name = vec![0u16; 32_768];
    if save {
        for (slot, unit) in name.iter_mut().zip(input.encode_utf16().take(255)) {
            *slot = unit;
        }
    }
    let workspace = input.ends_with(".kzw") || input == "open-workspace";
    let filter: Vec<u16> = if input == "open-workspace" {
        "Kazenlo (*.kzw;*.json)\0*.kzw;*.json\0\0"
            .encode_utf16()
            .collect()
    } else if workspace {
        "Kazenlo (*.kzw)\0*.kzw\0\0".encode_utf16().collect()
    } else if input.ends_with(".txt") {
        "Text (*.txt)\0*.txt\0\0".encode_utf16().collect()
    } else if input.ends_with(".kzb") {
        "Kazenlo (*.kzb)\0*.kzb\0\0".encode_utf16().collect()
    } else if input == "open-desktop" {
        "Kazenlo (*.yaml;*.yml;*.toml;*.kzb)\0*.yaml;*.yml;*.toml;*.kzb\0\0"
            .encode_utf16()
            .collect()
    } else {
        "Mihomo / AvenRoute 配置 (*.yaml;*.yml;*.toml)\0*.yaml;*.yml;*.toml\0Mihomo YAML (*.yaml;*.yml)\0*.yaml;*.yml\0TOML 配置 (*.toml)\0*.toml\0所有文件 (*.*)\0*.*\0\0"
            .encode_utf16()
            .collect()
    };
    let default_ext = if workspace {
        "kzw\0"
    } else if input.ends_with(".txt") {
        "txt\0"
    } else if input.ends_with(".kzb") {
        "kzb\0"
    } else if save && input.ends_with(".toml") {
        "toml\0"
    } else {
        "yaml\0"
    };
    let extension: Vec<u16> = default_ext.encode_utf16().collect();
    let mut owner = unsafe { GetForegroundWindow() };
    let mut process_id = 0;
    unsafe { GetWindowThreadProcessId(owner, &mut process_id) };
    if process_id != unsafe { GetCurrentProcessId() } {
        owner = std::ptr::null_mut();
    }
    let mut info = OPENFILENAMEW {
        lStructSize: std::mem::size_of::<OPENFILENAMEW>() as u32,
        hwndOwner: owner,
        lpstrFilter: filter.as_ptr(),
        nFilterIndex: 1,
        lpstrFile: name.as_mut_ptr(),
        nMaxFile: name.len() as u32,
        lpstrDefExt: extension.as_ptr(),
        Flags: OFN_EXPLORER
            | OFN_NOCHANGEDIR
            | OFN_PATHMUSTEXIST
            | if save {
                OFN_OVERWRITEPROMPT
            } else {
                OFN_FILEMUSTEXIST
            },
        ..Default::default()
    };
    let accepted = unsafe {
        if save {
            GetSaveFileNameW(&mut info)
        } else {
            GetOpenFileNameW(&mut info)
        }
    };
    if accepted == 0 {
        let error = unsafe { CommDlgExtendedError() };
        if error != 0 {
            return Err(format!("Windows 文件对话框错误（0x{error:04X}）。"));
        }
        return Ok(json!({"path": null}));
    }
    let length = name
        .iter()
        .position(|&unit| unit == 0)
        .unwrap_or(name.len());
    Ok(json!({"path": String::from_utf16_lossy(&name[..length])}))
}
