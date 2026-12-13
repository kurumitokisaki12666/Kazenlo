use serde::Deserialize;
use serde_json::{Value, json};
use serde_yaml::Value as YamlValue;

#[derive(Deserialize)]
struct MergeRequest {
    base_yaml: String,
    override_yaml: String,
}

fn deep_merge(base: &mut YamlValue, patch: YamlValue) {
    match (base, patch) {
        (YamlValue::Mapping(base_map), YamlValue::Mapping(patch_map)) => {
            for (k, v) in patch_map {
                // Support Mihomo-style `+rules` / `prepend-rules` convenience keys
                if let Some(key_str) = k.as_str()
                    && key_str == "prepend-rules"
                    && let YamlValue::Sequence(mut prepend_seq) = v
                {
                    let rules_key = YamlValue::String("rules".into());
                    if let Some(YamlValue::Sequence(existing)) = base_map.get_mut(&rules_key) {
                        prepend_seq.append(existing);
                        *existing = prepend_seq;
                    } else {
                        base_map.insert(rules_key, YamlValue::Sequence(prepend_seq));
                    }
                    continue;
                }
                if let Some(existing) = base_map.get_mut(&k) {
                    deep_merge(existing, v);
                } else {
                    base_map.insert(k, v);
                }
            }
        }
        (slot, replacement) => {
            *slot = replacement;
        }
    }
}

pub fn merge_yaml_str(base_yaml: &str, override_yaml: &str) -> Result<String, String> {
    if override_yaml.trim().is_empty() {
        return Ok(base_yaml.to_owned());
    }
    let mut base: YamlValue = serde_yaml::from_str(base_yaml)
        .map_err(|e| format!("基础 YAML 解析失败：{e}"))?;
    base.apply_merge()
        .map_err(|e| format!("基础 YAML 锚点展开失败：{e}"))?;
    if !base.is_mapping() {
        return Err("基础配置必须是 YAML 映射。".into());
    }

    let mut patch: YamlValue = serde_yaml::from_str(override_yaml)
        .map_err(|e| format!("覆写 YAML 语法错误：{e}"))?;
    patch
        .apply_merge()
        .map_err(|e| format!("覆写 YAML 锚点展开失败：{e}"))?;
    if patch.is_null() {
        return Ok(base_yaml.to_owned());
    }
    if !patch.is_mapping() {
        return Err("覆写 YAML 顶层必须是键值对映射。".into());
    }

    deep_merge(&mut base, patch);
    serde_yaml::to_string(&base).map_err(|e| format!("序列化合并结果失败：{e}"))
}

pub fn handle(raw: &str) -> Result<Value, String> {
    let req: MergeRequest = serde_json::from_str(raw).map_err(|e| e.to_string())?;
    let merged = merge_yaml_str(&req.base_yaml, &req.override_yaml)?;
    Ok(json!({ "yaml": merged }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deep_merges_dns_allow_lan_and_prepend_rules() {
        let base = r#"
mixed-port: 7890
allow-lan: false
dns:
  enable: true
  nameserver:
    - 223.5.5.5
rules:
  - MATCH,PROXY
"#;
        let patch = r#"
allow-lan: true
dns:
  enhanced-mode: fake-ip
prepend-rules:
  - DOMAIN-SUFFIX,example.com,DIRECT
"#;
        let out = merge_yaml_str(base, patch).unwrap();
        let doc: YamlValue = serde_yaml::from_str(&out).unwrap();
        assert_eq!(doc["allow-lan"].as_bool(), Some(true));
        assert_eq!(doc["dns"]["enable"].as_bool(), Some(true));
        assert_eq!(doc["dns"]["enhanced-mode"].as_str(), Some("fake-ip"));
        let rules = doc["rules"].as_sequence().unwrap();
        assert_eq!(rules[0].as_str(), Some("DOMAIN-SUFFIX,example.com,DIRECT"));
        assert_eq!(rules[1].as_str(), Some("MATCH,PROXY"));
    }

    #[test]
    fn rejects_invalid_override_yaml() {
        assert!(merge_yaml_str("mixed-port: 7890\n", ":\n  - [bad").is_err());
        assert!(merge_yaml_str("mixed-port: 7890\n", "- not-a-mapping").is_err());
    }
}
