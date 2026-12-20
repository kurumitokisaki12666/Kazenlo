//! Independent, per-user protected profiles. Never put subscription addresses in
//! state.json, labels, the event log, or a controller error message.
use crate::{controller::Result, nodes};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};
use url::Url;
use windows_sys::Win32::{Foundation::LocalFree, Security::Cryptography::*};
const LIMIT: usize = 8 * 1024 * 1024;

#[derive(Serialize, Deserialize, Clone)]
pub struct Profile {
    #[serde(default)]
    pub usage: String,
    pub title: String,
    pub yaml: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub toml_source: Option<String>,
    #[serde(default)]
    pub overrides: Option<Vec<String>>,
    #[serde(default)]
    pub local_port: Option<u16>,
    pub url: Option<String>,
    pub updated: u64,
    pub count: u64,
    #[serde(default)]
    pub choices: HashMap<String, String>,
    #[serde(default)]
    pub interval: u64,
}
#[derive(Clone)]
pub struct Summary {
    pub usage: String,
    pub file: PathBuf,
    pub title: String,
    pub count: u64,
    pub remote: bool,
    pub updated: u64,
    pub interval: u64,
}
pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}
pub fn legacy(path: &Path) -> Result<String> {
    if fs::metadata(path).map_err(|_| "无法读取配置")?.len() > LIMIT as u64 {
        return Err("配置过大".into());
    }
    let raw = fs::read_to_string(path).map_err(|_| "无法读取 TOML")?;
    Ok(raw)
}
pub fn validate_text(raw: &str) -> Result<()> {
    if raw.len() > LIMIT {
        return Err("配置超过 8 MiB".into());
    }
    let clean = raw.strip_prefix('\u{feff}').unwrap_or(raw);
    toml::from_str::<toml::Table>(clean).map_err(|e| {
        let pos = e.span().map_or(0, |span| span.start.min(clean.len()));
        let prefix = clean.get(..pos).unwrap_or_default();
        let row = prefix.matches('\n').count() + 1;
        let col = prefix
            .rsplit('\n')
            .next()
            .unwrap_or_default()
            .chars()
            .count()
            + 1;
        format!("TOML 语法错误 · 第 {row} 行，第 {col} 列")
    })?;
    Ok(())
}
pub fn write_text(path: &Path, raw: &str) -> Result<()> {
    validate_text(raw)?;
    if !path
        .extension()
        .is_some_and(|v| v.eq_ignore_ascii_case("toml"))
    {
        return Err("请选择 .toml 文件".into());
    }
    let temp = new_path(path.parent().ok_or("路径无效")?)?.with_extension("pending");
    let mut f = fs::File::create_new(&temp).map_err(|_| "无法创建临时文件")?;
    use std::io::Write;
    let result = f.write_all(raw.as_bytes()).and_then(|_| f.sync_all());
    drop(f);
    result.and_then(|_| fs::rename(&temp, path)).map_err(|_| {
        let _ = fs::remove_file(temp);
        "保存 TOML 失败，原文件未覆盖".to_owned()
    })
}
pub fn convert_toml(raw: &str) -> Result<String> {
    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Legacy {
        socks5: std::net::SocketAddr,
        http_connect: std::net::SocketAddr,
        default_action: String,
        #[serde(default)]
        rules: Vec<Rule>,
        dns: Option<toml::Value>,
    }
    #[derive(Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Rule {
        r#match: String,
        value: String,
        action: String,
    }
    fn target(s: &str) -> Result<&str> {
        match s {
            "direct" => Ok("DIRECT"),
            "reject" => Ok("REJECT"),
            _ => Err("TOML 动作无效".into()),
        }
    }
    validate_text(raw)?;
    let cfg: Legacy = toml::from_str(raw.strip_prefix('\u{feff}').unwrap_or(raw)).map_err(|e| {
        let raw = raw.strip_prefix('\u{feff}').unwrap_or(raw);
        let line = e.span().map(|span| {
            raw.as_bytes()[..span.start.min(raw.len())]
                .iter()
                .filter(|&&b| b == b'\n')
                .count()
                + 1
        });
        let reason = e
            .message()
            .split(['\'', '"', '\x60'])
            .next()
            .unwrap_or("字段无效");
        format!(
            "TOML {} · {}",
            line.map(|l| format!("第 {l} 行")).unwrap_or_default(),
            reason
        )
    })?;
    if !cfg.socks5.ip().is_loopback() || !cfg.http_connect.ip().is_loopback() {
        return Err("Kazenlo仅支持本机入口".into());
    }
    let mut rules = Vec::new();
    for r in cfg.rules {
        if r.value.contains([',', '\n', '\r']) {
            return Err("规则值无效".into());
        }
        let t = match r.r#match.as_str() {
            "domain" => "DOMAIN",
            "domain_suffix" => "DOMAIN-SUFFIX",
            "ip_cidr" if r.value.contains(':') => "IP-CIDR6",
            "ip_cidr" => "IP-CIDR",
            _ => return Err("未知 TOML 匹配类型".into()),
        };
        rules.push(format!("{t},{},{}", r.value, target(&r.action)?));
    }
    rules.push(format!("MATCH,{}", target(&cfg.default_action)?));
    let mut doc = json!({"mixed-port":17890,"rules":rules});
    if let Some(dns) = cfg.dns {
        doc["dns"] = json!(dns)
    }
    serde_yaml::to_string(&doc).map_err(|_| "转换 TOML 失败".into())
}
pub fn crypt(data: &[u8], protect: bool) -> Result<Vec<u8>> {
    use std::ptr::{null, null_mut};
    let input = CRYPT_INTEGER_BLOB {
        cbData: data.len().try_into().map_err(|_| "配置过大")?,
        pbData: data.as_ptr() as _,
    };
    let mut out = CRYPT_INTEGER_BLOB::default();
    // No machine-wide scope: Windows binds the blob to the current user.
    unsafe {
        let ok = if protect {
            CryptProtectData(
                &input,
                null(),
                null(),
                null_mut(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        } else {
            CryptUnprotectData(
                &input,
                null_mut(),
                null(),
                null_mut(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 || out.pbData.is_null() {
            return Err("无法使用当前 Windows 账户保护或读取配置".into());
        }
        let result = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
        LocalFree(out.pbData.cast());
        Ok(result)
    }
}
fn redacted_title(url: &Url) -> String {
    match url.host() {
        Some(url::Host::Domain(host)) => host.chars().take(55).collect(),
        _ => "远程订阅".into(),
    }
}
pub fn new_path(dir: &Path) -> Result<PathBuf> {
    let mut rnd = [0u8; 16];
    getrandom::fill(&mut rnd).map_err(|_| "无法生成配置编号")?;
    Ok(dir.join(format!("{:032x}.kz", u128::from_le_bytes(rnd))))
}
pub fn managed(path: &Path) -> bool {
    path.extension().and_then(|x| x.to_str()) == Some("kz")
}
impl Profile {
    pub fn runtime(&self, port: u16) -> Result<String> {
        let mut doc: serde_yaml::Value =
            serde_yaml::from_str(&self.yaml).map_err(|_| "配置解析失败")?;
        if !doc.is_mapping() {
            return Err("需要 YAML 对象".into());
        }
        doc.apply_merge().map_err(|_| "YAML 合并键无效")?;
        if let Some(r) = &self.overrides {
            doc["rules"] = serde_yaml::to_value(r).map_err(|_| "规则格式无效")?;
        }
        // Remote provider caches cannot choose arbitrary filesystem destinations.
        if self.url.is_some() {
            use sha2::{Digest, Sha256};
            for section in ["proxy-providers", "rule-providers"] {
                if let Some(entries) = doc[section].as_mapping_mut() {
                    for (key, item) in entries {
                        if item["type"]
                            .as_str()
                            .is_some_and(|v| v.eq_ignore_ascii_case("http"))
                        {
                            let origin = item["url"].as_str().ok_or("缺少远程提供器地址")?;
                            let scoped = format!(
                                "{section}\n{}\n{origin}",
                                key.as_str().unwrap_or_default()
                            );
                            item["path"] = format!(
                                "provider_cache/{:x}.cache",
                                Sha256::digest(scoped.as_bytes())
                            )
                            .into();
                        }
                    }
                }
            }
        }
        doc["mixed-port"] = self
            .local_port
            .filter(|_| self.url.is_none())
            .unwrap_or(port)
            .into();
        serde_yaml::to_string(&doc).map_err(|_| "无法创建运行副本".into())
    }
    pub fn load(p: &Path) -> Result<Self> {
        if fs::metadata(p).map_err(|_| "找不到配置")?.len() > 32 * 1024 * 1024 {
            return Err("配置过大".into());
        }
        let data = fs::read(p).map_err(|_| "无法打开配置")?;
        serde_json::from_slice(&crypt(&data, false)?).map_err(|_| "本地配置损坏".into())
    }
    pub fn save(&self, path: &Path) -> Result<()> {
        let data = serde_json::to_vec(self).map_err(|_| "无法序列化配置")?;
        let enc = crypt(&data, true)?;
        let tmp = new_path(path.parent().ok_or("备份目录无效")?)?.with_extension("pending");
        fs::write(&tmp, enc)
            .and_then(|_| fs::rename(&tmp, path))
            .map_err(|_| "保存订阅失败，请检查磁盘空间和权限".into())
    }
    pub fn summary(&self, file: PathBuf) -> Summary {
        Summary {
            file,
            title: self.title.clone(),
            count: self.count,
            remote: self.url.is_some(),
            updated: self.updated,
            usage: self.usage.clone(),
            interval: self.interval,
        }
    }
    pub fn import(raw: &str, old: Option<&Profile>, name: Option<String>) -> Result<Self> {
        Self::import_using(raw, old, name, None)
    }
    pub fn import_using(
        raw: &str,
        old: Option<&Profile>,
        name: Option<String>,
        route: Option<crate::http::Route<'_>>,
    ) -> Result<Self> {
        let mut usage = String::new();
        let raw = raw.trim();
        if raw.is_empty() || raw.len() > LIMIT {
            return Err("请输入有效的订阅、节点链接或 YAML，最大 8 MiB".into());
        }
        let parsed = Url::parse(raw)
            .ok()
            .filter(|u| matches!(u.scheme(), "https" | "http") && !raw.contains(['\n', '\r']));
        let (out, title, url) = if let Some(u) = parsed {
            if u.host().is_none() || !u.username().is_empty() || u.password().is_some() {
                return Err("订阅地址无效或包含用户信息".into());
            }
            let (text, info) = crate::wire::subscription(u.clone(), route, LIMIT)?;
            usage = info;
            let response = nodes::import_nodes(&json!({"raw":text}).to_string())
                .map_err(|_| "拉取或解析订阅失败，请检查地址、网络和订阅格式。旧配置未更改。")?;
            (response, redacted_title(&u), Some(u.to_string()))
        } else {
            let response = nodes::import_nodes(&json!({"raw":raw}).to_string())
                .map_err(|_| "无法解析，支持 Mihomo YAML、Base64 和节点分享链接")?;
            (response, "导入节点".to_string(), None)
        };
        let yaml = out["yaml"]
            .as_str()
            .filter(|s| s.len() <= LIMIT)
            .ok_or("订阅解析结果无效或过大")?
            .to_string();
        let doc: serde_yaml::Value = serde_yaml::from_str(&yaml).map_err(|_| "订阅 YAML 无效")?;
        let count = doc["proxies"].as_sequence().map_or(0, Vec::len) as u64;
        let providers = doc["proxy-providers"]
            .as_mapping()
            .is_some_and(|v| !v.is_empty());
        if count == 0 && !providers && (url.is_some() || doc["rules"].as_sequence().is_none()) {
            return Err("订阅未包含节点或节点提供器，已保留原配置".into());
        }
        if let Some(a) = out["warnings"].as_array().filter(|a| !a.is_empty()) {
            usage.push_str(&format!(" · {} 项解析警告", a.len()));
        }
        Ok(Self {
            usage,
            title: name
                .or_else(|| old.map(|p| p.title.clone()))
                .unwrap_or(title),
            yaml,
            toml_source: None,
            local_port: None,
            overrides: old.and_then(|o| o.overrides.clone()),
            url,
            updated: now(),
            count,
            choices: old.map(|p| p.choices.clone()).unwrap_or_default(),
            interval: old.map_or(0, |p| p.interval),
        })
    }
}
pub fn scan(dir: &Path) -> Vec<Summary> {
    let mut items = vec![];
    if let Ok(files) = fs::read_dir(dir) {
        for p in files.flatten().map(|f| f.path()).filter(|p| managed(p)) {
            if let Ok(v) = Profile::load(&p) {
                items.push(v.summary(p))
            }
        }
    }
    items.sort_by_key(|s| s.file.clone());
    items
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn protected_isolated_import() {
        let p = Profile::import("socks5://[::1]:19080#Test", None, None).unwrap();
        let path = new_path(&std::env::temp_dir()).unwrap();
        p.save(&path).unwrap();
        assert_eq!(p.count, 1);
        assert!(p.yaml.contains("::1"));
        assert!(!String::from_utf8_lossy(&fs::read(&path).unwrap()).contains("19080"));
        assert_eq!(Profile::load(&path).unwrap().yaml, p.yaml);
        fs::remove_file(path).unwrap();
    }
    #[test]
    fn backup_round_trip_and_reject_tampering() {
        let dir = std::env::temp_dir();
        let file = new_path(&dir).unwrap().with_extension("kzb");
        let mut p = Profile::import(crate::engine::SAMPLE, None, None).unwrap();
        p.choices.insert("sample".into(), "DIRECT".into());
        p.save(&file).unwrap();
        assert_eq!(Profile::load(&file).unwrap().choices, p.choices);
        let mut bytes = fs::read(&file).unwrap();
        let i = bytes.len() / 2;
        bytes[i] ^= 1;
        fs::write(&file, bytes).unwrap();
        assert!(Profile::load(&file).is_err());
        fs::remove_file(file).unwrap();
    }
    #[test]
    fn reject_broken() {
        for bad in ["", "<html>error</html>", "proxies: []", "proxies: ["] {
            assert!(Profile::import(bad, None, None).is_err())
        }
    }
}

#[test]
fn subscription_integration_when_requested() {
    if std::env::var_os("KAZENLO_QA_LIVE").is_none() {
        return;
    }
    let root = PathBuf::from(std::env::var_os("LOCALAPPDATA").unwrap());
    let data = fs::read(root.join("Kazenlo/settings.json")).unwrap();
    let settings: serde_json::Value = serde_json::from_slice(&data).unwrap();
    let item = settings["profiles"]
        .as_array()
        .unwrap()
        .iter()
        .find(|i| i["id"] == settings["activeProfileId"])
        .unwrap();
    let url = item["sourceUrl"].as_str().unwrap();
    assert!(url.starts_with("https://"));
    let first = Profile::import(url, None, None).unwrap();
    assert!(first.count > 0);
    let fresh = Profile::import(url, Some(&first), None).unwrap();
    assert!(fresh.count > 0);
    let file = new_path(&std::env::temp_dir()).unwrap();
    fresh.save(&file).unwrap();
    let saved = Profile::load(&file);
    fs::remove_file(&file).unwrap();
    let doc = saved.unwrap().runtime(17890).unwrap();
    let dir = new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    let result = crate::engine::Engine::check(&dir, &doc);
    fs::remove_dir(&dir).unwrap();
    result.unwrap();
    println!(
        "HTTPS import={} refresh={} DPAPI and kernel check passed",
        first.count, fresh.count
    );
}

#[test]
fn raw_file_roundtrip_and_rollback() {
    let file = new_path(&std::env::temp_dir())
        .unwrap()
        .with_extension("toml");
    let sample = "\u{feff}# 备注\r\n[future]\r\nvalue = 'abc'  # 注释\r\n";
    write_text(&file, sample).unwrap();
    assert!(convert_toml(sample).is_err());
    assert!(write_text(&file, "# ok\nbad = [\n]").is_ok());
    write_text(&file, sample).unwrap();
    let error = write_text(&file, "# ok\nbad = ]").unwrap_err();
    assert!(error.contains("第 2 行"));
    assert_eq!(legacy(&file).unwrap().as_bytes(), sample.as_bytes());
    fs::remove_file(file).unwrap();
}

// Separate from the active profile. Storing an unfinished draft never causes a reload.
pub fn draft(dir: &Path, save: Option<(&str, &str)>) -> Result<(&'static str, String)> {
    let path = dir.join("editor.draft");
    if let Some((kind, raw)) = save {
        if !matches!(kind, "yaml" | "toml") || raw.len() > LIMIT {
            return Err("仅支持 8 MiB 以内的 YAML 或 TOML 草稿".into());
        }
        let tmp = dir.join("draft.pending");
        let content = crypt(format!("{kind}\n{raw}").as_bytes(), true)?;
        fs::write(&tmp, content)
            .and_then(|_| fs::rename(&tmp, &path))
            .map_err(|_| "草稿写入失败，旧版仍保留")?;
    }
    let bytes = fs::read(path).map_err(|_| "没有已保存的草稿")?;
    let text = String::from_utf8(crypt(&bytes, false)?).map_err(|_| "草稿编码损坏")?;
    let (kind, raw) = text.split_once('\n').ok_or("草稿格式错误")?;
    let kind = match kind {
        "yaml" => "yaml",
        "toml" => "toml",
        _ => return Err("未知草稿类型".into()),
    };
    Ok((kind, raw.into()))
}
#[test]
fn unfinished_draft_roundtrip() {
    let dir = new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    for data in [
        ("yaml", "unfinished: ["),
        ("toml", "\u{feff}# fixture\r\n[[rules"),
    ] {
        draft(&dir, Some(data)).unwrap();
        let (kind, value) = draft(&dir, None).unwrap();
        assert_eq!((kind, value.as_str()), data);
        assert!(!dir.join("state.json").exists());
        assert!(
            !fs::read(dir.join("editor.draft"))
                .unwrap()
                .windows(7)
                .any(|w| w == b"fixture")
        );
    }
    fs::remove_file(dir.join("editor.draft")).unwrap();
    fs::remove_dir(dir).unwrap();
}
