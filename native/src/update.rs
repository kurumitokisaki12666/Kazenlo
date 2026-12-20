use crate::http;
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{Read, Write};
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

const RELEASE: &str = "https://api.github.com/repos/kurumitokisaki12666/AvenRoute/releases/latest";
const DOWNLOAD: &str = "https://github.com/kurumitokisaki12666/AvenRoute/releases/download/";
const PUBLIC_LATEST: &str = "https://github.com/kurumitokisaki12666/AvenRoute/releases/latest";
const TAG_PAGE: &str = "https://github.com/kurumitokisaki12666/AvenRoute/releases/tag/";
const EXPANDED_ASSETS: &str =
    "https://github.com/kurumitokisaki12666/AvenRoute/releases/expanded_assets/";
const MAX_METADATA: usize = 1_048_576;
const MAX_BYTES: usize = 32 * 1024 * 1024;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Deserialize)]
struct Request {
    version: String,
    directory: PathBuf,
}

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
    digest: Option<String>,
    size: usize,
}

fn version(raw: &str) -> Option<[u32; 3]> {
    let parts = raw
        .split('.')
        .map(|part| {
            if part.bytes().all(|byte| byte.is_ascii_digit()) {
                part.parse().ok()
            } else {
                None
            }
        })
        .collect::<Option<Vec<_>>>()?;
    parts.try_into().ok()
}

// The bundled Windows build shares its upstream SemVer precedence. Only
// locally installed versions may carry this suffix, never a GitHub tag/path.
fn installed_version(raw: &str) -> Option<([u32; 3], bool)> {
    if let Some((base, build)) = raw.split_once("+win.") {
        if build.is_empty() || !build.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        return Some((version(base)?, false));
    }
    if let Some((base, rc)) = raw.split_once("-rc.") {
        if rc.is_empty() || !rc.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        return Some((version(base)?, true));
    }
    Some((version(raw)?, false))
}

pub fn stage(input: &str) -> Result<Value, String> {
    fetch(serde_json::from_str(input).map_err(|error| error.to_string())?)
        .map_err(|error| error.to_string())
}

fn candidate_filenames(latest: &str) -> [String; 4] {
    [
        format!("AvenRoute-{latest}-windows-x86_64.zip"),
        format!("avenroute-{latest}-windows-x86_64.zip"),
        format!("AvenRoute-{latest}-windows-x64.zip"),
        format!("avenroute-{latest}-windows-x64.zip"),
    ]
}

fn fetch(request: Request) -> Result<Value, Box<dyn std::error::Error>> {
    let release = http::get(RELEASE, true, MAX_METADATA)
        .and_then(http::Response::ok)
        .ok()
        .and_then(|body| serde_json::from_slice::<Release>(&body).ok());
    let tag = if let Some(release) = &release {
        release.tag_name.clone()
    } else {
        let page = http::get(PUBLIC_LATEST, false, 0)?;
        page.location
            .as_deref()
            .and_then(|url| url.strip_prefix(TAG_PAGE))
            .ok_or_else(|| format!("GitHub 发布页没有返回版本标签（HTTP {}）。", page.code))?
            .to_owned()
    };
    let latest = tag.strip_prefix('v').ok_or("发布标签缺少 v 前缀。")?;
    let latest_version = version(latest).ok_or("发布标签需要三段数字版本号。")?;
    let (installed, prerelease) = installed_version(&request.version).ok_or("本地版本号无效。")?;
    if latest_version < installed || (latest_version == installed && !prerelease) {
        return Ok(json!({"version": latest, "available": false}));
    }
    let candidates = candidate_filenames(latest);
    let (url, expected, size) = if let Some(release) = &release {
        let asset = release
            .assets
            .iter()
            .find(|asset| candidates.iter().any(|c| c == &asset.name))
            .ok_or("发布页缺少匹配的 Windows x64 便携包。")?;
        let expected_url = format!("{DOWNLOAD}{tag}/{}", asset.name);
        if !asset
            .browser_download_url
            .eq_ignore_ascii_case(&expected_url)
            || asset.size == 0
            || asset.size > MAX_BYTES
        {
            return Err("发布附件地址或大小无效。".into());
        }
        let expected = asset
            .digest
            .as_deref()
            .and_then(|value| value.strip_prefix("sha256:"))
            .filter(|digest| valid_digest(digest))
            .ok_or("GitHub 发布附件缺少 SHA-256。")?;
        (expected_url, expected.to_owned(), Some(asset.size))
    } else {
        let page = http::get(&format!("{EXPANDED_ASSETS}{tag}"), true, MAX_METADATA)?.ok()?;
        let html = String::from_utf8(page)?;
        let mut found = None;
        for name in &candidates {
            let candidate_url = format!("{DOWNLOAD}{tag}/{name}");
            let path = candidate_url.strip_prefix("https://github.com").unwrap();
            if let Some(digest) = asset_page_digest(&html, path) {
                found = Some((candidate_url, digest.to_owned(), None));
                break;
            }
        }
        found.ok_or("GitHub 发布页缺少匹配的 Windows x64 附件或 SHA-256。")?
    };
    let archive = http::get(&url, true, MAX_BYTES)?.ok()?;
    let size = size.unwrap_or(archive.len());
    stage_verified(archive, size, &expected, &request.directory, latest)
}

