use crate::{controller::Result, library};
use serde::{Deserialize, Serialize};
use serde_yaml::{Mapping, Value};
use std::{fs, path::Path};
#[derive(Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Prefs {
    pub delay_timeout_ms: u32,
    pub guard: bool,
    pub allow_lan: bool,
    pub bypass: String,
    pub override_yaml: Mapping,
    pub manual_kernel: bool,
    pub auto_kernel: bool,
}
impl Default for Prefs {
    fn default() -> Self {
        Self {
            delay_timeout_ms: 5000,
            guard: false,
            allow_lan: false,
            bypass: String::new(),
            override_yaml: Mapping::new(),
            manual_kernel: false,
            auto_kernel: false,
        }
    }
}
impl Prefs {
    pub fn recover(dir: &Path) -> bool {
        let path = dir.join("prefs.kzp");
        let Ok(data) = fs::read(&path) else {
            return false;
        };
        if library::crypt(&data, false)
            .and_then(|bytes| Self::parse(&bytes))
            .is_ok()
        {
            return false;
        }
        let mut backup = dir.join("prefs.kzp.bak");
        if backup.exists() {
            let Ok(random) = library::new_path(dir) else {
                return false;
            };
            backup = random.with_extension("prefs.kzp.bak");
        }
        fs::rename(path, backup).is_ok()
    }
    pub fn read(dir: &Path) -> Result<Self> {
        let file = dir.join("prefs.kzp");
        if !file.try_exists().map_err(|_| "设置不可访问")? {
            return Ok(Self::default());
        }
        Self::parse(&library::crypt(
            &fs::read(file).map_err(|_| "读取设置失败")?,
            false,
        )?)
    }
    pub fn parse(raw: &[u8]) -> Result<Self> {
        let v: Self = serde_yaml::from_slice(raw).map_err(|_| "高级设置字段或类型无效")?;
        if !(1000..=15000).contains(&v.delay_timeout_ms) {
            return Err("测速超时范围 1000–15000 毫秒".into());
        }
        if v.bypass.len() > 4096 || v.bypass.chars().any(char::is_control) {
            return Err("请用分号分隔绕过地址".into());
        }
        for k in v.override_yaml.keys() {
            if !matches!(
                k.as_str(),
                Some(
                    "mode"
                        | "prepend-rules"
                        | "tun"
                        | "rules"
                        | "ipv6"
                        | "log-level"
                        | "unified-delay"
                        | "tcp-concurrent"
                        | "find-process-mode"
                        | "hosts"
                        | "authentication"
                        | "dns"
                        | "mixed-port"
                )
            ) {
                return Err("覆盖项不支持该字段，请检查说明".into());
            }
        }
        if let Some(rules) = v.override_yaml.get("rules")
            && !rules.as_sequence().is_some_and(|s| !s.is_empty())
        {
            return Err("全局规则不能为空，请重置以保留订阅规则".into());
        }
        if let Some(tun) = v.override_yaml.get("tun")
            && (!tun.is_mapping() || tun.get("enable").is_some())
        {
            return Err("TUN 覆写必须为映射，开关请在概览中手动操作".into());
        }
        if let Some(front) = v.override_yaml.get("prepend-rules") {
            let lines = front.as_sequence().ok_or("前置规则必须为列表")?;
            for entry in lines {
                let line = entry.as_str().ok_or("前置规则必须是文本")?;
                let mut parts = line.split(',').map(str::trim);
                if matches!(
                    parts
                        .next()
                        .unwrap_or_default()
                        .to_ascii_uppercase()
                        .as_str(),
                    "" | "MATCH" | "FINAL"
                ) || parts.next().is_none_or(str::is_empty)
                    || parts.next().is_none_or(str::is_empty)
                {
                    return Err("前置规则必须有匹配条件和动作，不能使用兜底规则".into());
                }
            }
        }
        Ok(v)
    }
    pub fn save(&self, dir: &Path) -> Result<()> {
        let tmp = dir.join("prefs.pending");
        let data = serde_yaml::to_string(self).map_err(|_| "无法序列化设置")?;
        fs::write(&tmp, library::crypt(data.as_bytes(), true)?)
            .and_then(|_| fs::rename(tmp, dir.join("prefs.kzp")))
            .map_err(|_| "高级设置保存失败".into())
    }
    pub fn apply(&self, root: &mut Mapping) -> Result<()> {
        fn merge(base: &mut Value, patch: &Value) {
            if let (Some(dst), Some(src)) = (base.as_mapping_mut(), patch.as_mapping()) {
                for (k, v) in src {
                    merge(dst.entry(k.clone()).or_insert(Value::Null), v);
                }
            } else {
                base.clone_from(patch)
            }
        }
        for (k, v) in &self.override_yaml {
            if k.as_str() != Some("prepend-rules") {
                merge(root.entry(k.clone()).or_insert(Value::Null), v);
            }
        }
        if let Some(front) = self
            .override_yaml
            .get("prepend-rules")
            .and_then(Value::as_sequence)
            && !front.is_empty()
        {
            let rules = root
                .entry("rules".into())
                .or_insert(Value::Sequence(vec![]))
                .as_sequence_mut()
                .ok_or("原配置规则不是列表")?;
            rules.splice(0..0, front.iter().cloned());
        }
        if self.allow_lan {
            let valid = root
                .get("authentication")
                .and_then(Value::as_sequence)
                .is_some_and(|a| {
                    !a.is_empty()
                        && a.iter().all(|v| {
                            v.as_str()
                                .and_then(|s| s.split_once(':'))
                                .is_some_and(|(u, p)| !u.trim().is_empty() && !p.trim().is_empty())
                        })
                });
            if !valid {
                return Err("局域网监听要求 authentication 配置有效的用户名和密码".into());
            }
        }
        Ok(())
    }
}
#[test]
fn defaults_and_validation() {
    assert!(Prefs::parse(b"delay_timeout_ms: 9").is_err());
    assert!(Prefs::parse(b"override_yaml: {external-controller: any}").is_err());
    let p = Prefs::parse(b"allow_lan: true").unwrap();
    assert!(p.apply(&mut Mapping::new()).is_err());
    let p =
        Prefs::parse(b"allow_lan: true\noverride_yaml: {authentication: ['sample:demo']}").unwrap();
    assert!(p.apply(&mut Mapping::new()).is_ok());
}

