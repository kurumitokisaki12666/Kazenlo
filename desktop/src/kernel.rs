//! Unprivileged only. Never elevate a per-user cached binary.
use crate::{controller::Result, engine::VERSION, library, prefs::Prefs};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
};
pub struct Pair {
    pub file: PathBuf,
    pub version: String,
    pub exe: String,
    pub dll: String,
}
fn candidate(dir: &Path, v: &Value, installed: &str) -> Result<Pair> {
    let tag = v["version"].as_str().ok_or("内核版本无效")?;
    let newer = crate::upgrade::version(&format!("v{tag}")).ok_or("内核版本无效")?;
    if newer
        <= crate::upgrade::version(&format!("v{}", installed.split('+').next().unwrap())).unwrap()
    {
        return Err("已包含相同或更新内核".into());
    }
    let digest = |key: &str| {
        v[key]
            .as_str()
            .filter(|s| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))
            .map(str::to_owned)
            .ok_or("内核摘要无效")
    };
    Ok(Pair {
        file: dir.join("kernels").join(tag).join("AvenRoute.exe"),
        version: tag.into(),
        exe: digest("exe_hash")?,
        dll: digest("dll_hash")?,
    })
}
fn admin() -> bool {
    unsafe { windows_sys::Win32::UI::Shell::IsUserAnAdmin() != 0 }
}
pub fn selected(dir: &Path, installed: &str) -> Result<Option<Pair>> {
    let pin = dir.join("kernel.kzp");
    if admin() || !Prefs::read(dir)?.auto_kernel || !pin.exists() {
        return Ok(None);
    }
    let raw = library::crypt(&fs::read(pin).map_err(|_| "内核更新记录读取失败")?, false)?;
    let data: Value = serde_json::from_slice(&raw).map_err(|_| "内核更新记录损坏")?;
    match candidate(dir, &data, installed) {
        Ok(pair) => Ok(Some(pair)),
        Err(e) if e == "已包含相同或更新内核" => Ok(None),
        Err(e) => Err(e),
    }
}
pub fn check(home: &Path) -> Result<String> {
    if admin() {
        return Ok("管理员模式仅使用随包内核".into());
    }
    let current = selected(home, VERSION)?
        .map(|p| p.version)
        .unwrap_or(VERSION.into());
    let info = crate::kernel_fetch::stage(
        &json!({"version":current,"directory":home.join("kernels")}).to_string(),
    )
    .map_err(|_| "内核检查或下载校验失败，保留原版本")?;
    if info["available"] != true {
        return Ok(format!("内核 {current} 已是最新"));
    }
    register(home, &info, &current)
}
fn register(home: &Path, info: &Value, current: &str) -> Result<String> {
    let pair = candidate(home, info, current)?;
    let tmp = home.join("kernel.pending");
    fs::write(&tmp, library::crypt(info.to_string().as_bytes(), true)?)
        .and_then(|_| fs::rename(tmp, home.join("kernel.kzp")))
        .map_err(|_| "内核更新登记失败")?;
    Ok(format!("已校验 {}，下次启动内核时切换", pair.version))
}
#[test]
fn refuse_paths_and_downgrades() {
    let mut v = json!({"version":"0.4.2","path":"external","exe_hash":"a".repeat(64),"dll_hash":"b".repeat(64)});
    let root = Path::new("sandbox");
    assert_eq!(
        candidate(root, &v, VERSION).unwrap().file,
        root.join("kernels/0.4.2/AvenRoute.exe")
    );
    for invalid in [
        "0.3.7", "0.3.8", "0.3.9", "0.4.0", "0.4.1", "../test", "1.1.1-rc", "1.2.3/",
    ] {
        v["version"] = invalid.into();
        assert!(candidate(root, &v, VERSION).is_err());
    }
}

#[test]
fn pinned_archive_activation_and_rollback() {
    let dir = library::new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    let zip = fs::read(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../vendor/AvenRoute-0.2.6-windows-x86_64.zip"),
    )
    .unwrap();
    let size = zip.len();
    let info = crate::kernel_fetch::stage_verified(
        zip,
        size,
        "5f6db6e9a97bc9a4f7828862d8ca0ef5e27330621b02393d48c44e4ab43371c2",
        &dir.join("kernels"),
        "0.2.6",
    )
    .unwrap();
    let old = "0.2.5";
    register(&dir, &info, old).unwrap();
    assert!(selected(&dir, old).unwrap().is_none());
    Prefs {
        auto_kernel: true,
        ..Default::default()
    }
    .save(&dir)
    .unwrap();
    if admin() {
        assert!(selected(&dir, old).unwrap().is_none());
    } else {
        let pair = selected(&dir, old).unwrap().unwrap();
        let file = crate::engine::verify(&pair.file, &pair.exe).unwrap();
        let driver =
            crate::engine::verify(&pair.file.with_file_name("wintun.dll"), &pair.dll).unwrap();
        let out = std::process::Command::new(&pair.file)
            .current_dir(pair.file.parent().unwrap())
            .arg("--version")
            .output()
            .unwrap();
        assert!(out.status.success() && String::from_utf8_lossy(&out.stdout).contains("0.2.6"));
        drop((file, driver));
        fs::write(&pair.file, b"invalid").unwrap();
        assert!(crate::engine::verify(&pair.file, &pair.exe).is_err());
        assert!(selected(&dir, VERSION).unwrap().is_none());
        Prefs::default().save(&dir).unwrap();
        assert!(selected(&dir, old).unwrap().is_none());
    }
    fs::remove_dir_all(dir).unwrap();
}
