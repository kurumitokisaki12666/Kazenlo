//! Same-account backups. Never import executable paths, login entries or active proxy state.
use crate::{
    controller::Result,
    library::{self, Profile},
    prefs::Prefs,
};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
};
const LIMIT: usize = 64 * 1024 * 1024;
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Backup {
    pub format: u8,
    pub profiles: Vec<Profile>,
    pub prefs: Prefs,
    pub light: bool,
    pub glass: bool,
    pub mask_hosts: bool,
    pub probe: String,
}
impl Backup {
    pub fn save(&self, path: &Path) -> Result<()> {
        let raw = serde_json::to_vec(self).map_err(|_| "备份序列化失败")?;
        if raw.len() > LIMIT {
            return Err("备份超过 64 MiB".into());
        }
        let tmp =
            library::new_path(path.parent().ok_or("备份目录无效")?)?.with_extension("pending");
        fs::write(&tmp, library::crypt(&raw, true)?)
            .and_then(|_| fs::rename(&tmp, path))
            .map_err(|_| {
                let _ = fs::remove_file(tmp);
                "备份写入失败".to_owned()
            })
    }
    pub fn load(path: &Path) -> Result<Self> {
        if fs::metadata(path).map_err(|_| "无法打开备份")?.len() > LIMIT as u64 + 4096 {
            return Err("备份过大".into());
        }
        let bytes = library::crypt(&fs::read(path).map_err(|_| "无法读取备份")?, false)?;
        let mut b: Self = serde_json::from_slice(&bytes).map_err(|_| "无效的工作区备份")?;
        if b.format != 1 {
            return Err("不支持的备份版本".into());
        }
        let u = url::Url::parse(&b.probe).map_err(|_| "测速地址无效")?;
        if !matches!(u.scheme(), "http" | "https")
            || u.host().is_none()
            || u.password().is_some()
            || !u.username().is_empty()
            || u.query().is_some()
            || u.fragment().is_some()
        {
            return Err("备份测速地址无效".into());
        }
        let raw = serde_yaml::to_string(&b.prefs).map_err(|_| "备份设置无效")?;
        b.prefs = Prefs::parse(raw.as_bytes())?;
        b.prefs.guard = false;
        b.prefs.allow_lan = false;
        b.prefs.auto_kernel = false;
        b.prefs.manual_kernel = false;
        for p in &mut b.profiles {
            p.interval = 0;
            p.runtime(17890)?;
        }
        Ok(b)
    }
    pub fn restore(&self, dir: &Path) -> Result<Vec<PathBuf>> {
        let mut paths = vec![];
        for p in &self.profiles {
            let r = library::new_path(dir).and_then(|file| {
                p.save(&file)?;
                Ok(file)
            });
            match r {
                Ok(f) => paths.push(f),
                Err(e) => {
                    for f in paths {
                        let _ = fs::remove_file(f);
                    }
                    return Err(e);
                }
            }
        }
        Ok(paths)
    }
}
/// Extract profile data only. Ignore old kernel paths, scheduled fetches and network flags.
pub fn flutter(path: &Path, dir: &Path) -> Result<Vec<PathBuf>> {
    if fs::metadata(path).map_err(|_| "无法读取旧版备份")?.len() > LIMIT as u64 {
        return Err("备份过大".into());
    }
    let data: serde_json::Value =
        serde_json::from_slice(&fs::read(path).map_err(|_| "读取旧版备份失败")?)
            .map_err(|_| "JSON 无效")?;
    let settings = match data["format"].as_str() {
        Some("kazenlo-backup-v1") => &data["settings"],
        None => &data,
        _ => return Err("备份版本不支持".into()),
    };
    let mut list = settings["profiles"]
        .as_array()
        .into_iter()
        .flatten()
        .collect::<Vec<_>>();
    let saved = &settings["saved"];
    if saved["text"].is_string() && !list.iter().any(|r| r["text"] == saved["text"]) {
        list.push(saved);
    }
    if list.is_empty() {
        return Err("没有可恢复的配置".into());
    }
    let mut profiles = Vec::new();
    for src in list {
        let raw = src["text"]
            .as_str()
            .filter(|s| s.len() <= 8 * 1024 * 1024)
            .ok_or("旧版配置缺少文本或超过限制")?;
        let toml_source = toml::from_str::<toml::Table>(raw)
            .is_ok()
            .then(|| raw.to_owned());
        let yaml = if toml_source.is_some() {
            library::convert_toml(raw)?
        } else {
            raw.to_owned()
        };
        let doc: serde_yaml::Value = serde_yaml::from_str(&yaml).map_err(|_| "旧版配置无效")?;
        let url = src["sourceUrl"]
            .as_str()
            .filter(|s| {
                url::Url::parse(s).is_ok_and(|u| {
                    u.scheme() == "https"
                        && u.host().is_some()
                        && u.password().is_none()
                        && u.username().is_empty()
                })
            })
            .map(str::to_owned);
        let title = src["name"]
            .as_str()
            .filter(|s| !s.contains("://") && !s.trim().is_empty())
            .unwrap_or("旧版配置")
            .chars()
            .take(64)
            .collect();
        let profile = Profile {
            usage: String::new(),
            title,
            toml_source,
            yaml,
            url,
            updated: library::now(),
            local_port: doc["mixed-port"].as_u64().and_then(|n| n.try_into().ok()),
            count: doc["proxies"].as_sequence().map_or(0, Vec::len) as u64,
            choices: Default::default(),
            overrides: None,
            interval: 0,
        };
        if !doc.is_mapping()
            || ![
                "rules",
                "proxies",
                "proxy-providers",
                "mixed-port",
                "port",
                "socks-port",
            ]
            .iter()
            .any(|k| doc.get(*k).is_some())
        {
            return Err("备份包含不支持的配置".into());
        }
        profile.runtime(17890)?;
        profiles.push(profile)
    }
    Backup {
        format: 1,
        profiles,
        prefs: Prefs::default(),
        light: false,
        glass: true,
        mask_hosts: true,
        probe: String::new(),
    }
    .restore(dir)
}
#[test]
fn import_flutter_without_fetch() {
    let dir = library::new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    let file = dir.join("legacy.json");
    let p = serde_json::json!({"name":"demo","text":"rules: ['MATCH,REJECT']","sourceUrl":"https://example.invalid/demo"});
    fs::write(&file,serde_json::json!({"format":"kazenlo-backup-v1","settings":{"profiles":[p,p],"saved":p,"allowLan":true}}).to_string()).unwrap();
    let paths = flutter(&file, &dir).unwrap();
    assert_eq!(paths.len(), 2);
    assert_ne!(paths[0], paths[1]);
    assert_eq!(Profile::load(&paths[0]).unwrap().interval, 0);
    assert!(!dir.join("prefs.kzp").exists());
    fs::remove_dir_all(dir).unwrap();
}
#[test]
fn workspace_roundtrip() {
    let dir = library::new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    let path = dir.join("safe.kzw");
    let p = Profile {
        usage: String::new(),
        toml_source: None,
        title: "private fixture".into(),
        yaml: "rules: ['MATCH,DIRECT']".into(),
        url: None,
        updated: 0,
        count: 0,
        interval: 60,
        choices: Default::default(),
        overrides: None,
        local_port: None,
    };
    Backup {
        format: 1,
        profiles: vec![p.clone(), p],
        prefs: Prefs {
            guard: true,
            auto_kernel: true,
            allow_lan: true,
            ..Default::default()
        },
        light: false,
        glass: true,
        mask_hosts: true,
        probe: "https://example.invalid/".into(),
    }
    .save(&path)
    .unwrap();
    let mut bytes = fs::read(&path).unwrap();
    assert!(!String::from_utf8_lossy(&bytes).contains("fixture"));
    let b = Backup::load(&path).unwrap();
    assert!(!b.prefs.guard && !b.prefs.allow_lan && !b.prefs.auto_kernel);
    let paths = b.restore(&dir).unwrap();
    assert_eq!(paths.len(), 2);
    assert_eq!(Profile::load(&paths[0]).unwrap().interval, 0);
    bytes[0] ^= 1;
    fs::write(&path, bytes).unwrap();
    assert!(Backup::load(&path).is_err());
    fs::remove_dir_all(dir).unwrap()
}