fn valid_digest(digest: &str) -> bool {
    digest.len() == 64 && digest.bytes().all(|b| b.is_ascii_hexdigit())
}

fn asset_page_digest<'a>(html: &'a str, path: &str) -> Option<&'a str> {
    let (_, rest) = html.split_once(&format!("href=\"{path}\""))?;
    let (row, _) = rest.split_once("</li>")?;
    let (_, sha) = row.split_once("sha256:")?;
    sha.get(..64).filter(|digest| valid_digest(digest))
}

pub(crate) fn stage_verified(
    archive: Vec<u8>,
    size: usize,
    expected: &str,
    directory: &Path,
    latest: &str,
) -> Result<Value, Box<dyn std::error::Error>> {
    if archive.len() != size || format!("{:x}", Sha256::digest(&archive)) != expected {
        return Err("内核下载的 SHA-256 或文件大小校验失败。".into());
    }

    let slot = directory.join(latest);
    fs::create_dir_all(&slot)?;
    let temporary_zip = slot.join(format!("download-{}.zip", std::process::id()));
    fs::write(&temporary_zip, &archive)?;
    #[cfg(windows)]
    let locked = {
        use std::os::windows::fs::OpenOptionsExt;
        let file = fs::OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(&temporary_zip)?;
        if fs::read(&temporary_zip)? != archive {
            return Err("暂存的内核包发生变化".into());
        }
        file
    };
    let extracted = extract(&temporary_zip, &["AvenRoute.exe", "avenroute.exe"]);
    let driver = extract(&temporary_zip, &["wintun.dll"]);
    #[cfg(windows)]
    drop(locked);
    let _ = fs::remove_file(temporary_zip);
    let bytes = extracted?;
    let driver = driver?;
    if !is_x64_pe(&driver) {
        return Err("内核更新包缺少有效的 Windows x64 Wintun 驱动。".into());
    }
    if !is_x64_pe(&bytes) {
        return Err("发布包中的内核不是 Windows x64 可执行文件。".into());
    }
    let path = slot.join("AvenRoute.exe");
    // The EXE becomes available only after its matching TUN dependency.
    replace_file(&slot.join("wintun.dll"), &driver)?;
    replace_file(&path, &bytes)?;
    Ok(
        json!({"version": latest, "available": true, "path": path, "exe_hash":format!("{:x}",Sha256::digest(&bytes)), "dll_hash":format!("{:x}",Sha256::digest(&driver))}),
    )
}

fn replace_file(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let temporary = path.with_extension(format!("{}.tmp", std::process::id()));
    {
        let mut file = fs::File::create(&temporary)?;
        file.write_all(bytes)?;
        file.sync_all()?;
    }
    if let Err(error) = fs::rename(&temporary, path) {
        let _ = fs::remove_file(&temporary);
        return Err(error);
    }
    Ok(())
}

fn extract(path: &Path, entries: &[&str]) -> Result<Vec<u8>, Box<dyn std::error::Error>> {
    let system = std::env::var_os("SystemRoot").ok_or("缺少 Windows 系统目录。")?;
    let tar = PathBuf::from(system).join("System32").join("tar.exe");
    for entry in entries {
        let mut child = Command::new(&tar)
            .arg("-xOf")
            .arg(path)
            .arg(entry)
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()?;
        let mut bytes = Vec::new();
        let read_result = child
            .stdout
            .take()
            .ok_or("无法读取 ZIP 内容。")?
            .take((MAX_BYTES + 1) as u64)
            .read_to_end(&mut bytes);
        if read_result.is_err() || bytes.len() > MAX_BYTES {
            let _ = child.kill();
        }
        if child.wait()?.success()
            && read_result.is_ok()
            && !bytes.is_empty()
            && bytes.len() <= MAX_BYTES
        {
            return Ok(bytes);
        }
    }
    Err("无法从 ZIP 读取内核，或可执行文件超出大小限制。".into())
}

fn is_x64_pe(bytes: &[u8]) -> bool {
    if !bytes.starts_with(b"MZ") {
        return false;
    }
    let Some(offset) = bytes.get(60..64) else {
        return false;
    };
    let offset = u32::from_le_bytes(offset.try_into().unwrap()) as usize;
    bytes.get(offset..offset.saturating_add(6)) == Some(b"PE\0\0\x64\x86")
}