#[test]
fn override_preserves_nested_and_prepends() {
    let mut root: Mapping = serde_yaml::from_str(
        "dns: {enable: true, nameserver-policy: {a: one}}\nrules: ['MATCH,DIRECT']",
    )
    .unwrap();
    let p=Prefs::parse(b"override_yaml:\n  prepend-rules: ['DOMAIN,test.invalid,REJECT']\n  dns: {nameserver-policy: {b: two}}\n  rules: ['MATCH,REJECT']").unwrap();
    p.apply(&mut root).unwrap();
    assert_eq!(root["dns"]["enable"], true);
    assert_eq!(root["dns"]["nameserver-policy"]["a"], "one");
    assert_eq!(root["dns"]["nameserver-policy"]["b"], "two");
    assert_eq!(root["rules"][0], "DOMAIN,test.invalid,REJECT");
    assert_eq!(root["rules"][1], "MATCH,REJECT");
    assert!(!root.contains_key("prepend-rules"));
    for raw in [
        "tun: {enable: true}",
        "prepend-rules: ['MATCH,DIRECT']",
        "prepend-rules: abc",
    ] {
        assert!(Prefs::parse(format!("override_yaml:\n  {raw}").as_bytes()).is_err());
    }
}

#[test]
fn corrupt_prefs_backed_up() {
    let dir = library::new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    fs::write(dir.join("prefs.kzp"), b"damaged").unwrap();
    assert!(Prefs::recover(&dir));
    assert_eq!(fs::read(dir.join("prefs.kzp.bak")).unwrap(), b"damaged");
    Prefs::read(&dir).unwrap().save(&dir).unwrap();
    assert!(!Prefs::recover(&dir));
    fs::remove_dir_all(dir).unwrap();
}
