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
        for (k, v) in &self.override_yaml {
            root.insert(k.clone(), v.clone());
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
