//! Only accept a verified Rust Windows installer. No automatic execution.
use crate::{controller::Result, http};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::{fs, path::PathBuf};
const API: &str = "https://api.github.com/repos/kurumitokisaki12666/Kazenlo/releases?per_page=30";
const ROOT: &str = "https://github.com/kurumitokisaki12666/Kazenlo/releases/download/";
const LIMIT: usize = 64 * 1024 * 1024;
struct Release {
    name: String,
    url: String,
    size: usize,
    hash: String,
}
pub fn version(tag: &str) -> Option<[u32; 3]> {
    let mut n = [0; 3];
    let mut parts = tag.strip_prefix('v')?.split('.');
    for v in &mut n {
        let s = parts.next()?;
        *v = s.parse().ok()?;
        if v.to_string() != s {
            return None;
        }
    }
    parts.next().is_none().then_some(n)
}
fn select(data: &Value) -> Result<Option<Release>> {
    let mut best = version(concat!("v", env!("CARGO_PKG_VERSION"))).ok_or("本机版本无效")?;
    let mut result = None;
    for row in data.as_array().ok_or("发行元数据无效")? {
        if row["draft"] != false || row["prerelease"] != false {
            continue;
        }
        let tag = row["tag_name"].as_str().unwrap_or_default();
        let Some(v) = version(tag) else {
            continue;
        };
        if v <= best {
            continue;
        }
        let name = format!("Kazenlo-{}-windows-x64-setup.exe", &tag[1..]);
        let Some(asset) = row["assets"]
            .as_array()
            .and_then(|a| a.iter().find(|a| a["name"] == name))
        else {
            continue;
        };
        let url = format!("{ROOT}{tag}/{name}");
        let hash = asset["digest"]
            .as_str()
            .and_then(|s| s.strip_prefix("sha256:"))
            .ok_or("缺少发行摘要")?;
        let size = asset["size"].as_u64().unwrap_or(0) as usize;
        if asset["browser_download_url"] != url
            || hash.len() != 64
            || !hash.bytes().all(|b| b.is_ascii_hexdigit())
            || !(1024..=LIMIT).contains(&size)
        {
            return Err("安装包元数据校验失败".into());
        }
        best = v;
        result = Some(Release {
            name,
            url,
            size,
            hash: hash.to_ascii_lowercase(),
        });
    }
    Ok(result)
}
fn valid(data: &[u8], r: &Release) -> bool {
    data.len() == r.size
        && data.starts_with(b"MZ")
        && format!("{:x}", Sha256::digest(data)) == r.hash
}
pub fn check(dir: PathBuf) -> Result<String> {
    let data = http::get(API, true, 4 * 1024 * 1024)
        .and_then(http::Response::ok)
        .map_err(|_| "无法连接 GitHub 更新服务")?;
    let Some(release) = select(&serde_json::from_slice(&data).map_err(|_| "无效发行元数据")?)?
    else {
        return Ok("未发现更高版本的 Windows 安装包".into());
    };
    let path = dir.join(&release.name);
    if fs::metadata(&path).is_ok_and(|m| m.len() == release.size as u64)
        && fs::read(&path).is_ok_and(|b| valid(&b, &release))
    {
        return Ok(format!("更新包已校验 · {}", release.name));
    }
    let bytes = http::get(&release.url, true, LIMIT)
        .and_then(http::Response::ok)
        .map_err(|_| "安装包下载失败")?;
    if !valid(&bytes, &release) {
        return Err("安装包 SHA-256 或大小异常".into());
    }
    fs::create_dir_all(&dir).map_err(|_| "更新目录不可用")?;
    let tmp = crate::library::new_path(&dir)?.with_extension("download");
    use std::io::Write;
    let f = fs::File::create_new(&tmp).map_err(|_| "创建更新文件失败")?;
    struct Pending<'a>(&'a std::path::Path);
    impl Drop for Pending<'_> {
        fn drop(&mut self) {
            let _ = fs::remove_file(self.0);
        }
    }
    let _cleanup = Pending(&tmp);
    let mut file = f;
    file.write_all(&bytes)
        .and_then(|_| file.sync_all())
        .map_err(|_| "安装包写入失败")?;
    drop(file);
    if !valid(&fs::read(&tmp).map_err(|_| "更新复核失败")?, &release) {
        return Err("落盘后校验失败".into());
    }
    fs::rename(&tmp, &path).map_err(|_| "安装包暂存失败")?;
    Ok(format!("已校验并下载至更新目录 · {}", release.name))
}
#[test]
fn channel_and_tamper() {
    use serde_json::json;
    let mut bytes = vec![0u8; 1024];
    bytes[0..2].copy_from_slice(b"MZ");
    let file = "Kazenlo-1.0.0-windows-x64-setup.exe";
    let mut data = json!([{"tag_name":"v1.0.0","draft":false,"prerelease":false,"assets":[{"name":file,"size":1024,"digest":format!("sha256:{:x}",Sha256::digest(&bytes)),"browser_download_url":format!("{ROOT}v1.0.0/{file}")}]}]);
    let item = select(&data).unwrap().unwrap();
    assert!(valid(&bytes, &item));
    bytes[999] = 1;
    assert!(!valid(&bytes, &item));
    data[0]["assets"][0]["browser_download_url"] = json!("https://example.invalid/a");
    assert!(select(&data).is_err());
    data[0]["prerelease"] = json!(true);
    assert!(select(&data).unwrap().is_none());
    data[0]["prerelease"] = json!(false);
    data[0]["assets"][0]["name"] = json!("android.apk");
    assert!(select(&data).unwrap().is_none());
}
