use serde::Deserialize;
use serde_json::{Value, json};
use std::fs;
use std::path::Path;

#[derive(Deserialize)]
struct ExportRequest {
    source_path: String,
    target_path: String,
}

#[derive(Deserialize)]
struct ImportRequest {
    backup_path: String,
    target_path: String,
}

pub fn export_settings(raw: &str) -> Result<Value, String> {
    let req: ExportRequest = serde_json::from_str(raw).map_err(|e| e.to_string())?;
    let bytes = fs::read(&req.source_path).map_err(|e| format!("读取当前设置失败：{e}"))?;
    let parsed: Value = serde_json::from_slice(&bytes)
        .map_err(|e| format!("当前设置文件格式损坏：{e}"))?;
    let envelope = json!({
        "format": "kazenlo-backup-v1",
        "settings": parsed,
    });
    let out = serde_json::to_vec_pretty(&envelope).map_err(|e| e.to_string())?;
    let target = Path::new(&req.target_path);
    if let Some(parent) = target.parent() {
        let _ = fs::create_dir_all(parent);
    }
    fs::write(target, &out).map_err(|e| format!("写入备份文件失败：{e}"))?;
    Ok(json!({ "path": req.target_path, "bytes": out.len() }))
}

pub fn import_settings(raw: &str) -> Result<Value, String> {
    let req: ImportRequest = serde_json::from_str(raw).map_err(|e| e.to_string())?;
    let bytes = fs::read(&req.backup_path).map_err(|e| format!("读取备份文件失败：{e}"))?;
    let envelope: Value = serde_json::from_slice(&bytes)
        .map_err(|e| format!("备份文件不是有效 JSON：{e}"))?;
    let settings = if envelope.get("format").and_then(Value::as_str) == Some("kazenlo-backup-v1") {
        envelope
            .get("settings")
            .ok_or_else(|| "备份文件缺少 settings 字段。".to_owned())?
    } else if envelope.get("saved").is_some() || envelope.get("profiles").is_some() {
        &envelope
    } else {
        return Err("无法识别的 Kazenlo 备份文件格式。".into());
    };
    let encoded = serde_json::to_vec_pretty(settings).map_err(|e| e.to_string())?;
    let target = Path::new(&req.target_path);
    if let Some(parent) = target.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let tmp = target.with_extension("restore.tmp");
    fs::write(&tmp, &encoded).map_err(|e| format!("写入临时恢复文件失败：{e}"))?;
    fs::rename(&tmp, target).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("替换设置文件失败：{e}")
    })?;
    Ok(json!({ "restored": true, "bytes": encoded.len() }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backup_export_and_import_roundtrip() {
        let dir = std::env::temp_dir().join(format!("kazenlo-bak-{}", std::process::id()));
        let _ = fs::create_dir_all(&dir);
        let src = dir.join("settings.json");
        let bak = dir.join("backup.json");
        let dst = dir.join("restored.json");
        fs::write(&src, r#"{"theme":"dark","profiles":[]}"#).unwrap();

        export_settings(&json!({
            "source_path": src.to_string_lossy(),
            "target_path": bak.to_string_lossy(),
        }).to_string()).unwrap();

        import_settings(&json!({
            "backup_path": bak.to_string_lossy(),
            "target_path": dst.to_string_lossy(),
        }).to_string()).unwrap();

        let restored: Value = serde_json::from_slice(&fs::read(&dst).unwrap()).unwrap();
        assert_eq!(restored["theme"], "dark");
        let _ = fs::remove_dir_all(&dir);
    }
}