#[cfg(test)]
pub(crate) fn test_archive(label: &str) -> (Vec<u8>, String) {
    let home = std::env::temp_dir().join(format!(
        "kz-{}-{}-{}",
        std::process::id(),
        label,
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    fs::create_dir(&home).unwrap();
    fs::write(home.join("fixture.rs"),r#"fn main(){assert_eq!(std::env::args().nth(1).as_deref(),Some("--version"));println!("AvenRoute 0.2.6");}"#).unwrap();
    assert!(
        Command::new("rustc")
            .current_dir(&home)
            .args(["fixture.rs", "-C", "debuginfo=0", "-o", "AvenRoute.exe"])
            .status()
            .unwrap()
            .success()
    );
    // The test extracts and verifies the driver PE, never loads it.
    let driver = std::env::var_os("SystemRoot").unwrap();
    let exe = fs::read(home.join("AvenRoute.exe")).unwrap();
    let dll = fs::read(PathBuf::from(driver).join("System32/version.dll")).unwrap();
    fs::remove_dir_all(home).unwrap();
    let archive = fixture_zip([("AvenRoute.exe", &exe), ("wintun.dll", &dll)]);
    let hash = format!("{:x}", Sha256::digest(&archive));
    (archive, hash)
}

#[cfg(test)]
fn fixture_zip(files: [(&str, &[u8]); 2]) -> Vec<u8> {
    // Stored ZIP, little-endian fields, fixed DOS date. Test fixtures only.
    let mut archive = Vec::new();
    let mut directory = Vec::new();
    for (name, data) in files {
        let mut crc = u32::MAX;
        for byte in data {
            crc ^= u32::from(*byte);
            for _ in 0..8 {
                crc = (crc >> 1) ^ (0xedb88320 & 0u32.wrapping_sub(crc & 1));
            }
        }
        let mut header = Vec::new();
        for v in [20u16, 0, 0, 0, 33] {
            header.extend(v.to_le_bytes())
        }
        for v in [!crc, data.len() as u32, data.len() as u32] {
            header.extend(v.to_le_bytes())
        }
        header.extend((name.len() as u16).to_le_bytes());
        header.extend([0; 2]);
        directory.extend(b"PK\x01\x02\x14\x00");
        directory.extend(&header);
        directory.extend([0; 10]);
        directory.extend((archive.len() as u32).to_le_bytes());
        directory.extend(name.as_bytes());
        archive.extend(b"PK\x03\x04");
        archive.extend(header);
        archive.extend(name.as_bytes());
        archive.extend(data);
    }
    let offset = archive.len() as u32;
    archive.extend(&directory);
    archive.extend(b"PK\x05\x06\0\0\0\0\x02\0\x02\0");
    archive.extend((directory.len() as u32).to_le_bytes());
    archive.extend(offset.to_le_bytes());
    archive.extend([0; 2]);
    archive
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognizes_only_numeric_release_versions() {
        assert_eq!(version("0.1.2"), Some([0, 1, 2]));
        assert_eq!(version("0.1.2-rc"), None);
        assert_eq!(version("0.+1.2"), None);
        assert_eq!(version("../0.1.2"), None);
    }

    #[test]
    fn bundled_build_does_not_downgrade_or_relax_release_tags() {
        assert_eq!(installed_version("0.3.5+win.063"), Some(([0, 3, 5], false)));
        assert_eq!(installed_version("0.3.5-rc.1"), Some(([0, 3, 5], true)));
        assert_eq!(installed_version("0.3.4"), Some(([0, 3, 4], false)));
        assert_eq!(installed_version("0.3.5+win../x"), None);
        assert_eq!(installed_version("0.3.5+win."), None);
        assert_eq!(version("0.3.5+win.063"), None);
    }

    #[test]
    fn verifies_and_extracts_windows_archive() {
        let (archive, hash) = test_archive("extract");
        let directory =
            std::env::temp_dir().join(format!("kazenlo-release-test-{}", std::process::id()));
        let size = archive.len();
        assert!(
            stage_verified(archive.clone(), size, "wrong-digest", &directory, "0.2.6").is_err()
        );
        assert!(!directory.exists());
        for _ in 0..2 {
            let staged = stage_verified(archive.clone(), size, &hash, &directory, "0.2.6").unwrap();
            let path = staged["path"].as_str().unwrap();
            assert!(is_x64_pe(&fs::read(path).unwrap()));
            assert!(is_x64_pe(
                &fs::read(directory.join("0.2.6/wintun.dll")).unwrap()
            ));
        }
        fs::remove_dir_all(directory).unwrap();
    }
}
