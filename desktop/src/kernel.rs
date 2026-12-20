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
    let prefs = Prefs::read(dir)?;
    if admin() || !(prefs.auto_kernel || prefs.manual_kernel) || !pin.exists() {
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
pub fn check(home: &Path) -> Result<(String, bool)> {
    if admin() {
        return Ok(("管理员模式仅使用随包内核".into(), false));
    }
    let current = selected(home, VERSION)?
        .map(|p| p.version)
        .unwrap_or(VERSION.into());
    let info = crate::kernel_fetch::stage(
        &json!({"version":current,"directory":home.join("kernels")}).to_string(),
    )
    .map_err(|_| "内核检查或下载校验失败，保留原版本")?;
    if info["available"] != true {
        return Ok((format!("内核 {current} 已是最新"), false));
    }
    register(home, &info, &current).map(|msg| (msg, true))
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
    let mut v = json!({"version":"0.4.3","path":"external","exe_hash":"a".repeat(64),"dll_hash":"b".repeat(64)});
    let root = Path::new("sandbox");
    assert_eq!(
        candidate(root, &v, VERSION).unwrap().file,
        root.join("kernels/0.4.3/AvenRoute.exe")
    );
    for invalid in [
        "0.3.7", "0.3.8", "0.3.9", "0.4.0", "0.4.1", "0.4.2", "../test", "1.1.1-rc", "1.2.3/",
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

fn release_notice(bytes: &[u8], installed: &str) -> Result<String> {
    let v: Value = serde_json::from_slice(bytes).map_err(|_| "无法读取内核发行信息")?;
    let tag = v["tag_name"].as_str().ok_or("缺少内核标签")?;
    let ver = crate::upgrade::version(tag).ok_or("内核发行版本格式异常")?;
    if v["draft"] != false || v["prerelease"] != false {
        return Err("仅允许正式版".into());
    }
    if ver
        <= crate::upgrade::version(&format!("v{}", installed.split('+').next().unwrap()))
            .ok_or("本地版本格式异常")?
    {
        return Ok(format!("内核 {installed} 已是最新"));
    }
    let names = ["AvenRoute", "avenroute"]
        .into_iter()
        .flat_map(|n| ["x64", "x86_64"].map(move |a| format!("{n}-{}-windows-{a}.zip", &tag[1..])));
    for name in names {
        if v["assets"]
            .as_array()
            .is_some_and(|a| a.iter().any(|x| x["name"] == name))
        {
            return Ok(format!("发现内核 {tag}，可在设置中确认更新"));
        }
    }
    Err("新发行版暂无 Windows x64 包".into())
}
pub fn notify(home: &Path) -> Result<String> {
    let current = selected(home, VERSION)?
        .map(|p| p.version)
        .unwrap_or(VERSION.into());
    let bytes = crate::http::get(
        "https://api.github.com/repos/kurumitokisaki12666/AvenRoute/releases/latest",
        true,
        1048576,
    )
    .and_then(crate::http::Response::ok)
    .map_err(|_| "内核版本检查失败")?;
    release_notice(&bytes, &current)
}
#[test]
fn metadata_only() {
    let mut v = json!({"tag_name":"v0.4.3","draft":false,"prerelease":false,"assets":[{"name":"AvenRoute-0.4.3-windows-x64.zip"}]});
    assert!(
        release_notice(v.to_string().as_bytes(), VERSION)
            .unwrap()
            .contains("发现")
    );
    v["prerelease"] = true.into();
    assert!(release_notice(v.to_string().as_bytes(), VERSION).is_err());
}
